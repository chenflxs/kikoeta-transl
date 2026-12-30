import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'cancellation.dart';
import 'events.dart';
import 'job_checkpoint.dart';
import 'kikoeta_cache.dart';
import 'lls_sync.dart';
import 'models.dart';
import 'paths.dart';
import 'pipeline.dart';
import 'recent.dart';
import 'settings_store.dart';
import 'stages/asr_sherpa.dart';

const String _retryPending = 'retry_pending';

String _nowIso() => DateTime.now().toUtc().toIso8601String();

String _generateJobId() {
  final rng = math.Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < 12; i++) {
    buf.write(rng.nextInt(16).toRadixString(16));
  }
  return buf.toString();
}

FileResult _pendingResult(String path) => FileResult(
  path: path,
  kind: subtitleExts.contains(p.extension(path).toLowerCase())
      ? 'subtitle'
      : 'media',
);

class Job {
  Job({
    required this.jobId,
    required this.files,
    required this.flags,
    required this.settings,
    this.source = 'desktop',
    Map<String, dynamic>? cacheContext,
    this.llsOutput,
    List<String>? cleanupPaths,
    this.status = 'queued',
    String? createdAt,
    List<FileResult>? results,
    this.error = '',
    this.additionalContext = '',
    EventBus? bus,
    CancellationToken? cancelToken,
  }) : cacheContext = cacheContext ?? <String, dynamic>{},
       cleanupPaths = cleanupPaths ?? <String>[],
       createdAt = createdAt ?? _nowIso(),
       results = results ?? [for (final f in files) _pendingResult(f)],
       bus = bus ?? EventBus(),
       cancelToken = cancelToken ?? CancellationToken();

  final String jobId;
  List<String> files;
  final StageFlags flags;
  final AppSettings settings;
  final String source;
  final Map<String, dynamic> cacheContext;
  final OutputSettings? llsOutput;
  List<String> cleanupPaths;
  String status;
  final String createdAt;
  final List<FileResult> results;
  String error;
  final String additionalContext;
  final EventBus bus;
  final CancellationToken cancelToken;
  bool _finalizing = false;
  int _runStartCursor = 0;

  bool get isUnfinished =>
      _finalizing ||
      const {'queued', 'running', 'pausing', 'paused', 'cancelling'}
          .contains(status);

  Map<String, dynamic> toMap() => <String, dynamic>{
    'job_id': jobId,
    'files': List<String>.of(files),
    'flags': flags.toMap(),
    'source': source,
    'status': _finalizing ? 'running' : status,
    'created_at': createdAt,
    'results': [for (final r in results) r.toMap()],
    'error': error,
    'work_id': '${cacheContext['work_id'] ?? ''}',
    'completed_files': results.where((r) => r.status == 'done').length,
    'total_files': files.length,
    'event_cursor': bus.cursor,
    'run_start_cursor': _runStartCursor,
  };
}

String _resumeKey(Job job) {
  final rawTrackPaths = job.cacheContext['track_paths'];
  final workId = '${job.cacheContext['work_id'] ?? ''}'.trim().toUpperCase();
  List<String> keyPaths;
  if (job.source == 'kikoeta') {
    if (workId.isEmpty ||
        rawTrackPaths is! List ||
        rawTrackPaths.length != job.files.length) {
      return '';
    }
    keyPaths = [for (final item in rawTrackPaths) '$item'];
  } else {
    keyPaths = [for (final f in job.files) p.normalize(File(f).absolute.path)];
  }
  final settingsMap = job.settings.toMap()
    ..remove('theme')
    ..remove('remote_access')
    ..remove('remote_username')
    ..remove('remote_password');
  final raw = <Object?>[
    job.source,
    workId,
    keyPaths,
    job.flags.toMap(),
    settingsMap,
  ];
  final origin = normalizeSourceBase(job.cacheContext['source_base']);
  if (job.source == 'kikoeta' && origin.isNotEmpty) {
    raw.add(origin);
  }
  if (job.additionalContext.isNotEmpty) {
    raw.add(job.additionalContext);
  }
  final digest = sha256.convert(utf8.encode(jsonEncode(raw)));
  return digest.toString();
}

class JobManager {
  JobManager({
    required this.paths,
    required this.settingsStore,
    required this.recentStore,
    required this.cacheStore,
    required this.checkpointStore,
    this.asrStage,
  }) {
    for (final raw in checkpointStore.loadAll()) {
      try {
        final job = Job(
          jobId: '${raw['job_id']}',
          files: [for (final f in raw['files'] as List) '$f'],
          flags: StageFlags.fromMap(
            raw['flags'] is Map ? raw['flags'] as Map : null,
          ),
          settings: AppSettings.fromMap(
            raw['settings'] is Map ? raw['settings'] as Map : null,
          ),
          source: '${raw['source'] ?? 'desktop'}',
          cacheContext: raw['cache_context'] is Map
              ? Map<String, dynamic>.from(raw['cache_context'] as Map)
              : <String, dynamic>{},
          llsOutput: raw['lls_output'] is Map
              ? OutputSettings.fromMap(raw['lls_output'] as Map)
              : null,
          cleanupPaths: raw['cleanup_paths'] is List
              ? [for (final x in raw['cleanup_paths'] as List) '$x']
              : <String>[],
          additionalContext: '${raw['additional_context'] ?? ''}',
          createdAt: '${raw['created_at'] ?? _nowIso()}',
          status: 'paused',
          results: [
            if (raw['results'] is List)
              for (final item in raw['results'] as List)
                if (item is Map) FileResult.fromMap(item),
          ],
        );
        if (raw['version'] == 1) {
          for (final r in job.results) {
            if (r.status == 'failed') {
              r.status = 'queued';
              r.stage = _retryPending;
            }
          }
        }
        _repairResults(job);
        job.bus.close();
        _jobs[job.jobId] = job;
      } catch (_) {}
    }
  }

  final EnginePaths paths;
  final SettingsStore settingsStore;
  final RecentStore recentStore;
  final KikoetaCacheStore cacheStore;
  final CheckpointStore checkpointStore;
  final SherpaAsrStage? asrStage;

  final Map<String, Job> _jobs = {};
  Job? _active;
  Future<void>? _activeFuture;
  bool _closing = false;

  Set<String> get activeIds => {
    for (final job in _jobs.values)
      if (job.isUnfinished) job.jobId,
  };

  Job create(
    JobRequest request, {
    String source = 'desktop',
    bool resumeExisting = true,
  }) {
    final files = request.files.where((f) => f.trim().isNotEmpty).toList();
    if (files.isEmpty) {
      throw ArgumentError('没有输入文件');
    }
    _ensureAvailable();
    final saved = settingsStore.load();
    final candidate = Job(
      jobId: _generateJobId(),
      files: files,
      flags: request.flags,
      settings: mergeSettings(saved, request.settingsOverride),
      source: source,
      cacheContext: Map<String, dynamic>.from(request.cacheContext),
      llsOutput: source == 'kikoeta' ? saved.output : null,
      cleanupPaths: List<String>.of(request.cleanupPaths),
      additionalContext: request.additionalContext,
    );
    var job = candidate;
    if (resumeExisting) {
      final key = _resumeKey(candidate);
      if (key.isNotEmpty) {
        for (final existing in _jobs.values) {
          if (existing.status == 'paused' && _resumeKey(existing) == key) {
            job = existing;
            break;
          }
        }
      }
    }
    _repairResults(job);
    if (!identical(job, candidate)) {
      _reuseUploads(job, candidate);
    }
    _jobs[job.jobId] = job;
    _start(job);
    return job;
  }

  Job resume(String jobId) {
    final job = _require(jobId);
    _ensureAvailable();
    if (job.status != 'paused') {
      throw StateError('只有已暂存的任务可以继续');
    }
    _repairResults(job);
    final missing = job.results.any(
      (r) =>
          !const {'done', 'failed'}.contains(r.status) &&
          !File(r.path).existsSync(),
    );
    if (missing) {
      throw ArgumentError('暂存任务的输入文件已丢失，请重新导入');
    }
    _start(job);
    return job;
  }

  Job? get(String jobId) => _jobs[jobId];

  List<Job> list() => _jobs.values.toList();

  Job preempt(String jobId) {
    final job = _require(jobId);
    if (job.status == 'pausing' || job.status == 'paused') return job;
    if (!identical(job, _active) ||
        !const {'running', 'queued'}.contains(job.status)) {
      throw StateError('任务已结束，无法暂存');
    }
    job.status = 'pausing';
    job.cancelToken.cancel();
    job.bus.emit('status', {'stage': 'pausing', 'message': '正在暂存当前任务'});
    _saveCheckpoint(job);
    return job;
  }

  Job cancel(String jobId) {
    final job = _require(jobId);
    if (const {'completed', 'failed', 'cancelled'}.contains(job.status)) {
      return job;
    }
    job.cancelToken.cancel();
    if (identical(job, _active)) {
      job.status = 'cancelling';
      job.bus.emit('status', {'stage': 'cancelling', 'message': '正在停止当前阶段'});
    } else {
      job.status = 'cancelled';
      unawaited(_finish(job));
    }
    return job;
  }

  Future<void> shutdown() async {
    _closing = true;
    final active = _active;
    if (active != null &&
        const {'running', 'queued'}.contains(active.status)) {
      preempt(active.jobId);
    }
    final activeFuture = _activeFuture;
    if (activeFuture != null) {
      try {
        await activeFuture.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }

  Job _require(String jobId) {
    final job = _jobs[jobId];
    if (job == null) {
      throw ArgumentError('未找到任务：$jobId');
    }
    return job;
  }

  void _ensureAvailable() {
    if (_closing) throw StateError('引擎正在关闭');
    if (_active != null) {
      throw StateError('已有工作流正在处理，请先暂存或取消当前工作流');
    }
  }

  void _start(Job job) {
    job.cancelToken.clear();
    job._runStartCursor = job.bus.cursor;
    job.bus.reopen();
    job.status = 'running';
    job.error = '';
    _saveCheckpoint(job);
    _active = job;
    _activeFuture = _run(job);
    unawaited(_activeFuture);
  }

  void _saveCheckpoint(Job job) {
    checkpointStore.save(
      jobId: job.jobId,
      files: job.files,
      flags: job.flags,
      settings: job.settings,
      source: job.source,
      cacheContext: job.cacheContext,
      llsOutput: job.llsOutput,
      cleanupPaths: job.cleanupPaths,
      createdAt: job.createdAt,
      status: job.status,
      results: job.results,
      additionalContext: job.additionalContext,
    );
  }

  void _repairResults(Job job) {
    while (job.results.length < job.files.length) {
      job.results.add(_pendingResult(job.files[job.results.length]));
    }
    for (var i = 0; i < job.results.length; i++) {
      final result = job.results[i];
      if (result.status == 'queued' && result.stage == _retryPending) continue;
      final missingOutput =
          result.status == 'done' &&
          result.outputs.any((out) => !File(out).existsSync());
      if (!const {'done', 'failed'}.contains(result.status) || missingOutput) {
        job.results[i] = _pendingResult(job.files[i]);
      }
    }
  }

  void _reuseUploads(Job job, Job candidate) {
    final oldPaths = job.cleanupPaths;
    final missingInput = job.results.any(
      (r) =>
          !const {'done', 'failed'}.contains(r.status) &&
          !File(r.path).existsSync(),
    );
    List<String> obsolete;
    if (missingInput) {
      job.files = candidate.files;
      job.cleanupPaths = candidate.cleanupPaths;
      for (var i = 0; i < job.results.length && i < job.files.length; i++) {
        job.results[i].path = job.files[i];
      }
      obsolete = oldPaths
          .where((path) => !job.cleanupPaths.contains(path))
          .toList();
    } else {
      obsolete = candidate.cleanupPaths
          .where((path) => !oldPaths.contains(path))
          .toList();
    }
    cleanupIntermediates(obsolete);
  }

  Future<FileResult> _processJobFile(
    Job job,
    int index,
    String path,
    Directory jobDir, {
    required bool retryPass,
  }) async {
    void emit(String event, [Map<String, dynamic> payload = const {}]) {
      final adjusted =
          event == 'file_error' && !retryPass && !job.cancelToken.isCancelled
          ? 'log'
          : event;
      job.bus.emit(adjusted, payload);
    }

    try {
      final stem = p.basenameWithoutExtension(path);
      final fileDir = Directory(
        p.join(jobDir.path, '${index.toString().padLeft(4, '0')}_$stem'),
      )..createSync(recursive: true);
      var settings = job.settings;
      if (job.cleanupPaths.isNotEmpty) {
        settings = settings.copyWith(
          output: settings.output.copyWith(
            directory: p.join(fileDir.path, 'outputs'),
          ),
        );
      }
      final rawTracks = job.cacheContext['track_paths'];
      final useTracks =
          rawTracks is List &&
          rawTracks.length == job.files.length &&
          rawTracks.every((item) => item is String && item.trim().isNotEmpty);
      final siblingPaths = useTracks
          ? [for (final item in rawTracks) '$item']
          : job.files;
      final displayPath = useTracks ? '${rawTracks[index]}' : '';

      return await processFile(
        path: path,
        settings: settings,
        flags: job.flags,
        jobDir: fileDir,
        emit: emit,
        paths: paths,
        asrStage: asrStage,
        cancel: job.cancelToken,
        additionalContext: job.additionalContext,
        siblingPaths: siblingPaths,
        displayPath: displayPath,
      );
    } catch (exc) {
      final msg = '$exc';
      emit('file_error', {'file': path, 'error': msg});
      return _pendingResult(path)
        ..status = 'failed'
        ..stage = 'failed'
        ..error = msg
        ..message = msg;
    }
  }

  Future<void> _run(Job job) async {
    try {
      if (!job.cancelToken.isCancelled) {
        job.status = 'running';
      }
      _repairResults(job);
      _saveCheckpoint(job);
      final totalFiles = job.files.length;
      var processedFiles = job.results
          .where((r) => const {'done', 'failed'}.contains(r.status))
          .length;
      if (!job.cancelToken.isCancelled) {
        job.bus.emit('status', {'stage': 'running', 'message': '任务开始'});
      }
      job.bus.emit('file_progress', {
        'processed_files': processedFiles,
        'total_files': totalFiles,
      });

      final jobDir = Directory(p.join(paths.workDir, job.jobId))
        ..createSync(recursive: true);

      for (final retryPass in const [false, true]) {
        for (var i = 0; i < job.files.length; i++) {
          if (job.cancelToken.isCancelled) break;
          final previous = job.results[i];
          final retryPending = previous.stage == _retryPending;
          if (const {'done', 'failed'}.contains(previous.status) ||
              retryPending != retryPass) {
            continue;
          }
          if (retryPass) {
            job.bus.emit('log', {'file': job.files[i], 'message': '重试失败文件'});
          }
          final result = await _processJobFile(
            job,
            i,
            job.files[i],
            jobDir,
            retryPass: retryPass,
          );
          if (result.status == 'failed' && !retryPass) {
            result.status = 'queued';
            result.stage = _retryPending;
          }
          if (result.status != 'cancelled' || job.status != 'pausing') {
            job.results[i] = result;
          }
          _saveCheckpoint(job);
          if (const {'done', 'failed'}.contains(result.status)) {
            processedFiles++;
            job.bus.emit('file_progress', {
              'processed_files': processedFiles,
              'total_files': totalFiles,
            });
          }
        }
      }

      final pending = job.results.any(
        (r) => !const {'done', 'failed'}.contains(r.status),
      );
      if (pending && job.status == 'pausing') {
        // Keep pausing until checkpoint and event finalization complete.
      } else if (job.cancelToken.isCancelled && pending) {
        job.status = 'cancelled';
      } else if (job.results.any((r) => r.status == 'failed')) {
        job.status = 'failed';
      } else {
        job.status = 'completed';
      }
      job._finalizing =
          const {'completed', 'failed', 'cancelled'}.contains(job.status);
    } catch (exc) {
      if (job.status != 'pausing') {
        job.status = 'failed';
        job._finalizing = true;
      }
      job.error = '$exc';
      job.bus.emit('log', {'message': '$exc'});
    } finally {
      await _finish(job);
    }
  }

  Future<void> _finish(Job job) async {
    if (job.status == 'cancelling') {
      job.status = 'cancelled';
      job._finalizing = true;
    }
    if (job.status == 'pausing') {
      job.status = 'paused';
      _closeRun(job);
      return;
    }
    if (job.status != 'paused') {
      try {
        final cached = cacheStore.cacheCompletedJob(
          jobId: job.jobId,
          source: job.source,
          status: job.status,
          cacheContext: job.cacheContext,
          results: job.results,
          targetLang: job.settings.targetLang,
        );
        if (cached > 0) {
          job.bus.emit('log', {'message': '已缓存 $cached 个 kikoeta 歌词结果'});
        }
      } catch (exc) {
        job.bus.emit('log', {'message': '保存 kikoeta 缓存失败：$exc'});
      }
      if (job.llsOutput != null) {
        try {
          final uploaded = await syncCompletedJob(
            source: job.source,
            status: job.status,
            cacheContext: job.cacheContext,
            results: job.results,
            targetLang: job.settings.targetLang,
            output: job.llsOutput!,
          );
          if (uploaded > 0) {
            job.bus.emit('log', {
              'message': '已同步 $uploaded 个歌词文件到 Kikoeta-LLS',
            });
          }
        } catch (exc) {
          job.bus.emit('log', {'message': '同步到 Kikoeta-LLS 失败：$exc'});
        }
      }
      try {
        recentStore.recordFinished(
          jobId: job.jobId,
          source: job.source,
          status: job.status,
          createdAt: job.createdAt,
          files: job.files,
          results: job.results,
          flags: job.flags,
        );
      } catch (exc) {
        job.bus.emit('log', {'message': '保存最近任务记录失败：$exc'});
      }
      cleanupIntermediates(job.cleanupPaths);
    }
    _closeRun(job);
  }

  void _closeRun(Job job) {
    try {
      _saveCheckpoint(job);
    } finally {
      if (identical(_active, job)) {
        _active = null;
        _activeFuture = null;
      }
      job._finalizing = false;
      job.bus.emit('job_done', {'status': job.status});
      job.bus.close();
    }
  }
}
