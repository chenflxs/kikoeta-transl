import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models.dart';
import '../unicode_utils.dart';

final RegExp _jsonFence = RegExp(
  r'(`{3,}|~{3,})[ \t]*(?:json)?[ \t]*\n',
  caseSensitive: false,
);
final RegExp _zhFuncRe = RegExp(
  r'[的了是在我你这那吗吧啊呢么怎为因所她他们没会要就都还把被给很太真哦呢嘛]',
);
final RegExp _markerRe = RegExp(
  r'(?:[〔【\[](?:聞き取り不明|听不清|聽不清|听写待核)[〕】\]]|(?:^|\s)(?:注：|原文：|修改为：))',
);
final RegExp _timestampRe = RegExp(
  r'(?:-->|\[\d{1,2}:\d{2}(?:[.:]\d{1,3})?\])',
);
final RegExp _lrcLineRe = RegExp(r'^\s*\[[^\]\r\n]+\] ([^\r\n]+)$');
final RegExp _oneLineRe = RegExp(r'^\s*1\s*$', multiLine: true);

class CorrectionDecision {
  CorrectionDecision(
    this.text, {
    this.needsReview = false,
    this.reason = '',
    this.assessed = false,
  });

  String text;
  bool needsReview;
  String reason;
  bool assessed;
}

Object? _decodeJsonArray(
  String normalized,
  String jsonText,
  bool fencePresent,
) {
  try {
    return jsonDecode(jsonText);
  } on FormatException {
    if (!fencePresent) {
      final start = normalized.indexOf('[');
      final end = normalized.lastIndexOf(']');
      if (start != -1 && end > start) {
        return jsonDecode(normalized.substring(start, end + 1));
      }
    }
    rethrow;
  }
}

List<CorrectionDecision> parseCorrectionResponse(
  String text,
  List<Cue> source, {
  int startIndex = 1,
  bool recoverEmptyText = true,
}) {
  var normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (normalized.startsWith('\uFEFF')) {
    normalized = normalized.substring(1).trimLeft();
  }
  if (normalized.isEmpty) {
    throw StateError('矫正模型返回空内容');
  }
  final fence = _jsonFence.matchAsPrefix(normalized);
  var jsonText = normalized;
  if (fence != null) {
    jsonText = normalized.substring(fence.end);
    final lastNewline = jsonText.lastIndexOf('\n');
    if (lastNewline != -1) {
      final beforeClosing = jsonText.substring(0, lastNewline);
      final lastLine = jsonText.substring(lastNewline + 1).trim();
      final marker = fence.group(1)!;
      final markerChar = marker[0];
      if (lastLine.startsWith(marker) &&
          lastLine.replaceAll(markerChar, '').isEmpty) {
        jsonText = beforeClosing;
      }
    }
  }

  var decisions = <CorrectionDecision>[];
  Object? payload;
  var parsedJson = false;
  try {
    payload = _decodeJsonArray(normalized, jsonText, fence != null);
    parsedJson = true;
  } on FormatException catch (exc) {
    if (fence != null) {
      throw StateError('矫正模型返回了无效 JSON：${exc.message}');
    }
    decisions = [
      for (final message in _legacyMessages(normalized, source, startIndex))
        CorrectionDecision(message),
    ];
  }

  if (parsedJson) {
    if (payload is! List || payload.length != source.length) {
      throw StateError('矫正模型改变了字幕条目数');
    }
    decisions = [];
    for (final item in payload) {
      if (item is String) {
        decisions.add(CorrectionDecision(item));
      } else if (item is Map &&
          item['text'] is String &&
          item['needs_review'] is bool &&
          (item['reason'] == null || item['reason'] is String)) {
        decisions.add(
          CorrectionDecision(
            item['text'] as String,
            needsReview: item['needs_review'] as bool,
            reason: (item['reason'] as String?) ?? '',
            assessed: true,
          ),
        );
      } else {
        throw StateError('矫正模型输出了无效的字幕条目或复核字段');
      }
    }
  }

  for (var i = 0; i < source.length; i++) {
    final cue = source[i];
    final decision = decisions[i];
    if (decision.text.trim().isEmpty) {
      if (!recoverEmptyText || cue.message.trim().isEmpty) {
        throw StateError('矫正模型输出了空字幕文本');
      }
      decision.text = cue.message;
      decision.needsReview = true;
      decision.reason = '模型返回空正文，保留原文待回听';
    } else if (decision.text != cue.message) {
      final rejection = _validateCandidateChange(cue.message, decision.text);
      if (rejection != null) {
        decision.text = cue.message;
        decision.needsReview = true;
        decision.reason = rejection;
      } else if (decision.assessed && decision.reason.trim().isEmpty) {
        decision.reason = '模型已修正';
      }
    }
    if (decision.needsReview && decision.reason.trim().isEmpty) {
      decision.reason = '模型标记需复核';
    }
    if (decision.text.contains('\uFFFD') || _markerRe.hasMatch(decision.text)) {
      decision.needsReview = true;
      if (decision.reason.isEmpty) {
        decision.reason = '仍含损坏字符或听不清标记，需回听确认';
      }
    }
  }
  return decisions;
}

String? _validateCandidateChange(String source, String candidate) {
  if (_countChar(source, '\n') != _countChar(candidate, '\n')) {
    return '候选修改了换行结构，未采用，需复核';
  }
  final (srcStripped, removedNoise) = _stripRepeatedSymbolNoise(source);
  final (candStripped, _) = _stripRepeatedSymbolNoise(candidate);
  if (isNonverbalText(source)) {
    if (!(removedNoise && candStripped.trim() == srcStripped.trim())) {
      return '候选改写了纯气声或语气词，未采用，需回听';
    }
  }
  if (_timestampRe.hasMatch(candidate) ||
      candidate.contains('```') ||
      _markerRe.hasMatch(candidate)) {
    return '候选包含时间戳、代码块或注释标记，未采用，需复核';
  }
  if (kanaRegExp.hasMatch(source) &&
      source.trim().length >= 8 &&
      !kanaRegExp.hasMatch(candidate) &&
      _zhFuncRe.hasMatch(candidate)) {
    return '候选疑似将日语原文翻译成中文，未采用，需复核';
  }
  final srcLen = srcStripped.trim().length;
  final candLen = candStripped.trim().length;
  if (candLen > (srcLen * 2.2 + 8 > 24 ? srcLen * 2.2 + 8 : 24)) {
    return '候选长度异常膨胀，未采用，需复核';
  }
  if (!removedNoise && candLen < (srcLen * 0.35 - 4 > 1 ? srcLen * 0.35 - 4 : 1)) {
    return '候选大幅截断原文，未采用，需复核';
  }
  return null;
}

int _countChar(String text, String ch) {
  var count = 0;
  for (var i = 0; i < text.length; i++) {
    if (text[i] == ch) count++;
  }
  return count;
}

(String, bool) _stripRepeatedSymbolNoise(String text) {
  final runes = text.runes.toList();
  final output = StringBuffer();
  var removedNoise = false;
  var index = 0;
  while (index < runes.length) {
    final rune = runes[index];
    if (rune == 0xFFFD || !isPunctuationOrSymbol(rune)) {
      output.writeCharCode(rune);
      index++;
      continue;
    }
    var end = index;
    final run = <int>[];
    final compact = <int>[];
    while (end < runes.length) {
      final current = runes[end];
      if (current == 0x20 || current == 0x09) {
        run.add(current);
        end++;
      } else if (current != 0xFFFD && isPunctuationOrSymbol(current)) {
        run.add(current);
        compact.add(current);
        end++;
      } else {
        break;
      }
    }
    if (_isRepeatedSymbolPattern(compact)) {
      for (final ch in run) {
        if (ch == 0x20 || ch == 0x09) output.writeCharCode(ch);
      }
      removedNoise = true;
    } else {
      output.write(String.fromCharCodes(run));
    }
    index = end;
  }
  return (output.toString(), removedNoise);
}

bool _isRepeatedSymbolPattern(List<int> run) {
  if (run.length < 16) return false;
  for (var width = 1; width <= 4; width++) {
    if (run.length % width != 0) continue;
    final repetitions = run.length ~/ width;
    if (repetitions < 6) continue;
    var matches = true;
    for (var i = width; i < run.length; i++) {
      if (run[i] != run[i % width]) {
        matches = false;
        break;
      }
    }
    if (matches) return true;
  }
  return false;
}

double? _reviewTime(double value) => value.isFinite ? value : null;

List<String> _legacyMessages(String text, List<Cue> source, int startIndex) {
  final lines = text.split('\n');
  final matches = [for (final line in lines) _lrcLineRe.firstMatch(line)];
  if (lines.length == source.length && matches.every((m) => m != null)) {
    return [for (final m in matches) m!.group(1)!];
  }
  final blocks = text.split(RegExp(r'\n[ \t]*\n'));
  if (blocks.length != source.length) {
    if (!_oneLineRe.hasMatch(text)) {
      final flat = text.split(RegExp(r'\s+')).join(' ');
      final preview = flat.length > 300 ? flat.substring(0, 300) : flat;
      throw StateError('矫正模型返回了非字幕内容：$preview');
    }
    throw StateError('矫正模型改变了字幕条目数');
  }
  final messages = <String>[];
  for (var i = 0; i < blocks.length; i++) {
    final blockLines = blocks[i].split('\n');
    if (blockLines.length < 3 || blockLines[0].trim() != '${startIndex + i}') {
      throw StateError('矫正模型改变了字幕序号或格式');
    }
    if (!blockLines[1].contains('-->')) {
      throw StateError('矫正模型改变了字幕结构');
    }
    messages.add(blockLines.sublist(2).join('\n'));
  }
  return messages;
}

class CorrectionReview {
  CorrectionReview({this.sourceFile = ''});

  final String sourceFile;
  String model = '';
  int inputCount = 0;
  int outputCount = 0;
  int changedCount = 0;
  int reviewCount = 0;
  int unassessedCount = 0;
  final List<Map<String, dynamic>> entries = [];
  final List<Map<String, dynamic>> timingNotes = [];

  void prepare(List<Cue> original, List<Cue> normalized, String modelName) {
    model = modelName;
    inputCount = original.length;
    outputCount = normalized.length;
    changedCount = 0;
    reviewCount = 0;
    unassessedCount = 0;
    entries.clear();
    timingNotes.clear();
    for (var i = 0; i < original.length; i++) {
      final cue = original[i];
      String? issue;
      if (!(cue.start.isFinite && cue.end.isFinite)) {
        issue = '时间值不是有限数';
      } else if (cue.start < 0 || cue.end <= cue.start) {
        issue = '原始起止时间无效，本地补全不等于音频对齐';
      }
      if (issue != null) {
        timingNotes.add({
          'index': i + 1,
          'index_scope': 'input',
          'start': _reviewTime(cue.start),
          'end': _reviewTime(cue.end),
          'issue': issue,
        });
      }
    }
    for (var i = 0; i + 1 < normalized.length; i++) {
      final cue = normalized[i];
      final next = normalized[i + 1];
      if (cue.end > next.start) {
        timingNotes.add({
          'index': i + 1,
          'index_scope': 'normalized',
          'start': _reviewTime(cue.start),
          'end': _reviewTime(cue.end),
          'issue': '与下一条字幕重叠，需回听对齐；文字矫正未裁剪时间',
        });
      }
    }
  }

  void add(
    List<Cue> source,
    List<CorrectionDecision> decisions,
    int offset,
  ) {
    for (var i = 0; i < source.length; i++) {
      final cue = source[i];
      final decision = decisions[i];
      final changed = decision.text != cue.message;
      if (changed) changedCount++;
      if (decision.needsReview) reviewCount++;
      if (!decision.assessed) unassessedCount++;
      if (changed || decision.needsReview) {
        entries.add({
          'index': offset + i + 1,
          'start': _reviewTime(cue.start),
          'end': _reviewTime(cue.end),
          'original': cue.message,
          'corrected': decision.text,
          'changed': changed,
          'needs_review': decision.needsReview,
          'reason': decision.reason,
          'review_assessed': decision.assessed,
        });
      }
    }
  }

  String write(String subtitlePath) {
    final ext = p.extension(subtitlePath);
    final destination = File(
      ext.isNotEmpty
          ? '${subtitlePath.substring(0, subtitlePath.length - ext.length)}.correction.json'
          : '$subtitlePath.correction.json',
    );
    destination.parent.createSync(recursive: true);
    final payload = <String, dynamic>{
      'schema_version': 1,
      'source_file': sourceFile,
      'model': model,
      'mode': 'text_only',
      'note': '未向矫正模型发送音频；文字矫正和本地时间整理不代表音频复校。',
      'input_cue_count': inputCount,
      'output_cue_count': outputCount,
      'changed_cue_count': changedCount,
      'review_cue_count': reviewCount,
      'unassessed_cue_count': unassessedCount,
      'unassessed_note': '旧格式响应未提供复核判断，未修改不代表已经确认正确。',
      'entries': entries,
      'timing_notes': timingNotes,
    };
    const encoder = JsonEncoder.withIndent('  ');
    destination.writeAsStringSync('${encoder.convert(payload)}\n');
    return destination.path;
  }
}
