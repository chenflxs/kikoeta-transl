from __future__ import annotations

import re
import tempfile
from pathlib import Path
from typing import Any, Sequence

from .paths import MEDIA_EXTS, WORK_DIR

_GENERIC_DIR_NAMES = frozenset({
    "mp3", "wav", "flac", "aac", "ogg", "opus", "m4a", "audio", "voice", "sound",
    "本編", "本編データ", "本编", "本编数据", "音声", "音声データ", "特典", "おまけ",
    "work", "works", "temp", "tmp", "output", "outputs", "gt", "reports",
    "no lrc", "nolrc", "lrc", "srt", "subtitle", "subtitles", "lyrics",
    "test", "tests", "music", "123", "kikoeta", "kikoeta-transl", "downloads", "desktop",
    "data", "cli", "remote", "uploads", "upload",
})

_UPLOAD_PREFIX_RE = re.compile(r"^(?:\d{3,4}_)+")
_TRACK_NUM_PREFIX_RE = re.compile(r"^(?:track\s*)?\d{1,3}(?:[.\-_、\s]+)", re.IGNORECASE)
_GENERIC_TRACK_STEM_RE = re.compile(r"^(?:track|tr|audio|input|output|voice|cd)?\d*$", re.IGNORECASE)
_BRACKET_TERM_RE = re.compile(r"[『「（(【\[]([^』」）)】\]]{1,32})[』」）)】\]]")
_RJ_CODE_RE = re.compile(r"^(?:RJ|VJ|BJ)\d+$", re.IGNORECASE)
_CONTROL_WS_RE = re.compile(r"[\r\n\t\x00-\x1f\x7f]+")


def _clean_title(raw: str, *, strip_track_num: bool = True) -> str:
    text = _CONTROL_WS_RE.sub(" ", raw).strip()
    if not text:
        return ""
    if text.lower().endswith(".16k"):
        text = text[:-4]
    text = _UPLOAD_PREFIX_RE.sub("", text).strip()
    if strip_track_num:
        stripped = _TRACK_NUM_PREFIX_RE.sub("", text).strip()
        if stripped:
            text = stripped
    return text.strip(" _-.")


def _is_generic_dir(folder: Path) -> bool:
    name = folder.name.strip()
    if not name:
        return True
    lower = name.lower()
    if lower in _GENERIC_DIR_NAMES:
        return True
    cleaned = _clean_title(name, strip_track_num=True).lower()
    if not cleaned or cleaned in _GENERIC_DIR_NAMES:
        return True
    if _GENERIC_TRACK_STEM_RE.fullmatch(cleaned):
        return True
    # Job directories like 12-char hex IDs or kt_asr_ temp dirs
    if re.fullmatch(r"[0-9a-f]{12}", lower) or lower.startswith("kt_"):
        return True
    return False


def _is_temp_or_work_dir(folder: Path) -> bool:
    try:
        resolved = folder.resolve()
        temp_root = Path(tempfile.gettempdir()).resolve()
        work_root = WORK_DIR.resolve()
        if resolved == temp_root or resolved.is_relative_to(temp_root):
            return True
        if resolved == work_root or resolved.is_relative_to(work_root):
            return True
    except OSError:
        pass
    return folder.name.lower().startswith(("kt_", "tmp"))


def extract_media_metadata(
    path: str | Path,
    sibling_paths: Sequence[str | Path] = (),
) -> dict[str, Any]:
    """Extract cleaned work title, track title, and sibling track titles."""
    target = Path(path)
    track_title = _clean_title(target.stem, strip_track_num=True)

    work_title = ""
    parent = target.parent
    ancestors = [parent, parent.parent, parent.parent.parent]
    for folder in ancestors:
        if not folder or not folder.name or folder == folder.parent:
            continue
        if _is_temp_or_work_dir(folder):
            break
        if _is_generic_dir(folder):
            continue
        candidate = _clean_title(folder.name, strip_track_num=True)
        if candidate and candidate != track_title:
            work_title = candidate
            break

    sibling_titles: list[str] = []
    seen: set[str] = set()
    if track_title:
        seen.add(track_title)

    raw_siblings: list[Path] = [Path(item) for item in sibling_paths if str(item).strip()]
    is_real_dir = False
    if not raw_siblings:
        try:
            is_real_dir = parent.is_dir() and not _is_temp_or_work_dir(parent)
        except OSError:
            is_real_dir = False
    if is_real_dir:
        try:
            raw_siblings = sorted(
                (
                    entry
                    for entry in parent.iterdir()
                    if entry.is_file() and entry.suffix.lower() in MEDIA_EXTS
                ),
                key=lambda item: item.name,
            )
        except OSError:
            raw_siblings = []

    for item in raw_siblings:
        title = _clean_title(item.stem, strip_track_num=True)
        if not title or title in seen:
            continue
        seen.add(title)
        sibling_titles.append(title)
        if len(sibling_titles) >= 12:
            break

    return {
        "work_title": work_title,
        "track_title": track_title,
        "sibling_titles": sibling_titles,
    }


def _extract_concise_terms(text: str) -> list[str]:
    terms: list[str] = []
    for match in _BRACKET_TERM_RE.findall(text):
        item = match.strip()
        if item and not _RJ_CODE_RE.fullmatch(item):
            terms.append(item)
    return terms


def build_asr_context_hint(
    path: str | Path,
    additional_context: str = "",
    sibling_paths: Sequence[str | Path] = (),
    *,
    max_chars: int = 80,
) -> str:
    """Build a concise hotword hint for Qwen3 --context only from explicit user notes.

    Passing album or track titles automatically into Qwen3 --context causes the
    ASR decoder to hallucinate title text verbatim during silent/breath gaps.
    Automatic metadata therefore goes only to text correction, while --context
    is reserved for short user-supplied glossary/name hints in additional_context.
    """
    if not additional_context.strip():
        return ""
    candidates: list[str] = []
    seen: set[str] = set()

    def add_piece(raw: str) -> None:
        cleaned = _CONTROL_WS_RE.sub(" ", raw).strip(" 、,，;；")
        if not cleaned or _RJ_CODE_RE.fullmatch(cleaned) or cleaned in seen:
            return
        seen.add(cleaned)
        candidates.append(cleaned)

    for line in additional_context.splitlines():
        clean_line = _CONTROL_WS_RE.sub(" ", line).strip()
        if not clean_line or (clean_line.startswith("[") and clean_line.endswith("]")):
            continue
        for token in re.split(r"[、,，;；/\t]+", clean_line):
            item = token.strip()
            if 1 <= len(item) <= 24:
                add_piece(item)
        if len("、".join(candidates)) >= max_chars:
            break

    if not candidates:
        return ""

    chosen: list[str] = []
    total = 0
    for item in candidates:
        sep = 1 if chosen else 0
        if total + sep + len(item) <= max_chars:
            chosen.append(item)
            total += sep + len(item)
        elif not chosen:
            chosen.append(item[:max_chars].rstrip())
            break
    return "、".join(chosen)


def build_correction_reference_context(
    path: str | Path,
    additional_context: str = "",
    sibling_paths: Sequence[str | Path] = (),
) -> str:
    """Build structured reference context (metadata + optional user notes) for correction."""
    sections: list[str] = []
    meta = extract_media_metadata(path, sibling_paths)
    meta_lines: list[str] = []
    if meta["work_title"]:
        meta_lines.append(f"- 作品/目录名：{meta['work_title']}")
    if meta["track_title"]:
        meta_lines.append(f"- 当前音轨名：{meta['track_title']}")
    if meta["sibling_titles"]:
        meta_lines.append("- 同作品其他音轨：" + " / ".join(meta["sibling_titles"]))
    if meta_lines:
        sections.append(
            "作品与音轨元信息（用于确认角色名、称呼、场景与专有名词）：\n"
            + "\n".join(meta_lines)
        )
    if additional_context.strip():
        sections.append(
            "任务附加资料（台本、设定、角色名与术语参考；只处理目标字幕，沿用 JSON 输出格式）：\n"
            + additional_context.strip()
        )
    return "\n\n".join(sections)
