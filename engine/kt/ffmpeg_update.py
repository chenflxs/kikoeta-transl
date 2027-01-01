"""Download official FFmpeg Windows builds, verify archives, and replace binaries with rollback."""
from __future__ import annotations

import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
import time
import zipfile
from pathlib import Path, PurePosixPath
from threading import Event, RLock, Thread
from urllib.request import ProxyHandler, Request, build_opener

from .models import AppSettings
from .paths import BIN_DIR
from .tools import popen_kwargs, resolve_ffmpeg

REPOSITORY = "https://github.com/BtbN/FFmpeg-Builds"
LATEST_API = "https://api.github.com/repos/BtbN/FFmpeg-Builds/releases/latest"
_BUSY = {"downloading", "extracting", "installing"}
_REQUIRED_EXES = ("ffmpeg.exe", "ffprobe.exe")


def _opener(proxy: str):
    return build_opener(ProxyHandler({"http": proxy, "https": proxy}) if proxy else ProxyHandler({}))


def _probe_version(executable: str) -> dict[str, str]:
    try:
        result = subprocess.run(
            [executable, "-version"],
            capture_output=True,
            timeout=12,
            **popen_kwargs(),
        )
        text = (result.stdout + result.stderr).decode("utf-8", errors="replace")
        if result.returncode:
            return {"version": "", "error": text.strip()[-400:] or f"exit {result.returncode}"}
        first_line = text.splitlines()[0] if text else ""
        match = re.search(r"ffmpeg version\s+([^\s]+)", first_line, re.I)
        return {"version": match.group(1) if match else "", "error": ""}
    except (OSError, subprocess.SubprocessError) as exc:
        return {"version": "", "error": str(exc)}


def resolve_ffmpeg_install_dir(settings: AppSettings) -> Path:
    configured = str(settings.ffmpeg_path or "").strip()
    if configured:
        path = Path(configured)
        if path.suffix.lower() == ".exe" or path.is_file():
            return path.parent.resolve()
        return path.resolve()
    return (BIN_DIR / "ffmpeg" / "bin").resolve()


def local_status(settings: AppSettings) -> dict:
    try:
        ffmpeg, ffprobe = resolve_ffmpeg(settings)
        info = _probe_version(ffmpeg)
        return {
            "installed": True,
            "dir": str(Path(ffmpeg).resolve().parent),
            "ffmpeg": str(Path(ffmpeg).resolve()),
            "ffprobe": str(Path(ffprobe).resolve()),
            **info,
        }
    except Exception as exc:
        target_dir = resolve_ffmpeg_install_dir(settings)
        return {
            "installed": False,
            "dir": str(target_dir),
            "ffmpeg": "",
            "ffprobe": "",
            "version": "",
            "error": str(exc),
        }


def _archive_path(name: str) -> Path:
    path = PurePosixPath(name)
    if path.is_absolute() or ".." in path.parts or "\\" in name or ":" in name:
        raise ValueError("发行包包含不安全的文件路径")
    return Path(*path.parts)


def compatible_assets(release: dict) -> list[dict]:
    """Select standalone static Windows x64 FFmpeg zip packages (no shared DLL splits)."""
    options = []
    for asset in release.get("assets", []):
        name = str(asset.get("name", ""))
        lower = name.lower()
        if (
            not lower.endswith(".zip")
            or "win64" not in lower
            or "shared" in lower
            or "lgpl" in lower
        ):
            continue
        score = 0
        reason = "Windows x64 静态构建"
        if lower == "ffmpeg-master-latest-win64-gpl.zip":
            score = 100
            reason = "推荐：BtbN 最新静态构建（GPL）"
        elif "master" in lower and "gpl" in lower:
            score = 90
        elif "gpl" in lower:
            score = 80
            reason = "稳定分支静态构建（GPL）"
        options.append(
            {
                "id": asset["id"],
                "name": name,
                "size": int(asset.get("size", 0) or 0),
                "score": score,
                "reason": reason,
            }
        )
    options.sort(key=lambda item: (-item["score"], item["name"]))
    for index, item in enumerate(options):
        item["recommended"] = index == 0
    return options


def extract_ffmpeg_binaries(archive: Path, destination: Path) -> dict[str, Path]:
    if not zipfile.is_zipfile(archive):
        raise ValueError("下载的文件不是有效的 ZIP 压缩包")
    destination.mkdir(parents=True, exist_ok=True)
    extracted: dict[str, Path] = {}
    total = 0
    with zipfile.ZipFile(archive) as package:
        members = package.infolist()
        if len(members) > 5000:
            raise ValueError("发行包文件过多")
        for member in members:
            _archive_path(member.filename)
            if stat.S_ISLNK(member.external_attr >> 16):
                raise ValueError("ZIP 发行包不能包含符号链接")
            total += member.file_size
        if total > 2 * 1024**3:
            raise ValueError("发行包解压后超过 2 GiB")
        for member in members:
            base = PurePosixPath(member.filename).name.lower()
            if base in _REQUIRED_EXES and not member.is_dir():
                out = destination / base
                with package.open(member, "r") as src, out.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                extracted[base] = out
    for req in _REQUIRED_EXES:
        if req not in extracted:
            raise ValueError(f"发行包中未找到 {req}")
    return extracted


def install_binaries(binaries: dict[str, Path], target_dir: Path) -> None:
    target_dir.mkdir(parents=True, exist_ok=True)
    target_dir = target_dir.resolve()
    backup = Path(tempfile.mkdtemp(prefix=".ffmpeg-backup-", dir=target_dir.parent))
    moved: list[str] = []
    written: list[str] = []
    restored = False
    try:
        try:
            for name in _REQUIRED_EXES:
                old = target_dir / name
                if old.is_file() or old.is_symlink():
                    os.replace(old, backup / name)
                    moved.append(name)
            for name, src in binaries.items():
                dest = target_dir / name
                shutil.copy2(src, dest)
                written.append(name)
            info = _probe_version(str(target_dir / "ffmpeg.exe"))
            if info["error"]:
                raise RuntimeError(f"安装验证失败：{info['error']}")
        except Exception as exc:
            for name in reversed(written):
                (target_dir / name).unlink(missing_ok=True)
            for name in reversed(moved):
                os.replace(backup / name, target_dir / name)
            restored = True
            raise exc
        restored = True
    finally:
        if restored:
            shutil.rmtree(backup, ignore_errors=True)


class FfmpegUpdater:
    def __init__(self, install_guard):
        self._lock = RLock()
        self._guard = install_guard
        self._cancel = Event()
        self._state: dict = {"phase": "idle", "received": 0, "total": 0, "error": ""}
        self._release: dict | None = None
        self._release_time = 0.0
        self._release_proxy = ""

    def status(self) -> dict:
        with self._lock:
            return dict(self._state)

    def _set(self, **changes) -> None:
        with self._lock:
            self._state.update(changes)

    def releases(self, settings: AppSettings) -> dict:
        with self._lock:
            if (
                self._release is None
                or self._release_proxy != settings.proxy
                or time.monotonic() - self._release_time > 300
            ):
                request = Request(
                    LATEST_API,
                    headers={"User-Agent": "Kikoeta-Transl", "Accept": "application/vnd.github+json"},
                )
                with _opener(settings.proxy).open(request, timeout=20) as response:
                    data = response.read(4 * 1024**2 + 1)
                if len(data) > 4 * 1024**2:
                    raise ValueError("发行信息过大")
                release = json.loads(data)
                self._release = release
                self._release_proxy = settings.proxy
                self._release_time = time.monotonic()
            release = self._release
        assets = compatible_assets(release)
        local = local_status(settings)
        tag = str(release.get("tag_name") or "latest")
        return {
            "tag": tag,
            "published_at": str(release.get("published_at") or ""),
            "url": str(release.get("html_url") or f"{REPOSITORY}/releases"),
            "local": local,
            "assets": assets,
            "newer": not local["installed"],
        }

    def start(self, settings: AppSettings, asset_id: int | None = None) -> dict:
        release_info = self.releases(settings)
        assets = release_info["assets"]
        if not assets:
            raise ValueError("未找到适用于 Windows x64 的 FFmpeg 发行包")
        chosen = None
        if asset_id is not None:
            chosen = next((a for a in assets if a["id"] == asset_id), None)
            if chosen is None:
                raise ValueError("请选择有效的 Windows x64 FFmpeg 发行包")
        else:
            chosen = assets[0]
        with self._lock:
            if self._state["phase"] in _BUSY:
                raise RuntimeError("FFmpeg 正在更新")
            asset = next(dict(a) for a in self._release["assets"] if a["id"] == chosen["id"])
            url = str(asset.get("browser_download_url") or "")
            if not url.startswith(f"{REPOSITORY}/releases/download/"):
                raise ValueError("发行包下载地址无效")
            self._cancel.clear()
            self._state = {
                "phase": "downloading",
                "received": 0,
                "total": int(asset.get("size", 0) or 0),
                "error": "",
                "asset": asset["name"],
                "version": release_info["tag"],
            }
            Thread(
                target=self._run,
                args=(settings, asset),
                daemon=True,
                name="ffmpeg-update",
            ).start()
            return dict(self._state)

    def cancel(self) -> dict:
        with self._lock:
            if self._state["phase"] in {"downloading", "extracting"}:
                self._cancel.set()
            return dict(self._state)

    def _run(self, settings: AppSettings, asset: dict) -> None:
        try:
            with tempfile.TemporaryDirectory(prefix="kt-ffmpeg-", ignore_cleanup_errors=True) as temp_name:
                temp = Path(temp_name)
                archive = temp / "ffmpeg.zip"
                received = 0
                expected_size = int(asset.get("size", 0) or 0)
                request = Request(
                    asset["browser_download_url"],
                    headers={"User-Agent": "Kikoeta-Transl"},
                )
                with _opener(settings.proxy).open(request, timeout=60) as response, archive.open("wb") as out:
                    while chunk := response.read(1024**2):
                        if self._cancel.is_set():
                            raise InterruptedError()
                        received += len(chunk)
                        if received > 2 * 1024**3:
                            raise ValueError("发行包大小超出限制")
                        out.write(chunk)
                        self._set(received=received)
                if expected_size and received != expected_size:
                    raise ValueError("发行包下载不完整")
                self._set(phase="extracting")
                binaries = extract_ffmpeg_binaries(archive, temp / "unpacked")
                if self._cancel.is_set():
                    raise InterruptedError()
                with self._guard():
                    with self._lock:
                        if self._cancel.is_set():
                            raise InterruptedError()
                        self._state["phase"] = "installing"
                    target_dir = resolve_ffmpeg_install_dir(settings)
                    install_binaries(binaries, target_dir)
                self._set(phase="done")
        except InterruptedError:
            self._set(phase="cancelled")
        except Exception as exc:
            self._set(phase="error", error=str(exc))
