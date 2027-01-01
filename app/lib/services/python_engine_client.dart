import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../l10n/strings.dart';
import 'engine.dart';

class PythonEngineClient implements EngineClient {
  PythonEngineClient({this.baseUrl = 'http://127.0.0.1:18765'});

  @override
  String baseUrl;
  Process? _process;
  Timer? _heartbeatTimer;
  bool _heartbeatInFlight = false;
  bool _attached = false;
  Future<void>? _shutdownFuture;
  http.Client? _eventsClient;
  @override
  String? startupError;
  final StringBuffer _startupOutput = StringBuffer();
  static const int _minimumEngineRevision = 8;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async {
    try {
      final res = await http.get(_uri('/api/health')).timeout(timeout);
      if (res.statusCode != 200) return false;
      final payload = _decode(res);
      final revision = payload['revision'];
      return payload['ok'] == true &&
          payload['name'] == 'kikoeta-transl' &&
          revision is int &&
          revision >= _minimumEngineRevision;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> ensureStarted() async {
    startupError = null;
    if (await health()) {
      _attached = _process == null;
      _startHeartbeat();
      return true;
    }
    _attached = false;
    if (Platform.isWindows && !await _enginePortAvailable()) return false;
    final python = _python();
    final server = _serverPath();
    if (python == null) {
      startupError = appL10n.pythonNotFound;
      return false;
    }
    if (server == null) {
      startupError = appL10n.engineScriptNotFound;
      return false;
    }
    final engineDir = p.dirname(server);
    final rootDir = p.dirname(engineDir);
    final pathExtra = [
      p.join(rootDir, 'bin', 'ffmpeg', 'bin'),
      p.join(rootDir, 'bin', 'ffmpeg'),
      p.join(rootDir, 'bin', 'crispasr'),
    ].join(Platform.isWindows ? ';' : ':');
    final env = Map<String, String>.from(Platform.environment);
    final currentPath = env['PATH'] ?? env['Path'] ?? '';
    env['PATH'] = '$pathExtra${Platform.isWindows ? ';' : ':'}$currentPath';
    env['Path'] = env['PATH']!;
    _startupOutput.clear();
    try {
      _process = await Process.start(
        python,
        [server, '--host', '127.0.0.1', '--port', '${EngineClient.port}'],
        workingDirectory: engineDir,
        environment: env,
        mode: ProcessStartMode.normal,
      );
      _watchProcess(_process!);
    } on ProcessException catch (error) {
      startupError = appL10n.pythonStartFailed(error.message);
      return false;
    }
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (await health()) {
        _startHeartbeat();
        return true;
      }
      if (_process == null) return false;
    }
    final detail = _startupOutput.toString().trim();
    startupError ??= detail.isEmpty
        ? appL10n.engineTimeout
        : appL10n.engineTimeoutDetails(detail);
    return false;
  }

  @override
  Future<bool> restart() async {
    await shutdown();
    return ensureStarted();
  }

  @override
  Future<void> shutdown() {
    final inFlight = _shutdownFuture;
    if (inFlight != null) return inFlight;
    late final Future<void> shutdownFuture;
    shutdownFuture = _shutdownNow().whenComplete(() {
      if (identical(_shutdownFuture, shutdownFuture)) {
        _shutdownFuture = null;
      }
    });
    _shutdownFuture = shutdownFuture;
    return shutdownFuture;
  }

  Future<void> _shutdownNow() async {
    _stopHeartbeat();
    _cancelEventsRequest();
    final process = _process;
    final attached = _attached;
    _attached = false;
    if ((process != null || attached) && await health()) {
      try {
        await http
            .post(_uri('/api/shutdown'))
            .timeout(const Duration(seconds: 2));
      } catch (_) {
        // The process may already be stopping or the HTTP listener may be gone.
      }
    }
    _process = null;
    if (process == null) return;
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      try {
        process.kill(ProcessSignal.sigterm);
      } catch (_) {}
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {
        try {
          process.kill(ProcessSignal.sigkill);
        } catch (_) {}
      }
    }
  }

  Future<bool> _enginePortAvailable() async {
    try {
      // The engine binds the port itself. Probe for an active listener so
      // connections lingering after a restart do not cause a false conflict.
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        EngineClient.port,
        timeout: const Duration(milliseconds: 300),
      );
      socket.destroy();
    } on SocketException {
      return true;
    }
    startupError = appL10n.enginePortUnavailable(EngineClient.port);
    return false;
  }

  void _watchProcess(Process process) {
    process.stdout.transform(utf8.decoder).listen(_startupOutput.write);
    process.stderr.transform(utf8.decoder).listen(_startupOutput.write);
    process.exitCode.then((code) {
      if (!identical(_process, process)) return;
      _process = null;
      _stopHeartbeat();
      final detail = _startupOutput.toString().trim();
      startupError = detail.isEmpty
          ? appL10n.engineExitedCode(code)
          : appL10n.engineExitedDetails(detail);
    });
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_sendHeartbeat()),
    );
    unawaited(_sendHeartbeat());
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  Future<void> _sendHeartbeat() async {
    if (_heartbeatInFlight) return;
    _heartbeatInFlight = true;
    try {
      await http
          .post(_uri('/api/client-heartbeat'))
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // The engine watchdog handles a disappeared client; the next tick can retry.
    } finally {
      _heartbeatInFlight = false;
    }
  }

  @override
  Future<void> forceShutdown() async {
    _stopHeartbeat();
    _cancelEventsRequest();
    final process = _process;
    _process = null;
    final attached = _attached;
    _attached = false;

    if (process == null) {
      // This client may have attached to an already-running engine, in which
      // case no Process handle is available. Ask it to stop and rely on its
      // heartbeat watchdog if the request cannot be delivered in time.
      final timeout = const Duration(milliseconds: 250);
      if (!attached || !await health(timeout: timeout)) return;
      try {
        await http.post(_uri('/api/shutdown')).timeout(timeout);
      } catch (_) {}
      return;
    }

    if (Platform.isWindows) {
      try {
        final result = await Process.run('taskkill', [
          '/PID',
          '${process.pid}',
          '/T',
          '/F',
        ]).timeout(const Duration(milliseconds: 600));
        if (result.exitCode == 0) return;
      } catch (_) {}
    }

    try {
      process.kill(ProcessSignal.sigkill);
    } catch (_) {}
  }

  @override
  Future<Map<String, dynamic>> settings() async => _get('/api/settings');

  @override
  Future<Map<String, dynamic>> crispAsrStatus() =>
      _crispAsrRequest('/api/crispasr');

  @override
  Future<Map<String, dynamic>> crispAsrReleases() =>
      _crispAsrRequest('/api/crispasr/releases');

  @override
  Future<Map<String, dynamic>> crispAsrUpdateStatus() =>
      _crispAsrRequest('/api/crispasr/update');

  @override
  Future<Map<String, dynamic>> installCrispAsr(int assetId) =>
      _crispAsrRequest('/api/crispasr/update', body: {'asset_id': assetId});

  @override
  Future<Map<String, dynamic>> cancelCrispAsrUpdate() =>
      _crispAsrRequest('/api/crispasr/cancel', body: const {});

  @override
  Future<Map<String, dynamic>> ffmpegStatus() =>
      _crispAsrRequest('/api/ffmpeg');

  @override
  Future<Map<String, dynamic>> ffmpegReleases() =>
      _crispAsrRequest('/api/ffmpeg/releases');

  @override
  Future<Map<String, dynamic>> ffmpegUpdateStatus() =>
      _crispAsrRequest('/api/ffmpeg/update');

  @override
  Future<Map<String, dynamic>> installFfmpeg({int? assetId}) =>
      _crispAsrRequest(
        '/api/ffmpeg/update',
        body: {'asset_id': ?assetId},
      );

  @override
  Future<Map<String, dynamic>> cancelFfmpegUpdate() =>
      _crispAsrRequest('/api/ffmpeg/cancel', body: const {});

  @override
  Future<Map<String, dynamic>> sherpaStatus() =>
      _crispAsrRequest('/api/sherpa');

  @override
  Future<Map<String, dynamic>> sherpaReleases() =>
      _crispAsrRequest('/api/sherpa/releases');

  @override
  Future<Map<String, dynamic>> sherpaUpdateStatus() =>
      _crispAsrRequest('/api/sherpa/update');

  @override
  Future<Map<String, dynamic>> installSherpa({
    bool includeVad = true,
    String flavor = 'auto',
  }) => _crispAsrRequest(
    '/api/sherpa/update',
    body: {'include_vad': includeVad, 'flavor': flavor},
  );

  @override
  Future<Map<String, dynamic>> cancelSherpaUpdate() =>
      _crispAsrRequest('/api/sherpa/cancel', body: const {});

  @override
  Future<Map<String, dynamic>> crispAsrModelCatalog() =>
      _crispAsrRequest('/api/crispasr/models');

  @override
  Future<Map<String, dynamic>> crispAsrModelDownloadStatus() =>
      _crispAsrRequest('/api/crispasr/models/download');

  @override
  Future<Map<String, dynamic>> downloadCrispAsrModel(
    String modelId, {
    bool useMirror = false,
  }) => _crispAsrRequest(
    '/api/crispasr/models/download',
    body: {'model_id': modelId, 'use_mirror': useMirror},
  );

  @override
  Future<Map<String, dynamic>> cancelCrispAsrModelDownload() =>
      _crispAsrRequest('/api/crispasr/models/cancel', body: const {});

  @override
  Future<Map<String, dynamic>> sherpaModelCatalog() =>
      _crispAsrRequest('/api/sherpa/models');

  @override
  Future<Map<String, dynamic>> sherpaModelDownloadStatus() =>
      _crispAsrRequest('/api/sherpa/models/download');

  @override
  Future<Map<String, dynamic>> downloadSherpaModel(
    String modelId, {
    bool useMirror = false,
  }) => _crispAsrRequest(
    '/api/sherpa/models/download',
    body: {'model_id': modelId, 'use_mirror': useMirror},
  );

  @override
  Future<Map<String, dynamic>> cancelSherpaModelDownload() =>
      _crispAsrRequest('/api/sherpa/models/cancel', body: const {});

  Future<Map<String, dynamic>> _crispAsrRequest(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final response =
        await (body == null
                ? http.get(_uri(path))
                : http.post(
                    _uri(path),
                    headers: {'content-type': 'application/json'},
                    body: jsonEncode(body),
                  ))
            .timeout(const Duration(seconds: 90));
    final payload = _decode(response);
    if (response.statusCode >= 400) {
      throw StateError(
        payload['error']?.toString() ?? 'HTTP ${response.statusCode}',
      );
    }
    return payload;
  }

  @override
  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> body) async {
    final res = await http
        .put(
          _uri('/api/settings'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 10));
    return _decode(res);
  }

  @override
  Future<Map<String, dynamic>> tools() async {
    try {
      final remote = await _get('/api/tools');
      if (_hasTools(remote)) return remote;
    } catch (_) {}
    return scanBundled();
  }

  @override
  Future<List<String>> listOpenAiModels({
    required String baseUrl,
    String apiKey = '',
    String kind = '',
  }) async {
    final res = await http
        .post(
          _uri('/api/models/openai'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'base_url': baseUrl,
            'api_key': apiKey,
            'kind': kind,
          }),
        )
        .timeout(const Duration(seconds: 20));
    final data = _decode(res);
    final error = data['error']?.toString();
    if (error != null && error.isNotEmpty) {
      throw Exception(error);
    }
    final models = data['models'];
    if (models is! List) return const [];
    return [
      for (final item in models)
        if ('$item'.trim().isNotEmpty) '$item'.trim(),
    ];
  }

  @override
  Future<Map<String, dynamic>> createJob({
    required List<String> files,
    required bool enableCorrect,
    required bool enableTranslate,
    String additionalText = '',
    List<String> additionalFiles = const [],
  }) async {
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
    final res = await http.post(
      _uri('/api/jobs'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'files': files,
        if (sections.isNotEmpty) 'additional_context': sections.join('\n\n'),
        'flags': {
          'enable_correct': enableCorrect,
          'enable_translate': enableTranslate,
        },
      }),
    );
    final payload = _decode(res);
    if (res.statusCode != 201) {
      throw StateError(payload['error']?.toString() ?? appL10n.jobSubmitFailed);
    }
    return payload;
  }

  @override
  Future<Map<String, dynamic>> job(String id) async => _get('/api/jobs/$id');

  @override
  Future<List<Map<String, dynamic>>> jobs() async {
    final payload = await _get('/api/jobs');
    final items = payload['jobs'];
    if (items is! List) return const [];
    return [
      for (final item in items)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> recentJobs() async {
    final res = await http
        .get(_uri('/api/recent'))
        .timeout(const Duration(seconds: 8));
    final payload = _decode(res);
    if (res.statusCode != 200) {
      throw StateError(
        payload['error']?.toString() ?? appL10n.recentLoadFailed,
      );
    }
    final items = payload['entries'];
    if (items is! List) return const [];
    return [
      for (final item in items)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  @override
  Future<int> deleteRecentCache(String jobId) async {
    final res = await http
        .delete(_uri('/api/recent/${Uri.encodeComponent(jobId)}/cache'))
        .timeout(const Duration(seconds: 30));
    final payload = _decode(res);
    if (res.statusCode != 200) {
      throw StateError(
        payload['error']?.toString() ?? appL10n.cacheClearFailed,
      );
    }
    return (payload['freed_bytes'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> deleteRecentJob(String jobId) async {
    final res = await http
        .delete(_uri('/api/recent/${Uri.encodeComponent(jobId)}'))
        .timeout(const Duration(seconds: 30));
    final payload = _decode(res);
    if (res.statusCode != 200) {
      throw StateError(
        payload['error']?.toString() ?? appL10n.recentDeleteFailed,
      );
    }
  }

  @override
  Future<int> deleteAllRecentJobs() async {
    final res = await http
        .delete(_uri('/api/recent'))
        .timeout(const Duration(seconds: 60));
    final payload = _decode(res);
    if (res.statusCode != 200) {
      throw StateError(
        payload['error']?.toString() ?? appL10n.recentDeleteFailed,
      );
    }
    return (payload['deleted_count'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<Map<String, dynamic>>> llsCache() async {
    final res = await http
        .get(_uri('/api/lls/cache'))
        .timeout(const Duration(seconds: 8));
    final payload = _decode(res);
    if (res.statusCode != 200) {
      throw StateError(
        payload['error']?.toString() ?? appL10n.lyricsCacheLoadFailed,
      );
    }
    return [
      for (final item in payload['entries'] as List)
        Map<String, dynamic>.from(item as Map),
    ];
  }

  @override
  Future<void> pushLlsCachedFile(String jobId, int index) async {
    final res = await http
        .post(_uri('/api/lls/cache/${Uri.encodeComponent(jobId)}/files/$index'))
        .timeout(const Duration(seconds: 75));
    final payload = _decode(res);
    if (res.statusCode != 200 || payload['uploaded'] != 1) {
      throw StateError(
        payload['error']?.toString() ?? appL10n.lyricsCachePushFailed,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> events(String id, int after) async {
    final client = http.Client();
    _eventsClient = client;
    try {
      final res = await client
          .get(_uri('/api/jobs/$id/events', {'after': '$after'}))
          .timeout(const Duration(seconds: 25));
      return _decode(res);
    } finally {
      if (identical(_eventsClient, client)) _eventsClient = null;
      client.close();
    }
  }

  void _cancelEventsRequest() {
    _eventsClient?.close();
    _eventsClient = null;
  }

  @override
  Future<void> cancel(String id) async {
    await http.post(_uri('/api/jobs/$id/cancel'));
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final res = await http.get(_uri(path, query)).timeout(timeout);
    return _decode(res);
  }

  Map<String, dynamic> _decode(http.Response res) {
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    if (data is Map) return Map<String, dynamic>.from(data);
    return {'data': data};
  }

  bool _hasTools(Map<String, dynamic> payload) {
    final asr = payload['asr'];
    final dicts = payload['gt_dicts'];
    final ffmpeg = payload['ffmpeg']?.toString() ?? '';
    final models = asr is Map ? asr['models'] : null;
    return ffmpeg.isNotEmpty ||
        (models is List && models.isNotEmpty) ||
        (dicts is List && dicts.isNotEmpty);
  }

  @override
  Map<String, dynamic> scanBundled() {
    final root = _repoRoot();
    final ffmpegDir = Directory(p.join(root, 'bin', 'ffmpeg'));
    final asrDir = Directory(p.join(root, 'bin', 'crispasr'));
    final sherpaDir = Directory(p.join(root, 'bin', 'sherpa-onnx'));
    final llamaDir = Directory(p.join(root, 'bin', 'llama'));
    final dictDir = Directory(p.join(root, 'engine', 'GalTransl', 'Dict'));
    final ffmpeg = _firstFile([
      p.join(ffmpegDir.path, 'bin', 'ffmpeg.exe'),
      p.join(ffmpegDir.path, 'ffmpeg.exe'),
      p.join(root, 'bin', 'ffmpeg.exe'),
    ]);
    final ffprobeCandidates = <String>[
      p.join(ffmpegDir.path, 'bin', 'ffprobe.exe'),
      p.join(ffmpegDir.path, 'ffprobe.exe'),
    ];
    if (ffmpeg != null) {
      ffprobeCandidates.add(p.join(p.dirname(ffmpeg), 'ffprobe.exe'));
    }
    final ffprobe = _firstFile(ffprobeCandidates);
    final asrExe = _firstFile([
      p.join(asrDir.path, 'crispasr.exe'),
      p.join(asrDir.path, 'crispasr'),
    ]);
    final ggufs = _listNames(asrDir, '.gguf');
    final llamaModels = _listNames(llamaDir, '.gguf')
        .where(
          (name) =>
              !RegExp(
                r'-\d{5}-of-\d{5}\.gguf$',
                caseSensitive: false,
              ).hasMatch(name) ||
              RegExp(
                r'-00001-of-\d{5}\.gguf$',
                caseSensitive: false,
              ).hasMatch(name),
        )
        .toList();
    final models = [
      for (final name in ggufs)
        if (!name.toLowerCase().contains('aligner') &&
            !name.toLowerCase().contains('alignment'))
          name,
    ];
    final sherpaModelIds = <String>[];
    var sherpaVadPath = '';
    if (sherpaDir.existsSync()) {
      final directVad = File(p.join(sherpaDir.path, 'silero_vad.onnx'));
      if (directVad.existsSync()) sherpaVadPath = directVad.path;
      final sherpaEntries = sherpaDir.listSync()
        ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
      for (final entity in sherpaEntries) {
        if (entity is File && sherpaVadPath.isEmpty) {
          final lower = p.basename(entity.path).toLowerCase();
          if (lower.contains('silero') && lower.endsWith('.onnx')) {
            sherpaVadPath = entity.path;
          }
          continue;
        }
        if (entity is Directory) {
          final id = p.basename(entity.path);
          final lowerId = id.toLowerCase();
          if (lowerId.contains('kanaria') ||
              lowerId.contains('dialogue') ||
              RegExp(r'v?1[.\-_]?0(?:[^0-9]|$)').hasMatch(lowerId)) {
            continue;
          }
          final files = entity
              .listSync()
              .whereType<File>()
              .map((f) => p.basename(f.path).toLowerCase())
              .toSet();
          final hasTokens = files.contains('tokens.txt');
          final hasEncoder = files.any(
            (name) => name.startsWith('encoder') && name.endsWith('.onnx'),
          );
          final hasDecoder = files.any(
            (name) => name.startsWith('decoder') && name.endsWith('.onnx'),
          );
          final hasJoiner = files.any(
            (name) => name.startsWith('joiner') && name.endsWith('.onnx'),
          );
          if (hasTokens && hasEncoder && hasDecoder && hasJoiner) {
            sherpaModelIds.add(id);
            if (!models.contains(id)) models.add(id);
          } else if (sherpaVadPath.isEmpty) {
            final nestedVad = File(p.join(entity.path, 'silero_vad.onnx'));
            if (nestedVad.existsSync()) sherpaVadPath = nestedVad.path;
          }
        }
      }
    }
    final aligners = [
      for (final name in ggufs)
        if (name.toLowerCase().contains('aligner') ||
            name.toLowerCase().contains('alignment'))
          name,
    ];
    final dicts = <Map<String, dynamic>>[];
    if (dictDir.existsSync()) {
      final files = dictDir
          .listSync()
          .whereType<File>()
          .where((item) => item.path.toLowerCase().endsWith('.txt'))
          .toList();
      files.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
      for (final file in files) {
        final name = p.basename(file.path);
        var count = 0;
        try {
          count = file
              .readAsLinesSync(encoding: utf8)
              .where(
                (line) =>
                    line.trim().isNotEmpty &&
                    !line.startsWith(r'\\') &&
                    !line.startsWith('//'),
              )
              .length;
        } catch (_) {}
        final lower = name.toLowerCase();
        String category = 'pre';
        if (lower.contains('gpt')) {
          category = 'gpt';
        } else if (name.contains('译后') || lower.contains('post')) {
          category = 'post';
        }
        dicts.add({
          'name': name,
          'path': file.path,
          'category': category,
          'count': count,
        });
      }
    }
    return {
      'ffmpeg': ffmpeg ?? '',
      'ffprobe': ffprobe ?? '',
      'ffmpeg_error': ffmpeg == null ? appL10n.ffmpegNotFound : '',
      'asr': {
        'dir': asrDir.path,
        'models': models,
        'aligners': aligners,
        'executable': asrExe ?? '',
        'backends': fallbackAsrBackends,
        'sherpa_dir': sherpaDir.path,
        'sherpa_models': sherpaModelIds,
        'sherpa_vad_model': sherpaVadPath,
      },
      'llama': {
        'dir': llamaDir.path,
        'executable':
            _firstFile([p.join(llamaDir.path, 'llama-server.exe')]) ?? '',
        'models': llamaModels,
        'host': '127.0.0.1',
        'port': 18766,
        'endpoint': 'http://127.0.0.1:18766/v1',
        'locked': true,
        'status': 'stopped',
      },
      'dict_dir': dictDir.path,
      'gt_dicts': dicts,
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

  List<String> _listNames(Directory dir, String ext) {
    if (!dir.existsSync()) return <String>[];
    final names = dir
        .listSync()
        .whereType<File>()
        .map((item) => p.basename(item.path))
        .where((name) => name.toLowerCase().endsWith(ext))
        .toList();
    names.sort();
    return names;
  }

  @override
  bool get hasRepo => _serverPath() != null;

  String _repoRoot() {
    final server = _serverPath();
    if (server != null) return p.dirname(p.dirname(server));
    final seeds = [
      Directory.current.path,
      File(Platform.resolvedExecutable).parent.path,
    ];
    for (final seed in seeds) {
      var dir = Directory(seed);
      for (var i = 0; i < 8; i++) {
        if (Directory(p.join(dir.path, 'bin', 'crispasr')).existsSync() ||
            File(p.join(dir.path, 'engine', 'server.py')).existsSync()) {
          return dir.path;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return Directory.current.path;
  }

  String? _firstFile(List<String> paths) {
    for (final item in paths) {
      if (File(item).existsSync()) return File(item).absolute.path;
    }
    return null;
  }

  String? _python() {
    for (final name in ['python', 'python3', 'py']) {
      try {
        final result = Process.runSync(name, [
          '-c',
          'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)',
        ], runInShell: true);
        if (result.exitCode == 0) return name;
      } on ProcessException catch (_) {}
    }
    return null;
  }

  String? _serverPath() {
    final seeds = [
      Directory.current.path,
      File(Platform.resolvedExecutable).parent.path,
    ];
    for (final seed in seeds) {
      var dir = Directory(seed);
      for (var i = 0; i < 8; i++) {
        final nested = File(p.join(dir.path, 'engine', 'server.py'));
        if (nested.existsSync()) return nested.absolute.path;
        if (p.basename(dir.path).toLowerCase() == 'engine') {
          final direct = File(p.join(dir.path, 'server.py'));
          if (direct.existsSync()) return direct.absolute.path;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }
}
