from __future__ import annotations

from dataclasses import replace
from pathlib import Path
from threading import Event
from typing import Sequence

from .cancellation import TaskCancelled, raise_if_cancelled
from .cleanup import cleanup_intermediates
from .context_hints import build_asr_context_hint, build_correction_reference_context
from .events import EmitFn
from .models import AppSettings, Cue, FileKind, FileResult, StageFlags
from .paths import MEDIA_EXTS, SUBTITLE_EXTS
from .stages.export import export_cues, language_suffix
from .stages.correction_result import CorrectionReview
from .stages.translation_result import TranslationReview
from .subtitle import parse_subtitle


class PipelineError(RuntimeError):
    pass


def detect_kind(path: str | Path) -> FileKind:
    suffix = Path(path).suffix.lower()
    if suffix in SUBTITLE_EXTS:
        return "subtitle"
    if suffix in MEDIA_EXTS:
        return "media"
    raise PipelineError(f"不支持的文件类型: {path}")


def process_file(
    path: str,
    settings: AppSettings,
    flags: StageFlags,
    job_dir: Path,
    emit: EmitFn,
    stop_event: Event | None = None,
    *,
    additional_context: str = "",
    sibling_paths: Sequence[str | Path] = (),
    display_path: str = "",
) -> FileResult:
    kind = detect_kind(path)
    metadata_path = display_path or path
    result = FileResult(path=path, kind=kind)
    wav = None
    workspace = job_dir / "gt"
    correction_review = None
    translation_review = None
    asr_cleanup_entries: list[dict] = []
    try:
        _raise_if_stopped(stop_event)
        if kind == "subtitle":
            emit("status", file=path, stage="parse", message="解析字幕")
            cues = parse_subtitle(path)
            if not cues:
                raise PipelineError("字幕文件没有可用条目")
        else:
            emit("status", file=path, stage="transcoding", message="ffmpeg 转码")
            result.stage = "transcoding"
            from .stages.transcode import transcode_to_wav
            wav = transcode_to_wav(path, job_dir, settings, stop_event=stop_event)
            _raise_if_stopped(stop_event)
            emit("status", file=path, stage="asr", message="ASR 听写")
            result.stage = "asr"
            from .stages.asr import transcribe_wav
            asr_context_hint = build_asr_context_hint(
                metadata_path,
                additional_context,
                sibling_paths,
            )
            cues = transcribe_wav(
                wav,
                job_dir,
                settings,
                emit=emit,
                file=path,
                stop_event=stop_event,
                context_hint=asr_context_hint,
            )
            _raise_if_stopped(stop_event)
            if not cues:
                raise PipelineError("ASR 没有产出字幕")
            from .stages.asr_cleanup import cleanup_asr_cues
            cues, asr_cleanup_entries = cleanup_asr_cues(
                cues, moss_output=settings.asr.backend == "moss-diarize",
            )
            if asr_cleanup_entries:
                capped = sum(entry["action"] == "capped_repeated_symbol_runs" for entry in asr_cleanup_entries)
                review_only = sum(entry["action"].startswith("review_only") for entry in asr_cleanup_entries)
                emit(
                    "log",
                    file=path,
                    message=f"ASR 听写后清理完成：符号截断 {capped} 条，保留待复核 {review_only} 条",
                )

        src_cues = [
            Cue(
                start=item.start,
                end=item.end,
                message=item.src_message or item.message,
                src_message=item.src_message or item.message,
            )
            for item in cues
        ]
        for item in cues:
            item.src_message = item.src_message or item.message

        damaged_asr = kind == "media" and any("\ufffd" in item.message for item in cues)
        if damaged_asr:
            damaged_count = sum("\ufffd" in item.message for item in cues)
            emit("log", file=path, message=f"ASR 听写结果有 {damaged_count} 条字幕包含损坏字符 �")
        needs_correct = flags.enable_correct or damaged_asr
        did_correct = False

        if needs_correct:
            from .stages.correct import correction_available, correct_cues
            if not correction_available(settings):
                emit(
                    "log",
                    file=path,
                    message=(
                        "未配置有效的矫正模型，跳过矫正"
                        + ("，直接翻译" if flags.enable_translate else "，直接导出字幕")
                    ),
                )
            else:
                if damaged_asr and not flags.enable_correct:
                    emit("log", file=path, message="损坏字符触发自动矫正")
                _raise_if_stopped(stop_event)
                emit("status", file=path, stage="correcting", message="矫正")
                result.stage = "correcting"
                correction_review = CorrectionReview(source_file=path)
                reference_context = build_correction_reference_context(
                    metadata_path,
                    additional_context,
                    sibling_paths,
                )
                cues = correct_cues(
                    cues,
                    settings,
                    emit=emit,
                    file=path,
                    stop_event=stop_event,
                    review=correction_review,
                    reference_context=reference_context,
                )
                did_correct = True
                _raise_if_stopped(stop_event)
                if damaged_asr:
                    remaining = sum("\ufffd" in item.message for item in cues)
                    if remaining:
                        emit("log", file=path, message=f"矫正完成后仍有 {remaining} 条字幕包含 �，无法从损坏字节确定原文，继续导出")
                src_cues = [
                    Cue(start=item.start, end=item.end,
                        message=item.src_message or item.message,
                        src_message=item.src_message or item.message)
                    for item in cues
                ]

        if flags.enable_translate:
            _raise_if_stopped(stop_event)
            emit("status", file=path, stage="translating", message="翻译")
            result.stage = "translating"
            from .stages.translate import translate_cues
            translation_review = TranslationReview(source_file=path)
            cues = translate_cues(
                cues,
                workspace,
                settings,
                emit=emit,
                stop_event=stop_event,
                review=translation_review,
            )

        _raise_if_stopped(stop_event)

        emit("status", file=path, stage="exporting", message="导出字幕")
        result.stage = "exporting"
        export_settings = settings
        if not settings.output.suffix:
            if flags.enable_translate:
                suffix = language_suffix(settings.target_lang)
            elif did_correct:
                suffix = ".fix"
            else:
                suffix = ""
            export_settings = replace(
                settings,
                output=replace(settings.output, suffix=suffix),
            )
        outputs = export_cues(cues, path, export_settings, src_cues=src_cues)
        # Review reports are useful processing evidence, but they are not
        # deliverables. Keep them with the task cache instead of the export
        # directory so output folders and download lists contain only results.
        if asr_cleanup_entries:
            from .stages.asr_cleanup import write_asr_cleanup_report
            report_dir = workspace / "reports"
            report_dir.mkdir(parents=True, exist_ok=True)
            report_source = report_dir / Path(outputs[0]).name
            report_path = write_asr_cleanup_report(report_source, asr_cleanup_entries)
            emit("log", file=path, message=f"ASR 清理与待复核记录已保存在任务缓存：{report_path}")
        if correction_review is not None:
            report_dir = workspace / "reports"
            report_dir.mkdir(parents=True, exist_ok=True)
            report_source = report_dir / Path(outputs[0]).name
            report_path = correction_review.write(report_source)
            emit("log", file=path, message=f"矫正记录已保存在任务缓存：{report_path}，含修改前后文本、待回听条目和时间轴问题")
        if translation_review is not None:
            report_path = translation_review.write(outputs[0])
            if report_path is not None:
                outputs.append(report_path)
                emit("log", file=path, message=f"未翻译位置已追加到：{report_path}")
        result.outputs = outputs
        result.status = "done"
        result.stage = "done"
        result.message = f"完成，产出 {len(outputs)} 个文件"
        if translation_review is not None and translation_review.entries:
            result.message += f"；仍有 {len(translation_review.entries)} 条疑似漏译，位置已记录"
        emit("file_done", file=path, outputs=outputs)
        return result
    except TaskCancelled:
        result.status = "cancelled"
        result.stage = "cancelled"
        result.error = "已取消"
        emit("file_error", file=path, error="已取消")
        return result
    except Exception as exc:
        result.status = "failed"
        result.error = str(exc)
        result.message = str(exc)
        emit("file_error", file=path, error=str(exc))
        return result
    finally:
        if not settings.output.keep_gt_cache:
            cleanup_intermediates(workspace)
        cleanup_intermediates(wav or "")


def _raise_if_stopped(stop_event: Event | None) -> None:
    raise_if_cancelled(stop_event)



StopRequested = TaskCancelled
