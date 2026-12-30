import 'dart:io';

import 'package:path/path.dart' as p;

import 'http_utils.dart';
import 'job_checkpoint.dart';
import 'kikoeta_cache.dart';
import 'lls_sync.dart';
import 'models.dart';
import 'paths.dart';
import 'recent.dart';
import 'settings_store.dart';
import 'stages/asr_sherpa.dart';
import 'stages/correct.dart';
import 'stages/translate.dart';
import 'stages/wav_reader.dart';
import 'jobs.dart';

/// In-process pure Dart engine facade matching the payload shape previously
/// served by Python `engine/server.py`.
class KtDartEngine {
  KtDartEngine({
    required this.paths,
    AudioDecoder? audioDecoder,
    SherpaRuntime? sherpaRuntime,
    SecretProtector secretProtector = const PassthroughSecretProtector(),
  }) : _audioDecoder = audioDecoder ?? const WavOnlyAudioDecoder(),
       _sherpaRuntime = sherpaRuntime,
       settingsStore = SettingsStore(paths, secretProtector: secretProtector),
       recentStore = RecentStore(paths.workDirectory),
       cacheStore = KikoetaCacheStore(paths.cacheDirectory),
       checkpointStore = CheckpointStore(
         workDir: paths.workDirectory,
         secretProtector: secretProtector,
       ) {
    asrStage = _sherpaRuntime == null
        ? null
        : SherpaAsrStage(
            audioDecoder: _audioDecoder,
            runtime: _sherpaRuntime,
            modelsDir: paths.modelsDirectory,
          );
    jobManager = JobManager(
      paths: paths,
      settingsStore: settingsStore,
      recentStore: recentStore,
      cacheStore: cacheStore,
      checkpointStore: checkpointStore,
      asrStage: asrStage,
    );
  }

  static const int engineRevision = 8;

  final EnginePaths paths;
  final AudioDecoder _audioDecoder;
  final SherpaRuntime? _sherpaRuntime;
  final SettingsStore settingsStore;
  final RecentStore recentStore;
  final KikoetaCacheStore cacheStore;
  final CheckpointStore checkpointStore;
  late final SherpaAsrStage? asrStage;
  late final JobManager jobManager;

  Future<void> init() => paths.ensureDirs();

  Map<String, dynamic> health() => const <String, dynamic>{
    'ok': true,
    'name': 'kikoeta-transl',
    'engine': 'dart-sherpa-onnx',
    'revision': engineRevision,
  };

  Map<String, dynamic> settings() => settingsStore.load().toMap();

  Map<String, dynamic> saveSettings(Map<String, dynamic> body) {
    final current = settingsStore.load();
    final updated = mergeSettings(current, body);
    return settingsStore.save(updated).toMap();
  }

  Map<String, dynamic> tools() {
    final scan = scanSherpaModels(paths.modelsDirectory);
    final dicts = _scanDicts();
    return <String, dynamic>{
      'engine': 'dart-sherpa-onnx',
      'ffmpeg': '',
      'ffprobe': '',
      'ffmpeg_error': '',
      'asr': {
        'runtime': 'sherpa-onnx',
        'runtime_ready': _sherpaRuntime != null,
        'dir': paths.modelsDir,
        'models': [for (final m in scan.models) m.id],
        'model_details': [for (final m in scan.models) m.toMap()],
        'aligners': const <String>[],
        'vad_model_path': scan.vadModelPath,
        'executable': _sherpaRuntime != null ? 'sherpa-onnx' : '',
        'backends': defaultSherpaBackends,
      },
      'llama': {
        'dir': '',
        'executable': '',
        'models': const <String>[],
        'host': '127.0.0.1',
        'port': 18766,
        'endpoint': 'http://127.0.0.1:18766/v1',
        'locked': true,
        'status': 'stopped',
      },
      'dict_dir': paths.dictsDir,
      'gt_dicts': dicts,
      'source_langs': const [
        {'id': 'ja', 'label': 'ja · 日本語'},
        {'id': 'en', 'label': 'en · English'},
        {'id': 'zh', 'label': 'zh · 中文'},
        {'id': 'ko', 'label': 'ko · 한국어'},
        {'id': 'ru', 'label': 'ru · русский'},
        {'id': 'fr', 'label': 'fr · Français'},
        {'id': 'auto', 'label': '自动检测'},
      ],
      'target_langs': const [
        {'id': 'zh-cn', 'label': 'zh-cn · 简体中文'},
        {'id': 'zh-tw', 'label': 'zh-tw · 繁體中文'},
        {'id': 'en', 'label': 'en · English'},
        {'id': 'ja', 'label': 'ja · 日本語'},
        {'id': 'ko', 'label': 'ko · 한국어'},
        {'id': 'ru', 'label': 'ru · русский'},
        {'id': 'fr', 'label': 'fr · Français'},
      ],
      'translators': const [
        {'id': 'ForGal-json', 'label': 'ForGal-json · Gal JSON'},
        {'id': 'ForNovel', 'label': 'ForNovel · 小说 TSV'},
        {'id': 'ForGal-tsv', 'label': 'ForGal-tsv · Gal TSV'},
        {'id': 'galtransl-v3', 'label': 'galtransl-v3 · Sakura/GalTransl'},
        {'id': 'sakura-v1.0', 'label': 'sakura-v1.0 · Sakura'},
      ],
    };
  }

  List<Map<String, dynamic>> _scanDicts() {
    final dir = paths.dictsDirectory;
    if (!dir.existsSync()) return const [];
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => p.extension(f.path).toLowerCase() == '.txt')
        .toList()
      ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    final out = <Map<String, dynamic>>[];
    for (final file in files) {
      final name = p.basename(file.path);
      var count = 0;
      try {
        count = file
            .readAsLinesSync()
            .where(
              (line) =>
                  line.trim().isNotEmpty &&
                  !line.startsWith(r'\\') &&
                  !line.startsWith('//'),
            )
            .length;
      } catch (_) {}
      final lower = name.toLowerCase();
      var category = 'pre';
      if (lower.contains('gpt')) {
        category = 'gpt';
      } else if (name.contains('译后') || lower.contains('post')) {
        category = 'post';
      }
      out.add({
        'name': name,
        'path': file.path,
        'category': category,
        'count': count,
      });
    }
    return out;
  }

  Future<List<String>> listOpenAiModels({
    required String baseUrl,
    String apiKey = '',
  }) {
    final current = settingsStore.load();
    return listOpenAiModelsRemote(
      baseUrl: baseUrl,
      apiKey: apiKey,
      proxy: current.proxy,
    );
  }

  Future<String> testCorrectApi([Map<String, dynamic>? override]) {
    final current = mergeSettings(settingsStore.load(), override);
    return testCorrect(current);
  }

  Future<String> testTranslateApi([Map<String, dynamic>? override]) {
    final current = mergeSettings(settingsStore.load(), override);
    return testTranslate(current);
  }

  Map<String, dynamic> createJob(JobRequest request, {String source = 'desktop'}) {
    final job = jobManager.create(request, source: source);
    return job.toMap();
  }

  Map<String, dynamic> job(String id) {
    final job = jobManager.get(id);
    if (job == null) throw ArgumentError('未找到任务：$id');
    return job.toMap();
  }

  List<Map<String, dynamic>> jobs() => [
    for (final job in jobManager.list()) job.toMap(),
  ];

  Future<Map<String, dynamic>> events(
    String id,
    int after, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final job = jobManager.get(id);
    if (job == null) {
      return {'events': const <Map<String, dynamic>>[], 'cursor': after, 'closed': true};
    }
    return job.bus.poll(after, timeout: timeout);
  }

  void cancel(String id) {
    jobManager.cancel(id);
  }

  Map<String, dynamic> preempt(String id) => jobManager.preempt(id).toMap();

  Map<String, dynamic> resume(String id) => jobManager.resume(id).toMap();

  List<Map<String, dynamic>> recentJobs() =>
      recentStore.list(activeIds: jobManager.activeIds);

  int deleteRecentCache(String jobId) => recentStore.deleteCache(jobId);

  void deleteRecentJob(String jobId) {
    recentStore.deleteJob(jobId);
  }

  int deleteAllRecentJobs() =>
      recentStore.deleteAll(activeIds: jobManager.activeIds);

  List<Map<String, dynamic>> llsCache() => cacheStore.list();

  Future<void> pushLlsCachedFile(String jobId, int index) async {
    final current = settingsStore.load();
    await syncCachedLyric(
      cacheStore: cacheStore,
      jobId: jobId,
      index: index,
      output: current.output,
    );
  }

  Future<void> shutdown() => jobManager.shutdown();
}
