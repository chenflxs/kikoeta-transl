import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../cancellation.dart';
import '../events.dart';
import '../models.dart';
import 'wav_reader.dart';

/// Supported `sherpa-onnx` offline Japanese transducer model families.
enum SherpaModelKind {
  kanaria,
  haasJaV1Dialogue,
  haasJaV15,
  genericTransducer,
}

/// Resolved on-disk `sherpa-onnx` model bundle.
class SherpaModelSpec {
  const SherpaModelSpec({
    required this.id,
    required this.dirPath,
    required this.kind,
    required this.encoderPath,
    required this.decoderPath,
    required this.joinerPath,
    required this.tokensPath,
    required this.modelType,
    required this.featureDim,
    required this.needsEdgePadding,
    this.edgePadMs = 320,
    this.edgeFadeMs = 10,
  });

  final String id;
  final String dirPath;
  final SherpaModelKind kind;
  final String encoderPath;
  final String decoderPath;
  final String joinerPath;
  final String tokensPath;
  final String modelType;
  final int featureDim;
  final bool needsEdgePadding;
  final int edgePadMs;
  final int edgeFadeMs;

  String get backendName => switch (kind) {
    SherpaModelKind.kanaria => 'kanaria',
    SherpaModelKind.haasJaV1Dialogue => 'haas-ja-v1.0-dialogue',
    SherpaModelKind.haasJaV15 => 'haas-ja-v1.5',
    SherpaModelKind.genericTransducer => id,
  };

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'dir': dirPath,
    'kind': kind.name,
    'backend': backendName,
    'encoder': encoderPath,
    'decoder': decoderPath,
    'joiner': joinerPath,
    'tokens': tokensPath,
    'model_type': modelType,
    'feature_dim': featureDim,
    'needs_edge_padding': needsEdgePadding,
  };
}

class SherpaVadSegment {
  const SherpaVadSegment({required this.startSample, required this.samples});

  final int startSample;
  final Float32List samples;
}

class SherpaSegmentResult {
  const SherpaSegmentResult({
    required this.text,
    this.tokens = const [],
    this.timestamps = const [],
  });

  final String text;
  final List<String> tokens;
  final List<double> timestamps;
}

/// Runtime adapter implemented by `sherpa_onnx` in Flutter (or mocks in tests).
abstract interface class SherpaRuntime {
  Future<List<SherpaVadSegment>> detectSpeech({
    required Float32List samples,
    required int sampleRate,
    required String vadModelPath,
    required double threshold,
    required double minSilenceDuration,
    required double minSpeechDuration,
    required double maxSpeechDuration,
    required int numThreads,
    CancellationToken? cancel,
  });

  Future<List<SherpaSegmentResult>> transcribeSegments({
    required SherpaModelSpec model,
    required List<Float32List> segments,
    required int sampleRate,
    required int numThreads,
    CancellationToken? cancel,
    void Function(int done, int total)? onProgress,
  });
}

class SherpaModelScan {
  const SherpaModelScan({required this.models, required this.vadModelPath});

  final List<SherpaModelSpec> models;
  final String vadModelPath;
}

const List<String> _encoderPreference = [
  'encoder.q8.onnx',
  'encoder.tuned.onnx',
  'encoder.int8.onnx',
  'encoder.int4.onnx',
  'encoder.onnx',
];

const List<String> _decoderPreference = [
  'decoder.int8.onnx',
  'decoder.onnx',
];

const List<String> _joinerPreference = [
  'joiner.int8.onnx',
  'joiner.onnx',
];

/// Infer the model family from directory/model name and optional backend hint.
SherpaModelKind inferSherpaModelKind(String name, {String? backendHint}) {
  final combined = '${backendHint ?? ''} $name'.toLowerCase().replaceAll('_', '-');
  if (combined.contains('kanaria')) return SherpaModelKind.kanaria;
  if (combined.contains('haas')) {
    if (combined.contains('dialogue')) {
      return SherpaModelKind.haasJaV1Dialogue;
    }
    if (RegExp(r'v?1[.\-]?5(?:[^0-9]|$)').hasMatch(combined)) {
      return SherpaModelKind.haasJaV15;
    }
    if (RegExp(r'v?1[.\-]?0(?:[^0-9]|$)').hasMatch(combined)) {
      return SherpaModelKind.haasJaV1Dialogue;
    }
    return SherpaModelKind.haasJaV15;
  }
  return SherpaModelKind.genericTransducer;
}

/// Inspect a single directory for a complete `sherpa-onnx` transducer model.
SherpaModelSpec? inspectSherpaModelDir(
  Directory dir, {
  String? backendHint,
}) {
  if (!dir.existsSync()) return null;
  final files = <String, String>{};
  for (final entity in dir.listSync()) {
    if (entity is File) {
      files[p.basename(entity.path).toLowerCase()] = entity.path;
    }
  }
  final tokensPath = files['tokens.txt'];
  if (tokensPath == null) return null;

  final encoderPath = _pickFile(files, _encoderPreference, 'encoder');
  final decoderPath = _pickFile(files, _decoderPreference, 'decoder');
  final joinerPath = _pickFile(files, _joinerPreference, 'joiner');
  if (encoderPath == null || decoderPath == null || joinerPath == null) {
    return null;
  }

  final id = p.basename(dir.path);
  final kind = inferSherpaModelKind(id, backendHint: backendHint);
  final isHaas =
      kind == SherpaModelKind.haasJaV1Dialogue ||
      kind == SherpaModelKind.haasJaV15;
  final isKanaria = kind == SherpaModelKind.kanaria;

  return SherpaModelSpec(
    id: id,
    dirPath: dir.path,
    kind: kind,
    encoderPath: encoderPath,
    decoderPath: decoderPath,
    joinerPath: joinerPath,
    tokensPath: tokensPath,
    modelType: isHaas ? 'nemo_transducer' : '',
    featureDim: isHaas ? 128 : 80,
    needsEdgePadding: isKanaria,
  );
}

String? _pickFile(
  Map<String, String> filesByLowerName,
  List<String> preferredNames,
  String prefix,
) {
  for (final candidate in preferredNames) {
    final hit = filesByLowerName[candidate];
    if (hit != null) return hit;
  }
  final matches = filesByLowerName.entries
      .where(
        (entry) =>
            entry.key.startsWith(prefix) && entry.key.endsWith('.onnx'),
      )
      .toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return matches.isEmpty ? null : matches.first.value;
}

/// Scan [modelsDir] for transducer model subdirectories and `silero_vad.onnx`.
SherpaModelScan scanSherpaModels(Directory modelsDir) {
  if (!modelsDir.existsSync()) {
    return const SherpaModelScan(models: [], vadModelPath: '');
  }
  var vadPath = '';
  final models = <SherpaModelSpec>[];
  final directVad = File(p.join(modelsDir.path, 'silero_vad.onnx'));
  if (directVad.existsSync()) vadPath = directVad.path;

  final entries = modelsDir.listSync()
    ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
  for (final entity in entries) {
    if (entity is File && vadPath.isEmpty) {
      final lower = p.basename(entity.path).toLowerCase();
      if (lower.contains('silero') && lower.endsWith('.onnx')) {
        vadPath = entity.path;
      }
      continue;
    }
    if (entity is Directory) {
      final spec = inspectSherpaModelDir(entity);
      if (spec != null) {
        models.add(spec);
      } else if (vadPath.isEmpty) {
        final nestedVad = File(p.join(entity.path, 'silero_vad.onnx'));
        if (nestedVad.existsSync()) vadPath = nestedVad.path;
      }
    }
  }
  return SherpaModelScan(models: models, vadModelPath: vadPath);
}

/// Resolve the active [SherpaModelSpec] from [settings] and [modelsDir].
SherpaModelSpec resolveSherpaModel(
  AppSettings settings,
  Directory modelsDir,
) {
  final rawModel = settings.asr.model.trim();
  if (rawModel.isNotEmpty) {
    final directDir = Directory(rawModel);
    if (directDir.existsSync()) {
      final spec = inspectSherpaModelDir(
        directDir,
        backendHint: settings.asr.backend,
      );
      if (spec != null) return spec;
    }
    final nestedDir = Directory(p.join(modelsDir.path, rawModel));
    if (nestedDir.existsSync()) {
      final spec = inspectSherpaModelDir(
        nestedDir,
        backendHint: settings.asr.backend,
      );
      if (spec != null) return spec;
    }
  }
  final scan = scanSherpaModels(modelsDir);
  if (scan.models.isNotEmpty) {
    final targetBackend = settings.asr.backend.trim().toLowerCase();
    for (final spec in scan.models) {
      if (spec.id.toLowerCase() == rawModel.toLowerCase() &&
          rawModel.isNotEmpty) {
        return spec;
      }
    }
    for (final spec in scan.models) {
      if (spec.backendName.toLowerCase() == targetBackend) return spec;
    }
    return scan.models.first;
  }
  throw StateError(
    '未找到可用的 sherpa-onnx 模型（目录：${modelsDir.path}）。'
    '请放入包含 encoder/decoder/joiner(.onnx) 与 tokens.txt 的模型文件夹。',
  );
}

/// Resolve the Silero VAD ONNX path, returning empty string if absent.
String resolveVadModelPath(AppSettings settings, Directory modelsDir) {
  final explicit = settings.asr.vadModelPath.trim();
  if (explicit.isNotEmpty && File(explicit).existsSync()) return explicit;
  return scanSherpaModels(modelsDir).vadModelPath;
}

const Set<String> _sentenceEndPunct = {'。', '！', '？', '!', '?'};

/// Full `sherpa-onnx` ASR stage: audio decode -> Silero VAD / quiet split ->
/// optional Kanaria edge pad/fade -> offline transducer decode -> cue assembly.
class SherpaAsrStage {
  const SherpaAsrStage({
    required this.audioDecoder,
    required this.runtime,
    required this.modelsDir,
  });

  final AudioDecoder audioDecoder;
  final SherpaRuntime runtime;
  final Directory modelsDir;

  Future<List<Cue>> transcribeFile({
    required String inputPath,
    required AppSettings settings,
    EmitFn? emit,
    String? fileLabel,
    CancellationToken? cancel,
  }) async {
    throwIfCancelled(cancel);
    final spec = resolveSherpaModel(settings, modelsDir);
    final vadPath = resolveVadModelPath(settings, modelsDir);
    final numThreads = settings.asr.threads.clamp(1, 16);
    final maxSegSeconds = math.min(
      30.0,
      math.max(3.0, settings.asr.vadMaxSpeechDurationS > 0
          ? settings.asr.vadMaxSpeechDurationS
          : 30.0),
    );

    _log(
      emit,
      fileLabel,
      'ASR 模型就绪：${spec.id}（类型 ${spec.backendName}，线程 $numThreads）',
    );
    final audio = await audioDecoder.decodeTo16kMono(inputPath, cancel: cancel);
    throwIfCancelled(cancel);
    if (audio.samples.isEmpty) {
      throw StateError('音频为空，无法识别');
    }

    List<AudioChunk> rawChunks;
    if (settings.asr.enableVad && vadPath.isNotEmpty) {
      _log(emit, fileLabel, 'Silero VAD 切分语音段...');
      final vadSegments = await runtime.detectSpeech(
        samples: audio.samples,
        sampleRate: audio.sampleRate,
        vadModelPath: vadPath,
        threshold: settings.asr.vadThreshold.clamp(0.05, 0.95),
        minSilenceDuration:
            math.max(0.1, settings.asr.vadMinSilenceDurationMs / 1000.0),
        minSpeechDuration: 0.2,
        maxSpeechDuration: maxSegSeconds,
        numThreads: math.min(2, numThreads),
        cancel: cancel,
      );
      rawChunks = [
        for (final seg in vadSegments)
          if (seg.samples.isNotEmpty)
            AudioChunk(startSample: seg.startSample, samples: seg.samples),
      ];
    } else {
      if (spec.needsEdgePadding) {
        _log(
          emit,
          fileLabel,
          '提示：未启用 Silero VAD 或未找到 silero_vad.onnx，Kanaria v1.0 在纯静音/白噪段可能产生短幻听，已回退静音能量切分。',
        );
      }
      rawChunks = splitQuietPoints(
        audio.samples,
        sampleRate: audio.sampleRate,
        maxSeconds: maxSegSeconds,
      );
    }

    // Ensure every chunk is <= 30s (Kanaria/Haas safe window).
    final chunks = <AudioChunk>[];
    for (final chunk in rawChunks) {
      if (chunk.samples.length / audio.sampleRate > 30.0) {
        chunks.addAll(
          splitQuietPoints(
            chunk.samples,
            sampleRate: audio.sampleRate,
            maxSeconds: 30.0,
            baseOffsetSample: chunk.startSample,
          ),
        );
      } else {
        chunks.add(chunk);
      }
    }
    if (chunks.isEmpty) {
      return const [];
    }

    final padSeconds = spec.needsEdgePadding ? spec.edgePadMs / 1000.0 : 0.0;
    final prepared = <Float32List>[
      for (final chunk in chunks)
        spec.needsEdgePadding
            ? padAndFadeSamples(
                chunk.samples,
                sampleRate: audio.sampleRate,
                padMs: spec.edgePadMs,
                fadeMs: spec.edgeFadeMs,
              )
            : chunk.samples,
    ];

    throwIfCancelled(cancel);
    _log(
      emit,
      fileLabel,
      '开始本地 ASR 推理：共 ${chunks.length} 个语音段'
      '${spec.needsEdgePadding ? '（已执行首尾 ${spec.edgePadMs} ms 补白与 ${spec.edgeFadeMs} ms 淡入淡出）' : ''}',
    );
    final results = await runtime.transcribeSegments(
      model: spec,
      segments: prepared,
      sampleRate: audio.sampleRate,
      numThreads: numThreads,
      cancel: cancel,
      onProgress: (done, total) {
        if (done == total || done % 5 == 0) {
          _log(emit, fileLabel, 'ASR 进度：$done/$total 段');
        }
      },
    );
    throwIfCancelled(cancel);

    final cues = <Cue>[];
    final count = math.min(chunks.length, results.length);
    for (var i = 0; i < count; i++) {
      final chunk = chunks[i];
      final res = results[i];
      final segStart = chunk.startSample / audio.sampleRate;
      final segEnd = segStart + chunk.samples.length / audio.sampleRate;
      if (settings.asr.splitOnPunct &&
          res.tokens.isNotEmpty &&
          res.timestamps.length == res.tokens.length) {
        cues.addAll(
          splitResultByPunctuation(
            tokens: res.tokens,
            timestamps: res.timestamps,
            segmentStart: segStart,
            segmentEnd: segEnd,
            padOffsetSeconds: padSeconds,
          ),
        );
      } else {
        final text = res.text.trim();
        if (text.isNotEmpty) {
          cues.add(Cue(start: segStart, end: segEnd, message: text));
        }
      }
    }
    return cues;
  }

  void _log(EmitFn? emit, String? file, String message) {
    if (emit == null) return;
    emit('log', {
      'message': message,
      if (file != null && file.isNotEmpty) 'file': file,
    });
  }
}

/// Split a segment's token stream into multiple cues at sentence-ending
/// punctuation (`。！？!?`), subtracting edge padding from token timestamps.
List<Cue> splitResultByPunctuation({
  required List<String> tokens,
  required List<double> timestamps,
  required double segmentStart,
  required double segmentEnd,
  double padOffsetSeconds = 0.0,
}) {
  final cues = <Cue>[];
  final buf = StringBuffer();
  double? currentStart;
  double currentEnd = segmentStart;
  final segDuration = math.max(0.0, segmentEnd - segmentStart);

  double adjust(double ts) =>
      segmentStart + (ts - padOffsetSeconds).clamp(0.0, segDuration);

  void flush(double fallbackEnd) {
    final text = _normalizePieceText(buf.toString());
    buf.clear();
    if (text.isEmpty) {
      currentStart = null;
      return;
    }
    final start = currentStart ?? segmentStart;
    final end = fallbackEnd > start ? fallbackEnd : segmentEnd;
    cues.add(
      Cue(
        start: start,
        end: end > start ? end : start + 0.5,
        message: text,
      ),
    );
    currentStart = null;
  }

  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    final t = adjust(timestamps[i]);
    if (token.trim().isNotEmpty && currentStart == null) {
      currentStart = t;
    }
    buf.write(token);
    currentEnd = i + 1 < timestamps.length ? adjust(timestamps[i + 1]) : segmentEnd;
    final trimmed = token.trim();
    if (trimmed.isNotEmpty &&
        _sentenceEndPunct.contains(trimmed.substring(trimmed.length - 1))) {
      flush(currentEnd);
    }
  }
  if (buf.isNotEmpty) {
    flush(segmentEnd);
  }
  return cues;
}

String _normalizePieceText(String raw) {
  return raw.replaceAll('\u2581', ' ').trim();
}
