from __future__ import annotations

from pathlib import Path

from ..models import (
    AppSettings,
    Cue,
    normalize_content_mode,
    normalize_lrc_bilingual_style,
    normalize_lrc_timestamp_precision,
    normalize_output_formats,
)


def language_suffix(language: str) -> str:
    value = str(language or "").strip().lower().replace("_", "-")
    if value in {"zh", "zh-cn", "zh-hans", "zh-hans-cn"}:
        return ".zh"
    if value in {"zh-tw", "zh-hant", "zh-hant-tw"}:
        return ".zh-tw"
    return "." + (value or "target")


def export_cues(
    cues: list[Cue],
    source_path: str | Path,
    settings: AppSettings,
    src_cues: list[Cue] | None = None,
) -> list[str]:
    source = Path(source_path)
    stem = source.stem
    if stem.endswith(".16k"):
        stem = stem[:-4]
    output_dir = resolve_output_dir(source, settings)
    output_dir.mkdir(parents=True, exist_ok=True)
    formats = normalize_output_formats(
        settings.output.formats,
        fallback_preset=settings.output.preset,
    )
    content_mode = normalize_content_mode(
        settings.output.content_mode,
        preset=settings.output.preset,
        bilingual=settings.output.bilingual,
    )
    bilingual = content_mode != "target"
    source_first = content_mode == "source_target"
    lrc_bilingual_style = normalize_lrc_bilingual_style(
        settings.output.lrc_bilingual_style
    )
    lrc_precision = normalize_lrc_timestamp_precision(
        settings.output.lrc_timestamp_precision
    )
    suffix = str(settings.output.suffix or "").strip()
    if suffix and not suffix.startswith("."):
        suffix = "." + suffix
    output_stem = f"{stem}{suffix}"

    written: list[str] = []
    for fmt in formats:
        dest = output_dir / f"{output_stem}.{fmt}"
        if bilingual and src_cues:
            _write_bilingual(
                dest,
                src_cues,
                cues,
                fmt,
                source_first=source_first,
                lrc_bilingual_style=lrc_bilingual_style,
                lrc_precision=lrc_precision,
            )
        else:
            _write_file(
                dest,
                cues,
                fmt,
                lrc_precision=lrc_precision,
            )
        written.append(str(dest))
    return written


def resolve_output_dir(source: Path, settings: AppSettings) -> Path:
    directory = str(settings.output.directory or "").strip()
    if directory:
        return Path(directory)
    return source.parent


def _write_file(
    path: Path,
    cues: list[Cue],
    fmt: str,
    *,
    lrc_precision: int = 3,
) -> None:
    if fmt == "lrc":
        content = _to_lrc(cues, precision=lrc_precision)
    elif fmt == "vtt":
        content = _to_vtt(cues)
    elif fmt == "ass":
        content = _to_ass(cues)
    else:
        content = _to_srt(cues)
    path.write_text(content, encoding="utf-8")


def _write_bilingual(
    path: Path,
    src: list[Cue],
    dst: list[Cue],
    fmt: str,
    *,
    source_first: bool = False,
    lrc_bilingual_style: str = "same_line",
    lrc_precision: int = 3,
) -> None:
    pairs = [
        (left, right) if source_first else (right, left)
        for left, right in zip(src, dst)
    ]
    if fmt == "lrc" and lrc_bilingual_style == "dual_line":
        lines: list[str] = []
        for (first, second), right in zip(pairs, dst):
            ts = _lrc_time(right.start, precision=lrc_precision)
            if first.message.strip():
                lines.append(f"[{ts}] {first.message}")
            if second.message.strip():
                lines.append(f"[{ts}] {second.message}")
        content = "\n".join(lines) + ("\n" if lines else "")
        path.write_text(content, encoding="utf-8")
        return
    if fmt == "ass":
        content = _to_ass_bilingual(pairs, dst)
        path.write_text(content, encoding="utf-8")
        return
    merged: list[Cue] = []
    for (first, second), (left, right) in zip(pairs, zip(src, dst)):
        message = (
            f"{first.message} {second.message}"
            if fmt == "lrc"
            else f"{first.message}\n{second.message}"
        )
        merged.append(
            Cue(
                start=right.start,
                end=right.end,
                message=message,
                src_message=left.message,
            )
        )
    _write_file(path, merged, fmt, lrc_precision=lrc_precision)


def _to_srt(cues: list[Cue]) -> str:
    blocks = []
    for index, cue in enumerate(cues, start=1):
        blocks.append(f"{index}\n{_srt_time(cue.start)} --> {_srt_time(cue.end)}\n{cue.message}\n")
    return "\n".join(blocks) + ("\n" if blocks else "")


def _to_vtt(cues: list[Cue]) -> str:
    lines = ["WEBVTT", ""]
    for cue in cues:
        lines.append(f"{_vtt_time(cue.start)} --> {_vtt_time(cue.end)}")
        lines.append(cue.message)
        lines.append("")
    return "\n".join(lines)


def _to_lrc(cues: list[Cue], *, precision: int = 3) -> str:
    lines = [
        f"[{_lrc_time(cue.start, precision=precision)}] {cue.message}"
        for cue in cues
    ]
    return "\n".join(lines) + ("\n" if lines else "")


_ASS_HEADER = """[Script Info]
ScriptType: v4.00+
PlayResX: 1920
PlayResY: 1080
ScaledBorderAndShadow: yes
WrapStyle: 0

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Microsoft YaHei,54,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2.5,1,2,40,40,36,1
Style: Secondary,Microsoft YaHei,38,&H00D8D8D8,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,40,40,36,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
"""


def _ass_escape(text: str) -> str:
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    escaped = normalized.replace("{", r"\{").replace("}", r"\}")
    return escaped.replace("\n", r"\N")


def _to_ass(cues: list[Cue]) -> str:
    lines = [
        f"Dialogue: 0,{_ass_time(cue.start)},{_ass_time(cue.end)},Default,,0,0,0,,{_ass_escape(cue.message)}"
        for cue in cues
    ]
    return _ASS_HEADER + ("\n".join(lines) + "\n" if lines else "")


def _to_ass_bilingual(pairs: list[tuple[Cue, Cue]], timing_cues: list[Cue]) -> str:
    lines: list[str] = []
    for (first, second), timing in zip(pairs, timing_cues):
        first_text = first.message.strip()
        second_text = second.message.strip()
        if first_text and second_text:
            body = f"{_ass_escape(first.message)}\\N{{\\rSecondary}}{_ass_escape(second.message)}"
        elif first_text:
            body = _ass_escape(first.message)
        elif second_text:
            body = _ass_escape(second.message)
        else:
            continue
        lines.append(
            f"Dialogue: 0,{_ass_time(timing.start)},{_ass_time(timing.end)},Default,,0,0,0,,{body}"
        )
    return _ASS_HEADER + ("\n".join(lines) + "\n" if lines else "")


def _srt_time(value: float) -> str:
    total_ms = int(round(max(value, 0.0) * 1000))
    total_seconds, millis = divmod(total_ms, 1000)
    hours, rem = divmod(total_seconds, 3600)
    minutes, seconds = divmod(rem, 60)
    return f"{hours:02d}:{minutes:02d}:{seconds:02d},{millis:03d}"


def _vtt_time(value: float) -> str:
    return _srt_time(value).replace(",", ".")


def _lrc_time(value: float, *, precision: int = 3) -> str:
    if precision == 2:
        total_cs = int(round(max(value, 0.0) * 100))
        total_seconds, centis = divmod(total_cs, 100)
        minutes, seconds = divmod(total_seconds, 60)
        return f"{minutes:02d}:{seconds:02d}.{centis:02d}"
    total_ms = int(round(max(value, 0.0) * 1000))
    total_seconds, millis = divmod(total_ms, 1000)
    minutes, seconds = divmod(total_seconds, 60)
    return f"{minutes:02d}:{seconds:02d}.{millis:03d}"


def _ass_time(value: float) -> str:
    total_cs = int(round(max(value, 0.0) * 100))
    total_seconds, centis = divmod(total_cs, 100)
    hours, rem = divmod(total_seconds, 3600)
    minutes, seconds = divmod(rem, 60)
    return f"{hours:d}:{minutes:02d}:{seconds:02d}.{centis:02d}"
