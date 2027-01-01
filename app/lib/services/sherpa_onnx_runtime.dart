import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kt_engine/kt_engine.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// Native `sherpa_onnx` implementation of [SherpaRuntime].
///
/// Both VAD and ASR run off the UI isolate via background isolates so Flutter
/// frames remain responsive on desktop and mobile. On Android, threads are
/// clamped to `1..4` to favor performance cores (e.g. Snapdragon 8 Gen 1:
/// 1x X2 + 3x A710) and avoid A510 slowdown and thermal throttling.
class SherpaOnnxRuntime implements SherpaRuntime {
  const SherpaOnnxRuntime();

  static int effectiveThreads(int requested) {
    final normalized = requested < 1 ? 1 : requested;
    if (Platform.isAndroid) {
      return normalized.clamp(1, 4);
    }
    return normalized;
  }

  @override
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
  }) async {
    cancel?.throwIfCancelled();
    if (samples.isEmpty) return const [];
    final threads = effectiveThreads(numThreads);
    final safeMaxSpeech = maxSpeechDuration <= 0 ? 30.0 : maxSpeechDuration;
    final safeMinSilence = minSilenceDuration <= 0 ? 0.3 : minSilenceDuration;
    final safeMinSpeech = minSpeechDuration <= 0 ? 0.25 : minSpeechDuration;
    final safeThreshold = threshold.clamp(0.01, 0.99);

    final rawSegments = await Isolate.run<List<Map<String, Object>>>(() {
      sherpa.initBindings();
      const windowSize = 512;
      final vad = sherpa.VoiceActivityDetector(
        config: sherpa.VadModelConfig(
          sileroVad: sherpa.SileroVadModelConfig(
            model: vadModelPath,
            threshold: safeThreshold,
            minSilenceDuration: safeMinSilence,
            minSpeechDuration: safeMinSpeech,
            windowSize: windowSize,
            maxSpeechDuration: safeMaxSpeech,
          ),
          sampleRate: sampleRate,
          numThreads: threads,
          provider: 'cpu',
          debug: false,
        ),
        bufferSizeInSeconds: math.max(60.0, safeMaxSpeech * 2 + 10.0),
      );
      final out = <Map<String, Object>>[];
      try {
        for (var offset = 0; offset < samples.length; offset += windowSize) {
          final end = math.min(offset + windowSize, samples.length);
          vad.acceptWaveform(Float32List.sublistView(samples, offset, end));
          while (!vad.isEmpty()) {
            final seg = vad.front();
            vad.pop();
            if (seg.samples.isNotEmpty) {
              out.add({
                'start': seg.start,
                'samples': Float32List.fromList(seg.samples),
              });
            }
          }
        }
        vad.flush();
        while (!vad.isEmpty()) {
          final seg = vad.front();
          vad.pop();
          if (seg.samples.isNotEmpty) {
            out.add({
              'start': seg.start,
              'samples': Float32List.fromList(seg.samples),
            });
          }
        }
      } finally {
        vad.free();
      }
      return out;
    });

    cancel?.throwIfCancelled();
    return [
      for (final seg in rawSegments)
        SherpaVadSegment(
          startSample: seg['start']! as int,
          samples: seg['samples']! as Float32List,
        ),
    ];
  }

  @override
  Future<List<SherpaSegmentResult>> transcribeSegments({
    required SherpaModelSpec model,
    required List<Float32List> segments,
    required int sampleRate,
    required int numThreads,
    String decodingMethod = 'greedy_search',
    int maxActivePaths = 4,
    double blankPenalty = 0.0,
    CancellationToken? cancel,
    void Function(int done, int total)? onProgress,
  }) async {
    cancel?.throwIfCancelled();
    if (segments.isEmpty) return const [];
    final threads = effectiveThreads(numThreads);
    final receivePort = ReceivePort();
    final completer = Completer<List<SherpaSegmentResult>>();
    SendPort? controlPort;
    var cancelledSent = false;

    void sendCancel() {
      if (cancelledSent) return;
      final port = controlPort;
      if (port != null) {
        cancelledSent = true;
        port.send('cancel');
      }
    }

    cancel?.addListener(sendCancel);
    final subscription = receivePort.listen((Object? message) {
      if (message == null) {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('sherpa-onnx 推理线程意外退出'),
          );
        }
        return;
      }
      if (message is! Map) return;
      switch (message['type']) {
        case 'ready':
          controlPort = message['port'] as SendPort?;
          if (cancel?.isCancelled == true) sendCancel();
        case 'progress':
          final done = message['done'] as int? ?? 0;
          final total = message['total'] as int? ?? segments.length;
          onProgress?.call(done, total);
        case 'cancelled':
          if (!completer.isCompleted) {
            completer.completeError(const TaskCancelled());
          }
        case 'error':
          if (!completer.isCompleted) {
            completer.completeError(
              StateError('${message['message'] ?? 'sherpa-onnx 推理失败'}'),
            );
          }
        case 'done':
          if (!completer.isCompleted) {
            final raw = message['results'] as List? ?? const [];
            completer.complete([
              for (final item in raw)
                if (item is Map)
                  SherpaSegmentResult(
                    text: '${item['text'] ?? ''}',
                    tokens: List<String>.from(item['tokens'] as List? ?? const []),
                    timestamps: [
                      for (final ts in (item['timestamps'] as List? ?? const []))
                        (ts as num).toDouble(),
                    ],
                  ),
            ]);
          }
      }
    });

    try {
      await Isolate.spawn<Map<String, Object>>(
        _transcribeWorker,
        {
          'replyPort': receivePort.sendPort,
          'encoderPath': model.encoderPath,
          'decoderPath': model.decoderPath,
          'joinerPath': model.joinerPath,
          'tokensPath': model.tokensPath,
          'modelType': model.modelType,
          'featureDim': model.featureDim,
          'sampleRate': sampleRate,
          'numThreads': threads,
          'decodingMethod': decodingMethod,
          'maxActivePaths': maxActivePaths,
          'blankPenalty': blankPenalty,
          'segments': segments,
        },
        onExit: receivePort.sendPort,
        errorsAreFatal: true,
      );
      return await completer.future;
    } finally {
      cancel?.removeListener(sendCancel);
      await subscription.cancel();
      receivePort.close();
    }
  }
}

Future<void> _transcribeWorker(Map<String, Object> args) async {
  final replyPort = args['replyPort']! as SendPort;
  final controlPort = ReceivePort();
  var cancelled = false;
  controlPort.listen((Object? message) {
    if (message == 'cancel') cancelled = true;
  });
  replyPort.send({'type': 'ready', 'port': controlPort.sendPort});

  sherpa.OfflineRecognizer? recognizer;
  try {
    sherpa.initBindings();
    final segments = args['segments']! as List<Float32List>;
    final sampleRate = args['sampleRate']! as int;
    recognizer = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        feat: sherpa.FeatureConfig(
          sampleRate: sampleRate,
          featureDim: args['featureDim']! as int,
        ),
        model: sherpa.OfflineModelConfig(
          transducer: sherpa.OfflineTransducerModelConfig(
            encoder: args['encoderPath']! as String,
            decoder: args['decoderPath']! as String,
            joiner: args['joinerPath']! as String,
          ),
          tokens: args['tokensPath']! as String,
          numThreads: args['numThreads']! as int,
          debug: false,
          provider: 'cpu',
          modelType: args['modelType']! as String,
        ),
        decodingMethod: args['decodingMethod']! as String,
        maxActivePaths: args['maxActivePaths']! as int,
        blankPenalty: args['blankPenalty']! as double,
      ),
    );

    final results = <Map<String, Object>>[];
    final total = segments.length;
    for (var i = 0; i < total; i++) {
      await Future<void>.delayed(Duration.zero);
      if (cancelled) {
        replyPort.send({'type': 'cancelled'});
        return;
      }
      final segSamples = segments[i];
      if (segSamples.isEmpty) {
        results.add({
          'text': '',
          'tokens': const <String>[],
          'timestamps': const <double>[],
        });
        replyPort.send({'type': 'progress', 'done': i + 1, 'total': total});
        continue;
      }
      final stream = recognizer.createStream();
      try {
        stream.acceptWaveform(samples: segSamples, sampleRate: sampleRate);
        recognizer.decode(stream);
        final res = recognizer.getResult(stream);
        results.add({
          'text': res.text,
          'tokens': res.tokens,
          'timestamps': res.timestamps,
        });
      } finally {
        stream.free();
      }
      replyPort.send({'type': 'progress', 'done': i + 1, 'total': total});
    }
    replyPort.send({'type': 'done', 'results': results});
  } catch (error) {
    replyPort.send({'type': 'error', 'message': '$error'});
  } finally {
    recognizer?.free();
    controlPort.close();
  }
}
