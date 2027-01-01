import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:kt_engine/kt_engine.dart';
import 'package:path/path.dart' as p;

/// Cross-platform [AudioDecoder] adapter for `kt_engine`.
///
/// - `.wav` files are decoded in pure Dart on every platform.
/// - On desktop (Windows/macOS/Linux), non-WAV media falls back to FFmpeg
///   (repo `bin/ffmpeg` or `PATH`).
/// - On mobile (Android/iOS), non-WAV media delegates to the native
///   `kikoeta_transl/audio_decoder` [MethodChannel] (for MediaCodec /
///   AVAssetReader) and reports a clear error if not wired up yet.
class PlatformAudioDecoder implements AudioDecoder {
  PlatformAudioDecoder({
    this.repoRoot,
    this.ffmpegPath = '',
    this.isDesktopOverride,
  });

  final String? repoRoot;
  final String ffmpegPath;
  final bool? isDesktopOverride;

  static const MethodChannel _channel = MethodChannel(
    'kikoeta_transl/audio_decoder',
  );
  static const WavOnlyAudioDecoder _wavDecoder = WavOnlyAudioDecoder();

  static bool get isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  Future<AudioSamples> decodeTo16kMono(
    String inputPath, {
    CancellationToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final ext = p.extension(inputPath).toLowerCase();
    if (ext == '.wav') {
      return _wavDecoder.decodeTo16kMono(inputPath, cancel: cancel);
    }

    if (isDesktopOverride ?? isDesktop) {
      final ffmpeg = resolveFfmpegPath(
        repoRoot: repoRoot,
        configuredPath: ffmpegPath,
      );
      final decoder = FfmpegAudioDecoder(ffmpegPath: ffmpeg ?? 'ffmpeg');
      return decoder.decodeTo16kMono(inputPath, cancel: cancel);
    }

    try {
      final result = await _channel.invokeMethod<Object?>(
        'decodeTo16kMono',
        {'path': inputPath},
      );
      cancel?.throwIfCancelled();
      if (result is String && result.isNotEmpty) {
        try {
          return await _wavDecoder.decodeTo16kMono(result, cancel: cancel);
        } finally {
          if (result != inputPath) {
            try {
              await File(result).delete();
            } catch (_) {}
          }
        }
      }
      if (result is Map) {
        final rawSamples = result['samples'];
        final sampleRate = (result['sampleRate'] as num?)?.toInt() ?? 16000;
        if (rawSamples is Float32List) {
          return AudioSamples(samples: rawSamples, sampleRate: sampleRate);
        }
        if (rawSamples is Uint8List) {
          return decodeWavBytes(rawSamples);
        }
      }
      throw FormatException('原生音频解码器返回了无效数据（$ext）');
    } on MissingPluginException {
      throw UnsupportedError(
        '移动端当前仅支持 WAV 直读，非 WAV 音频（${ext.isEmpty ? '未知格式' : ext}）请先转为 WAV 或接入原生 MediaCodec 解码器',
      );
    }
  }

  /// Probe configured FFmpeg path, bundled repo `bin/ffmpeg`, then return `null`
  /// to let callers fall back to `PATH`.
  static String? resolveFfmpegPath({
    String? repoRoot,
    String configuredPath = '',
  }) {
    final exe = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
    final candidates = <String>[
      if (configuredPath.trim().isNotEmpty) configuredPath.trim(),
      if (repoRoot != null && repoRoot.isNotEmpty) ...[
        p.join(repoRoot, 'bin', 'ffmpeg', 'bin', exe),
        p.join(repoRoot, 'bin', 'ffmpeg', exe),
        p.join(repoRoot, 'bin', exe),
      ],
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return File(candidate).absolute.path;
    }
    return null;
  }

  static String? resolveFfprobePath({
    String? repoRoot,
    String? ffmpegPath,
  }) {
    final exe = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
    final candidates = <String>[
      if (ffmpegPath != null && ffmpegPath.isNotEmpty)
        p.join(p.dirname(ffmpegPath), exe),
      if (repoRoot != null && repoRoot.isNotEmpty) ...[
        p.join(repoRoot, 'bin', 'ffmpeg', 'bin', exe),
        p.join(repoRoot, 'bin', 'ffmpeg', exe),
        p.join(repoRoot, 'bin', exe),
      ],
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return File(candidate).absolute.path;
    }
    return null;
  }
}
