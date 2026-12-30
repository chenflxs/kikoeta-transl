import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../models.dart';
import '../unicode_utils.dart';

const int _minRepeatedChars = 16;
const int _minRepetitions = 6;
const int _maxPatternChars = 4;
const int _maxRetainedRepetitions = 3;
final RegExp _mossRepeatRe = RegExp(r'(.{1,12}?)\1{7,}');

class AsrCleanupResult {
  const AsrCleanupResult({required this.cues, required this.entries});

  final List<Cue> cues;
  final List<Map<String, dynamic>> entries;
}

/// Cap long repeated punctuation/symbol runs without calling a model.
AsrCleanupResult cleanupAsrCues(
  List<Cue> cues, {
  bool mossOutput = false,
}) {
  final cleaned = <Cue>[];
  final entries = <Map<String, dynamic>>[];
  final mossReview = mossOutput ? _mossReviewIndices(cues) : const <int>{};

  for (var i = 0; i < cues.length; i++) {
    final index = i + 1;
    final cue = cues[i];
    final original = cue.message;
    final stripped = original.trim();
    final processed = _capRepeatedSymbolRuns(original);
    if (processed != original) {
      cleaned.add(
        Cue(
          start: cue.start,
          end: cue.end,
          message: processed,
          srcMessage: processed,
        ),
      );
      entries.add(
        _entry(index, cue, original, processed, 'capped_repeated_symbol_runs'),
      );
      continue;
    }

    cleaned.add(
      Cue(
        start: cue.start,
        end: cue.end,
        message: original,
        srcMessage: original,
      ),
    );
    if (_symbolCount(stripped) >= _minRepeatedChars) {
      entries.add(_entry(index, cue, original, original, 'review_only'));
    } else if (mossReview.contains(index)) {
      entries.add(
        _entry(index, cue, original, original, 'review_only_moss_repetition'),
      );
    }
  }
  return AsrCleanupResult(cues: cleaned, entries: entries);
}

Set<int> _mossReviewIndices(List<Cue> cues) {
  final review = <int>{};
  var previous = '';
  final run = <int>[];
  for (var i = 0; i < cues.length; i++) {
    final index = i + 1;
    final cue = cues[i];
    final text = cue.message.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ');
    if (_mossRepeatRe.hasMatch(text)) {
      review.add(index);
    }
    final normalized = stripNonSpeechChars(text);
    var adjacent = false;
    if (run.isNotEmpty) {
      final last = cues[i - 1];
      final gap = cue.start - last.end;
      adjacent =
          (gap >= -0.05 && gap <= 0.5) ||
          (cue.start == last.start && cue.end == last.end);
    }
    if (normalized.isNotEmpty &&
        normalized.length <= 8 &&
        normalized == previous &&
        adjacent) {
      run.add(index);
    } else {
      if (run.length >= 8) review.addAll(run);
      run
        ..clear()
        ..addAll(normalized.isNotEmpty && normalized.length <= 8 ? [index] : []);
    }
    previous = normalized;
  }
  if (run.length >= 8) review.addAll(run);
  return review;
}

String writeAsrCleanupReport(
  String subtitlePath,
  List<Map<String, dynamic>> entries,
) {
  final ext = p.extension(subtitlePath);
  final destination = File(
    ext.isNotEmpty
        ? '${subtitlePath.substring(0, subtitlePath.length - ext.length)}.asr-cleanup.json'
        : '$subtitlePath.asr-cleanup.json',
  );
  destination.parent.createSync(recursive: true);
  final payload = <String, dynamic>{
    'schema_version': 1,
    'mode': 'repeated_symbol_cap',
    'note': '超阈值的标点/符号重复串最多保留前 3 次；Moss 短语或字幕重复仅标记复核，review_only 条目保持原文和时间轴。',
    'rule': const {
      'minimum_repeated_symbols': _minRepeatedChars,
      'minimum_repetitions': _minRepetitions,
      'maximum_repeated_pattern_chars': _maxPatternChars,
      'maximum_retained_repetitions': _maxRetainedRepetitions,
    },
    'entries': entries,
  };
  const encoder = JsonEncoder.withIndent('  ');
  destination.writeAsStringSync('${encoder.convert(payload)}\n');
  return destination.path;
}

Map<String, dynamic> _entry(
  int index,
  Cue cue,
  String original,
  String processed,
  String action,
) => <String, dynamic>{
  'index': index,
  'start': cue.start.isFinite ? cue.start : null,
  'end': cue.end.isFinite ? cue.end : null,
  'action': action,
  'original': original,
  'processed': processed,
};

int _symbolCount(String text) {
  var count = 0;
  for (final rune in text.runes) {
    if (isPunctuationOrSymbol(rune)) count++;
  }
  return count;
}

String _capRepeatedSymbolRuns(String text) {
  final runes = text.runes.toList();
  final parts = StringBuffer();
  var index = 0;
  while (index < runes.length) {
    final rune = runes[index];
    if (rune == 0xFFFD || !isPunctuationOrSymbol(rune)) {
      parts.writeCharCode(rune);
      index++;
      continue;
    }
    var runEnd = index + 1;
    while (runEnd < runes.length) {
      final current = runes[runEnd];
      if (current == 0xFFFD || !isPunctuationOrSymbol(current)) break;
      runEnd++;
    }
    parts.write(_capRepeatedRun(runes.sublist(index, runEnd)));
    index = runEnd;
  }
  return parts.toString();
}

String _capRepeatedRun(List<int> run) {
  final length = run.length;
  if (length < _minRepeatedChars) return String.fromCharCodes(run);

  final bestEnd = List<int>.filled(length, 0);
  final bestWidth = List<int>.filled(length, 0);
  final maxWidth = math.min(_maxPatternChars, length ~/ _minRepetitions);

  for (var width = 1; width <= maxWidth; width++) {
    var followingMatch = 0;
    for (var start = length - 1; start >= 0; start--) {
      if (start + width < length && run[start] == run[start + width]) {
        followingMatch++;
      } else {
        followingMatch = 0;
      }
      final repetitions = 1 + followingMatch ~/ width;
      final repeatedLength = repetitions * width;
      if (repetitions < _minRepetitions || repeatedLength < _minRepeatedChars) {
        continue;
      }
      final end = start + repeatedLength;
      final previousLength = bestEnd[start] - start;
      if (repeatedLength > previousLength ||
          (repeatedLength == previousLength &&
              (bestWidth[start] == 0 || width < bestWidth[start]))) {
        bestEnd[start] = end;
        bestWidth[start] = width;
      }
    }
  }

  final out = StringBuffer();
  var cursor = 0;
  var start = 0;
  while (start < length) {
    final end = bestEnd[start];
    if (end == 0) {
      start++;
      continue;
    }
    final width = bestWidth[start];
    final repetitions = (end - start) ~/ width;
    final retained = math.min(repetitions, _maxRetainedRepetitions);
    out.write(String.fromCharCodes(run.sublist(cursor, start)));
    final motif = String.fromCharCodes(run.sublist(start, start + width));
    for (var k = 0; k < retained; k++) {
      out.write(motif);
    }
    cursor = end;
    start = end;
  }
  out.write(String.fromCharCodes(run.sublist(cursor)));
  return out.toString();
}
