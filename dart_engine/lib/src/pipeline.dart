import 'dart:io';

import 'package:path/path.dart' as p;

import 'cancellation.dart';
import 'context_hints.dart';
import 'events.dart';
import 'models.dart';
import 'paths.dart';
import 'stages/asr_cleanup.dart';
import 'stages/asr_sherpa.dart';
import 'stages/correct.dart';
import 'stages/correction_result.dart';
import 'stages/export.dart';
import 'stages/translate.dart';
import 'stages/translation_result.dart';
import 'subtitle.dart';

class PipelineError implements Exception {
  const PipelineError(this.message);

  final String message;

  @override
  String toString() => message;
}

String detectKind(String filePath) {
  final ext = p.extension(filePath).toLowerCase();
  if (subtitleExts.contains(ext)) return 'subtitle';
  if (mediaExts.contains(ext)) return 'media';
  throw PipelineError('不支持的文件类型: $filePath');
}

Future<FileResult> processFile({
  required String path,
  required AppSettings settings,
  required StageFlags flags,
  required Directory jobDir,
  required EmitFn emit,
  required EnginePaths paths,
  SherpaAsrStage? asrStage,
  CancellationToken? cancel,
  String additionalContext = '',
  List<String> siblingPaths = const [],
  String displayPath = '',
}) async {
  final kind = detectKind(path);
  final metadataPath = displayPath.isNotEmpty ? displayPath : path;
  final result = FileResult(path: path, kind: kind);
  final workspace = Directory(p.join(jobDir.path, 'gt'));
  CorrectionReview? correctionReview;
  TranslationReview? translationReview;
  var asrCleanupEntries = <Map<String, dynamic>>[];

  try {
    throwIfCancelled(cancel);
    List<Cue> cues;
    if (kind == 'subtitle') {
      emit('status', {'file': path, 'stage': 'parse', 'message': '解析字幕'});
      cues = parseSubtitle(path);
      if (cues.isEmpty) {
        throw const PipelineError('字幕文件没有可用条目');
      }
    } else {
      emit('status', {
        'file': path,
        'stage': 'transcoding',
        'message': '音频解码重采样 (16 kHz)',
      });
      result.stage = 'transcoding';
      if (asrStage == null) {
        throw const PipelineError('当前环境未注入 sherpa-onnx ASR 运行时，无法处理音频文件');
      }
      emit('status', {'file': path, 'stage': 'asr', 'message': 'ASR 听写'});
      result.stage = 'asr';
      cues = await asrStage.transcribeFile(
        inputPath: path,
        settings: settings,
        emit: emit,
        fileLabel: path,
        cancel: cancel,
      );
      throwIfCancelled(cancel);
      if (cues.isEmpty) {
        throw const PipelineError('ASR 没有产出字幕');
      }
      final cleanup = cleanupAsrCues(
        cues,
        mossOutput: settings.asr.backend == 'moss-diarize',
      );
      cues = cleanup.cues;
      asrCleanupEntries = cleanup.entries;
      if (asrCleanupEntries.isNotEmpty) {
        final capped = asrCleanupEntries
            .where((e) => e['action'] == 'capped_repeated_symbol_runs')
            .length;
        final reviewOnly = asrCleanupEntries
            .where((e) => '${e['action']}'.startsWith('review_only'))
            .length;
        emit('log', {
          'file': path,
          'message': 'ASR 听写后清理完成：符号截断 $capped 条，保留待复核 $reviewOnly 条',
        });
      }
    }

    var srcCues = [
      for (final item in cues)
        Cue(
          start: item.start,
          end: item.end,
          message: item.srcMessage.isNotEmpty ? item.srcMessage : item.message,
          srcMessage: item.srcMessage.isNotEmpty
              ? item.srcMessage
              : item.message,
        ),
    ];
    for (final item in cues) {
      if (item.srcMessage.isEmpty) item.srcMessage = item.message;
    }

    final damagedCount = kind == 'media'
        ? cues.where((item) => item.message.contains('\uFFFD')).length
        : 0;
    final damagedAsr = damagedCount > 0;
    if (damagedAsr) {
      emit('log', {
        'file': path,
        'message': 'ASR 听写结果有 $damagedCount 条字幕包含损坏字符 ',
      });
    }

    final needsCorrect = flags.enableCorrect || damagedAsr;
    var didCorrect = false;
    if (needsCorrect) {
      if (!correctionAvailable(settings)) {
        emit('log', {
          'file': path,
          'message':
              '未配置有效的矫正模型，跳过矫正${flags.enableTranslate ? '，直接翻译' : '，直接导出字幕'}',
        });
      } else {
        if (damagedAsr && !flags.enableCorrect) {
          emit('log', {'file': path, 'message': '损坏字符触发自动矫正'});
        }
        throwIfCancelled(cancel);
        emit('status', {'file': path, 'stage': 'correcting', 'message': '矫正'});
        result.stage = 'correcting';
        correctionReview = CorrectionReview(sourceFile: path);
        final referenceContext = buildCorrectionReferenceContext(
          metadataPath,
          additionalContext: additionalContext,
          siblingPaths: siblingPaths,
          workDir: paths.workDir,
        );
        cues = await correctCues(
          cues,
          settings,
          emit: emit,
          file: path,
          cancel: cancel,
          review: correctionReview,
          referenceContext: referenceContext,
        );
        didCorrect = true;
        throwIfCancelled(cancel);
        if (damagedAsr) {
          final remaining = cues
              .where((item) => item.message.contains('\uFFFD'))
              .length;
          if (remaining > 0) {
            emit('log', {
              'file': path,
              'message': '矫正完成后仍有 $remaining 条字幕包含 ，无法从损坏字节确定原文，继续导出',
            });
          }
        }
        srcCues = [
          for (final item in cues)
            Cue(
              start: item.start,
              end: item.end,
              message: item.srcMessage.isNotEmpty
                  ? item.srcMessage
                  : item.message,
              srcMessage: item.srcMessage.isNotEmpty
                  ? item.srcMessage
                  : item.message,
            ),
        ];
      }
    }

    if (flags.enableTranslate) {
      throwIfCancelled(cancel);
      emit('status', {'file': path, 'stage': 'translating', 'message': '翻译'});
      result.stage = 'translating';
      translationReview = TranslationReview(sourceFile: path);
      cues = await translateCues(
        cues,
        workspace,
        settings,
        dictsDir: paths.dictsDir,
        emit: emit,
        cancel: cancel,
        review: translationReview,
      );
    }

    throwIfCancelled(cancel);
    emit('status', {'file': path, 'stage': 'exporting', 'message': '导出字幕'});
    result.stage = 'exporting';
    var exportSettings = settings;
    if (settings.output.suffix.isEmpty) {
      final suffix = flags.enableTranslate
          ? languageSuffix(settings.targetLang)
          : (didCorrect ? '.fix' : '');
      exportSettings = settings.copyWith(
        output: settings.output.copyWith(suffix: suffix),
      );
    }
    final outputs = exportCues(cues, path, exportSettings, srcCues: srcCues);

    if (asrCleanupEntries.isNotEmpty) {
      final reportDir = Directory(p.join(workspace.path, 'reports'))
        ..createSync(recursive: true);
      final reportSource = p.join(reportDir.path, p.basename(outputs.first));
      final reportPath = writeAsrCleanupReport(reportSource, asrCleanupEntries);
      emit('log', {
        'file': path,
        'message': 'ASR 清理与待复核记录已保存在任务缓存：$reportPath',
      });
    }
    if (correctionReview != null) {
      final reportDir = Directory(p.join(workspace.path, 'reports'))
        ..createSync(recursive: true);
      final reportSource = p.join(reportDir.path, p.basename(outputs.first));
      final reportPath = correctionReview.write(reportSource);
      emit('log', {
        'file': path,
        'message': '矫正记录已保存在任务缓存：$reportPath，含修改前后文本、待回听条目和时间轴问题',
      });
    }
    if (translationReview != null) {
      final reportPath = translationReview.write(outputs.first);
      if (reportPath != null) {
        outputs.add(reportPath);
        emit('log', {'file': path, 'message': '未翻译位置已追加到：$reportPath'});
      }
    }

    result.outputs = outputs;
    result.status = 'done';
    result.stage = 'done';
    result.message = '完成，产出 ${outputs.length} 个文件';
    if (translationReview != null && translationReview.entries.isNotEmpty) {
      result.message +=
          '；仍有 ${translationReview.entries.length} 条疑似漏译，位置已记录';
    }
    emit('file_done', {'file': path, 'outputs': outputs});
    return result;
  } on TaskCancelled {
    result.status = 'cancelled';
    result.stage = 'cancelled';
    result.error = '已取消';
    emit('file_error', {'file': path, 'error': '已取消'});
    return result;
  } catch (exc) {
    final msg = '$exc';
    result.status = 'failed';
    result.stage = 'failed';
    result.error = msg;
    result.message = msg;
    emit('file_error', {'file': path, 'error': msg});
    return result;
  } finally {
    if (!settings.output.keepGtCache) {
      removePathQuietly(workspace.path);
    }
  }
}
