"""Install or upgrade Python sherpa-onnx/numpy and download silero_vad.onnx."""
from __future__ import annotations

import concurrent.futures
import importlib
import importlib.metadata
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from threading import Event, RLock, Thread
from urllib.request import ProxyHandler, Request, build_opener

from .cancellation import terminate_process
from .crispasr_releases import environment
from .models import AppSettings
from .stages.asr_sherpa import (
    inspect_sherpa_model_dir,
    resolve_sherpa_dir,
    scan_sherpa_models,
    sherpa_available,
)
from .tools import popen_kwargs

PYPI_URL = "https://pypi.org/pypi/sherpa-onnx/json"
CUDA_INDEX_URL = "https://k2-fsa.github.io/sherpa/onnx/cuda.html"
SILERO_VAD_URL = (
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx"
)
_BUSY = {"installing", "downloading"}

HAAS_MODEL_CATALOG: tuple[dict, ...] = (
    {
        "id": "haas-ja-v1.5",
        "name": "Haas-ja v1.5 (INT8)",
        "description": "综合精度最高，耳语 / ASMR 与抗噪表现最强",
        "repo": "mikasa0231/Haas-ja-v1.5-sherpa-onnx-int8-fast",
        "folder": "haas-ja-v1.5",
        "backend": "haas-ja-v1.5",
        "files": (
            ("encoder.tuned.onnx", 653411861),
            ("decoder.onnx", 15793936),
            ("joiner.onnx", 12158641),
            ("tokens.txt", 28704),
        ),
    },
)


def _opener(proxy: str):
    return build_opener(ProxyHandler({"http": proxy, "https": proxy}) if proxy else ProxyHandler({}))


def _version_tuple(version: str) -> tuple[int, ...]:
    base = str(version or "").split("+", 1)[0]
    nums = [int(x) for x in re.findall(r"\d+", base)]
    return tuple(nums)


def _installed_flavor(version: str) -> str:
    lower = str(version or "").lower()
    if "+cuda12" in lower:
        return "cuda12"
    if "+cuda" in lower:
        return "cuda11"
    return "cpu"


def recommend_sherpa_flavor(env: dict | None = None) -> str:
    # Windows sherpa-onnx targets lightweight CPU inference (GPU users run CrispASR).
    del env
    return "cpu"


def parse_latest_cuda_wheel(
    html: str,
    flavor: str,
    *,
    py_tag: str | None = None,
) -> tuple[str, str]:
    """Return (version, download_url) for the newest matching Windows x64 CUDA wheel."""
    tag = py_tag or f"cp{sys.version_info.major}{sys.version_info.minor}"
    local_part = r"cuda12\.cudnn9" if flavor == "cuda12" else r"cuda"
    pattern = re.compile(
        rf'href="([^"]*sherpa_onnx-(\d+\.\d+\.\d+\+{local_part})-{re.escape(tag)}-{re.escape(tag)}-win_amd64\.whl)"',
        re.IGNORECASE,
    )
    matches = pattern.findall(html or "")
    if not matches:
        return "", ""
    best_url, best_ver = max(matches, key=lambda pair: _version_tuple(pair[1]))
    return best_ver, best_url


def parse_latest_cuda_version(
    html: str,
    flavor: str,
    *,
    py_tag: str | None = None,
) -> str:
    ver, _ = parse_latest_cuda_wheel(html, flavor, py_tag=py_tag)
    return ver


def _download_file_resumable(
    url: str,
    dest: Path,
    *,
    proxy: str = "",
    cancel: Event | None = None,
    on_progress=None,
    workers: int = 6,
    chunk_size: int = 8 * 1024 * 1024,
    retries: int = 5,
) -> int:
    """Download a file using parallel Range requests with per-chunk retries."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    headers = {"User-Agent": "Kikoeta-Transl"}
    total = 0
    accept_ranges = False
    try:
        head_req = Request(url, method="HEAD", headers=headers)
        with _opener(proxy).open(head_req, timeout=20) as resp:
            total = int(resp.headers.get("Content-Length") or 0)
            accept_ranges = "bytes" in (resp.headers.get("Accept-Ranges") or "").lower()
    except Exception:
        total = 0
        accept_ranges = False

    if total <= 0 or not accept_ranges or total < chunk_size or workers <= 1:
        received = 0
        for attempt in range(retries):
            if cancel is not None and cancel.is_set():
                raise InterruptedError()
            try:
                received = 0
                req = Request(url, headers=headers)
                with _opener(proxy).open(req, timeout=60) as resp, dest.open("wb") as out:
                    hdr_len = int(resp.headers.get("Content-Length") or 0) or total
                    while chunk := resp.read(512 * 1024):
                        if cancel is not None and cancel.is_set():
                            raise InterruptedError()
                        received += len(chunk)
                        out.write(chunk)
                        if on_progress is not None:
                            on_progress(received, hdr_len)
                return received
            except InterruptedError:
                raise
            except Exception:
                if attempt + 1 >= retries:
                    raise
                time.sleep(1.0 + attempt)
        return received

    parts_dir = dest.parent / f".parts-{dest.name}"
    parts_dir.mkdir(exist_ok=True)
    ranges: list[tuple[int, int, int]] = []
    pos = 0
    idx = 0
    while pos < total:
        end = min(total - 1, pos + chunk_size - 1)
        ranges.append((idx, pos, end))
        pos = end + 1
        idx += 1

    progress_lock = RLock()
    done_bytes = 0

    def _fetch_part(item: tuple[int, int, int]) -> int:
        nonlocal done_bytes
        i, start, end = item
        expected = end - start + 1
        part = parts_dir / f"{i:04d}.part"
        if part.is_file() and part.stat().st_size == expected:
            with progress_lock:
                done_bytes += expected
                if on_progress is not None:
                    on_progress(done_bytes, total)
            return expected
        for attempt in range(retries):
            if cancel is not None and cancel.is_set():
                raise InterruptedError()
            try:
                part_headers = {**headers, "Range": f"bytes={start}-{end}"}
                req = Request(url, headers=part_headers)
                buf = bytearray()
                with _opener(proxy).open(req, timeout=45) as resp:
                    while chunk := resp.read(256 * 1024):
                        if cancel is not None and cancel.is_set():
                            raise InterruptedError()
                        buf.extend(chunk)
                if len(buf) == expected:
                    part.write_bytes(buf)
                    with progress_lock:
                        done_bytes += expected
                        if on_progress is not None:
                            on_progress(done_bytes, total)
                    return expected
            except InterruptedError:
                raise
            except Exception:
                if attempt + 1 >= retries:
                    raise
                time.sleep(0.8 + attempt)
        raise ValueError(f"分片 {i} 下载不完整")

    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
            list(ex.map(_fetch_part, ranges))
        if cancel is not None and cancel.is_set():
            raise InterruptedError()
        with dest.open("wb") as out:
            for i, _, _ in ranges:
                out.write((parts_dir / f"{i:04d}.part").read_bytes())
        return total
    finally:
        if dest.is_file() and dest.stat().st_size == total:
            shutil.rmtree(parts_dir, ignore_errors=True)
        elif cancel is not None and cancel.is_set():
            shutil.rmtree(parts_dir, ignore_errors=True)


def _installed_version() -> str:
    if not sherpa_available():
        return ""
    try:
        return importlib.metadata.version("sherpa-onnx")
    except importlib.metadata.PackageNotFoundError:
        return ""


def local_status(settings: AppSettings) -> dict:
    available = sherpa_available()
    version = _installed_version()
    flavor = _installed_flavor(version) if available else ""
    try:
        recommended = recommend_sherpa_flavor()
    except Exception:
        recommended = "cpu"
    sherpa_dir = resolve_sherpa_dir(settings)
    scan = scan_sherpa_models(sherpa_dir)
    return {
        "installed": available,
        "version": version,
        "cuda_enabled": "+cuda" in version.lower(),
        "flavor": flavor,
        "recommended_flavor": recommended,
        "dir": str(sherpa_dir),
        "vad_installed": bool(scan.vad_model_path),
        "vad_path": scan.vad_model_path,
        "model_count": len(scan.models),
        "models": [spec.id for spec in scan.models],
        "error": "",
    }


class SherpaUpdater:
    def __init__(self, install_guard):
        self._lock = RLock()
        self._guard = install_guard
        self._cancel = Event()
        self._process: subprocess.Popen | None = None
        self._state: dict = {
            "phase": "idle",
            "received": 0,
            "total": 0,
            "error": "",
            "message": "",
        }
        self._latest_version = ""
        self._latest_cuda_version = ""
        self._latest_flavor = ""
        self._latest_time = 0.0
        self._latest_proxy = ""

    def status(self) -> dict:
        with self._lock:
            return dict(self._state)

    def _set(self, **changes) -> None:
        with self._lock:
            self._state.update(changes)

    def _fetch_cuda_wheel(self, settings: AppSettings, flavor: str) -> tuple[str, str]:
        request = Request(CUDA_INDEX_URL, headers={"User-Agent": "Kikoeta-Transl"})
        with _opener(settings.proxy).open(request, timeout=20) as response:
            html = response.read(128 * 1024).decode("utf-8", errors="replace")
        return parse_latest_cuda_wheel(html, flavor)

    def _fetch_cuda_version(self, settings: AppSettings, flavor: str) -> str:
        ver, _ = self._fetch_cuda_wheel(settings, flavor)
        return ver

    def releases(self, settings: AppSettings) -> dict:
        recommended = recommend_sherpa_flavor()
        fallback_note = ""
        with self._lock:
            cache_stale = (
                not self._latest_version
                or self._latest_proxy != settings.proxy
                or self._latest_flavor != recommended
                or time.monotonic() - self._latest_time > 300
            )
            if cache_stale:
                cuda_ver = ""
                if recommended in {"cuda12", "cuda11"}:
                    try:
                        cuda_ver = self._fetch_cuda_version(settings, recommended)
                    except Exception as exc:
                        fallback_note = f"CUDA 索引读取失败，已回退 CPU 版：{exc}"
                if cuda_ver:
                    self._latest_cuda_version = cuda_ver
                    self._latest_version = cuda_ver
                else:
                    if recommended in {"cuda12", "cuda11"} and not fallback_note:
                        fallback_note = f"未找到当前 Python 版本的 {recommended} 预编译包，已回退 CPU 版"
                    request = Request(
                        PYPI_URL,
                        headers={"User-Agent": "Kikoeta-Transl", "Accept": "application/json"},
                    )
                    with _opener(settings.proxy).open(request, timeout=20) as response:
                        data = response.read(4 * 1024**2 + 1)
                    if len(data) > 4 * 1024**2:
                        raise ValueError("PyPI 版本信息过大")
                    payload = json.loads(data)
                    version = str((payload.get("info") or {}).get("version") or "").strip()
                    if not version:
                        raise ValueError("无法解析 PyPI 最新版本号")
                    self._latest_cuda_version = ""
                    self._latest_version = version
                self._latest_flavor = recommended
                self._latest_proxy = settings.proxy
                self._latest_time = time.monotonic()
            latest = self._latest_version
            cuda_ver = self._latest_cuda_version
        local = local_status(settings)
        current = local["version"]
        effective_flavor = (
            recommended if cuda_ver else "cpu"
        )
        flavor_upgrade = (
            effective_flavor in {"cuda12", "cuda11"}
            and local["installed"]
            and not local["cuda_enabled"]
        )
        newer = (
            (not local["installed"])
            or flavor_upgrade
            or (_version_tuple(latest) > _version_tuple(current))
        )
        return {
            "tag": f"v{latest}",
            "latest_version": latest,
            "cuda_version": cuda_ver,
            "recommended_flavor": effective_flavor,
            "fallback_note": fallback_note,
            "url": CUDA_INDEX_URL if cuda_ver else "https://pypi.org/project/sherpa-onnx/",
            "vad_url": SILERO_VAD_URL,
            "local": local,
            "newer": newer,
        }

    def start(
        self,
        settings: AppSettings,
        *,
        include_vad: bool = True,
        flavor: str = "auto",
    ) -> dict:
        chosen = str(flavor or "auto").strip().lower()
        if chosen == "auto":
            chosen = recommend_sherpa_flavor()
        if chosen not in {"cpu", "cuda11", "cuda12"}:
            raise ValueError(f"不支持的 sherpa-onnx 安装类型：{chosen}")
        with self._lock:
            if self._state["phase"] in _BUSY:
                raise RuntimeError("sherpa-onnx 正在安装或更新")
            self._cancel.clear()
            label = "CUDA 加速版" if chosen in {"cuda11", "cuda12"} else "CPU 版"
            self._state = {
                "phase": "installing",
                "received": 0,
                "total": 0,
                "error": "",
                "message": f"正在安装/更新 sherpa-onnx（{label}）与 numpy…",
            }
            Thread(
                target=self._run,
                args=(settings, include_vad, chosen),
                daemon=True,
                name="sherpa-update",
            ).start()
            return dict(self._state)

    def cancel(self) -> dict:
        with self._lock:
            if self._state["phase"] in _BUSY:
                self._cancel.set()
                proc = self._process
            else:
                proc = None
            state = dict(self._state)
        if proc is not None:
            terminate_process(proc)
        return state

    def _exec_pip(self, cmd: list[str]) -> None:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            **popen_kwargs(),
        )
        with self._lock:
            self._process = proc
        try:
            output, _ = proc.communicate()
        finally:
            with self._lock:
                self._process = None
        if self._cancel.is_set():
            raise InterruptedError()
        if proc.returncode != 0:
            text = (output or b"").decode("utf-8", errors="replace").strip()
            tail = "\n".join(text.splitlines()[-10:])
            raise RuntimeError(tail or f"pip 退出码 {proc.returncode}")

    def _run_pip(self, settings: AppSettings, flavor: str) -> None:
        proxy_args = ["--proxy", settings.proxy.strip()] if settings.proxy.strip() else []
        if flavor in {"cuda11", "cuda12"}:
            cuda_ver, wheel_url = self._fetch_cuda_wheel(settings, flavor)
            if not cuda_ver:
                raise RuntimeError(f"未找到当前 Python 版本的 sherpa-onnx {flavor} 预编译包")
            self._set(message="正在准备 numpy…")
            self._exec_pip([sys.executable, "-m", "pip", "install", "--upgrade", "numpy", *proxy_args])
            if wheel_url.startswith("https://"):
                with tempfile.TemporaryDirectory(prefix="kt-sherpa-whl-") as tmp_dir:
                    whl_name = wheel_url.rsplit("/", 1)[-1]
                    whl_path = Path(tmp_dir) / whl_name
                    self._set(
                        phase="downloading",
                        received=0,
                        total=0,
                        message=f"正在分片下载 {whl_name}…",
                    )
                    _download_file_resumable(
                        wheel_url,
                        whl_path,
                        proxy=settings.proxy,
                        cancel=self._cancel,
                        on_progress=lambda rec, tot: self._set(received=rec, total=tot),
                    )
                    self._set(phase="installing", message=f"正在安装 sherpa-onnx=={cuda_ver}（CUDA）…")
                    self._exec_pip(
                        [
                            sys.executable,
                            "-m",
                            "pip",
                            "install",
                            "--force-reinstall",
                            "--no-deps",
                            str(whl_path),
                        ]
                    )
            else:
                self._set(message=f"正在安装 sherpa-onnx=={cuda_ver}（CUDA）…")
                self._exec_pip(
                    [
                        sys.executable,
                        "-m",
                        "pip",
                        "install",
                        "--upgrade",
                        "--force-reinstall",
                        "--no-deps",
                        f"sherpa-onnx=={cuda_ver}",
                        "-f",
                        CUDA_INDEX_URL,
                        *proxy_args,
                    ]
                )
        else:
            self._exec_pip(
                [sys.executable, "-m", "pip", "install", "--upgrade", "sherpa-onnx", "numpy", *proxy_args]
            )
        importlib.invalidate_caches()

    def _download_vad(self, settings: AppSettings) -> None:
        sherpa_dir = resolve_sherpa_dir(settings)
        scan = scan_sherpa_models(sherpa_dir)
        if scan.vad_model_path:
            return
        sherpa_dir.mkdir(parents=True, exist_ok=True)
        dest = sherpa_dir / "silero_vad.onnx"
        self._set(phase="downloading", received=0, total=0, message="正在下载 silero_vad.onnx…")
        request = Request(SILERO_VAD_URL, headers={"User-Agent": "Kikoeta-Transl"})
        fd, tmp_name = tempfile.mkstemp(prefix=".silero_vad-", suffix=".tmp", dir=sherpa_dir)
        os.close(fd)
        tmp_path = Path(tmp_name)
        try:
            received = 0
            with _opener(settings.proxy).open(request, timeout=45) as response, tmp_path.open("wb") as out:
                total_header = response.headers.get("Content-Length")
                total = int(total_header) if total_header and total_header.isdigit() else 0
                self._set(total=total)
                while chunk := response.read(256 * 1024):
                    if self._cancel.is_set():
                        raise InterruptedError()
                    received += len(chunk)
                    out.write(chunk)
                    self._set(received=received)
            os.replace(tmp_path, dest)
        except Exception:
            tmp_path.unlink(missing_ok=True)
            raise

    def _run(self, settings: AppSettings, include_vad: bool, flavor: str = "cpu") -> None:
        try:
            with self._guard():
                self._run_pip(settings, flavor)
                if self._cancel.is_set():
                    raise InterruptedError()
                if include_vad:
                    self._download_vad(settings)
            self._set(phase="done", message="安装完成")
        except InterruptedError:
            self._set(phase="cancelled", message="已取消")
        except Exception as exc:
            self._set(phase="error", error=str(exc), message="")


def _download_silero_vad(
    settings: AppSettings,
    *,
    cancel: Event,
    on_progress=None,
) -> None:
    sherpa_dir = resolve_sherpa_dir(settings)
    if scan_sherpa_models(sherpa_dir).vad_model_path:
        return
    sherpa_dir.mkdir(parents=True, exist_ok=True)
    dest = sherpa_dir / "silero_vad.onnx"
    request = Request(SILERO_VAD_URL, headers={"User-Agent": "Kikoeta-Transl"})
    fd, tmp_name = tempfile.mkstemp(prefix=".silero_vad-", suffix=".tmp", dir=sherpa_dir)
    os.close(fd)
    tmp_path = Path(tmp_name)
    try:
        received = 0
        with _opener(settings.proxy).open(request, timeout=45) as response, tmp_path.open("wb") as out:
            total_header = response.headers.get("Content-Length")
            total = int(total_header) if total_header and total_header.isdigit() else 0
            if on_progress is not None:
                on_progress(received=0, total=total)
            while chunk := response.read(256 * 1024):
                if cancel.is_set():
                    raise InterruptedError()
                received += len(chunk)
                out.write(chunk)
                if on_progress is not None:
                    on_progress(received=received, total=total)
        os.replace(tmp_path, dest)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise


def build_hf_file_url(repo: str, filename: str, *, use_mirror: bool = False) -> str:
    host = "https://hf-mirror.com" if use_mirror else "https://huggingface.co"
    return f"{host}/{repo}/resolve/main/{filename}"


class SherpaModelDownloader:
    def __init__(self, install_guard):
        self._lock = RLock()
        self._guard = install_guard
        self._cancel = Event()
        self._state: dict = {
            "phase": "idle",
            "model_id": "",
            "backend": "",
            "current_file": "",
            "file_index": 0,
            "file_count": 0,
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
        sherpa_dir = resolve_sherpa_dir(settings)
        scan = scan_sherpa_models(sherpa_dir)
        models = []
        for entry in HAAS_MODEL_CATALOG:
            target = sherpa_dir / entry["folder"]
            installed = inspect_sherpa_model_dir(target) is not None
            total_bytes = sum(size for _, size in entry["files"])
            models.append(
                {
                    "id": entry["id"],
                    "name": entry["name"],
                    "description": entry["description"],
                    "repo": entry["repo"],
                    "backend": entry["backend"],
                    "total_bytes": total_bytes,
                    "installed": installed,
                    "dir": str(target),
                }
            )
        return {
            "sherpa_dir": str(sherpa_dir),
            "vad_installed": bool(scan.vad_model_path),
            "models": models,
        }

    def start(self, settings: AppSettings, model_id: str, *, use_mirror: bool = False) -> dict:
        entry = next((item for item in HAAS_MODEL_CATALOG if item["id"] == model_id), None)
        if entry is None:
            raise ValueError(f"未知的 Haas-ja 模型：{model_id}")
        total_bytes = sum(size for _, size in entry["files"])
        with self._lock:
            if self._state["phase"] in _BUSY:
                raise RuntimeError("正在下载 Haas-ja 模型")
            self._cancel.clear()
            self._state = {
                "phase": "downloading",
                "model_id": entry["id"],
                "backend": entry["backend"],
                "current_file": entry["files"][0][0],
                "file_index": 0,
                "file_count": len(entry["files"]),
                "received": 0,
                "total": total_bytes,
                "error": "",
                "message": f"正在准备下载 {entry['name']}…",
            }
            Thread(
                target=self._run,
                args=(settings, entry, use_mirror),
                daemon=True,
                name="sherpa-model-download",
            ).start()
            return dict(self._state)

    def cancel(self) -> dict:
        with self._lock:
            if self._state["phase"] in _BUSY:
                self._cancel.set()
            return dict(self._state)

    def _run(self, settings: AppSettings, entry: dict, use_mirror: bool) -> None:
        sherpa_dir = resolve_sherpa_dir(settings)
        sherpa_dir.mkdir(parents=True, exist_ok=True)
        target_dir = sherpa_dir / entry["folder"]
        staging = Path(tempfile.mkdtemp(prefix=f".{entry['folder']}-", dir=sherpa_dir))
        backup: Path | None = None
        completed_bytes = 0
        total_bytes = sum(size for _, size in entry["files"])
        try:
            file_count = len(entry["files"])
            for idx, (filename, expected_size) in enumerate(entry["files"], start=1):
                if self._cancel.is_set():
                    raise InterruptedError()
                self._set(
                    phase="downloading",
                    current_file=filename,
                    file_index=idx,
                    file_count=file_count,
                    message=f"正在下载 {filename} ({idx}/{file_count})…",
                )
                url = build_hf_file_url(entry["repo"], filename, use_mirror=use_mirror)
                dest_file = staging / filename
                file_received = _download_file_resumable(
                    url,
                    dest_file,
                    proxy=settings.proxy,
                    cancel=self._cancel,
                    on_progress=lambda rec, tot, base=completed_bytes: self._set(
                        received=base + rec,
                        total=max(total_bytes, base + rec),
                    ),
                )
                if expected_size and file_received < expected_size // 2:
                    raise ValueError(f"文件 {filename} 下载不完整（{file_received} bytes）")
                completed_bytes += file_received

            if inspect_sherpa_model_dir(staging) is None:
                raise RuntimeError("下载的模型文件不完整，无法通过校验")

            if self._cancel.is_set():
                raise InterruptedError()

            with self._guard():
                self._set(phase="installing", message="正在安装模型文件…")
                if target_dir.exists():
                    backup = Path(tempfile.mkdtemp(prefix=f".{entry['folder']}-bak-", dir=sherpa_dir))
                    shutil.rmtree(backup, ignore_errors=True)
                    os.replace(target_dir, backup)
                try:
                    os.replace(staging, target_dir)
                except Exception:
                    if backup is not None and backup.exists() and not target_dir.exists():
                        os.replace(backup, target_dir)
                    raise
                if backup is not None and backup.exists():
                    shutil.rmtree(backup, ignore_errors=True)
                    backup = None

            if not scan_sherpa_models(sherpa_dir).vad_model_path:
                self._set(
                    phase="downloading",
                    current_file="silero_vad.onnx",
                    message="正在补充下载 silero_vad.onnx…",
                )
                _download_silero_vad(settings, cancel=self._cancel)

            self._set(
                phase="done",
                received=max(total_bytes, completed_bytes),
                total=max(total_bytes, completed_bytes),
                message="下载并安装完成",
            )
        except InterruptedError:
            self._set(phase="cancelled", message="已取消下载")
        except Exception as exc:
            self._set(phase="error", error=str(exc), message="")
        finally:
            if staging.exists():
                shutil.rmtree(staging, ignore_errors=True)
            if backup is not None and backup.exists() and target_dir.exists():
                shutil.rmtree(backup, ignore_errors=True)
