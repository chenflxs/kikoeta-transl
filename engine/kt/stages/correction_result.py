"""Validate text-only corrections and keep review evidence out of subtitles."""
from __future__ import annotations

import json
import math
import re
import unicodedata
from dataclasses import dataclass, field
from pathlib import Path

from ..models import Cue


_JSON_FENCE = re.compile(r"(`{3,}|~{3,})[ \t]*(?:json)?[ \t]*\n", re.IGNORECASE)
_KANA_RE = re.compile(r"[ぁ-ゖゝ-ゟァ-ヺヽ-ヿㇰ-ㇿ]")
_ZH_FUNC_RE = re.compile(r"[的了是在我你这那吗吧啊呢么怎为因所她他们没会要就都还把被给很太真哦呢嘛]")
_MARKER_RE = re.compile(
    r"(?:[〔【\[](?:聞き取り不明|听不清|聽不清|听写待核)[〕】\]]|(?:^|\s)(?:注：|原文：|修改为：))"
)
_TIMESTAMP_RE = re.compile(r"(?:-->|\[\d{1,2}:\d{2}(?:[.:]\d{1,3})?\])")


@dataclass
class CorrectionDecision:
    text: str
    needs_review: bool = False
    reason: str = ""
    assessed: bool = False


@dataclass
class ParsedCorrection:
    decisions: list[CorrectionDecision]
    glossary: dict[str, str] = field(default_factory=dict)


def _decode_json_payload(normalized: str, json_text: str, fence_present: bool) -> object:
    try:
        return json.loads(json_text)
    except json.JSONDecodeError as exc:
        if not fence_present:
            obj_start, obj_end = normalized.find("{"), normalized.rfind("}")
            arr_start, arr_end = normalized.find("["), normalized.rfind("]")
            candidates: list[tuple[int, int]] = []
            if obj_start != -1 and obj_end > obj_start:
                candidates.append((obj_start, obj_end + 1))
            if arr_start != -1 and arr_end > arr_start:
                candidates.append((arr_start, arr_end + 1))
            # Try whichever delimiter opens first so an object wrapping an array
            # is decoded as a dict rather than just its inner "edits" list.
            candidates.sort(key=lambda span: span[0])
            for start, end in candidates:
                try:
                    return json.loads(normalized[start:end])
                except json.JSONDecodeError:
                    pass
        raise exc


def _parse_glossary(raw: object) -> dict[str, str]:
    if not isinstance(raw, dict):
        return {}
    glossary: dict[str, str] = {}
    for key, value in raw.items():
        if len(glossary) >= 64:
            break
        k = str(key or "").strip()
        v = str(value or "").strip()
        if k and v and k != v:
            glossary[k] = v
    return glossary


def _parse_sparse_patch(
    payload: dict,
    source: list[Cue],
    *,
    start_index: int,
) -> ParsedCorrection:
    edits = payload.get("edits")
    if not isinstance(edits, list):
        raise RuntimeError("矫正模型返回的 JSON 对象缺少 edits 数组")
    glossary = _parse_glossary(payload.get("glossary"))
    decisions = [
        CorrectionDecision(text=cue.message, needs_review=False, reason="", assessed=True)
        for cue in source
    ]
    end_index = start_index + len(source) - 1
    seen: set[int] = set()
    for item in edits:
        if not isinstance(item, dict):
            raise RuntimeError("矫正模型 edits 中包含非对象条目")
        raw_index = item["i"] if "i" in item else item.get("index")
        if type(raw_index) is not int:
            raise RuntimeError("矫正模型 edits 条目缺少有效的整数索引 i")
        if raw_index < start_index or raw_index > end_index:
            raise RuntimeError(
                f"矫正模型返回的索引 {raw_index} 超出当前批次范围 [{start_index}, {end_index}]"
            )
        if raw_index in seen:
            raise RuntimeError(f"矫正模型返回的索引 {raw_index} 重复")
        seen.add(raw_index)

        raw_text = item["t"] if "t" in item else item.get("text")
        if not isinstance(raw_text, str):
            raise RuntimeError(f"矫正模型索引 {raw_index} 缺少有效的文本字段 t")
        raw_reason = item["r"] if "r" in item else item.get("reason", "")
        if raw_reason is None:
            raw_reason = ""
        if not isinstance(raw_reason, str):
            raise RuntimeError(f"矫正模型索引 {raw_index} 的 reason 字段无效")
        raw_review = item["review"] if "review" in item else item.get("needs_review", False)
        if type(raw_review) is not bool:
            raise RuntimeError(f"矫正模型索引 {raw_index} 的 review 字段必须为布尔值")

        decisions[raw_index - start_index] = CorrectionDecision(
            text=raw_text,
            needs_review=raw_review,
            reason=raw_reason,
            assessed=True,
        )
    return ParsedCorrection(decisions=decisions, glossary=glossary)


def parse_correction_payload(
    text: str, source: list[Cue], *, start_index: int = 1, recover_empty_text: bool = True
) -> ParsedCorrection:
    normalized = text.replace("\r\n", "\n").replace("\r", "\n").strip()
    normalized = normalized.removeprefix("\ufeff").lstrip()
    if not normalized:
        raise RuntimeError("矫正模型返回空内容")
    fence = _JSON_FENCE.match(normalized)
    json_text = normalized
    if fence is not None:
        json_text = normalized[fence.end():]
        before_closing, _, last_line = json_text.rpartition("\n")
        closing = last_line.strip(" \t")
        marker = fence[1]
        if closing.startswith(marker) and not closing.strip(marker[0]):
            json_text = before_closing
    glossary: dict[str, str] = {}
    try:
        payload = _decode_json_payload(normalized, json_text, fence is not None)
    except json.JSONDecodeError as exc:
        if fence is not None:
            raise RuntimeError(f"矫正模型返回了无效 JSON（第 {exc.lineno} 行，第 {exc.colno} 列）") from exc
        decisions = [CorrectionDecision(message) for message in
                     _legacy_messages(normalized, source, start_index)]
    else:
        if isinstance(payload, dict):
            parsed = _parse_sparse_patch(payload, source, start_index=start_index)
            decisions = parsed.decisions
            glossary = parsed.glossary
        elif isinstance(payload, list) and len(payload) == len(source):
            decisions = []
            for item in payload:
                if isinstance(item, str):
                    decisions.append(CorrectionDecision(item))
                elif (
                    isinstance(item, dict)
                    and isinstance(item.get("text"), str)
                    and type(item.get("needs_review")) is bool
                    and isinstance(item.get("reason", ""), str)
                ):
                    decisions.append(CorrectionDecision(
                        item["text"], item["needs_review"], item.get("reason", ""), True,
                    ))
                else:
                    raise RuntimeError("矫正模型输出了无效的字幕条目或复核字段")
        else:
            raise RuntimeError("矫正模型改变了字幕条目数")
    for cue, decision in zip(source, decisions):
        if not decision.text.strip():
            if not recover_empty_text or not cue.message.strip():
                raise RuntimeError("矫正模型输出了空字幕文本")
            decision.text = cue.message
            decision.needs_review = True
            decision.reason = "模型返回空正文，保留原文待回听"
        elif decision.text != cue.message:
            rejection = _validate_candidate_change(cue.message, decision.text)
            if rejection is not None:
                decision.text = cue.message
                decision.needs_review = True
                decision.reason = rejection
            elif decision.assessed and not decision.reason.strip():
                decision.reason = "模型已修正"
        if decision.needs_review and not decision.reason.strip():
            decision.reason = "模型标记需复核"
        if "\ufffd" in decision.text or _MARKER_RE.search(decision.text):
            decision.needs_review = True
            decision.reason = decision.reason or "仍含损坏字符或听不清标记，需回听确认"
    return ParsedCorrection(decisions=decisions, glossary=glossary)


def parse_correction_response(
    text: str, source: list[Cue], *, start_index: int = 1, recover_empty_text: bool = True
) -> list[CorrectionDecision]:
    return parse_correction_payload(
        text, source, start_index=start_index, recover_empty_text=recover_empty_text,
    ).decisions


def _validate_candidate_change(source: str, candidate: str) -> str | None:
    """Validate a candidate text correction without blocking legitimate fixes."""
    if source.count("\n") != candidate.count("\n"):
        return "候选修改了换行结构，未采用，需复核"
    src_stripped, removed_noise = _strip_repeated_symbol_noise(source)
    cand_stripped, _ = _strip_repeated_symbol_noise(candidate)
    if _is_nonverbal(source):
        # Allow pure repeated-symbol noise stripping on nonverbal lines, reject other edits.
        if not (removed_noise and cand_stripped.strip() == src_stripped.strip()):
            return "候选改写了纯气声或语气词，未采用，需回听"
    if _TIMESTAMP_RE.search(candidate) or "```" in candidate or _MARKER_RE.search(candidate):
        return "候选包含时间戳、代码块或注释标记，未采用，需复核"
    if (
        _KANA_RE.search(source)
        and len(source.strip()) >= 8
        and not _KANA_RE.search(candidate)
        and _ZH_FUNC_RE.search(candidate)
    ):
        return "候选疑似将日语原文翻译成中文，未采用，需复核"
    src_len = len(src_stripped.strip())
    cand_len = len(cand_stripped.strip())
    if cand_len > max(src_len * 2.2 + 8, 24):
        return "候选长度异常膨胀，未采用，需复核"
    if not removed_noise and cand_len < max(1, src_len * 0.35 - 4):
        return "候选大幅截断原文，未采用，需复核"
    return None


def _layout_matches_with_noise_cleanup(source: str, candidate: str) -> bool:
    if _protected_layout(candidate) == _protected_layout(source):
        return True
    normalized_source, removed_noise = _strip_repeated_symbol_noise(source)
    if not removed_noise:
        return False
    normalized_candidate, _ = _strip_repeated_symbol_noise(candidate)
    return _protected_layout(normalized_candidate) == _protected_layout(normalized_source)


def _strip_repeated_symbol_noise(text: str) -> tuple[str, bool]:
    """Remove only long, mechanically repeated punctuation/symbol runs.

    This normalization is used for layout validation, not for output. It lets
    the model remove a clearly identified ASR artifact without weakening the
    existing punctuation, whitespace, and newline checks elsewhere.
    """
    output: list[str] = []
    removed_noise = False
    index = 0
    while index < len(text):
        char = text[index]
        if char == "\ufffd" or not _is_punctuation_or_symbol(char):
            output.append(char)
            index += 1
            continue

        end = index
        run: list[str] = []
        compact: list[str] = []
        while end < len(text):
            current = text[end]
            if current == " " or current == chr(9):
                run.append(current)
                end += 1
            elif current != "\ufffd" and _is_punctuation_or_symbol(current):
                run.append(current)
                compact.append(current)
                end += 1
            else:
                break
        if _is_repeated_symbol_pattern("".join(compact)):
            output.extend(char for char in run if char == " " or char == chr(9))
            removed_noise = True
        else:
            output.extend(run)
        index = end
    return "".join(output), removed_noise


def _is_punctuation_or_symbol(char: str) -> bool:
    return unicodedata.category(char)[0] in {"P", "S"}


def _is_repeated_symbol_pattern(text: str) -> bool:
    if len(text) < 16:
        return False
    for width in range(1, 5):
        if len(text) % width:
            continue
        repetitions = len(text) // width
        if repetitions >= 6 and text == text[:width] * repetitions:
            return True
    return False


def _protected_layout(text: str) -> list[str | None]:
    # Protect ordinary symbols between text runs, including mixed runs such as
    # ○ち. The replacement character still belongs to the correctable text.
    layout: list[str | None] = []
    in_text = False
    for char in text:
        if char.isspace() or (char != "\ufffd" and _is_punctuation_or_symbol(char)):
            layout.append(char)
            in_text = False
        elif not in_text:
            layout.append(None)
            in_text = True
    return layout


def _is_nonverbal(text: str) -> bool:
    letters = "".join(char for char in text
                      if not char.isspace() and not unicodedata.category(char).startswith("P"))
    return not letters or bool(re.fullmatch(r"[んンあぁアァうぅウゥえぇエェおぉオォはハふフむムっッー]+", letters))


def _review_time(value: float) -> float | None:
    # Invalid ASR times must not prevent exporting the review JSON itself.
    return value if math.isfinite(value) else None


def _legacy_messages(text: str, source: list[Cue], start_index: int) -> list[str]:
    # Older custom prompts return LRC/SRT. Returned times remain untrusted.
    lines = text.split("\n")
    matches = [re.match(r"^\s*\[[^\]\r\n]+\] ([^\r\n]+)$", line) for line in lines]
    if len(lines) == len(source) and all(matches):
        return [match.group(1) for match in matches if match is not None]
    blocks = re.split(r"\n[ \t]*\n", text)
    if len(blocks) != len(source):
        if not re.search(r"(?m)^\s*1\s*$", text):
            raise RuntimeError(f"矫正模型返回了非字幕内容：{' '.join(text.split())[:300]}")
        raise RuntimeError("矫正模型改变了字幕条目数")
    messages = []
    for index, block in enumerate(blocks, start=start_index):
        lines = block.split("\n")
        if len(lines) < 3 or lines[0].strip() != str(index):
            raise RuntimeError("矫正模型改变了字幕序号或格式")
        if "-->" not in lines[1]:
            raise RuntimeError("矫正模型改变了字幕结构")
        messages.append("\n".join(lines[2:]))
    return messages


@dataclass
class CorrectionReview:
    source_file: str = ""
    model: str = ""
    input_count: int = 0
    output_count: int = 0
    changed_count: int = 0
    review_count: int = 0
    unassessed_count: int = 0
    entries: list[dict] = field(default_factory=list)
    timing_notes: list[dict] = field(default_factory=list)

    def prepare(self, original: list[Cue], normalized: list[Cue], model: str) -> None:
        self.model = model
        self.input_count = len(original)
        self.output_count = len(normalized)
        self.changed_count = self.review_count = self.unassessed_count = 0
        self.entries.clear()
        self.timing_notes.clear()
        for index, cue in enumerate(original, 1):
            if not (math.isfinite(cue.start) and math.isfinite(cue.end)):
                issue = "时间值不是有限数"
            elif cue.start < 0 or cue.end <= cue.start:
                issue = "原始起止时间无效，本地补全不等于音频对齐"
            else:
                continue
            self.timing_notes.append(dict(index=index, index_scope="input",
                start=_review_time(cue.start), end=_review_time(cue.end), issue=issue))
        for index, (cue, following) in enumerate(zip(normalized, normalized[1:]), 1):
            if cue.end > following.start:
                self.timing_notes.append(dict(index=index, index_scope="normalized",
                    start=_review_time(cue.start), end=_review_time(cue.end),
                    issue="与下一条字幕重叠，需回听对齐；文字矫正未裁剪时间"))

    def add(self, source: list[Cue], decisions: list[CorrectionDecision], offset: int) -> None:
        for index, (cue, decision) in enumerate(zip(source, decisions), offset + 1):
            changed = decision.text != cue.message
            self.changed_count += changed
            self.review_count += decision.needs_review
            self.unassessed_count += not decision.assessed
            if changed or decision.needs_review:
                self.entries.append(dict(index=index, start=_review_time(cue.start), end=_review_time(cue.end),
                    original=cue.message, corrected=decision.text, changed=changed,
                    needs_review=decision.needs_review, reason=decision.reason,
                    review_assessed=decision.assessed))

    def write(self, subtitle_path: str | Path) -> str:
        """Save a correction report beside the supplied subtitle-shaped path."""
        destination = Path(subtitle_path).with_suffix(".correction.json")
        payload = dict(schema_version=1, source_file=self.source_file, model=self.model,
            mode="text_only", note="未向矫正模型发送音频；文字矫正和本地时间整理不代表音频复校。",
            input_cue_count=self.input_count, output_cue_count=self.output_count,
            changed_cue_count=self.changed_count, review_cue_count=self.review_count,
            unassessed_cue_count=self.unassessed_count,
            unassessed_note="旧格式响应未提供复核判断，未修改不代表已经确认正确。",
            entries=self.entries, timing_notes=self.timing_notes)
        destination.write_text(json.dumps(payload, ensure_ascii=False, indent=2, allow_nan=False) + "\n",
                               encoding="utf-8")
        return str(destination)
