from __future__ import annotations

import importlib.metadata
import importlib.util
import os
import re
import site
import time
import wave
from dataclasses import dataclass
from pathlib import Path
from threading import Event
from typing import Any

from ..cancellation import raise_if_cancelled
from ..events import EmitFn
from ..models import AppSettings, Cue
from ..paths import BIN_DIR

SHERPA_BACKENDS = ("haas-ja-v1.5",)
_SHERPA_BACKEND_ALIASES = frozenset((*SHERPA_BACKENDS, "sherpa-onnx", "sherpa"))
_ENCODER_PREFERENCE = (
    "encoder.q8.onnx",
    "encoder.tuned.onnx",
    "encoder.int8.onnx",
    "encoder.int4.onnx",
    "encoder.onnx",
)
_DECODER_PREFERENCE = ("decoder.int8.onnx", "decoder.onnx")
_JOINER_PREFERENCE = ("joiner.int8.onnx", "joiner.onnx")
_SENTENCE_END_PUNCT = frozenset({"。", "！", "？", "!", "?"})
_TARGET_SAMPLE_RATE = 16000
_BYTE_TOKEN_RE = re.compile(r"^<0x([0-9A-Fa-f]{2})>$")
_JP_SPACE_RE = re.compile(r"([\u3040-\u30ff\u4e00-\u9fff])\s+([\u3040-\u30ff\u4e00-\u9fff])")
_PUNCT_SPACE_RE = re.compile(r"\s+([。、！？!?…])")
_CUDA_DLL_HANDLES: list[Any] = []
_CUDA_DLL_DIRS_REGISTERED: set[str] = set()
_REQUIRED_CUDA_DLLS = ("cublas64_12.dll", "cudart64_12.dll", "cudnn_graph64_9.dll")


def ensure_cuda_dll_dirs() -> list[str]:
    """Register discovered CUDA 12 / cuDNN 9 DLL directories on Windows.

    Python 3.8+ ignores PATH when loading extension dependencies, and
    onnxruntime_providers_cuda.dll also needs cublas/cudart/cudnn on PATH.
    Keeping the returned handles alive prevents Windows from removing them.
    """
    if os.name != "nt":
        return []
    candidates: list[Path] = []
    for env_key, env_val in os.environ.items():
        if env_key.upper().startswith("CUDA_PATH") and env_val:
            candidates.append(Path(env_val) / "bin")
        elif env_key.upper() == "CUDNN_PATH" and env_val:
            candidates.append(Path(env_val) / "bin")
            candidates.append(Path(env_val))
    cuda_root = Path(r"C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA")
    if cuda_root.is_dir():
        for sub in sorted(cuda_root.glob("v12.*"), reverse=True):
            candidates.append(sub / "bin")
    for sp in site.getsitepackages():
        sp_path = Path(sp)
        candidates.append(sp_path / "ctranslate2")
        candidates.append(sp_path / "torch" / "lib")
        nvidia_dir = sp_path / "nvidia"
        if nvidia_dir.is_dir():
            for pkg_bin in nvidia_dir.glob("*/bin"):
                candidates.append(pkg_bin)
    candidates.append(BIN_DIR / "crispasr")

    added: list[str] = []
    current_path_parts = {p.lower() for p in os.environ.get("PATH", "").split(";") if p}
    new_path_parts: list[str] = []
    for cand in candidates:
        if not cand.is_dir():
            continue
        key = str(cand.resolve())
        if key.lower() in _CUDA_DLL_DIRS_REGISTERED:
            continue
        has_relevant = any(
            (cand / dll).is_file()
            for dll in ("cublas64_12.dll", "cublasLt64_12.dll", "cudart64_12.dll", "cudnn64_9.dll")
        )
        if not has_relevant:
            continue
        _CUDA_DLL_DIRS_REGISTERED.add(key.lower())
        if hasattr(os, "add_dll_directory"):
            try:
                _CUDA_DLL_HANDLES.append(os.add_dll_directory(key))
            except OSError:
                pass
        if key.lower() not in current_path_parts:
            new_path_parts.append(key)
            current_path_parts.add(key.lower())
        added.append(key)
    if new_path_parts:
        os.environ["PATH"] = ";".join(new_path_parts) + ";" + os.environ.get("PATH", "")
    return added


@dataclass(frozen=True)
class SherpaModelSpec:
    id: str
    dir_path: str
    kind: str
    backend_name: str
    encoder_path: str
    decoder_path: str
    joiner_path: str
    tokens_path: str
    model_type: str
    feature_dim: int

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "dir": self.dir_path,
            "kind": self.kind,
            "backend": self.backend_name,
            "encoder": self.encoder_path,
            "decoder": self.decoder_path,
            "joiner": self.joiner_path,
            "tokens": self.tokens_path,
            "model_type": self.model_type,
            "feature_dim": self.feature_dim,
        }


@dataclass(frozen=True)
class SherpaModelScan:
    models: list[SherpaModelSpec]
    vad_model_path: str


def resolve_sherpa_dir(settings: AppSettings) -> Path:
    configured = str(getattr(settings, "sherpa_onnx_dir", "") or "").strip()
    if configured:
        return Path(configured)
    return BIN_DIR / "sherpa-onnx"


def sherpa_available() -> bool:
    return importlib.util.find_spec("sherpa_onnx") is not None


def sherpa_installed_version() -> str:
    if not sherpa_available():
        return ""
    try:
        return importlib.metadata.version("sherpa_onnx")
    except importlib.metadata.PackageNotFoundError:
        return ""


def sherpa_cuda_enabled() -> bool:
    return "+cuda" in sherpa_installed_version().lower()


def _has_nvidia_gpu() -> bool:
    try:
        from ..crispasr_releases import environment
        return bool(environment().get("has_nvidia"))
    except Exception:
        return False


def cuda_runtime_ready() -> bool:
    """Verify that CUDA 12 and full cuDNN 9 (including cudnn_graph64_9.dll) exist.

    Packages like ctranslate2 ship a stripped cudnn64_9.dll without cudnn_graph64_9.dll,
    which causes onnxruntime's native cudnnCreate call to abort the process instead of
    raising a Python exception.
    """
    if os.name != "nt":
        return False
    ensure_cuda_dll_dirs()
    path_dirs = [Path(p) for p in os.environ.get("PATH", "").split(";") if p]
    for dll in _REQUIRED_CUDA_DLLS:
        if not any((d / dll).is_file() for d in path_dirs if d.is_dir()):
            return False
    return True


def resolve_sherpa_provider(settings: AppSettings) -> str:
    if bool(settings.asr.no_gpu):
        return "cpu"
    backend = str(settings.asr.gpu_backend or "auto").strip().lower()
    if backend == "cpu":
        return "cpu"
    if backend in {"cuda", "directml"}:
        return backend
    # Windows sherpa-onnx is the lightweight CPU engine for machines without a
    # discrete GPU (GPU users run CrispASR). Explicit cuda/directml still work.
    return "cpu"


def infer_sherpa_model_kind(name: str, backend_hint: str = "") -> str:
    combined = f"{backend_hint} {name}".lower().replace("_", "-")
    if "haas" in combined and "dialogue" not in combined and not re.search(r"v?1[.\-]?0(?:[^0-9]|$)", combined):
        return "haas-ja-v1.5"
    return "generic-transducer"


def _pick_file(files_by_lower: dict[str, str], preferred: tuple[str, ...], prefix: str) -> str | None:
    for candidate in preferred:
        if candidate in files_by_lower:
            return files_by_lower[candidate]
    matches = sorted(
        (name, path)
        for name, path in files_by_lower.items()
        if name.startswith(prefix) and name.endswith(".onnx")
    )
    return matches[0][1] if matches else None


def inspect_sherpa_model_dir(folder: Path, backend_hint: str = "") -> SherpaModelSpec | None:
    if not folder.is_dir():
        return None
    lower_name = folder.name.lower()
    if "kanaria" in lower_name or "dialogue" in lower_name or re.search(r"v?1[.\-_]?0(?:[^0-9]|$)", lower_name):
        return None
    files_by_lower = {
        item.name.lower(): str(item)
        for item in folder.iterdir()
        if item.is_file()
    }
    tokens_path = files_by_lower.get("tokens.txt")
    if not tokens_path:
        return None
    encoder_path = _pick_file(files_by_lower, _ENCODER_PREFERENCE, "encoder")
    decoder_path = _pick_file(files_by_lower, _DECODER_PREFERENCE, "decoder")
    joiner_path = _pick_file(files_by_lower, _JOINER_PREFERENCE, "joiner")
    if not encoder_path or not decoder_path or not joiner_path:
        return None

    model_id = folder.name
    kind = infer_sherpa_model_kind(model_id, backend_hint=backend_hint)
    backend_name = model_id if kind == "generic-transducer" else kind
    return SherpaModelSpec(
        id=model_id,
        dir_path=str(folder),
        kind=kind,
        backend_name=backend_name,
        encoder_path=encoder_path,
        decoder_path=decoder_path,
        joiner_path=joiner_path,
        tokens_path=tokens_path,
        model_type="nemo_transducer",
        feature_dim=128,
    )


def scan_sherpa_models(folder: Path) -> SherpaModelScan:
    if not folder.is_dir():
        return SherpaModelScan(models=[], vad_model_path="")
    vad_path = ""
    direct_vad = folder / "silero_vad.onnx"
    if direct_vad.is_file():
        vad_path = str(direct_vad)

    models: list[SherpaModelSpec] = []
    entries = sorted(folder.iterdir(), key=lambda item: item.name)
    for entry in entries:
        if entry.is_file() and not vad_path:
            lower = entry.name.lower()
            if "silero" in lower and lower.endswith(".onnx"):
                vad_path = str(entry)
            continue
        if entry.is_dir():
            spec = inspect_sherpa_model_dir(entry)
            if spec is not None:
                models.append(spec)
            elif not vad_path:
                nested_vad = entry / "silero_vad.onnx"
                if nested_vad.is_file():
                    vad_path = str(nested_vad)
    return SherpaModelScan(models=models, vad_model_path=vad_path)


def is_sherpa_request(settings: AppSettings) -> bool:
    backend = str(settings.asr.backend or "").strip().lower()
    if backend in _SHERPA_BACKEND_ALIASES:
        return True
    raw_model = str(settings.asr.model or "").strip()
    if not raw_model:
        return False
    direct = Path(raw_model)
    if direct.is_dir() and inspect_sherpa_model_dir(direct, backend_hint=backend) is not None:
        return True
    sherpa_dir = resolve_sherpa_dir(settings)
    nested = sherpa_dir / raw_model
    if nested.is_dir() and inspect_sherpa_model_dir(nested, backend_hint=backend) is not None:
        return True
    return False


def resolve_sherpa_model(settings: AppSettings, models_dir: Path) -> SherpaModelSpec:
    raw_model = str(settings.asr.model or "").strip()
    backend_hint = str(settings.asr.backend or "").strip()
    if raw_model:
        for candidate in (Path(raw_model), models_dir / raw_model):
            if candidate.is_dir():
                spec = inspect_sherpa_model_dir(candidate, backend_hint=backend_hint)
                if spec is not None:
                    return spec
    scan = scan_sherpa_models(models_dir)
    if scan.models:
        if raw_model:
            for spec in scan.models:
                if spec.id.lower() == raw_model.lower():
                    return spec
        target_backend = backend_hint.lower()
        for spec in scan.models:
            if spec.backend_name.lower() == target_backend:
                return spec
        return scan.models[0]
    raise FileNotFoundError(
        f"未找到可用的 Haas-ja sherpa-onnx 模型（目录：{models_dir}）。"
        "请放入包含 encoder/decoder/joiner(.onnx) 与 tokens.txt 的模型文件夹。"
    )


def _read_wav_16k_mono(wav_path: str | Path) -> tuple[Any, int]:
    import numpy as np

    with wave.open(str(wav_path), "rb") as wf:
        channels = wf.getnchannels()
        sample_width = wf.getsampwidth()
        sample_rate = wf.getframerate()
        n_frames = wf.getnframes()
        raw = wf.readframes(n_frames)

    if sample_width == 1:
        data = (np.frombuffer(raw, dtype=np.uint8).astype(np.float32) - 128.0) / 128.0
    elif sample_width == 2:
        data = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0
    elif sample_width == 4:
        data = np.frombuffer(raw, dtype="<i4").astype(np.float32) / 2147483648.0
    else:
        raise ValueError(f"不支持的 WAV 位深: {sample_width * 8}-bit")

    if channels > 1:
        data = data.reshape(-1, channels).mean(axis=1)

    if sample_rate != _TARGET_SAMPLE_RATE and data.size > 0:
        target_len = max(1, int(round(data.size * _TARGET_SAMPLE_RATE / sample_rate)))
        old_idx = np.linspace(0.0, 1.0, num=data.size, endpoint=False)
        new_idx = np.linspace(0.0, 1.0, num=target_len, endpoint=False)
        data = np.interp(new_idx, old_idx, data).astype(np.float32)
        sample_rate = _TARGET_SAMPLE_RATE

    return np.ascontiguousarray(data, dtype=np.float32), sample_rate


def pad_vad_segments(
    samples: Any,
    sample_rate: int,
    ranges: list[tuple[int, int]],
    *,
    pre_pad_ms: int = 250,
    post_pad_ms: int = 150,
) -> list[tuple[int, Any]]:
    """Expand VAD speech ranges using real surrounding audio without overlapping neighbors.

    Silero VAD often trims soft utterance onsets (e.g. 'エッチ', '雑魚'); expanding
    by ~250ms before / ~150ms after recovers them while clamping to the midpoint of
    gaps between adjacent segments.
    """
    total_len = int(samples.size)
    if not ranges or total_len == 0:
        return []
    pre_n = max(0, int(round(sample_rate * pre_pad_ms / 1000.0)))
    post_n = max(0, int(round(sample_rate * post_pad_ms / 1000.0)))
    padded: list[tuple[int, Any]] = []
    prev_end = 0
    count = len(ranges)
    for i, (st, en) in enumerate(ranges):
        safe_st = max(0, min(total_len, int(st)))
        safe_en = max(safe_st, min(total_len, int(en)))
        if safe_en <= safe_st:
            continue
        next_st = max(safe_en, int(ranges[i + 1][0])) if i + 1 < count else total_len
        gap_before = max(0, safe_st - prev_end)
        gap_after = max(0, next_st - safe_en)
        # Never consume more than the gap after the previous padded end;
        # leave at least half of the following gap for the next segment's onset.
        new_st = safe_st - min(pre_n, gap_before)
        new_en = safe_en + min(post_n, gap_after // 2 if i + 1 < count else gap_after)
        if new_en > new_st:
            padded.append((new_st, samples[new_st:new_en]))
            prev_end = new_en
    return padded
def split_by_energy(
    samples: Any,
    sample_rate: int,
    *,
    max_seconds: float = 30.0,
    min_silence_ms: int = 300,
    energy_threshold: float = 0.01,
) -> list[tuple[int, Any]]:
    import numpy as np

    total = int(samples.size)
    if total == 0:
        return []
    max_len = max(1, int(round(max_seconds * sample_rate)))
    if total <= max_len:
        return [(0, samples)]

    frame_len = max(1, int(round(0.02 * sample_rate)))
    min_sil_frames = max(1, int(round(min_silence_ms / 20.0)))
    chunks: list[tuple[int, Any]] = []
    start = 0
    while start < total:
        hard_end = min(total, start + max_len)
        if hard_end >= total:
            chunks.append((start, samples[start:total]))
            break
        search_start = min(hard_end, start + max_len // 2)
        best_cut = hard_end
        silent_run = 0
        for pos in range(hard_end - frame_len, search_start - 1, -frame_len):
            rms = float(np.sqrt(np.mean(samples[pos : pos + frame_len] ** 2)))
            if rms < energy_threshold:
                silent_run += 1
                if silent_run >= min_sil_frames:
                    best_cut = pos + frame_len * (silent_run // 2)
                    break
            else:
                silent_run = 0
        if best_cut <= start:
            best_cut = hard_end
        chunks.append((start, samples[start:best_cut]))
        start = best_cut
    return chunks


def _decode_token_pieces(
    tokens: list[str] | tuple[str, ...],
    timestamps: list[float] | tuple[float, ...],
) -> list[tuple[str, float]]:
    """Decode SentencePiece byte-fallback tokens (<0xXX>) as UTF-8 anchored to first byte."""
    pieces: list[tuple[str, float]] = []
    i = 0
    n = len(tokens)
    while i < n:
        tok = str(tokens[i] or "")
        match = _BYTE_TOKEN_RE.match(tok)
        if match:
            raw = bytearray()
            ts = float(timestamps[i])
            while i < n:
                m2 = _BYTE_TOKEN_RE.match(str(tokens[i] or ""))
                if not m2:
                    break
                raw.append(int(m2.group(1), 16))
                i += 1
            pieces.append((raw.decode("utf-8", errors="replace"), ts))
        else:
            pieces.append((tok.replace("▁", " "), float(timestamps[i])))
            i += 1
    return pieces


def _clean_cue_text(text: str) -> str:
    cleaned = _PUNCT_SPACE_RE.sub(r"\1", text.strip())
    while True:
        updated = _JP_SPACE_RE.sub(r"\1\2", cleaned)
        if updated == cleaned:
            break
        cleaned = updated
    return cleaned.strip()


def normalize_cue_timings(cues: list[Cue], *, min_duration_s: float = 0.05) -> list[Cue]:
    """Ensure cue timestamps are strictly monotonic and non-overlapping."""
    if not cues:
        return []
    ordered = sorted(cues, key=lambda c: (c.start, c.end))
    result: list[Cue] = []
    for cue in ordered:
        start = max(0.0, float(cue.start))
        end = max(start + min_duration_s, float(cue.end))
        if result and start < result[-1].end:
            prev = result[-1]
            if start > prev.start + min_duration_s:
                result[-1] = Cue(prev.start, start, prev.message, prev.src_message)
            else:
                start = prev.end
                end = max(start + min_duration_s, end)
        result.append(Cue(start, end, cue.message, cue.src_message))
    return result


def assemble_cues(
    seg_start_s: float,
    seg_duration_s: float,
    text: str,
    tokens: list[str] | tuple[str, ...] = (),
    timestamps: list[float] | tuple[float, ...] = (),
    *,
    split_on_punct: bool = True,
) -> list[Cue]:
    clean_text = _clean_cue_text(str(text or ""))
    if not clean_text:
        return []
    seg_end_s = seg_start_s + max(0.0, seg_duration_s)
    if not split_on_punct or not tokens or len(tokens) != len(timestamps):
        return [Cue(seg_start_s, max(seg_start_s + 0.05, seg_end_s), clean_text, clean_text)]

    pieces = _decode_token_pieces(tokens, timestamps)
    cues: list[Cue] = []
    buf: list[str] = []
    cur_start: float | None = None
    last_ts = 0.0

    def flush(end_rel: float) -> None:
        nonlocal buf, cur_start
        phrase = _clean_cue_text("".join(buf))
        buf = []
        if not phrase:
            cur_start = None
            return
        start_abs = max(seg_start_s, seg_start_s + max(0.0, cur_start or 0.0))
        end_abs = min(seg_end_s, max(start_abs + 0.05, seg_start_s + max(0.0, end_rel)))
        cues.append(Cue(start_abs, end_abs, phrase, phrase))
        cur_start = None

    for piece, rel_ts in pieces:
        if not piece:
            continue
        if cur_start is None:
            cur_start = rel_ts
        buf.append(piece)
        last_ts = rel_ts
        if piece.strip() and piece.strip()[-1] in _SENTENCE_END_PUNCT:
            flush(rel_ts + 0.15)

    if buf:
        flush(max(last_ts + 0.15, seg_duration_s))

    return cues or [Cue(seg_start_s, max(seg_start_s + 0.05, seg_end_s), clean_text, clean_text)]


def _emit_log(emit: EmitFn | None, file: str | None, message: str) -> None:
    if emit is not None:
        emit("log", file=file, message=message)


def transcribe_wav_sherpa(
    wav_path: str | Path,
    work_dir: Path,
    settings: AppSettings,
    *,
    emit: EmitFn | None = None,
    file: str | None = None,
    stop_event: Event | None = None,
    context_hint: str = "",
) -> list[Cue]:
    del work_dir, context_hint
    raise_if_cancelled(stop_event)
    try:
        import sherpa_onnx  # type: ignore[import-not-found]
    except ImportError as exc:
        raise RuntimeError(
            "未安装 sherpa-onnx Python 包，请运行：pip install sherpa-onnx"
        ) from exc

    models_dir = resolve_sherpa_dir(settings)
    spec = resolve_sherpa_model(settings, models_dir)
    scan = scan_sherpa_models(models_dir)
    vad_path = scan.vad_model_path
    num_threads = max(1, min(16, int(settings.asr.threads or 4)))
    max_speech_s = min(30.0, max(3.0, float(settings.asr.vad_max_speech_duration_s or 30.0)))
    min_silence_ms = max(100, int(settings.asr.vad_min_silence_duration_ms or 300))
    vad_threshold = min(0.95, max(0.05, float(settings.asr.vad_threshold or 0.30)))
    raw_pad_ms = int(getattr(settings.asr, "vad_speech_pad_ms", 0) or 0)
    pre_pad_ms = max(250, raw_pad_ms) if raw_pad_ms > 0 else 250
    post_pad_ms = min(200, max(150, int(pre_pad_ms * 0.6)))

    provider = resolve_sherpa_provider(settings)

    _emit_log(
        emit,
        file,
        f"sherpa-onnx 模型就绪：{spec.id}（backend={spec.backend_name}，provider={provider}，线程={num_threads}）",
    )

    samples, sample_rate = _read_wav_16k_mono(wav_path)
    raise_if_cancelled(stop_event)
    audio_duration_s = float(samples.size) / float(sample_rate) if sample_rate > 0 else 0.0
    if audio_duration_s <= 0:
        raise ValueError("音频为空，无法识别")

    t0 = time.perf_counter()
    chunks: list[tuple[int, Any]] = []
    if settings.asr.enable_vad and vad_path:
        _emit_log(emit, file, "Silero VAD 切分语音段...")
        vad_cfg = sherpa_onnx.VadModelConfig(
            silero_vad=sherpa_onnx.SileroVadModelConfig(
                model=vad_path,
                threshold=vad_threshold,
                min_silence_duration=min_silence_ms / 1000.0,
                min_speech_duration=0.2,
                window_size=512,
                max_speech_duration=max_speech_s,
            ),
            sample_rate=sample_rate,
            num_threads=num_threads,
            provider="cpu",
            debug=False,
        )
        vad = sherpa_onnx.VoiceActivityDetector(
            vad_cfg,
            buffer_size_in_seconds=max(60.0, max_speech_s * 2.0 + 10.0),
        )
        vad_ranges: list[tuple[int, int]] = []
        window_size = 512
        for offset in range(0, int(samples.size), window_size):
            raise_if_cancelled(stop_event)
            vad.accept_waveform(samples[offset : offset + window_size])
            while not vad.empty():
                seg = vad.front
                vad.pop()
                seg_len = len(seg.samples)
                if seg_len > 0:
                    vad_ranges.append((int(seg.start), int(seg.start) + seg_len))
        vad.flush()
        while not vad.empty():
            seg = vad.front
            vad.pop()
            seg_len = len(seg.samples)
            if seg_len > 0:
                vad_ranges.append((int(seg.start), int(seg.start) + seg_len))
        chunks = pad_vad_segments(
            samples,
            sample_rate,
            vad_ranges,
            pre_pad_ms=pre_pad_ms,
            post_pad_ms=post_pad_ms,
        )
    else:
        chunks = split_by_energy(
            samples,
            sample_rate,
            max_seconds=max_speech_s,
            min_silence_ms=min_silence_ms,
        )

    raise_if_cancelled(stop_event)
    if not chunks:
        _emit_log(emit, file, "未检测到有效语音段")
        return []

    _emit_log(emit, file, f"共切分 {len(chunks)} 段，正在加载 sherpa-onnx 识别器（{provider}）...")
    if provider == "cuda":
        dll_dirs = ensure_cuda_dll_dirs()
        if dll_dirs:
            _emit_log(emit, file, f"已注册 CUDA/cuDNN 运行库目录：{len(dll_dirs)} 个")
    def _build_recognizer(active_provider: str) -> Any:
        return sherpa_onnx.OfflineRecognizer.from_transducer(
            tokens=spec.tokens_path,
            encoder=spec.encoder_path,
            decoder=spec.decoder_path,
            joiner=spec.joiner_path,
            num_threads=num_threads,
            sample_rate=sample_rate,
            feature_dim=spec.feature_dim,
            decoding_method="greedy_search",
            provider=active_provider,
            model_type=spec.model_type,
            debug=False,
        )

    try:
        recognizer = _build_recognizer(provider)
    except Exception as exc:
        if provider == "cpu":
            raise
        _emit_log(
            emit,
            file,
            f"警告：{provider} 初始化失败（{exc}），自动回退到 CPU 继续听写",
        )
        provider = "cpu"
        recognizer = _build_recognizer("cpu")

    cues: list[Cue] = []
    total_chunks = len(chunks)
    for index, (start_sample, chunk_samples) in enumerate(chunks, start=1):
        raise_if_cancelled(stop_event)
        raw_len = len(chunk_samples)
        if raw_len == 0:
            continue
        stream = recognizer.create_stream()
        stream.accept_waveform(sample_rate, chunk_samples)
        recognizer.decode_stream(stream)
        result = stream.result
        seg_start_s = float(start_sample) / float(sample_rate)
        seg_duration_s = float(raw_len) / float(sample_rate)
        seg_cues = assemble_cues(
            seg_start_s,
            seg_duration_s,
            getattr(result, "text", ""),
            list(getattr(result, "tokens", ()) or ()),
            list(getattr(result, "timestamps", ()) or ()),
            split_on_punct=bool(settings.asr.split_on_punct),
        )
        cues.extend(seg_cues)
        if index == total_chunks or index % 5 == 0 or total_chunks <= 10:
            _emit_log(emit, file, f"sherpa-onnx 听写进度：{index}/{total_chunks}")

    cues = normalize_cue_timings(cues)
    elapsed = max(0.001, time.perf_counter() - t0)
    rtf = elapsed / audio_duration_s if audio_duration_s > 0 else 0.0
    _emit_log(
        emit,
        file,
        f"sherpa-onnx 听写完成：共 {len(cues)} 条字幕，耗时 {elapsed:.2f}s（RTF={rtf:.3f}）",
    )
    return cues
