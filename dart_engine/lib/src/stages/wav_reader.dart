import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../cancellation.dart';

/// Normalized mono floating-point audio samples (`-1.0..1.0`).
class AudioSamples {
  const AudioSamples({required this.samples, required this.sampleRate});

  final Float32List samples;
  final int sampleRate;

  double get durationSeconds =>
      sampleRate <= 0 ? 0.0 : samples.length / sampleRate;
}

/// Abstract audio decoder that converts media files into 16 kHz mono PCM.
abstract interface class AudioDecoder {
  Future<AudioSamples> decodeTo16kMono(
    String inputPath, {
    CancellationToken? cancel,
  });
}

/// Pure Dart RIFF/WAV decoder supporting PCM 8/16/24/32-bit and IEEE Float32,
/// downmixing multi-channel audio to mono and linearly resampling to
/// [targetSampleRate].
AudioSamples decodeWavBytes(
  Uint8List bytes, {
  int targetSampleRate = 16000,
}) {
  if (bytes.length < 12) {
    throw const FormatException('WAV 文件过小或格式无效');
  }
  final data = ByteData.sublistView(bytes);
  final riff = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
  final wave = ascii.decode(bytes.sublist(8, 12), allowInvalid: true);
  if (riff != 'RIFF' || wave != 'WAVE') {
    throw const FormatException('仅支持标准 RIFF/WAVE 格式');
  }

  int? audioFormat;
  int? numChannels;
  int? sampleRate;
  int? bitsPerSample;
  int? dataOffset;
  int? dataLength;

  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final chunkId = ascii.decode(
      bytes.sublist(offset, offset + 4),
      allowInvalid: true,
    );
    final chunkSize = data.getUint32(offset + 4, Endian.little);
    final bodyOffset = offset + 8;
    final available = bytes.length - bodyOffset;
    if (available < 0) break;
    final safeSize = chunkSize > available ? available : chunkSize;

    if (chunkId == 'fmt ' && safeSize >= 16) {
      audioFormat = data.getUint16(bodyOffset, Endian.little);
      numChannels = data.getUint16(bodyOffset + 2, Endian.little);
      sampleRate = data.getUint32(bodyOffset + 4, Endian.little);
      bitsPerSample = data.getUint16(bodyOffset + 14, Endian.little);
      if (audioFormat == 0xFFFE && safeSize >= 40) {
        // WAVE_FORMAT_EXTENSIBLE: subFormat first 2 bytes hold actual format tag.
        audioFormat = data.getUint16(bodyOffset + 24, Endian.little);
      }
    } else if (chunkId == 'data') {
      dataOffset = bodyOffset;
      dataLength = safeSize;
    }

    offset = bodyOffset + chunkSize + (chunkSize.isOdd ? 1 : 0);
  }

  if (audioFormat == null ||
      numChannels == null ||
      sampleRate == null ||
      bitsPerSample == null ||
      dataOffset == null ||
      dataLength == null) {
    throw const FormatException('WAV 文件缺少 fmt 或 data 数据块');
  }
  if (numChannels <= 0 || sampleRate <= 0) {
    throw const FormatException('WAV 文件声道数或采样率无效');
  }
  if (audioFormat != 1 && audioFormat != 3) {
    throw FormatException('暂不支持的 WAV 编码格式（format=$audioFormat）');
  }
  final bytesPerSample = bitsPerSample ~/ 8;
  final supported =
      (audioFormat == 1 &&
          (bitsPerSample == 8 ||
              bitsPerSample == 16 ||
              bitsPerSample == 24 ||
              bitsPerSample == 32)) ||
      (audioFormat == 3 && bitsPerSample == 32);
  if (!supported || bytesPerSample <= 0) {
    throw FormatException('暂不支持的 WAV 位深（format=$audioFormat, bits=$bitsPerSample）');
  }

  final frameSize = numChannels * bytesPerSample;
  final frameCount = dataLength ~/ frameSize;
  final mono = Float32List(frameCount);

  for (var frame = 0; frame < frameCount; frame++) {
    final frameStart = dataOffset + frame * frameSize;
    var sum = 0.0;
    for (var ch = 0; ch < numChannels; ch++) {
      final sampleOffset = frameStart + ch * bytesPerSample;
      final double value;
      if (audioFormat == 3) {
        value = data.getFloat32(sampleOffset, Endian.little);
      } else if (bitsPerSample == 8) {
        value = (bytes[sampleOffset] - 128) / 128.0;
      } else if (bitsPerSample == 16) {
        value = data.getInt16(sampleOffset, Endian.little) / 32768.0;
      } else if (bitsPerSample == 24) {
        var v =
            bytes[sampleOffset] |
            (bytes[sampleOffset + 1] << 8) |
            (bytes[sampleOffset + 2] << 16);
        if ((v & 0x800000) != 0) v -= 0x1000000;
        value = v / 8388608.0;
      } else {
        value = data.getInt32(sampleOffset, Endian.little) / 2147483648.0;
      }
      sum += value;
    }
    mono[frame] = (sum / numChannels).clamp(-1.0, 1.0);
  }

  if (targetSampleRate <= 0 || sampleRate == targetSampleRate) {
    return AudioSamples(samples: mono, sampleRate: sampleRate);
  }
  return AudioSamples(
    samples: resampleLinear(mono, sampleRate, targetSampleRate),
    sampleRate: targetSampleRate,
  );
}

/// Linear resampler suitable for converting arbitrary WAV sample rates to 16 kHz.
Float32List resampleLinear(
  Float32List input,
  int fromRate,
  int toRate,
) {
  if (input.isEmpty || fromRate == toRate || fromRate <= 0 || toRate <= 0) {
    return input;
  }
  final outLength = math.max(1, (input.length * toRate / fromRate).round());
  final output = Float32List(outLength);
  final ratio = fromRate / toRate;
  for (var i = 0; i < outLength; i++) {
    final pos = i * ratio;
    final left = pos.floor();
    final right = math.min(left + 1, input.length - 1);
    final frac = pos - left;
    output[i] = input[left] * (1.0 - frac) + input[right] * frac;
  }
  return output;
}

/// Apply edge fade-in/out and prepend/append silence padding (required by
/// Kanaria v1.0: 320 ms silence + 10 ms fade on both ends).
Float32List padAndFadeSamples(
  Float32List samples, {
  int sampleRate = 16000,
  int padMs = 320,
  int fadeMs = 10,
}) {
  final padSamples = math.max(0, (sampleRate * padMs / 1000.0).round());
  final fadeSamples = math.max(0, (sampleRate * fadeMs / 1000.0).round());
  final out = Float32List(samples.length + padSamples * 2);
  if (samples.isEmpty) return out;
  out.setRange(padSamples, padSamples + samples.length, samples);
  final appliedFade = math.min(fadeSamples, samples.length ~/ 2);
  if (appliedFade > 0) {
    for (var i = 0; i < appliedFade; i++) {
      final gain = (i + 1) / appliedFade;
      out[padSamples + i] *= gain;
      out[padSamples + samples.length - 1 - i] *= gain;
    }
  }
  return out;
}

/// Expand VAD speech chunks using real surrounding audio without overlapping
/// neighboring chunks (ported from `engine/kt/stages/asr_sherpa.py`).
List<AudioChunk> expandVadChunks(
  Float32List fullSamples,
  List<AudioChunk> chunks, {
  int sampleRate = 16000,
  int prePadMs = 200,
  int postPadMs = 150,
}) {
  final totalLen = fullSamples.length;
  if (chunks.isEmpty || totalLen == 0) return const [];
  final int preN = math.max(0, (sampleRate * prePadMs / 1000.0).round());
  final int postN = math.max(0, (sampleRate * postPadMs / 1000.0).round());
  final padded = <AudioChunk>[];
  var prevEnd = 0;
  final count = chunks.length;
  for (var i = 0; i < count; i++) {
    final chunk = chunks[i];
    final safeSt = chunk.startSample.clamp(0, totalLen).toInt();
    final safeEn = (chunk.startSample + chunk.samples.length)
        .clamp(safeSt, totalLen)
        .toInt();
    if (safeEn <= safeSt) continue;
    final int nextSt = i + 1 < count
        ? math.max<int>(
            safeEn,
            chunks[i + 1].startSample.clamp(0, totalLen).toInt(),
          )
        : totalLen;
    final int gapBefore = math.max<int>(0, safeSt - prevEnd);
    final int gapAfter = math.max<int>(0, nextSt - safeEn);
    // Never consume more than the gap after the previous padded end;
    // leave at least half of the following gap for the next segment's onset.
    final int newSt = safeSt - math.min<int>(preN, gapBefore);
    final int newEn =
        safeEn + math.min<int>(postN, i + 1 < count ? gapAfter ~/ 2 : gapAfter);
    if (newEn > newSt) {
      padded.add(
        AudioChunk(
          startSample: newSt,
          samples: Float32List.sublistView(fullSamples, newSt, newEn),
        ),
      );
      prevEnd = newEn;
    }
  }
  return padded;
}

/// Peak-normalize audio samples to [targetPeak] (default `0.95` for Kanaria).
Float32List peakNormalizeSamples(
  Float32List samples, {
  double targetPeak = 0.95,
}) {
  if (samples.isEmpty || targetPeak <= 0) return samples;
  var maxAbs = 0.0;
  for (var i = 0; i < samples.length; i++) {
    final v = samples[i].abs();
    if (v > maxAbs) maxAbs = v;
  }
  if (maxAbs <= 1e-6) return samples;
  final gain = targetPeak / maxAbs;
  final out = Float32List(samples.length);
  for (var i = 0; i < samples.length; i++) {
    out[i] = (samples[i] * gain).clamp(-1.0, 1.0);
  }
  return out;
}

/// A slice of audio with its original starting sample offset.
class AudioChunk {
  const AudioChunk({required this.startSample, required this.samples});

  final int startSample;
  final Float32List samples;
}

/// Split long audio at quiet points inside the trailing search window so every
/// emitted chunk stays within [maxSeconds].
List<AudioChunk> splitQuietPoints(
  Float32List samples, {
  int sampleRate = 16000,
  double maxSeconds = 30.0,
  double searchWindowSeconds = 3.0,
  int baseOffsetSample = 0,
}) {
  final maxLen = math.max(sampleRate, (maxSeconds * sampleRate).round());
  if (samples.length <= maxLen) {
    return [AudioChunk(startSample: baseOffsetSample, samples: samples)];
  }
  final searchLen = math.max(
    1,
    math.min(maxLen ~/ 2, (searchWindowSeconds * sampleRate).round()),
  );
  final frameSize = math.max(160, (sampleRate * 0.05).round()); // 50 ms window

  final chunks = <AudioChunk>[];
  var cursor = 0;
  while (cursor < samples.length) {
    final remaining = samples.length - cursor;
    if (remaining <= maxLen) {
      chunks.add(
        AudioChunk(
          startSample: baseOffsetSample + cursor,
          samples: Float32List.sublistView(samples, cursor),
        ),
      );
      break;
    }
    final searchEnd = cursor + maxLen;
    final searchStart = math.max(cursor + frameSize, searchEnd - searchLen);
    var bestCut = searchEnd;
    var bestEnergy = double.infinity;

    for (var pos = searchStart; pos + frameSize <= searchEnd; pos += frameSize) {
      var energy = 0.0;
      for (var i = pos; i < pos + frameSize; i++) {
        final s = samples[i];
        energy += s * s;
      }
      if (energy < bestEnergy) {
        bestEnergy = energy;
        bestCut = pos + frameSize ~/ 2;
      }
    }
    if (bestCut <= cursor) bestCut = searchEnd;
    chunks.add(
      AudioChunk(
        startSample: baseOffsetSample + cursor,
        samples: Float32List.sublistView(samples, cursor, bestCut),
      ),
    );
    cursor = bestCut;
  }
  return chunks;
}

/// Pure Dart decoder that handles `.wav` files directly.
class WavOnlyAudioDecoder implements AudioDecoder {
  const WavOnlyAudioDecoder();

  @override
  Future<AudioSamples> decodeTo16kMono(
    String inputPath, {
    CancellationToken? cancel,
  }) async {
    throwIfCancelled(cancel);
    final ext = p.extension(inputPath).toLowerCase();
    if (ext != '.wav') {
      throw UnsupportedError('纯 Dart 解码器仅支持 .wav 文件，当前格式为 $ext');
    }
    final bytes = await File(inputPath).readAsBytes();
    throwIfCancelled(cancel);
    return decodeWavBytes(bytes, targetSampleRate: 16000);
  }
}

/// Desktop/CLI audio decoder that decodes `.wav` directly and uses `ffmpeg`
/// for all other media containers.
class FfmpegAudioDecoder implements AudioDecoder {
  const FfmpegAudioDecoder({this.ffmpegPath = 'ffmpeg', this.tempDir});

  final String ffmpegPath;
  final String? tempDir;

  @override
  Future<AudioSamples> decodeTo16kMono(
    String inputPath, {
    CancellationToken? cancel,
  }) async {
    throwIfCancelled(cancel);
    if (p.extension(inputPath).toLowerCase() == '.wav') {
      final bytes = await File(inputPath).readAsBytes();
      throwIfCancelled(cancel);
      return decodeWavBytes(bytes, targetSampleRate: 16000);
    }
    final targetDir = tempDir != null && tempDir!.isNotEmpty
        ? Directory(tempDir!)
        : Directory.systemTemp;
    if (!targetDir.existsSync()) {
      await targetDir.create(recursive: true);
    }
    final stem = p.basenameWithoutExtension(inputPath);
    final outFile = File(
      p.join(
        targetDir.path,
        'kt_dec_${DateTime.now().microsecondsSinceEpoch}_$stem.16k.wav',
      ),
    );
    final exe = ffmpegPath.trim().isNotEmpty ? ffmpegPath.trim() : 'ffmpeg';
    final process = await Process.start(
      exe,
      [
        '-hide_banner',
        '-y',
        '-i',
        inputPath,
        '-acodec',
        'pcm_s16le',
        '-ac',
        '1',
        '-ar',
        '16000',
        outFile.path,
      ],
    );
    void killProcess() {
      try {
        process.kill();
      } catch (_) {}
    }

    cancel?.addListener(killProcess);
    final stderrFuture = process.stderr.transform(utf8.decoder).join();
    final stdoutFuture = process.stdout.drain<void>();
    try {
      final exitCode = await process.exitCode;
      await stdoutFuture;
      final stderrText = await stderrFuture;
      throwIfCancelled(cancel);
      if (exitCode != 0 || !outFile.existsSync()) {
        throw StateError(
          'ffmpeg 转码失败：${stderrText.trim().isEmpty ? exitCode : stderrText.trim()}',
        );
      }
      final bytes = await outFile.readAsBytes();
      return decodeWavBytes(bytes, targetSampleRate: 16000);
    } finally {
      cancel?.removeListener(killProcess);
      try {
        if (outFile.existsSync()) outFile.deleteSync();
      } catch (_) {}
    }
  }
}
