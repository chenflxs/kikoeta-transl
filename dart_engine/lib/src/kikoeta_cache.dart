import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'models.dart';

const int kikoetaCacheLimit = 5;

String normalizeSourceBase(Object? value) {
  if (value is! String) return '';
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return '';
  }
  final cleanPath = uri.path.replaceFirst(RegExp(r'/+$'), '');
  return uri.replace(path: cleanPath).toString();
}

class CachedLyric {
  const CachedLyric({
    required this.workId,
    required this.trackPath,
    required this.targetLang,
    required this.bytes,
  });

  final String workId;
  final String trackPath;
  final String targetLang;
  final Uint8List bytes;
}

class KikoetaCacheStore {
  KikoetaCacheStore(this.cacheDir);

  final Directory cacheDir;

  File get _indexFile => File(p.join(cacheDir.path, 'index.json'));

  int cacheCompletedJob({
    required String jobId,
    required String source,
    required String status,
    required Map<String, dynamic> cacheContext,
    required List<FileResult> results,
    required String targetLang,
  }) {
    if (source != 'kikoeta' || status != 'completed') return 0;
    final workId = '${cacheContext['work_id'] ?? ''}'.trim().toUpperCase();
    final trackPaths = cacheContext['track_paths'];
    if (workId.isEmpty || trackPaths is! List) return 0;

    cacheDir.createSync(recursive: true);
    final tempDir = Directory(
      p.join(cacheDir.path, '.$jobId-${DateTime.now().microsecondsSinceEpoch}'),
    )..createSync(recursive: true);
    final files = <Map<String, String>>[];
    try {
      for (var ri = 0; ri < results.length; ri++) {
        final trackPath = ri < trackPaths.length ? '${trackPaths[ri]}' : '';
        if (trackPath.isEmpty) continue;
        final outputs = results[ri].outputs;
        for (var oi = 0; oi < outputs.length; oi++) {
          final srcFile = File(outputs[oi]);
          if (p.extension(srcFile.path).toLowerCase() != '.lrc' ||
              !srcFile.existsSync()) {
            continue;
          }
          final name = p.basename(srcFile.path);
          final storedName =
              '${ri.toString().padLeft(3, '0')}-${oi.toString().padLeft(3, '0')}-${_safeName(name)}';
          srcFile.copySync(p.join(tempDir.path, storedName));
          files.add({
            'track_path': trackPath,
            'name': name,
            'stored_name': storedName,
          });
        }
      }
      if (files.isEmpty) return 0;

      final dest = Directory(p.join(cacheDir.path, jobId));
      if (dest.existsSync()) dest.deleteSync(recursive: true);
      tempDir.renameSync(dest.path);

      final records = _loadRecords()
          .where((r) => r['job_id'] != jobId)
          .toList()
        ..insert(0, {
          'job_id': jobId,
          'work_id': workId,
          'source_base': normalizeSourceBase(cacheContext['source_base']),
          'target_lang': targetLang,
          'completed_at': DateTime.now().toUtc().toIso8601String(),
          'files': files,
        });
      for (final evicted in records.skip(kikoetaCacheLimit)) {
        final evictedId = '${evicted['job_id'] ?? ''}';
        if (evictedId.isNotEmpty &&
            !evictedId.contains('/') &&
            !evictedId.contains('\\')) {
          final oldDir = Directory(p.join(cacheDir.path, evictedId));
          if (oldDir.existsSync()) oldDir.deleteSync(recursive: true);
        }
      }
      _saveRecords(records.take(kikoetaCacheLimit).toList());
      return files.length;
    } finally {
      if (tempDir.existsSync()) {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  }

  List<Map<String, dynamic>> list() {
    final records = _loadRecords();
    final valid = records.where(_validRecord).toList();
    if (valid.length != records.length) _saveRecords(valid);
    return [
      for (final record in valid)
        {
          'job_id': record['job_id'],
          'work_id': record['work_id'],
          'source_base': normalizeSourceBase(record['source_base']),
          'completed_at': record['completed_at'],
          'files': [
            for (final item in record['files'] as List)
              if (item is Map)
                {
                  'track_path': item['track_path'],
                  'name': item['name'],
                },
          ],
        },
    ];
  }

  CachedLyric readCachedLyric(String jobId, int index) {
    for (final record in _loadRecords()) {
      if (record['job_id'] != jobId || !_validRecord(record)) continue;
      final files = record['files'] as List;
      if (index < 0 || index >= files.length) break;
      final item = files[index] as Map;
      final target = File(p.join(cacheDir.path, jobId, '${item['stored_name']}'));
      final rootNorm = p.normalize(Directory(p.join(cacheDir.path, jobId)).absolute.path);
      if (p.isWithin(rootNorm, p.normalize(target.absolute.path)) &&
          target.existsSync()) {
        return CachedLyric(
          workId: '${record['work_id']}',
          trackPath: '${item['track_path']}',
          targetLang: '${record['target_lang'] ?? 'zh-cn'}',
          bytes: target.readAsBytesSync(),
        );
      }
    }
    throw FileSystemException('cached lyric not found', jobId);
  }

  List<Map<String, dynamic>> _loadRecords() {
    if (!_indexFile.existsSync()) return const [];
    try {
      final raw = jsonDecode(_indexFile.readAsStringSync());
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  void _saveRecords(List<Map<String, dynamic>> records) {
    cacheDir.createSync(recursive: true);
    const encoder = JsonEncoder.withIndent('  ');
    final temp = File('${_indexFile.path}.tmp');
    temp.writeAsStringSync(encoder.convert(records), flush: true);
    if (_indexFile.existsSync()) _indexFile.deleteSync();
    temp.renameSync(_indexFile.path);
  }

  bool _validRecord(Map<String, dynamic> record) {
    final jobId = record['job_id'];
    final workId = record['work_id'];
    final completedAt = record['completed_at'];
    final files = record['files'];
    if (jobId is! String ||
        jobId.isEmpty ||
        workId is! String ||
        workId.isEmpty ||
        completedAt is! String ||
        completedAt.isEmpty ||
        files is! List ||
        files.isEmpty) {
      return false;
    }
    final rootNorm = p.normalize(Directory(p.join(cacheDir.path, jobId)).absolute.path);
    for (final item in files) {
      if (item is! Map) return false;
      final trackPath = item['track_path'];
      final name = item['name'];
      final storedName = item['stored_name'];
      if (trackPath is! String ||
          trackPath.isEmpty ||
          name is! String ||
          name.isEmpty ||
          storedName is! String ||
          storedName.isEmpty) {
        return false;
      }
      final target = File(p.join(cacheDir.path, jobId, storedName));
      if (!p.isWithin(rootNorm, p.normalize(target.absolute.path)) ||
          !target.existsSync()) {
        return false;
      }
    }
    return true;
  }

  String _safeName(String value) =>
      value.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
}
