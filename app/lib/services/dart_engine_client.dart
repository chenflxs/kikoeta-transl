import 'dart:async';
import 'dart:io';

import 'package:kt_engine/kt_engine.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../l10n/strings.dart';
import 'engine.dart';
import 'platform_audio_decoder.dart';
import 'sherpa_onnx_runtime.dart';

class DartEngineClient implements EngineClient {
  DartEngineClient({
    this.baseUrl = 'in-process://kt-dart-engine',
    SherpaRuntime? sherpaRuntime,
    AudioDecoder? audioDecoder,
  }) : _customSherpaRuntime = sherpaRuntime,
       _customAudioDecoder = audioDecoder;

  @override
  String baseUrl;
  final SherpaRuntime? _customSherpaRuntime;
  final AudioDecoder? _customAudioDecoder;
  KtDartEngine? _engine;
  String? _repoRootCache;
  @override
  String? startupError;

  Future<KtDartEngine> _requireEngine() async {
    final existing = _engine;
    if (existing != null) return existing;
    final ok = await ensureStarted();
    if (!ok || _engine == null) {
      throw StateError(startupError ?? appL10n.engineStartFailed);
    }
    return _engine!;
  }

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async {
    final engine = _engine;
    if (engine == null) return false;
    final payload = engine.health();
    final revision = payload['revision'];
    return payload['ok'] == true &&
        payload['name'] == 'kikoeta-transl' &&
        revision is int &&
        revision >= KtDartEngine.engineRevision;
  }

  @override
  Future<bool> ensureStarted() async {
    startupError = null;
    if (_engine != null) return true;
    try {
      final root = _detectRepoRoot();
      _repoRootCache = root;
      final paths = await _resolveEnginePaths(root);
      final engine = KtDartEngine(
        paths: paths,
        audioDecoder:
            _customAudioDecoder ?? PlatformAudioDecoder(repoRoot: root),
        sherpaRuntime: _customSherpaRuntime ?? const SherpaOnnxRuntime(),
      );
      await engine.init();
      _engine = engine;
      return true;
    } catch (error) {
      startupError = '$error';
      return false;
    }
  }

  Future<EnginePaths> _resolveEnginePaths(String? repoRoot) async {
    if (repoRoot != null && PlatformAudioDecoder.isDesktop) {
      return EnginePaths.fromRepoRoot(repoRoot);
    }
    final docs = await getApplicationDocumentsDirectory();
    final rootDir = p.join(docs.path, 'kikoeta_transl');
    return EnginePaths(
      rootDir: rootDir,
      dataDir: p.join(rootDir, 'data'),
      workDir: p.join(rootDir, 'work'),
      cacheDir: p.join(rootDir, 'data', 'kikoeta_cache'),
      modelsDir: p.join(rootDir, 'models'),
      dictsDir: p.join(rootDir, 'dicts'),
      outputDir: p.join(rootDir, 'output'),
    );
  }

  @override
  Future<bool> restart() async {
    await shutdown();
    return ensureStarted();
  }

  @override
  Future<void> shutdown() async {
    final engine = _engine;
    if (engine == null) return;
    await engine.shutdown();
    _engine = null;
  }

  @override
  Future<void> forceShutdown() => shutdown();

  @override
  Future<Map<String, dynamic>> settings() async {
    final engine = await _requireEngine();
    return engine.settings();
  }

  @override
  Future<Map<String, dynamic>> crispAsrStatus() async {
    final engine = _engine;
    return {
      'installed': engine != null,
      'version': 'sherpa-onnx (built-in)',
      'dir': engine?.paths.modelsDir ?? '',
      'runtime': 'sherpa-onnx',
      'migrated': true,
      'message': '已迁移到内置 sherpa-onnx 运行时',
    };
  }

  @override
  Future<Map<String, dynamic>> crispAsrReleases() async {
    throw StateError('已迁移到内置 sherpa-onnx 运行时，无需下载 CrispASR');
  }

  @override
  Future<Map<String, dynamic>> crispAsrUpdateStatus() async => const {
    'phase': 'idle',
    'error': '已迁移到内置 sherpa-onnx 运行时',
  };

  @override
  Future<Map<String, dynamic>> installCrispAsr(int assetId) async {
    throw StateError('已迁移到内置 sherpa-onnx 运行时，无需安装 CrispASR');
  }

  @override
  Future<Map<String, dynamic>> cancelCrispAsrUpdate() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> ffmpegStatus() async => const {
    'installed': false,
    'version': '',
    'dir': '',
    'message': '移动端不使用桌面 FFmpeg',
  };

  @override
  Future<Map<String, dynamic>> ffmpegReleases() async {
    throw StateError('移动端无需下载桌面 FFmpeg');
  }

  @override
  Future<Map<String, dynamic>> ffmpegUpdateStatus() async => const {
    'phase': 'idle',
    'error': '移动端无需下载桌面 FFmpeg',
  };

  @override
  Future<Map<String, dynamic>> installFfmpeg({int? assetId}) async {
    throw StateError('移动端无需安装桌面 FFmpeg');
  }

  @override
  Future<Map<String, dynamic>> cancelFfmpegUpdate() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> sherpaStatus() async {
    final engine = _engine;
    return {
      'installed': true,
      'version': 'built-in',
      'dir': engine?.paths.modelsDir ?? '',
      'vad_installed': false,
      'model_count': 0,
    };
  }

  @override
  Future<Map<String, dynamic>> sherpaReleases() async {
    throw StateError('移动端已内置 sherpa-onnx 运行时');
  }

  @override
  Future<Map<String, dynamic>> sherpaUpdateStatus() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> installSherpa({
    bool includeVad = true,
    String flavor = 'auto',
  }) async {
    throw StateError('移动端已内置 sherpa-onnx 运行时');
  }

  @override
  Future<Map<String, dynamic>> cancelSherpaUpdate() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> crispAsrModelCatalog() async => const {
    'crispasr_dir': '',
    'models': <Map<String, dynamic>>[],
  };

  @override
  Future<Map<String, dynamic>> crispAsrModelDownloadStatus() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> downloadCrispAsrModel(
    String modelId, {
    bool useMirror = false,
  }) async {
    throw StateError('移动端不支持下载 CrispASR 模型');
  }

  @override
  Future<Map<String, dynamic>> cancelCrispAsrModelDownload() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> sherpaModelCatalog() async => const {
    'sherpa_dir': '',
    'vad_installed': false,
    'models': <Map<String, dynamic>>[],
  };

  @override
  Future<Map<String, dynamic>> sherpaModelDownloadStatus() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> downloadSherpaModel(
    String modelId, {
    bool useMirror = false,
  }) async {
    throw StateError('移动端暂未接入在线模型下载');
  }

  @override
  Future<Map<String, dynamic>> cancelSherpaModelDownload() async => const {
    'phase': 'idle',
  };

  @override
  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> body) async {
    final engine = await _requireEngine();
    return engine.saveSettings(body);
  }

  @override
  Future<Map<String, dynamic>> tools() async {
    final engine = _engine;
    if (engine == null) return scanBundled();
    final payload = Map<String, dynamic>.from(engine.tools());
    if (PlatformAudioDecoder.isDesktop) {
      final root = _repoRootCache ?? _detectRepoRoot();
      final configuredFfmpeg =
          '${(engine.settings()['ffmpeg_path'] ?? '')}'.trim();
      final ffmpeg = PlatformAudioDecoder.resolveFfmpegPath(
        repoRoot: root,
        configuredPath: configuredFfmpeg,
      );
      final ffprobe = PlatformAudioDecoder.resolveFfprobePath(
        repoRoot: root,
        ffmpegPath: ffmpeg,
      );
      payload['ffmpeg'] = ffmpeg ?? '';
      payload['ffprobe'] = ffprobe ?? '';
      payload['ffmpeg_error'] = ffmpeg == null ? appL10n.ffmpegNotFound : '';
    }
    final asr = payload['asr'];
    if (asr is Map) {
      payload['asr'] = {
        ...asr,
        'backends': fallbackAsrBackends,
      };
    }
    return payload;
  }

  @override
  Future<List<String>> listOpenAiModels({
    required String baseUrl,
    String apiKey = '',
    String kind = '',
  }) async {
    final engine = await _requireEngine();
    return engine.listOpenAiModels(baseUrl: baseUrl, apiKey: apiKey);
  }

  @override
  Future<Map<String, dynamic>> createJob({
    required List<String> files,
    required bool enableCorrect,
    required bool enableTranslate,
    String additionalText = '',
    List<String> additionalFiles = const [],
  }) async {
    final engine = await _requireEngine();
    final text = additionalText.trim();
    final sections = <String>[if (text.isNotEmpty) text];
    for (final file in additionalFiles) {
      final name = p.basename(file);
      try {
        final content = (await File(file).readAsString()).trim();
        if (content.contains('\u0000')) throw const FormatException();
        if (content.isNotEmpty) sections.add('[$name]\n$content');
      } on Exception {
        throw StateError(appL10n.referenceFileReadFailed(name));
      }
    }
    return engine.createJob(
      JobRequest(
        files: files,
        flags: StageFlags(
          enableCorrect: enableCorrect,
          enableTranslate: enableTranslate,
        ),
        additionalContext: sections.join('\n\n'),
      ),
      source: PlatformAudioDecoder.isDesktop ? 'desktop' : 'mobile',
    );
  }

  @override
  Future<Map<String, dynamic>> job(String id) async {
    final engine = await _requireEngine();
    return engine.job(id);
  }

  @override
  Future<List<Map<String, dynamic>>> jobs() async {
    final engine = await _requireEngine();
    return engine.jobs();
  }

  @override
  Future<List<Map<String, dynamic>>> recentJobs() async {
    final engine = await _requireEngine();
    return engine.recentJobs();
  }

  @override
  Future<int> deleteRecentCache(String jobId) async {
    final engine = await _requireEngine();
    return engine.deleteRecentCache(jobId);
  }

  @override
  Future<void> deleteRecentJob(String jobId) async {
    final engine = await _requireEngine();
    engine.deleteRecentJob(jobId);
  }

  @override
  Future<int> deleteAllRecentJobs() async {
    final engine = await _requireEngine();
    return engine.deleteAllRecentJobs();
  }

  @override
  Future<List<Map<String, dynamic>>> llsCache() async {
    final engine = await _requireEngine();
    return engine.llsCache();
  }

  @override
  Future<void> pushLlsCachedFile(String jobId, int index) async {
    final engine = await _requireEngine();
    await engine.pushLlsCachedFile(jobId, index);
  }

  @override
  Future<Map<String, dynamic>> events(String id, int after) async {
    final engine = await _requireEngine();
    return engine.events(id, after, timeout: const Duration(seconds: 15));
  }

  @override
  Future<void> cancel(String id) async {
    final engine = _engine;
    if (engine == null) return;
    engine.cancel(id);
  }

  @override
  Map<String, dynamic> scanBundled() {
    final root = _detectRepoRoot() ?? '';
    final paths = root.isEmpty ? null : EnginePaths.fromRepoRoot(root);
    final scan = paths == null
        ? const SherpaModelScan(models: [], vadModelPath: '')
        : scanSherpaModels(paths.modelsDirectory);
    final ffmpeg = PlatformAudioDecoder.isDesktop
        ? PlatformAudioDecoder.resolveFfmpegPath(repoRoot: root)
        : null;
    final ffprobe = PlatformAudioDecoder.isDesktop
        ? PlatformAudioDecoder.resolveFfprobePath(
            repoRoot: root,
            ffmpegPath: ffmpeg,
          )
        : null;
    return {
      'engine': 'dart-sherpa-onnx',
      'ffmpeg': ffmpeg ?? '',
      'ffprobe': ffprobe ?? '',
      'ffmpeg_error':
          PlatformAudioDecoder.isDesktop && ffmpeg == null
              ? appL10n.ffmpegNotFound
              : '',
      'asr': {
        'runtime': 'sherpa-onnx',
        'runtime_ready': true,
        'dir': paths?.modelsDir ?? '',
        'models': [for (final m in scan.models) m.id],
        'model_details': [for (final m in scan.models) m.toMap()],
        'aligners': const <String>[],
        'vad_model_path': scan.vadModelPath,
        'executable': 'sherpa-onnx',
        'backends': fallbackAsrBackends,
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
      'dict_dir': paths?.dictsDir ?? '',
      'gt_dicts': const <Map<String, dynamic>>[],
      'source_langs': [
        {'id': 'ja', 'label': 'ja · 日本語'},
        {'id': 'en', 'label': 'en · English'},
        {'id': 'zh', 'label': 'zh · 中文'},
        {'id': 'ko', 'label': 'ko · 한국어'},
        {'id': 'ru', 'label': 'ru · русский'},
        {'id': 'fr', 'label': 'fr · Français'},
        {'id': 'auto', 'label': appL10n.autoDetectLanguage},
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
      'translators': [
        {'id': 'ForGal-json', 'label': 'ForGal-json · Gal JSON'},
        {'id': 'ForNovel', 'label': appL10n.forNovelTranslator},
        {'id': 'ForGal-tsv', 'label': 'ForGal-tsv · Gal TSV'},
        {'id': 'galtransl-v3', 'label': appL10n.galtranslSakuraTranslator},
        {'id': 'sakura-v1.0', 'label': appL10n.sakuraTranslator},
      ],
    };
  }

  @override
  bool get hasRepo => _detectRepoRoot() != null;

  String? _detectRepoRoot() {
    if (!PlatformAudioDecoder.isDesktop) return null;
    final seeds = [
      Directory.current.path,
      File(Platform.resolvedExecutable).parent.path,
    ];
    for (final seed in seeds) {
      var dir = Directory(seed);
      for (var i = 0; i < 8; i++) {
        if (File(p.join(dir.path, 'engine', 'server.py')).existsSync() ||
            Directory(p.join(dir.path, 'bin', 'sherpa-onnx')).existsSync() ||
            File(p.join(dir.path, 'dart_engine', 'pubspec.yaml')).existsSync()) {
          return dir.path;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }
}
