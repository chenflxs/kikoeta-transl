import 'dart:io';

import 'package:path/path.dart' as p;

const Set<String> _conditionalKeys = {
  'pre_src',
  'post_src',
  'pre_dst',
  'post_dst',
  'pre_jp',
  'post_jp',
  'pre_zh',
  'post_zh',
};

const Set<String> _situationKeys = {'mono', 'diag'};

String _processEscape(String raw) => raw
    .replaceAll(r'\n', '\n')
    .replaceAll(r'\r', '\r')
    .replaceAll(r'\t', '\t');

List<String> splitDictionaryLine(String line, {bool gpt = false}) {
  var text = line.replaceAll('    ', '\t');
  if (gpt && text.contains('->')) {
    text = text.replaceAll('->', '\t').replaceAll('#', '\t');
  }
  final parts = text.replaceFirst(RegExp(r'\r?\n$'), '').split('\t');
  return gpt ? parts : [for (final part in parts) _processEscape(part)];
}

class _IfWord {
  _IfWord(String raw) {
    var word = raw;
    if (word.startsWith('>')) {
      startsWithFlag = true;
      word = word.substring(1);
    } else {
      startsWithFlag = false;
    }
    if (word.endsWith('<')) {
      endsWithFlag = true;
      word = word.substring(0, word.length - 1);
    } else {
      endsWithFlag = false;
    }
    if (word.startsWith('!')) {
      withoutFlag = true;
      word = word.substring(1);
    } else {
      withoutFlag = false;
    }
    this.word = word;
  }

  late final bool withoutFlag;
  late final bool startsWithFlag;
  late final bool endsWithFlag;
  late final String word;

  bool matches(String target) {
    bool hit;
    if (startsWithFlag && endsWithFlag) {
      hit = target == word;
    } else if (startsWithFlag) {
      hit = target.startsWith(word);
    } else if (endsWithFlag) {
      hit = target.endsWith(word);
    } else {
      hit = target.contains(word);
    }
    return withoutFlag ? !hit : hit;
  }
}

class NormalDictEntry {
  NormalDictEntry({
    required String searchWord,
    required this.replaceWord,
    this.specialKey = '',
    this.isSituation = false,
    this.isConditional = false,
    this.ifWords = const [],
    this.splitWord = '',
  }) : startsWithFlag = searchWord.startsWith('^^'),
       oneTimeFlag = searchWord.startsWith('1^'),
       searchWord = _stripPrefixes(searchWord);

  static String _stripPrefixes(String raw) {
    var word = raw;
    if (word.startsWith('^^')) word = word.substring(2);
    if (word.startsWith('1^')) word = word.substring(2);
    return word;
  }

  final String searchWord;
  final String replaceWord;
  final bool startsWithFlag;
  final bool oneTimeFlag;
  final String specialKey;
  final bool isSituation;
  final bool isConditional;
  final List<_IfWord> ifWords;
  final String splitWord;
}

class NormalDict {
  final List<NormalDictEntry> entries = [];

  void loadText(String content) {
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      if (rawLine.isEmpty ||
          rawLine.startsWith(r'\\') ||
          rawLine.startsWith('//')) {
        continue;
      }
      final sp = splitDictionaryLine(rawLine);
      if (sp.length < 2) continue;
      final isCond = _conditionalKeys.contains(sp[0]);
      final isSit = _situationKeys.contains(sp[0]);
      if ((isCond && sp.length < 4) || (isSit && sp.length < 3)) continue;

      if (isCond) {
        final condStr = sp[1];
        final splitWord = condStr.contains('[and]') ? '[and]' : '[or]';
        final words = condStr
            .split(splitWord)
            .map((w) => _IfWord(w.trim()))
            .toList();
        entries.add(
          NormalDictEntry(
            searchWord: sp[2],
            replaceWord: sp[3],
            specialKey: sp[0],
            isConditional: true,
            ifWords: words,
            splitWord: splitWord,
          ),
        );
      } else if (isSit) {
        entries.add(
          NormalDictEntry(
            searchWord: sp[1],
            replaceWord: sp[2],
            specialKey: sp[0],
            isSituation: true,
          ),
        );
      } else {
        entries.add(NormalDictEntry(searchWord: sp[0], replaceWord: sp[1]));
      }
    }
  }

  void loadFile(String filePath) {
    final file = File(filePath);
    if (!file.existsSync()) return;
    loadText(file.readAsStringSync());
  }

  void sort() {
    entries.sort((a, b) => b.searchWord.length.compareTo(a.searchWord.length));
  }

  String apply(
    String inputText, {
    String preSrc = '',
    String postSrc = '',
    String preDst = '',
    String postDst = '',
    bool isDialogue = false,
  }) {
    var text = inputText;
    for (final entry in entries) {
      if (entry.searchWord.isEmpty) continue;
      if (entry.isSituation) {
        if ((entry.specialKey == 'diag' && !isDialogue) ||
            (entry.specialKey == 'mono' && isDialogue)) {
          continue;
        }
      }
      if (entry.isConditional) {
        final target = switch (entry.specialKey) {
          'pre_src' || 'pre_jp' => preSrc,
          'post_src' || 'post_jp' => postSrc,
          'pre_dst' || 'pre_zh' => preDst,
          'post_dst' || 'post_zh' => postDst,
          _ => '',
        };
        final matched = entry.splitWord == '[and]'
            ? entry.ifWords.every((w) => w.matches(target))
            : entry.ifWords.any((w) => w.matches(target));
        if (!matched) continue;
      }
      if (entry.startsWithFlag) {
        if (text.startsWith(entry.searchWord)) {
          text = entry.replaceWord + text.substring(entry.searchWord.length);
        }
      } else if (entry.oneTimeFlag) {
        text = text.replaceFirst(entry.searchWord, entry.replaceWord);
      } else {
        text = text.replaceAll(entry.searchWord, entry.replaceWord);
      }
    }
    return text;
  }
}

class GptDictEntry {
  const GptDictEntry({
    required this.src,
    required this.dst,
    this.note = '',
  });

  final String src;
  final String dst;
  final String note;

  String formatLine() => note.isNotEmpty ? '$src->$dst #$note' : '$src->$dst';
}

class GptDict {
  final List<GptDictEntry> entries = [];

  void loadText(String content) {
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      if (rawLine.trim().isEmpty ||
          rawLine.startsWith(r'\\') ||
          rawLine.startsWith('//')) {
        continue;
      }
      final sp = splitDictionaryLine(rawLine, gpt: true);
      if (sp.length < 2) continue;
      final src = sp[0].trim();
      final dst = sp[1].trim();
      final note = sp.length >= 3 ? sp.sublist(2).join(' ').trim() : '';
      if (src.isEmpty || dst.isEmpty) continue;
      entries.add(GptDictEntry(src: src, dst: dst, note: note));
    }
  }

  void loadFile(String filePath) {
    final file = File(filePath);
    if (!file.existsSync()) return;
    loadText(file.readAsStringSync());
  }

  void sort() {
    entries.sort((a, b) => b.src.length.compareTo(a.src.length));
  }

  /// Return matching glossary entries in `src->dst #note` format for [batchText].
  String formatForBatch(String batchText) {
    if (entries.isEmpty || batchText.isEmpty) return '';
    final lines = <String>[];
    final seen = <String>{};
    for (final entry in entries) {
      if (batchText.contains(entry.src) && seen.add(entry.src)) {
        lines.add(entry.formatLine());
      }
    }
    return lines.join('\n');
  }
}

class LoadedDicts {
  const LoadedDicts({
    required this.preDict,
    required this.gptDict,
    required this.postDict,
  });

  final NormalDict preDict;
  final GptDict gptDict;
  final NormalDict postDict;
}

/// Load default dictionary files from [dictsDir] (matching GalTransl defaults)
/// plus user-provided inline dictionary content from settings.
LoadedDicts loadDictionaries({
  required String dictsDir,
  String projectPre = '',
  String projectGpt = '',
  String projectPost = '',
}) {
  final preDict = NormalDict();
  final gptDict = GptDict();
  final postDict = NormalDict();

  if (dictsDir.isNotEmpty) {
    for (final name in const ['01H字典_矫正_译前.txt', '00通用字典_译前.txt']) {
      preDict.loadFile(p.join(dictsDir, name));
    }
    gptDict.loadFile(p.join(dictsDir, 'GPT字典.txt'));
    for (final name in const ['00通用字典_符号_译后.txt', '00通用字典_译后.txt']) {
      postDict.loadFile(p.join(dictsDir, name));
    }
  }
  if (projectPre.trim().isNotEmpty) preDict.loadText(projectPre);
  if (projectGpt.trim().isNotEmpty) gptDict.loadText(projectGpt);
  if (projectPost.trim().isNotEmpty) postDict.loadText(projectPost);

  preDict.sort();
  gptDict.sort();
  postDict.sort();
  return LoadedDicts(preDict: preDict, gptDict: gptDict, postDict: postDict);
}
