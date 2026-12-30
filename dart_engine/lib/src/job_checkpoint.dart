import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';
import 'settings_store.dart';

const String checkpointFileName = '.checkpoint.json';
final RegExp jobIdRegExp = RegExp(r'^[0-9a-f]{12}$');

class CheckpointStore {
  CheckpointStore({
    required this.workDir,
    this.secretProtector = const PassthroughSecretProtector(),
  });

  final Directory workDir;
  final SecretProtector secretProtector;

  void save({
    required String jobId,
    required List<String> files,
    required StageFlags flags,
    required AppSettings settings,
    required String source,
    required Map<String, dynamic> cacheContext,
    required OutputSettings? llsOutput,
    required List<String> cleanupPaths,
    required String createdAt,
    required String status,
    required List<FileResult> results,
    String additionalContext = '',
  }) {
    if (!jobIdRegExp.hasMatch(jobId)) return;
    final folder = Directory(p.join(workDir.path, jobId))
      ..createSync(recursive: true);
    final target = File(p.join(folder.path, checkpointFileName));
    if (const {'completed', 'failed', 'cancelled'}.contains(status)) {
      if (target.existsSync()) target.deleteSync();
      return;
    }
    final stored = _readExisting(target);
    final payload = <String, dynamic>{
      'version': 3,
      'job_id': jobId,
      'files': files,
      'flags': flags.toMap(),
      'settings': secretProtector.protect(
        settings.toMap(),
        checkpointSecretPaths,
        stored['settings'] is Map
            ? Map<String, dynamic>.from(stored['settings'] as Map)
            : const {},
      ),
      'source': source,
      'cache_context': cacheContext,
      'lls_output': llsOutput == null
          ? null
          : secretProtector.protect(
              llsOutput.toMap(),
              checkpointLlsSecretPaths,
              stored['lls_output'] is Map
                  ? Map<String, dynamic>.from(stored['lls_output'] as Map)
                  : const {},
            ),
      'cleanup_paths': cleanupPaths,
      'created_at': createdAt,
      'status': status,
      'results': [for (final r in results) r.toMap()],
      if (additionalContext.isNotEmpty) 'additional_context': additionalContext,
    };
    final temp = File(p.join(folder.path, '$checkpointFileName.tmp'));
    temp.writeAsStringSync(jsonEncode(payload), flush: true);
    if (target.existsSync()) target.deleteSync();
    temp.renameSync(target.path);
  }

  List<Map<String, dynamic>> loadAll() {
    if (!workDir.existsSync()) return const [];
    final rootNorm = p.normalize(workDir.absolute.path);
    final checkpoints = <Map<String, dynamic>>[];
    for (final entity in workDir.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (!jobIdRegExp.hasMatch(name)) continue;
      if (!p.equals(p.dirname(p.normalize(entity.absolute.path)), rootNorm)) {
        continue;
      }
      final file = File(p.join(entity.path, checkpointFileName));
      if (!file.existsSync()) continue;
      try {
        final raw = jsonDecode(file.readAsStringSync());
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        if (!const {1, 2, 3}.contains(map['version']) ||
            map['job_id'] != name ||
            !const {'queued', 'running', 'pausing', 'paused'}.contains(map['status']) ||
            map['files'] is! List ||
            (map['files'] as List).isEmpty) {
          continue;
        }
        if (map['settings'] is Map) {
          map['settings'] = secretProtector.unprotect(
            Map<String, dynamic>.from(map['settings'] as Map),
            checkpointSecretPaths,
          );
        }
        if (map['lls_output'] is Map) {
          map['lls_output'] = secretProtector.unprotect(
            Map<String, dynamic>.from(map['lls_output'] as Map),
            checkpointLlsSecretPaths,
          );
        }
        checkpoints.add(map);
      } catch (_) {}
    }
    return checkpoints;
  }

  Map<String, dynamic> _readExisting(File target) {
    if (!target.existsSync()) return const {};
    try {
      final raw = jsonDecode(target.readAsStringSync());
      return raw is Map ? Map<String, dynamic>.from(raw) : const {};
    } catch (_) {
      return const {};
    }
  }
}
