import 'dart:io';

import 'package:path/path.dart' as p;

import '../models.dart';

String languageSuffix(String language) {
  final value = language.trim().toLowerCase().replaceAll('_', '-');
  if (const {'zh', 'zh-cn', 'zh-hans', 'zh-hans-cn'}.contains(value)) {
    return '.zh';
  }
  if (const {'zh-tw', 'zh-hant', 'zh-hant-tw'}.contains(value)) {
    return '.zh-tw';
  }
  return '.${value.isNotEmpty ? value : 'target'}';
}

String resolveOutputDir(String sourcePath, AppSettings settings) {
  final dir = settings.output.directory.trim();
  if (dir.isNotEmpty) return dir;
  return p.dirname(sourcePath);
}

List<String> exportCues(
  List<Cue> cues,
  String sourcePath,
  AppSettings settings, {
  List<Cue>? srcCues,
}) {
  var stem = p.basenameWithoutExtension(sourcePath);
  if (stem.endsWith('.16k')) {
    stem = stem.substring(0, stem.length - 4);
  }
  final outputDir = Directory(resolveOutputDir(sourcePath, settings))
    ..createSync(recursive: true);
  final formats = normalizeOutputFormats(
    settings.output.formats,
    fallbackPreset: settings.output.preset,
  );
  final contentMode = normalizeContentMode(
    contentMode: settings.output.contentMode,
    preset: settings.output.preset,
    bilingual: settings.output.bilingual,
  );
  final bilingual = contentMode != 'target';
  final sourceFirst = contentMode == 'source_target';
  final lrcStyle = normalizeLrcBilingualStyle(
    settings.output.lrcBilingualStyle,
  );
  final lrcPrecision = normalizeLrcTimestampPrecision(
    settings.output.lrcTimestampPrecision,
  );
  var suffix = settings.output.suffix.trim();
  if (suffix.isNotEmpty && !suffix.startsWith('.')) {
    suffix = '.$suffix';
  }
  final outputStem = '$stem$suffix';

  final written = <String>[];
  for (final fmt in formats) {
    final dest = File(p.join(outputDir.path, '$outputStem.$fmt'));
    if (bilingual && srcCues != null && srcCues.isNotEmpty) {
      _writeBilingual(
        dest,
        srcCues,
        cues,
        fmt,
        sourceFirst: sourceFirst,
        lrcBilingualStyle: lrcStyle,
        lrcPrecision: lrcPrecision,
      );
    } else {
      _writeSingle(dest, cues, fmt, lrcPrecision: lrcPrecision);
    }
    written.add(dest.path);
  }
  return written;
}

void _writeSingle(
  File file,
  List<Cue> cues,
  String fmt, {
  int lrcPrecision = 3,
}) {
  final content = switch (fmt) {
    'lrc' => _toLrc(cues, precision: lrcPrecision),
    'vtt' => _toVtt(cues),
    'ass' => _toAss(cues),
    _ => _toSrt(cues),
  };
  file.writeAsStringSync(content);
}

void _writeBilingual(
  File file,
  List<Cue> src,
  List<Cue> dst,
  String fmt, {
  bool sourceFirst = false,
  String lrcBilingualStyle = 'same_line',
  int lrcPrecision = 3,
}) {
  final count = src.length < dst.length ? src.length : dst.length;
  final pairs = <(Cue, Cue)>[
    for (var i = 0; i < count; i++)
      sourceFirst ? (src[i], dst[i]) : (dst[i], src[i]),
  ];
  if (fmt == 'lrc' && lrcBilingualStyle == 'dual_line') {
    final lines = <String>[];
    for (var i = 0; i < count; i++) {
      final (first, second) = pairs[i];
      final ts = _lrcTime(dst[i].start, precision: lrcPrecision);
      if (first.message.trim().isNotEmpty) {
        lines.add('[$ts] ${first.message}');
      }
      if (second.message.trim().isNotEmpty) {
        lines.add('[$ts] ${second.message}');
      }
    }
    file.writeAsStringSync(lines.isEmpty ? '' : '${lines.join('\n')}\n');
    return;
  }
  if (fmt == 'ass') {
    file.writeAsStringSync(_toAssBilingual(pairs, dst));
    return;
  }
  final merged = <Cue>[
    for (var i = 0; i < count; i++)
      Cue(
        start: dst[i].start,
        end: dst[i].end,
        message: fmt == 'lrc'
            ? '${pairs[i].$1.message} ${pairs[i].$2.message}'
            : '${pairs[i].$1.message}\n${pairs[i].$2.message}',
        srcMessage: src[i].message,
      ),
  ];
  _writeSingle(file, merged, fmt, lrcPrecision: lrcPrecision);
}

String _toSrt(List<Cue> cues) {
  if (cues.isEmpty) return '';
  final blocks = [
    for (var i = 0; i < cues.length; i++)
      '${i + 1}\n${_srtTime(cues[i].start)} --> ${_srtTime(cues[i].end)}\n${cues[i].message}\n',
  ];
  return '${blocks.join('\n')}\n';
}

String _toVtt(List<Cue> cues) {
  final lines = <String>['WEBVTT', ''];
  for (final cue in cues) {
    lines
      ..add('${_vttTime(cue.start)} --> ${_vttTime(cue.end)}')
      ..add(cue.message)
      ..add('');
  }
  return lines.join('\n');
}

String _toLrc(List<Cue> cues, {int precision = 3}) {
  if (cues.isEmpty) return '';
  final lines = [
    for (final cue in cues)
      '[${_lrcTime(cue.start, precision: precision)}] ${cue.message}',
  ];
  return '${lines.join('\n')}\n';
}

const String _assHeader = '''[Script Info]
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
''';

String _assEscape(String text) => text
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .replaceAll('{', r'\{')
    .replaceAll('}', r'\}')
    .replaceAll('\n', r'\N');

String _toAss(List<Cue> cues) {
  final lines = [
    for (final cue in cues)
      'Dialogue: 0,${_assTime(cue.start)},${_assTime(cue.end)},Default,,0,0,0,,${_assEscape(cue.message)}',
  ];
  return '$_assHeader${lines.isEmpty ? '' : '${lines.join('\n')}\n'}';
}

String _toAssBilingual(List<(Cue, Cue)> pairs, List<Cue> timingCues) {
  final lines = <String>[];
  for (var i = 0; i < pairs.length; i++) {
    final (first, second) = pairs[i];
    final timing = timingCues[i];
    final firstText = first.message.trim();
    final secondText = second.message.trim();
    final String body;
    if (firstText.isNotEmpty && secondText.isNotEmpty) {
      body = '${_assEscape(first.message)}\\N{\\rSecondary}${_assEscape(second.message)}';
    } else if (firstText.isNotEmpty) {
      body = _assEscape(first.message);
    } else if (secondText.isNotEmpty) {
      body = _assEscape(second.message);
    } else {
      continue;
    }
    lines.add(
      'Dialogue: 0,${_assTime(timing.start)},${_assTime(timing.end)},Default,,0,0,0,,$body',
    );
  }
  return '$_assHeader${lines.isEmpty ? '' : '${lines.join('\n')}\n'}';
}

String _two(int v) => v.toString().padLeft(2, '0');
String _three(int v) => v.toString().padLeft(3, '0');

String _srtTime(double value) {
  final safe = value > 0 ? value : 0.0;
  final totalMs = (safe * 1000).round();
  final totalSeconds = totalMs ~/ 1000;
  final millis = totalMs % 1000;
  final hours = totalSeconds ~/ 3600;
  final rem = totalSeconds % 3600;
  final minutes = rem ~/ 60;
  final seconds = rem % 60;
  return '${_two(hours)}:${_two(minutes)}:${_two(seconds)},${_three(millis)}';
}

String _vttTime(double value) => _srtTime(value).replaceAll(',', '.');

String _lrcTime(double value, {int precision = 3}) {
  final safe = value > 0 ? value : 0.0;
  if (precision == 2) {
    final totalCs = (safe * 100).round();
    final totalSeconds = totalCs ~/ 100;
    final centis = totalCs % 100;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${_two(minutes)}:${_two(seconds)}.${_two(centis)}';
  }
  final totalMs = (safe * 1000).round();
  final totalSeconds = totalMs ~/ 1000;
  final millis = totalMs % 1000;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '${_two(minutes)}:${_two(seconds)}.${_three(millis)}';
}

String _assTime(double value) {
  final safe = value > 0 ? value : 0.0;
  final totalCs = (safe * 100).round();
  final totalSeconds = totalCs ~/ 100;
  final centis = totalCs % 100;
  final hours = totalSeconds ~/ 3600;
  final rem = totalSeconds % 3600;
  final minutes = rem ~/ 60;
  final seconds = rem % 60;
  return '$hours:${_two(minutes)}:${_two(seconds)}.${_two(centis)}';
}
