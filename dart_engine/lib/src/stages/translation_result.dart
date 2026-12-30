import 'dart:io';

import 'package:path/path.dart' as p;

import '../models.dart';
import '../unicode_utils.dart';

const String untranslatedReportName = '未翻译记录.txt';

String languageCode(String value) {
  final language = value.trim().toLowerCase().replaceAll('_', '-');
  if (language.startsWith('zh-')) return 'zh';
  if (language.startsWith('ja-')) return 'ja';
  return language;
}

List<Cue> mergeTranslationItems(
  List<Map<String, dynamic>> items,
  List<Cue> cues,
) {
  final out = [
    for (final c in cues)
      Cue(
        start: c.start,
        end: c.end,
        message: '',
        srcMessage: c.srcMessage.isNotEmpty ? c.srcMessage : c.message,
      ),
  ];
  final used = <int>{};
  for (var pos = 0; pos < items.length; pos++) {
    final item = items[pos];
    int? match;
    if (item.containsKey('index')) {
      final idx = item['index'];
      if (idx is! int || idx < 1 || idx > cues.length) continue;
      match = idx - 1;
    } else {
      final original = item['src_message'] ?? item['org_message'] ?? item['src_msg'];
      var candidates = [
        for (var i = 0; i < cues.length; i++)
          if (!used.contains(i)) i,
      ];
      if (original is String && original.isNotEmpty) {
        candidates = [
          for (final i in candidates)
            if (original == cues[i].message || original == cues[i].srcMessage)
              i,
        ];
      }
      if (item.containsKey('start')) {
        final start = double.tryParse('${item['start']}');
        final end = double.tryParse('${item['end'] ?? item['start']}');
        if (start == null || end == null) continue;
        candidates = [
          for (final i in candidates)
            if ((cues[i].start - start).abs() < 0.01 &&
                (cues[i].end - end).abs() < 0.01)
              i,
        ];
      }
      if ((original is String && original.isNotEmpty) ||
          item.containsKey('start')) {
        match = candidates.isNotEmpty ? candidates.first : null;
      } else if (items.length == cues.length) {
        match = pos;
      }
    }
    if (match == null || !used.add(match)) continue;
    final message = item['message'];
    if (message is String) {
      final failed =
          message.startsWith('(Failed)') || message.startsWith('(翻译失败)');
      final srcFailed =
          cues[match].message.startsWith('(Failed)') ||
          cues[match].message.startsWith('(翻译失败)');
      if (!failed || srcFailed) {
        out[match].message = message;
      }
    }
  }
  return out;
}

bool looksUntranslated(Cue source, Cue result, AppSettings settings) {
  final original = source.message;
  final translated = result.message;
  if (translated.trim().isEmpty) return true;
  final sourceLang = languageCode(settings.sourceLang);
  final targetLang = languageCode(settings.targetLang);
  if (sourceLang == targetLang) return false;
  if (sourceLang == 'ja' && isBreathText(original) && isBreathText(translated)) {
    return false;
  }
  final normOrig = original.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ').toLowerCase();
  final normTrans = translated.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ').toLowerCase();
  if (normOrig == normTrans) {
    if (sourceLang == 'ja' &&
        targetLang == 'zh' &&
        !kanaRegExp.hasMatch(original)) {
      var hasNonIdeographLetter = false;
      for (final rune in original.runes) {
        if (isLetter(rune) && !isCjkIdeograph(rune)) {
          hasNonIdeographLetter = true;
          break;
        }
      }
      if (!hasNonIdeographLetter) return false;
    }
    return hasContentChar(original);
  }
  return sourceLang == 'ja' &&
      targetLang == 'zh' &&
      kanaRegExp.hasMatch(translated);
}

class TranslationReview {
  TranslationReview({this.sourceFile = ''});

  final String sourceFile;
  final List<Map<String, dynamic>> entries = [];

  void add(int index, Cue source, Cue result, int attempts) {
    entries.add({
      'index': index,
      'start': source.start,
      'end': source.end,
      'original': source.message,
      'output': result.message,
      'attempts': attempts,
    });
  }

  String? write(String subtitlePath) {
    if (entries.isEmpty) return null;
    final subtitle = File(subtitlePath);
    final destination = File(p.join(subtitle.parent.path, untranslatedReportName));
    destination.parent.createSync(recursive: true);
    final beijing = DateTime.now().toUtc().add(const Duration(hours: 8));
    String two(int v) => v.toString().padLeft(2, '0');
    final timestamp =
        '${beijing.year}-${two(beijing.month)}-${two(beijing.day)} '
        '${two(beijing.hour)}:${two(beijing.minute)}:${two(beijing.second)}';
    final lines = <String>[
      '记录时间：$timestamp（北京时间）',
      '原文件：$sourceFile',
      '输出歌词：${subtitle.path}',
      '未翻译条目：${entries.length}',
    ];
    for (final entry in entries) {
      final start = (entry['start'] as double).toStringAsFixed(3);
      final end = (entry['end'] as double).toStringAsFixed(3);
      lines.add(
        '  第 ${entry['index']} 条，时间 ${start}s → ${end}s，'
        '补译 ${entry['attempts']} 次后仍疑似未翻译',
      );
      lines.add('    原文：${entry['original']}');
      lines.add('    输出：${entry['output']}');
    }
    final block = '${lines.join('\n')}\n\n';
    final hasContent =
        destination.existsSync() && destination.lengthSync() > 0;
    final header = hasContent ? '' : '未翻译位置记录（按处理顺序追加）\n\n';
    destination.writeAsStringSync(header + block, mode: FileMode.append);
    return destination.path;
  }
}
