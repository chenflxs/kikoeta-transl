import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'job_checkpoint.dart';
import 'models.dart';

const String _recordFileName = '.recent.json';

class RecentStore {
  RecentStore(this.workDir);

  final Directory workDir;

  void recordFinished({
    required String jobId,
    required String source,
    required String status,
    required String createdAt,
    required List<String> files,
    required List<FileResult> results,
    required StageFlags flags,
  }) {
    if (!flags.enableTranslate || !jobIdRegExp.hasMatch(jobId)) return;
    final folder = Directory(p.join(workDir.path, jobId));
    if (!folder.existsSync()) return;
    if (!_isDirectChild(folder)) return;
    final outputs = <String>[
      for (final r in results) ...r.outputs,
    ];
    if (outputs.isEmpty && _cacheDirs(folder).isEmpty) return;
    final record = <String, dynamic>{
      'job_id': jobId,
      'source': source,
      'status': status,
      'created_at': createdAt,
      'finished_at': DateTime.now().toUtc().toIso8601String(),
      'files': [for (final f in files) p.basename(f)],
      'outputs': outputs,
    };
    final target = File(p.join(folder.path, _recordFileName));
    final temp = File(p.join(folder.path, '$_recordFileName.tmp'));
    const encoder = JsonEncoder.withIndent('  ');
    temp.writeAsStringSync(encoder.convert(record), flush: true);
    if (target.existsSync()) target.deleteSync();
    temp.renameSync(target.path);
  }

  List<Map<String, dynamic>> list({Set<String>? activeIds}) {
    if (!workDir.existsSync()) return const [];
    final entries = <(String, Map<String, dynamic>)>[];
    for (final entity in workDir.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (!jobIdRegExp.hasMatch(name) || !_isDirectChild(entity)) continue;
      if (activeIds != null && activeIds.contains(name)) continue;

      Map<String, dynamic>? record;
      final recordFile = File(p.join(entity.path, _recordFileName));
      if (recordFile.existsSync()) {
        try {
          final raw = jsonDecode(recordFile.readAsStringSync());
          if (raw is Map && raw['job_id'] == name) {
            record = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      final caches = _cacheDirs(entity);
      if (record == null && caches.isEmpty) continue;
      final rawOutputs = record?['outputs'];
      var outputs = rawOutputs is List
          ? [for (final o in rawOutputs) if (o is String && o.isNotEmpty) o]
          : <String>[];
      if (record == null) {
        outputs = [
          for (final cache in caches)
            if (File(p.join(cache.path, 'gt_output', 'cues.json')).existsSync())
              p.join(cache.path, 'gt_output', 'cues.json'),
        ];
      }
      final sortTime = (record?['finished_at']?.toString().isNotEmpty == true)
          ? record!['finished_at'].toString()
          : entity.statSync().modified.toUtc().toIso8601String();
      var cacheBytes = 0;
      for (final cache in caches) {
        cacheBytes += _directoryBytes(cache);
      }
      entries.add((
        sortTime,
        <String, dynamic>{
          'job_id': name,
          'source': '${record?['source'] ?? ''}',
          'status': '${record?['status'] ?? ''}',
          'created_at': '${record?['created_at'] ?? ''}',
          'finished_at': '${record?['finished_at'] ?? ''}',
          'files': record?['files'] is List
              ? List<dynamic>.from(record!['files'] as List)
              : [for (final cache in caches) p.basename(cache.parent.path)],
          'outputs': [
            for (final out in outputs)
              {'path': out, 'exists': File(out).existsSync()},
          ],
          'cache_bytes': cacheBytes,
          'cache_dir_count': caches.length,
        },
      ));
    }
    entries.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final entry in entries) entry.$2];
  }

  int deleteCache(String jobId) {
    final folder = _requireFolder(jobId);
    final caches = _cacheDirs(folder);
    if (caches.isEmpty && !File(p.join(folder.path, _recordFileName)).existsSync()) {
      throw FileSystemException('未找到任务缓存', jobId);
    }
    var freed = 0;
    for (final cache in caches) {
      freed += _directoryBytes(cache);
      cache.deleteSync(recursive: true);
    }
    return freed;
  }

  int deleteJob(String jobId) {
    final folder = _requireFolder(jobId);
    final recordFile = File(p.join(folder.path, _recordFileName));
    final preserved = <String>{};
    if (recordFile.existsSync()) {
      try {
        final raw = jsonDecode(recordFile.readAsStringSync());
        if (raw is Map && raw['outputs'] is List) {
          final rootNorm = p.normalize(folder.absolute.path);
          for (final item in raw['outputs'] as List) {
            if (item is! String || item.isEmpty) continue;
            final resolved = p.normalize(File(item).absolute.path);
            if (p.isWithin(rootNorm, resolved) && File(resolved).existsSync()) {
              preserved.add(resolved);
            }
          }
        }
      } catch (_) {}
    }
    return _cleanFolder(folder, preserved);
  }

  int deleteAll({Set<String>? activeIds}) {
    final entries = list(activeIds: activeIds);
    for (final entry in entries) {
      deleteJob('${entry['job_id']}');
    }
    return entries.length;
  }

  Directory _requireFolder(String jobId) {
    if (!jobIdRegExp.hasMatch(jobId)) {
      throw ArgumentError('invalid job id');
    }
    final folder = Directory(p.join(workDir.path, jobId));
    if (!folder.existsSync() || !_isDirectChild(folder)) {
      throw FileSystemException('job not found', jobId);
    }
    return folder;
  }

  bool _isDirectChild(Directory folder) {
    final rootNorm = p.normalize(workDir.absolute.path);
    final parentNorm = p.normalize(folder.parent.absolute.path);
    return p.equals(rootNorm, parentNorm);
  }

  List<Directory> _cacheDirs(Directory folder) {
    final caches = <Directory>[];
    for (final entity in folder.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final target = Directory(p.join(entity.path, 'gt'));
      if (target.existsSync()) caches.add(target);
    }
    return caches;
  }

  int _cleanFolder(Directory folder, Set<String> preserved) {
    var freed = 0;
    for (final entity in folder.listSync(followLinks: false)) {
      if (entity is Link) {
        freed += entity.statSync().size;
        entity.deleteSync();
      } else if (entity is Directory) {
        freed += _cleanFolder(entity, preserved);
        try {
          if (entity.listSync().isEmpty) entity.deleteSync();
        } catch (_) {}
      } else if (entity is File) {
        final norm = p.normalize(entity.absolute.path);
        if (preserved.contains(norm)) continue;
        freed += entity.statSync().size;
        entity.deleteSync();
      }
    }
    return freed;
  }

  int _directoryBytes(Directory folder) {
    var total = 0;
    for (final entity in folder.listSync(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += entity.lengthSync();
        } catch (_) {}
      }
    }
    return total;
  }
}
