"""Download CrispASR GGUF ASR/aligner models with resumable Range transfers."""
from __future__ import annotations

import os
import tempfile
from pathlib import Path
from threading import Event, RLock, Thread

from .models import AppSettings
from .sherpa_update import _download_file_resumable, build_hf_file_url
from .tools import resolve_crispasr_dir

_BUSY = {"downloading", "installing"}

CRISPASR_MODEL_CATALOG: tuple[dict, ...] = (
    {
        "id": "haas-ja-v1.5-q8_0",
        "name": "Haas-ja v1.5 (GGUF Q8_0)",
        "description": "默认推荐（有独显，需 CrispASR v0.8.50+），精度最高、原生时间戳、无需 Aligner",
        "repo": "cstr/Haas-ja-v1.5-GGUF",
        "filename": "haas-ja-v1.5-q8_0.gguf",
        "size": 656185632,
        "backend": "haas",
        "role": "asr",
        "recommended": True,
        "deprecated": False,
    },
    {
        "id": "haas-ja-v1.5-q4_k",
        "name": "Haas-ja v1.5 (GGUF Q4_K)",
        "description": "轻量 GGUF 版（需 CrispASR v0.8.50+），体积更小、无需 Aligner",
        "repo": "cstr/Haas-ja-v1.5-GGUF",
        "filename": "haas-ja-v1.5-q4_k.gguf",
        "size": 404750336,
        "backend": "haas",
        "role": "asr",
        "recommended": False,
        "deprecated": False,
    },
    {
        "id": "qwen3-asr-1.7b-ja-anime-q4_k",
        "name": "Qwen3-ASR 1.7B Anime (Q4_K)",
        "description": "已过时（仅旧版兼容）：日语动漫 / Galgame 听写，不再推荐新用户使用",
        "repo": "cstr/qwen3-asr-1.7b-ja-anime-GGUF",
        "filename": "qwen3-asr-1.7b-ja-anime-q4_k.gguf",
        "size": 1490917376,
        "backend": "qwen3-1.7b",
        "role": "asr",
        "recommended": False,
        "deprecated": True,
    },
    {
        "id": "qwen3-forced-aligner-0.6b-q4_k",
        "name": "Qwen3 Forced Aligner 0.6B (Q4_K)",
        "description": "已过时（仅旧版兼容）：仅配合旧版 Qwen3-ASR 使用",
        "repo": "cstr/qwen3-forced-aligner-0.6b-GGUF",
        "filename": "qwen3-forced-aligner-0.6b-q4_k.gguf",
        "size": 529001216,
        "backend": "",
        "role": "aligner",
        "recommended": False,
        "deprecated": True,
    },
)


class CrispAsrModelDownloader:
    def __init__(self, install_guard):
        self._lock = RLock()
        self._guard = install_guard
        self._cancel = Event()
        self._state: dict = {
            "phase": "idle",
            "model_id": "",
            "filename": "",
            "backend": "",
            "role": "",
            "received": 0,
            "total": 0,
            "error": "",
            "message": "",
        }

    def status(self) -> dict:
        with self._lock:
            return dict(self._state)

    def _set(self, **changes) -> None:
        with self._lock:
            self._state.update(changes)

    def catalog(self, settings: AppSettings) -> dict:
        folder = resolve_crispasr_dir(settings)
        models = []
        for entry in CRISPASR_MODEL_CATALOG:
            target = folder / entry["filename"]
            installed = target.is_file() and target.stat().st_size > 0
            models.append(
                {
                    "id": entry["id"],
                    "name": entry["name"],
                    "description": entry["description"],
                    "repo": entry["repo"],
                    "filename": entry["filename"],
                    "backend": entry["backend"],
                    "role": entry["role"],
                    "total_bytes": entry["size"],
                    "installed": installed,
                    "path": str(target),
                    "recommended": bool(entry.get("recommended", False)),
                    "deprecated": bool(entry.get("deprecated", False)),
                }
            )
        return {
            "crispasr_dir": str(folder),
            "models": models,
        }

    def start(self, settings: AppSettings, model_id: str, *, use_mirror: bool = False) -> dict:
        entry = next((item for item in CRISPASR_MODEL_CATALOG if item["id"] == model_id), None)
        if entry is None:
            raise ValueError(f"未知的 CrispASR 模型：{model_id}")
        with self._lock:
            if self._state["phase"] in _BUSY:
                raise RuntimeError("正在下载 CrispASR 模型")
            self._cancel.clear()
            self._state = {
                "phase": "downloading",
                "model_id": entry["id"],
                "filename": entry["filename"],
                "backend": entry["backend"],
                "role": entry["role"],
                "received": 0,
                "total": entry["size"],
                "error": "",
                "message": f"正在准备下载 {entry['name']}…",
            }
            Thread(
                target=self._run,
                args=(settings, entry, use_mirror),
                daemon=True,
                name="crispasr-model-download",
            ).start()
            return dict(self._state)

    def cancel(self) -> dict:
        with self._lock:
            if self._state["phase"] in _BUSY:
                self._cancel.set()
            return dict(self._state)

    def _run(self, settings: AppSettings, entry: dict, use_mirror: bool) -> None:
        folder = resolve_crispasr_dir(settings)
        folder.mkdir(parents=True, exist_ok=True)
        filename = entry["filename"]
        expected_size = int(entry["size"] or 0)
        dest = folder / filename
        fd, tmp_name = tempfile.mkstemp(prefix=f".{filename}-", suffix=".tmp", dir=folder)
        os.close(fd)
        tmp_path = Path(tmp_name)
        try:
            self._set(
                phase="downloading",
                message=f"正在下载 {filename}…",
            )
            url = build_hf_file_url(entry["repo"], filename, use_mirror=use_mirror)
            received = _download_file_resumable(
                url,
                tmp_path,
                proxy=settings.proxy,
                cancel=self._cancel,
                on_progress=lambda rec, tot: self._set(
                    received=rec,
                    total=max(expected_size, tot, rec),
                ),
            )
            if expected_size and received < expected_size // 2:
                raise ValueError(f"文件 {filename} 下载不完整（{received} bytes）")
            if self._cancel.is_set():
                raise InterruptedError()
            with self._guard():
                self._set(phase="installing", message="正在安装模型文件…")
                os.replace(tmp_path, dest)
            self._set(
                phase="done",
                received=max(expected_size, received),
                total=max(expected_size, received),
                message="下载并安装完成",
            )
        except InterruptedError:
            self._set(phase="cancelled", message="已取消下载")
        except Exception as exc:
            self._set(phase="error", error=str(exc), message="")
        finally:
            if tmp_path.exists():
                tmp_path.unlink(missing_ok=True)
