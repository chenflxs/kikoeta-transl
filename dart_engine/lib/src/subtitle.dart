import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';
import 'paths.dart';

final RegExp _lrcRegExp = RegExp(r'\[(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _srtTimeRegExp = RegExp(
  r'^\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}|\d{1,2}:\d{2}[,.]\d{1,3})\s*-->\s*'
  r'(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}|\d{1,2}:\d{2}[,.]\d{1,3})',
);
final RegExp _workIdRegExp = RegExp(r'(?:RJ|VJ|BJ)\d+', caseSensitive: false);
final RegExp _assEventsRegExp = RegExp(r'^\s*\[Events\]', multiLine: true);
final RegExp _assDialogueRegExp = RegExp(
  r'^\s*Dialogue\s*:',
  multiLine: true,
  caseSensitive: false,
);
final RegExp _htmlTagRegExp = RegExp(r'<[^>]+>');
final RegExp _braceTagRegExp = RegExp(r'\{[^}]*\}');

bool isSubtitle(String filePath) =>
    subtitleExts.contains(p.extension(filePath).toLowerCase());

List<Cue> parseSubtitle(String filePath) {
  var text = File(filePath).readAsStringSync();
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  return parseSubtitleText(text, p.extension(filePath).toLowerCase());
}

List<Cue> parseSubtitleText(String text, String suffix) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final ext = suffix.toLowerCase();
  final List<Cue> cues;
  if (ext == '.ass' || ext == '.ssa' || _looksLikeAss(normalized)) {
    cues = _parseAss(normalized);
  } else if (ext == '.lrc' || _looksLikeLrc(normalized)) {
    cues = _parseLrc(normalized);
  } else {
    cues = _parseTimedBlocks(normalized);
  }
  return _fillEnds(cues);
}

/// Stable millisecond ordering and merging without mutating input cues.
List<Cue> normalizeCueTimeline(List<Cue> cues) {
  final indexed = <(int, int, Cue)>[
    for (var i = 0; i < cues.length; i++)
      ((cues[i].start * 1000).round(), i, cues[i]),
  ];
  indexed.sort((a, b) {
    final cmp = a.$1.compareTo(b.$1);
    return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
  });

  final merged = <Cue>[];
  int? lastKey;
  for (final entry in indexed) {
    final key = entry.$1;
    final cue = entry.$3;
    final src = cue.srcMessage.isNotEmpty ? cue.srcMessage : cue.message;
    if (merged.isNotEmpty && key == lastKey) {
      final previous = merged.last;
      previous.message = '${previous.message.trimRight()} ${cue.message.trimLeft()}';
      previous.srcMessage =
          '${previous.srcMessage.trimRight()} ${src.trimLeft()}';
      if (cue.end > previous.end) previous.end = cue.end;
    } else {
      merged.add(
        Cue(
          start: cue.start,
          end: cue.end,
          message: cue.message,
          srcMessage: src,
        ),
      );
      lastKey = key;
    }
  }
  return _fillEnds(merged);
}

String extractWorkId(Iterable<String> parts) {
  var found = '';
  for (final part in parts) {
    for (final match in _workIdRegExp.allMatches(part.replaceAll('\\', '/'))) {
      found = match.group(0)!.toUpperCase();
    }
  }
  return found;
}

bool _looksLikeAss(String text) =>
    _assEventsRegExp.hasMatch(text) || _assDialogueRegExp.hasMatch(text);

bool _looksLikeLrc(String text) =>
    _lrcRegExp.hasMatch(text) && !text.contains('-->');

List<Cue> _parseTimedBlocks(String text) {
  final cues = <Cue>[];
  final body = text.replaceFirst('WEBVTT', '');
  final blocks = body.split(RegExp(r'\n\s*\n'));
  for (final block in blocks) {
    final lines = block
        .split('\n')
        .where(
          (line) =>
              line.trim().isNotEmpty && !line.trim().startsWith('NOTE'),
        )
        .toList();
    if (lines.isEmpty) continue;
    var timingIndex = -1;
    RegExpMatch? match;
    for (var i = 0; i < lines.length; i++) {
      final candidate = _srtTimeRegExp.firstMatch(lines[i]);
      if (candidate != null) {
        timingIndex = i;
        match = candidate;
        break;
      }
    }
    if (match == null) continue;
    final start = _parseClock(match.group(1)!);
    final end = _parseClock(match.group(2)!);
    final message = _cleanText(lines.sublist(timingIndex + 1).join('\n'));
    if (message.isNotEmpty) {
      cues.add(Cue(start: start, end: end, message: message));
    }
  }
  return cues;
}

List<Cue> _parseLrc(String text) {
  final cues = <Cue>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final matches = _lrcRegExp.allMatches(line).toList();
    if (matches.isEmpty) continue;
    final lastBracket = line.lastIndexOf(']');
    final message = lastBracket >= 0 ? line.substring(lastBracket + 1).trim() : '';
    if (message.isEmpty) continue;
    for (final match in matches) {
      final minutes = int.parse(match.group(1)!);
      final seconds = int.parse(match.group(2)!);
      final start = minutes * 60 + seconds + _frac(match.group(3));
      cues.add(Cue(start: start, end: start, message: message));
    }
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

List<Cue> _parseAss(String text) {
  final cues = <Cue>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (!line.toLowerCase().startsWith('dialogue:')) continue;
    final colon = line.indexOf(':');
    final fields = line.substring(colon + 1).split(',');
    if (fields.length < 10) continue;
    final start = _parseAssClock(fields[1].trim());
    final end = _parseAssClock(fields[2].trim());
    final message = _cleanText(fields.sublist(9).join(','));
    if (message.isNotEmpty) {
      cues.add(Cue(start: start, end: end, message: message));
    }
  }
  return cues;
}

List<Cue> _fillEnds(List<Cue> cues) {
  final filled = <Cue>[];
  for (var i = 0; i < cues.length; i++) {
    final cue = cues[i];
    var end = cue.end;
    if (end <= cue.start) {
      if (i + 1 < cues.length) {
        end = cues[i + 1].start > cue.start ? cues[i + 1].start : cue.start;
      } else {
        end = cue.start + 3.0;
      }
    }
    filled.add(
      Cue(
        start: cue.start,
        end: end,
        message: cue.message,
        srcMessage: cue.srcMessage.isNotEmpty ? cue.srcMessage : cue.message,
      ),
    );
  }
  return filled;
}

double _parseClock(String value) {
  final text = value.trim().replaceAll(',', '.');
  var parts = text.split(':');
  if (parts.length == 2) parts = ['0', ...parts];
  if (parts.length != 3) return 0.0;
  final hours = int.tryParse(parts[0]) ?? 0;
  final minutes = int.tryParse(parts[1]) ?? 0;
  final seconds = double.tryParse(parts[2]) ?? 0.0;
  return hours * 3600 + minutes * 60 + seconds;
}

double _parseAssClock(String value) {
  final text = value.trim().replaceAll(',', '.');
  final parts = text.split(':');
  if (parts.length != 3) return 0.0;
  final hours = int.tryParse(parts[0]) ?? 0;
  final minutes = int.tryParse(parts[1]) ?? 0;
  final seconds = double.tryParse(parts[2]) ?? 0.0;
  return hours * 3600 + minutes * 60 + seconds;
}

double _frac(String? raw) {
  if (raw == null || raw.isEmpty) return 0.0;
  if (raw.length == 1) return (int.tryParse(raw) ?? 0) / 10.0;
  if (raw.length == 2) return (int.tryParse(raw) ?? 0) / 100.0;
  return (int.tryParse(raw.substring(0, 3)) ?? 0) / 1000.0;
}

String _cleanText(String text) {
  return text
      .replaceAll(_htmlTagRegExp, '')
      .replaceAll(_braceTagRegExp, '')
      .replaceAll(r'\N', '\n')
      .replaceAll(r'\n', '\n')
      .trim();
}
