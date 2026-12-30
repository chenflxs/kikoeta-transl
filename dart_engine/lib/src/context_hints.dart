import 'dart:io';

import 'package:path/path.dart' as p;

import 'paths.dart';

const Set<String> _genericDirNames = {
  'mp3',
  'wav',
  'flac',
  'aac',
  'ogg',
  'opus',
  'm4a',
  'audio',
  'voice',
  'sound',
  '本編',
  '本編データ',
  '本编',
  '本编数据',
  '音声',
  '音声データ',
  '特典',
  'おまけ',
  'work',
  'works',
  'temp',
  'tmp',
  'output',
  'outputs',
  'gt',
  'reports',
  'no lrc',
  'nolrc',
  'lrc',
  'srt',
  'subtitle',
  'subtitles',
  'lyrics',
  'test',
  'tests',
  'music',
  '123',
  'kikoeta',
  'kikoeta-transl',
  'downloads',
  'desktop',
  'data',
  'cli',
  'remote',
  'uploads',
  'upload',
};

final RegExp _uploadPrefixRe = RegExp(r'^(?:\d{3,4}_)+');
final RegExp _trackNumPrefixRe = RegExp(
  r'^(?:track\s*)?\d{1,3}(?:[.\-_、\s]+)',
  caseSensitive: false,
);
final RegExp _genericTrackStemRe = RegExp(
  r'^(?:track|tr|audio|input|output|voice|cd)?\d*$',
  caseSensitive: false,
);
final RegExp _rjCodeRe = RegExp(r'^(?:RJ|VJ|BJ)\d+$', caseSensitive: false);
final RegExp _controlWsRe = RegExp(r'[\r\n\t\x00-\x1f\x7f]+');
final RegExp _hexJobIdRe = RegExp(r'^[0-9a-f]{12}$');
final RegExp _tokenSplitRe = RegExp(r'[、,，;；/\t]+');

String _cleanTitle(String raw, {bool stripTrackNum = true}) {
  var text = raw.replaceAll(_controlWsRe, ' ').trim();
  if (text.isEmpty) return '';
  if (text.toLowerCase().endsWith('.16k')) {
    text = text.substring(0, text.length - 4);
  }
  text = text.replaceFirst(_uploadPrefixRe, '').trim();
  if (stripTrackNum) {
    final stripped = text.replaceFirst(_trackNumPrefixRe, '').trim();
    if (stripped.isNotEmpty) text = stripped;
  }
  return text.replaceFirst(RegExp(r'^[ _\-.]+'), '').replaceFirst(RegExp(r'[ _\-.]+$'), '');
}

bool _isGenericDir(Directory folder) {
  final name = p.basename(folder.path).trim();
  if (name.isEmpty) return true;
  final lower = name.toLowerCase();
  if (_genericDirNames.contains(lower)) return true;
  final cleaned = _cleanTitle(name).toLowerCase();
  if (cleaned.isEmpty || _genericDirNames.contains(cleaned)) return true;
  if (_genericTrackStemRe.hasMatch(cleaned)) return true;
  if (_hexJobIdRe.hasMatch(lower) || lower.startsWith('kt_')) return true;
  return false;
}

bool _isTempOrWorkDir(Directory folder, {String? workDir}) {
  final name = p.basename(folder.path).toLowerCase();
  if (name.startsWith('kt_') || name.startsWith('tmp')) return true;
  final normFolder = p.normalize(folder.absolute.path);
  final tempRoot = p.normalize(Directory.systemTemp.absolute.path);
  if (p.equals(normFolder, tempRoot) || p.isWithin(tempRoot, normFolder)) {
    return true;
  }
  if (workDir != null && workDir.isNotEmpty) {
    final workRoot = p.normalize(Directory(workDir).absolute.path);
    if (p.equals(normFolder, workRoot) || p.isWithin(workRoot, normFolder)) {
      return true;
    }
  }
  return false;
}

class MediaMetadata {
  const MediaMetadata({
    required this.workTitle,
    required this.trackTitle,
    required this.siblingTitles,
  });

  final String workTitle;
  final String trackTitle;
  final List<String> siblingTitles;
}

MediaMetadata extractMediaMetadata(
  String filePath, {
  Iterable<String> siblingPaths = const [],
  String? workDir,
}) {
  final target = File(filePath);
  final trackTitle = _cleanTitle(p.basenameWithoutExtension(target.path));
  var workTitle = '';
  final parent = target.parent;
  final ancestors = [parent, parent.parent, parent.parent.parent];
  for (final folder in ancestors) {
    final name = p.basename(folder.path);
    if (name.isEmpty || folder.path == folder.parent.path) continue;
    if (_isTempOrWorkDir(folder, workDir: workDir)) break;
    if (_isGenericDir(folder)) continue;
    final candidate = _cleanTitle(name);
    if (candidate.isNotEmpty && candidate != trackTitle) {
      workTitle = candidate;
      break;
    }
  }

  final siblingTitles = <String>[];
  final seen = <String>{if (trackTitle.isNotEmpty) trackTitle};
  var rawSiblings = siblingPaths
      .where((item) => item.trim().isNotEmpty)
      .toList();
  if (rawSiblings.isEmpty) {
    try {
      if (parent.existsSync() && !_isTempOrWorkDir(parent, workDir: workDir)) {
        final entries = parent
            .listSync()
            .whereType<File>()
            .where(
              (f) => mediaExts.contains(p.extension(f.path).toLowerCase()),
            )
            .toList()
          ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
        rawSiblings = [for (final f in entries) f.path];
      }
    } catch (_) {}
  }

  for (final item in rawSiblings) {
    final title = _cleanTitle(p.basenameWithoutExtension(item));
    if (title.isEmpty || !seen.add(title)) continue;
    siblingTitles.add(title);
    if (siblingTitles.length >= 12) break;
  }

  return MediaMetadata(
    workTitle: workTitle,
    trackTitle: trackTitle,
    siblingTitles: siblingTitles,
  );
}

String buildAsrContextHint(
  String filePath, {
  String additionalContext = '',
  Iterable<String> siblingPaths = const [],
  int maxChars = 80,
}) {
  if (additionalContext.trim().isEmpty) return '';
  final candidates = <String>[];
  final seen = <String>{};

  void addPiece(String raw) {
    final cleaned = raw
        .replaceAll(_controlWsRe, ' ')
        .replaceFirst(RegExp(r'^[ 、,，;；]+'), '')
        .replaceFirst(RegExp(r'[ 、,，;；]+$'), '');
    if (cleaned.isEmpty || _rjCodeRe.hasMatch(cleaned) || !seen.add(cleaned)) {
      return;
    }
    candidates.add(cleaned);
  }

  for (final line in additionalContext.split(RegExp(r'\r?\n'))) {
    final cleanLine = line.replaceAll(_controlWsRe, ' ').trim();
    if (cleanLine.isEmpty ||
        (cleanLine.startsWith('[') && cleanLine.endsWith(']'))) {
      continue;
    }
    for (final token in cleanLine.split(_tokenSplitRe)) {
      final item = token.trim();
      if (item.isNotEmpty && item.length <= 24) addPiece(item);
    }
    if (candidates.join('、').length >= maxChars) break;
  }

  if (candidates.isEmpty) return '';
  final chosen = <String>[];
  var total = 0;
  for (final item in candidates) {
    final sep = chosen.isEmpty ? 0 : 1;
    if (total + sep + item.length <= maxChars) {
      chosen.add(item);
      total += sep + item.length;
    } else if (chosen.isEmpty) {
      chosen.add(item.substring(0, maxChars).trimRight());
      break;
    }
  }
  return chosen.join('、');
}

String buildCorrectionReferenceContext(
  String filePath, {
  String additionalContext = '',
  Iterable<String> siblingPaths = const [],
  String? workDir,
}) {
  final sections = <String>[];
  final meta = extractMediaMetadata(
    filePath,
    siblingPaths: siblingPaths,
    workDir: workDir,
  );
  final metaLines = <String>[];
  if (meta.workTitle.isNotEmpty) {
    metaLines.add('- 作品/目录名：${meta.workTitle}');
  }
  if (meta.trackTitle.isNotEmpty) {
    metaLines.add('- 当前音轨名：${meta.trackTitle}');
  }
  if (meta.siblingTitles.isNotEmpty) {
    metaLines.add('- 同作品其他音轨：${meta.siblingTitles.join(' / ')}');
  }
  if (metaLines.isNotEmpty) {
    sections.add(
      '作品与音轨元信息（用于确认角色名、称呼、场景与专有名词）：\n${metaLines.join('\n')}',
    );
  }
  if (additionalContext.trim().isNotEmpty) {
    sections.add(
      '任务附加资料（台本、设定、角色名与术语参考；只处理目标字幕，沿用 JSON 输出格式）：\n${additionalContext.trim()}',
    );
  }
  return sections.join('\n\n');
}
