import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'engine_facade.dart';
import 'http_utils.dart';
import 'jobs.dart';
import 'kikoeta_cache.dart';
import 'models.dart';
import 'settings_store.dart';

/// Pure-Dart loopback HTTP server exposing the `/api/v1/*` remote protocol on
/// Android so Kikoeta can reuse its existing `KtService` client over IPC.
///
/// The server strictly binds `127.0.0.1:0` and authenticates every request
/// with an ephemeral per-process session token handed out over Android Binder.
class KtLocalApiServer {
  KtLocalApiServer({
    required this.engine,
    String? sessionToken,
    this.authUsername = 'local',
  }) : sessionToken = sessionToken != null && sessionToken.isNotEmpty
           ? sessionToken
           : generateSessionToken();

  static const int remoteJobJsonMaxBytes = 64 * 1024 * 1024;
  static const int controlJsonMaxBytes = 4 * 1024 * 1024;
  static const String _cipherPrefix = 'v1.';
  static const int _cipherIterations = 120000;
  static final List<int> _cipherSalt = utf8.encode(
    'kikoeta-transl-settings-v1',
  );
  static const Set<String> _sourceLangs = {
    'ja',
    'en',
    'zh',
    'ko',
    'ru',
    'fr',
    'auto',
  };
  static const Set<String> _targetLangs = {
    'zh-cn',
    'zh-tw',
    'en',
    'ja',
    'ko',
    'ru',
    'fr',
  };

  final KtDartEngine engine;
  final String sessionToken;
  final String authUsername;

  HttpServer? _server;
  int? _port;
  Future<void>? _starting;

  bool get isRunning => _server != null;
  int get port => _port ?? 0;
  String get endpoint => _port == null ? '' : 'http://127.0.0.1:$_port';

  static String generateSessionToken() {
    final rng = math.Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  Future<void> start() {
    if (_server != null) return Future<void>.value();
    final inFlight = _starting;
    if (inFlight != null) return inFlight;
    final future = _bind();
    _starting = future;
    return future.whenComplete(() => _starting = null);
  }

  Future<void> _bind() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = false;
    _server = server;
    _port = server.port;
    unawaited(
      server.forEach((request) {
        unawaited(_handleSafely(request));
      }),
    );
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _port = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  Future<void> _handleSafely(HttpRequest request) async {
    try {
      await _handle(request);
    } catch (error) {
      try {
        await _error(request.response, HttpStatus.internalServerError, '$error');
      } catch (_) {
        try {
          await request.response.close();
        } catch (_) {}
      }
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');

    final path = _normalizePath(request.uri.path);
    if (!_allowRequest(request)) {
      return;
    }

    final method = request.method.toUpperCase();
    if (method == 'GET') {
      if (path == '/api/v1/health') {
        await _json(response, {
          'ok': true,
          'name': 'kikoeta-transl',
          'revision': KtDartEngine.engineRevision,
          'service': 'android_local',
        });
        return;
      }
      if (path == '/api/v1/settings') {
        await _json(response, _remoteSettingsPayload());
        return;
      }
      if (path == '/api/v1/cache') {
        await _handleCacheList(response);
        return;
      }
      if (path.startsWith('/api/v1/cache/')) {
        await _handleCacheGet(response, path);
        return;
      }
      if (path.startsWith('/api/v1/jobs/')) {
        await _handleJobGet(response, path, request.uri.queryParameters);
        return;
      }
      await _error(response, HttpStatus.notFound, 'not found');
      return;
    }

    if (method == 'PUT') {
      if (path == '/api/v1/settings') {
        await _handleSettingsPut(request);
        return;
      }
      await _error(response, HttpStatus.notFound, 'not found');
      return;
    }

    if (method == 'POST') {
      if (path == '/api/v1/jobs') {
        await _handleJobCreate(request);
        return;
      }
      if (await _handleJobAction(response, path)) {
        return;
      }
      await _error(response, HttpStatus.notFound, 'not found');
      return;
    }

    await _error(response, HttpStatus.methodNotAllowed, 'method not allowed');
  }

  bool _allowRequest(HttpRequest request) {
    final response = request.response;
    if (request.headers.value('origin') != null) {
      unawaited(
        _error(response, HttpStatus.forbidden, 'browser origins are not allowed'),
      );
      return false;
    }
    final hosts = request.headers[HttpHeaders.hostHeader] ?? const [];
    final boundPort = _port ?? 0;
    final allowedHosts = <String>{
      '127.0.0.1:$boundPort',
      'localhost:$boundPort',
      '[::1]:$boundPort',
      if (boundPort == 80) ...{'127.0.0.1', 'localhost', '[::1]'},
    };
    if (hosts.length != 1 || !allowedHosts.contains(hosts.first.toLowerCase())) {
      unawaited(
        _error(response, HttpStatus.forbidden, 'invalid local engine host'),
      );
      return false;
    }
    if (!request.uri.path.startsWith('/api/v1/')) {
      unawaited(_error(response, HttpStatus.notFound, 'not found'));
      return false;
    }
    final auth = request.headers.value(HttpHeaders.authorizationHeader);
    if (!_isAuthorized(auth)) {
      unawaited(_unauthorized(response));
      return false;
    }
    return true;
  }

  bool _isAuthorized(String? header) {
    if (header == null || header.isEmpty) return false;
    final lower = header.toLowerCase();
    if (lower.startsWith('bearer ')) {
      final token = header.substring(7).trim();
      return _constantTimeEquals(token, sessionToken);
    }
    if (lower.startsWith('basic ')) {
      try {
        final encoded = header.substring(6).trim();
        final decoded = utf8.decode(base64.decode(encoded));
        final sep = decoded.indexOf(':');
        if (sep < 0) return false;
        final user = decoded.substring(0, sep);
        final pass = decoded.substring(sep + 1);
        final userOk = _constantTimeEquals(user, authUsername);
        final passOk = _constantTimeEquals(pass, sessionToken);
        return userOk & passOk;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    var diff = aBytes.length ^ bBytes.length;
    final maxLen = math.max(aBytes.length, bBytes.length);
    for (var i = 0; i < maxLen; i++) {
      final x = i < aBytes.length ? aBytes[i] : 0;
      final y = i < bBytes.length ? bBytes[i] : 0;
      diff |= x ^ y;
    }
    return diff == 0;
  }

  Future<void> _unauthorized(HttpResponse response) async {
    response.headers.set(
      HttpHeaders.wwwAuthenticateHeader,
      'Basic realm="kikoeta-transl", charset="UTF-8"',
    );
    await _error(response, HttpStatus.unauthorized, '需要有效的本地会话凭据');
  }

  Future<void> _handleSettingsPut(HttpRequest request) async {
    final response = request.response;
    final payload = await _readJson(request, controlJsonMaxBytes);
    if (payload == null) return;
    try {
      final current = engine.settingsStore.load();
      final patch = _remoteSettingsPatch(payload);
      final translatePatch = patch['translate'];
      final openaiPatch = translatePatch is Map<String, dynamic>
          ? translatePatch['openai']
          : null;
      _dropEmptyModelFields(patch['correct']);
      _dropEmptyModelFields(openaiPatch);
      await _decryptApiKey(patch['correct'], sessionToken);
      await _decryptApiKey(openaiPatch, sessionToken);
      var updated = mergeSettings(current, patch);
      updated = _validateRemoteSettings(updated, patch);
      engine.settingsStore.save(updated);
      await _json(response, _remoteSettingsPayload());
    } on FormatException catch (error) {
      await _error(response, HttpStatus.badRequest, error.message);
    } on ArgumentError catch (error) {
      await _error(response, HttpStatus.badRequest, '${error.message}');
    }
  }

  Future<void> _handleJobCreate(HttpRequest request) async {
    final response = request.response;
    final cleanupPaths = <String>[];
    try {
      final payload = await _readJson(request, remoteJobJsonMaxBytes);
      if (payload == null) return;
      final current = engine.settingsStore.load();
      final override = _remoteSettingsOverride(payload['settings']);
      final cacheContext = _remoteCacheContext(payload);
      final flagsRaw = payload['flags'];
      if (flagsRaw != null && flagsRaw is! Map) {
        throw const FormatException('flags must be an object');
      }
      final flagsMap = flagsRaw is Map ? flagsRaw : const <Object?, Object?>{};
      final materialized = await _materializeRemoteFiles(
        payload['files'],
        proxy: current.proxy,
      );
      cleanupPaths.addAll(materialized.cleanupPaths);
      final jobRequest = JobRequest(
        files: materialized.files,
        flags: StageFlags(
          enableCorrect: flagsMap.containsKey('enable_correct')
              ? flagsMap['enable_correct'] == true
              : current.flags.enableCorrect,
          enableTranslate: flagsMap.containsKey('enable_translate')
              ? flagsMap['enable_translate'] == true
              : true,
        ),
        settingsOverride: override,
        cleanupPaths: cleanupPaths,
        cacheContext: cacheContext,
      );
      final job = engine.jobManager.create(
        jobRequest,
        source: 'kikoeta',
        resumeExisting: payload['resume_existing'] != false,
      );
      await _json(response, _remoteJobPayload(job), status: HttpStatus.created);
    } on StateError catch (error) {
      _cleanupPaths(cleanupPaths);
      await _error(response, HttpStatus.conflict, error.message);
    } on FormatException catch (error) {
      _cleanupPaths(cleanupPaths);
      await _error(response, HttpStatus.badRequest, error.message);
    } on ArgumentError catch (error) {
      _cleanupPaths(cleanupPaths);
      await _error(response, HttpStatus.badRequest, '${error.message}');
    } on FileSystemException catch (error) {
      _cleanupPaths(cleanupPaths);
      await _error(response, HttpStatus.badRequest, error.message);
    } on HttpStatusException catch (error) {
      _cleanupPaths(cleanupPaths);
      await _error(response, HttpStatus.badRequest, '$error');
    }
  }

  Future<void> _handleJobGet(
    HttpResponse response,
    String path,
    Map<String, String> query,
  ) async {
    final parts = path.split('/');
    if (parts.length == 5) {
      final job = engine.jobManager.get(parts[4]);
      if (job == null) {
        await _error(response, HttpStatus.notFound, 'job not found');
        return;
      }
      await _json(response, _remoteJobPayload(job));
      return;
    }
    if (parts.length == 6 && parts[5] == 'events') {
      final job = engine.jobManager.get(parts[4]);
      if (job == null) {
        await _error(response, HttpStatus.notFound, 'job not found');
        return;
      }
      final after = int.tryParse(query['after'] ?? '0') ?? 0;
      final payload = await engine.events(
        parts[4],
        after,
        timeout: const Duration(seconds: 20),
      );
      await _json(response, payload);
      return;
    }
    if (parts.length == 7 && parts[5] == 'files') {
      final job = engine.jobManager.get(parts[4]);
      final index = int.tryParse(parts[6]);
      if (job == null || index == null || index < 0) {
        await _error(response, HttpStatus.notFound, 'file not found');
        return;
      }
      final outputs = <String>[
        for (final result in job.results) ...result.outputs,
      ];
      if (index >= outputs.length) {
        await _error(response, HttpStatus.notFound, 'file not found');
        return;
      }
      final file = File(outputs[index]);
      if (!file.existsSync()) {
        await _error(response, HttpStatus.notFound, 'file not found');
        return;
      }
      await _sendBytes(
        response,
        HttpStatus.ok,
        await file.readAsBytes(),
        contentType: 'application/octet-stream',
      );
      return;
    }
    await _error(response, HttpStatus.notFound, 'not found');
  }

  Future<bool> _handleJobAction(HttpResponse response, String path) async {
    final parts = path.split('/');
    if (parts.length != 6 ||
        parts[1] != 'api' ||
        parts[2] != 'v1' ||
        parts[3] != 'jobs') {
      return false;
    }
    final jobId = parts[4];
    final action = parts[5];
    if (action != 'cancel' && action != 'preempt' && action != 'resume') {
      return false;
    }
    try {
      if (action == 'cancel') {
        engine.jobManager.cancel(jobId);
        await _json(response, {'ok': true});
        return true;
      }
      if (action == 'preempt') {
        final job = engine.jobManager.preempt(jobId);
        await _json(response, _remoteJobPayload(job));
        return true;
      }
      final job = engine.jobManager.resume(jobId);
      await _json(response, _remoteJobPayload(job));
      return true;
    } on ArgumentError catch (error) {
      final message = '${error.message}';
      final status = message.contains('未找到任务')
          ? HttpStatus.notFound
          : HttpStatus.badRequest;
      await _error(response, status, message);
      return true;
    } on StateError catch (error) {
      await _error(response, HttpStatus.conflict, error.message);
      return true;
    }
  }

  Future<void> _handleCacheList(HttpResponse response) async {
    final entries = engine.cacheStore.list();
    for (final entry in entries) {
      final files = entry['files'];
      if (files is List) {
        for (var i = 0; i < files.length; i++) {
          final item = files[i];
          if (item is Map) {
            item['download_url'] = '/api/v1/cache/${entry['job_id']}/files/$i';
          }
        }
      }
    }
    await _json(response, {'entries': entries});
  }

  Future<void> _handleCacheGet(HttpResponse response, String path) async {
    final parts = path.split('/');
    if (parts.length != 7 || parts[5] != 'files') {
      await _error(response, HttpStatus.notFound, 'not found');
      return;
    }
    final index = int.tryParse(parts[6]);
    if (index == null || index < 0) {
      await _error(response, HttpStatus.notFound, 'cached file not found');
      return;
    }
    try {
      final cached = engine.cacheStore.readCachedLyric(parts[4], index);
      await _sendBytes(
        response,
        HttpStatus.ok,
        cached.bytes,
        contentType: 'application/octet-stream',
      );
    } on FileSystemException {
      await _error(response, HttpStatus.notFound, 'cached file not found');
    }
  }

  Map<String, dynamic> _remoteJobPayload(Job job) {
    var index = 0;
    final results = <Map<String, dynamic>>[];
    for (final result in job.results) {
      final urls = <String>[
        for (var offset = 0; offset < result.outputs.length; offset++)
          '/api/v1/jobs/${job.jobId}/files/${index + offset}',
      ];
      index += result.outputs.length;
      results.add({
        ...result.toMap(),
        'download_urls': urls,
      });
    }
    return {
      ...job.toMap(),
      'results': results,
    };
  }

  Map<String, dynamic> _remoteSettingsPayload() {
    final settings = engine.settingsStore.load();
    return {
      'flags': {
        'enable_correct': settings.flags.enableCorrect,
        'enable_translate': settings.flags.enableTranslate,
      },
      'correct': {
        'provider': settings.correct.provider,
        'configured': _isModelConfigured(
          settings.correct.baseUrl,
          settings.correct.model,
          settings.correct.apiKey,
        ),
      },
      'translate': {
        'provider': settings.translate.provider,
        'enable_thinking': settings.translate.enableThinking,
        'index_compat': settings.translate.indexCompat,
        'openai': {
          'configured': _isModelConfigured(
            settings.translate.openai.baseUrl,
            settings.translate.openai.model,
            settings.translate.openai.apiKey,
          ),
        },
      },
    };
  }

  static bool _isModelConfigured(String baseUrl, String model, String apiKey) =>
      baseUrl.trim().isNotEmpty &&
      model.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty;

  static const Map<String, Object?> _remoteSettingsAllowed = {
    'flags': {
      'enable_correct': null,
      'enable_translate': null,
    },
    'correct': {
      'provider': null,
      'base_url': null,
      'model': null,
      'api_key': null,
    },
    'translate': {
      'provider': null,
      'enable_thinking': null,
      'index_compat': null,
      'openai': {
        'base_url': null,
        'model': null,
        'api_key': null,
      },
    },
  };

  Map<String, dynamic> _remoteSettingsPatch(
    Object? raw, [
    Map<String, Object?> allowed = _remoteSettingsAllowed,
  ]) {
    if (raw is! Map) {
      throw const FormatException('settings must be an object');
    }
    final result = <String, dynamic>{};
    for (final entry in allowed.entries) {
      if (!raw.containsKey(entry.key)) continue;
      final value = raw[entry.key];
      final sub = entry.value;
      if (sub == null) {
        result[entry.key] = value;
      } else {
        result[entry.key] = _remoteSettingsPatch(
          value,
          sub as Map<String, Object?>,
        );
      }
    }
    return result;
  }

  void _dropEmptyModelFields(Object? group) {
    if (group is! Map<String, dynamic>) return;
    for (final field in const ['base_url', 'model', 'api_key']) {
      final value = group[field];
      if (value is String && value.trim().isEmpty) {
        group.remove(field);
      }
    }
  }

  Future<void> _decryptApiKey(Object? group, String password) async {
    if (group is! Map<String, dynamic>) return;
    final value = group['api_key'];
    if (value is String && value.isNotEmpty) {
      group['api_key'] = await _decryptField(value, password);
    }
  }

  Future<String> _decryptField(String value, String password) async {
    if (!value.startsWith(_cipherPrefix)) {
      throw const FormatException('不支持的密钥加密格式');
    }
    final encoded = value.substring(_cipherPrefix.length);
    final padded = base64Url.normalize(encoded);
    final List<int> blob;
    try {
      blob = base64Url.decode(padded);
    } catch (_) {
      throw const FormatException('密钥密文格式错误');
    }
    if (blob.length < 12 + 16) {
      throw const FormatException('密钥密文长度无效');
    }
    final nonce = blob.sublist(0, 12);
    final macBytes = blob.sublist(blob.length - 16);
    final cipherText = blob.sublist(12, blob.length - 16);
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _cipherIterations,
      bits: 256,
    );
    final secretKey = await pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: _cipherSalt,
    );
    final algorithm = AesGcm.with256bits();
    try {
      final plain = await algorithm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: secretKey,
      );
      return utf8.decode(plain);
    } on SecretBoxAuthenticationError {
      throw const FormatException('密钥解密失败，请检查会话凭据');
    }
  }

  AppSettings _validateRemoteSettings(
    AppSettings settings,
    Map<String, dynamic> patch,
  ) {
    final translatePatch = patch['translate'];
    final openaiPatch = translatePatch is Map<String, dynamic>
        ? translatePatch['openai']
        : null;
    final openaiConfigured = _isModelConfigured(
      settings.translate.openai.baseUrl,
      settings.translate.openai.model,
      settings.translate.openai.apiKey,
    );
    final correctConfigured = _isModelConfigured(
      settings.correct.baseUrl,
      settings.correct.model,
      settings.correct.apiKey,
    );
    _requireCompleteGroup('翻译模型', openaiConfigured, openaiPatch);
    _requireCompleteGroup('矫正模型', correctConfigured, patch['correct']);
    final requested = translatePatch is Map<String, dynamic>
        ? translatePatch['index_compat']
        : null;
    if (requested == true && !openaiConfigured) {
      throw const FormatException(
        '启用 Index 兼容模式前，请先完整填写翻译模型的接口地址、模型名称和 API Key',
      );
    }
    if (settings.translate.indexCompat && !openaiConfigured) {
      return settings.copyWith(
        translate: settings.translate.copyWith(indexCompat: false),
      );
    }
    return settings;
  }

  void _requireCompleteGroup(String label, bool configured, Object? patch) {
    if (patch is! Map<String, dynamic>) return;
    final touched = const ['base_url', 'api_key'].any(
      (field) => '${patch[field] ?? ''}'.trim().isNotEmpty,
    );
    if (touched && !configured) {
      throw FormatException(
        '修改$label的接口地址或 API Key 时，需要同时填写接口地址、模型名称和 API Key',
      );
    }
  }

  Map<String, dynamic> _remoteSettingsOverride(Object? raw) {
    if (raw == null) return const {};
    if (raw is! Map) {
      throw const FormatException('settings must be an object');
    }
    final out = <String, dynamic>{};
    for (final entry in raw.entries) {
      final key = '${entry.key}';
      final value = entry.value;
      if (key == 'source_lang') {
        if (value is! String || !_sourceLangs.contains(value)) {
          throw const FormatException('unsupported source_lang');
        }
        out[key] = value;
      } else if (key == 'target_lang') {
        if (value is! String || !_targetLangs.contains(value)) {
          throw const FormatException('unsupported target_lang');
        }
        out[key] = value;
      } else if (key == 'output') {
        if (value is! Map) {
          throw const FormatException('settings.output must be an object');
        }
        final outputMap = <String, dynamic>{};
        for (final fieldEntry in value.entries) {
          final field = '${fieldEntry.key}';
          final option = fieldEntry.value;
          if (field == 'preset' && outputPresets.contains(option)) {
            outputMap[field] = option;
            continue;
          }
          if (field == 'formats' &&
              option is List &&
              option.isNotEmpty &&
              option.every(
                (item) => item is String && outputFormats.contains(item),
              )) {
            outputMap[field] = option;
            continue;
          }
          if (field == 'content_mode' && outputContentModes.contains(option)) {
            outputMap[field] = option;
            continue;
          }
          if (field == 'bilingual' && option is bool) {
            outputMap[field] = option;
            continue;
          }
          if (field == 'lrc_bilingual_style' &&
              lrcBilingualStyles.contains(option)) {
            outputMap[field] = option;
            continue;
          }
          if (field == 'lrc_timestamp_precision' &&
              option is int &&
              lrcTimestampPrecisions.contains(option)) {
            outputMap[field] = option;
            continue;
          }
          throw FormatException('unsupported output setting: $field');
        }
        out[key] = outputMap;
      } else {
        throw FormatException('unsupported remote setting: $key');
      }
    }
    return out;
  }

  Map<String, dynamic> _remoteCacheContext(Map<String, dynamic> payload) {
    final raw = payload['cache'];
    if (raw is! Map) return const {};
    final workId = '${raw['work_id'] ?? ''}'.trim();
    final paths = raw['track_paths'];
    if (workId.isEmpty || paths is! List) return const {};
    return {
      'work_id': workId,
      'track_paths': [for (final item in paths) '$item'.trim()],
      'source_base': normalizeSourceBase(raw['source_base']),
    };
  }

  Future<({List<String> files, List<String> cleanupPaths})>
  _materializeRemoteFiles(
    Object? items, {
    required String proxy,
  }) async {
    if (items is! List) {
      throw const FormatException('files must be a list');
    }
    final batchId = _randomHex(16);
    final uploadDir = Directory(
      p.join(engine.paths.workDir, 'remote', batchId),
    );
    final files = <String>[];
    final cleanupPaths = <String>[];
    try {
      for (var index = 0; index < items.length; index++) {
        final item = items[index];
        if (item is! Map) {
          throw FormatException(
            'file at index $index must be an object containing content_base64 or url',
          );
        }
        final encoded = item['content_base64'] ?? '';
        final sourceUrl = item['url'] ?? '';
        if (encoded is! String || sourceUrl is! String) {
          throw FormatException(
            'content_base64 and url at index $index must be strings',
          );
        }
        final trimmedUrl = sourceUrl.trim();
        if (encoded.isNotEmpty == trimmedUrl.isNotEmpty) {
          throw FormatException(
            'file at index $index must provide exactly one of content_base64 or url',
          );
        }
        final name = _remoteFileName(item['name'], trimmedUrl, index);
        await uploadDir.create(recursive: true);
        if (cleanupPaths.isEmpty) {
          cleanupPaths.add(uploadDir.path);
        }
        final target = File(
          p.join(uploadDir.path, '${index.toString().padLeft(3, '0')}_$name'),
        );
        if (trimmedUrl.isNotEmpty) {
          final headersRaw = item['headers'];
          if (headersRaw != null && headersRaw is! Map) {
            throw FormatException(
              'headers for file at index $index must be an object',
            );
          }
          final headers = <String, String>{
            if (headersRaw is Map)
              for (final entry in headersRaw.entries)
                '${entry.key}': '${entry.value}',
          };
          await _downloadHttpFile(trimmedUrl, target, headers, proxy: proxy);
        } else {
          final bytes = base64.decode(encoded);
          await target.writeAsBytes(bytes, flush: true);
        }
        files.add(target.path);
      }
      if (files.isEmpty) {
        throw const FormatException('没有输入文件');
      }
      return (files: files, cleanupPaths: cleanupPaths);
    } catch (_) {
      _cleanupPaths(cleanupPaths);
      rethrow;
    }
  }

  Future<void> _downloadHttpFile(
    String url,
    File target,
    Map<String, String> headers, {
    required String proxy,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw FormatException('不支持的音频地址：$url');
    }
    final client = createHttpClient(proxy: proxy);
    try {
      final response = await client
          .get(uri, headers: headers)
          .timeout(const Duration(minutes: 5));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpStatusException(
          response.statusCode,
          responseErrorDetail(response.statusCode, response.body),
        );
      }
      await target.writeAsBytes(response.bodyBytes, flush: true);
    } finally {
      client.close();
    }
  }

  String _remoteFileName(Object? value, String sourceUrl, int index) {
    var raw = '${value ?? ''}'.trim();
    if (raw.isEmpty && sourceUrl.isNotEmpty) {
      final uri = Uri.tryParse(sourceUrl);
      if (uri != null && uri.pathSegments.isNotEmpty) {
        raw = Uri.decodeComponent(uri.pathSegments.last);
      }
    }
    final base = p.basename(raw.replaceAll('\\', '/'));
    final sanitized = base
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceFirst(RegExp(r'[ .]+$'), '');
    return sanitized.isEmpty ? 'input_$index' : sanitized;
  }

  void _cleanupPaths(List<String> paths) {
    for (final raw in paths) {
      try {
        final dir = Directory(raw);
        if (dir.existsSync()) {
          dir.deleteSync(recursive: true);
          continue;
        }
        final file = File(raw);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>?> _readJson(HttpRequest request, int limit) async {
    final response = request.response;
    final transferEncoding = request.headers.value(
      HttpHeaders.transferEncodingHeader,
    );
    final lengths = request.headers[HttpHeaders.contentLengthHeader] ?? const [];
    if (transferEncoding != null || lengths.length > 1) {
      await _error(
        response,
        HttpStatus.badRequest,
        'expected a single Content-Length without Transfer-Encoding',
      );
      return null;
    }
    if (lengths.isEmpty) {
      return <String, dynamic>{};
    }
    final lengthText = lengths.first.trim();
    if (!RegExp(r'^[0-9]+$').hasMatch(lengthText)) {
      await _error(response, HttpStatus.badRequest, 'invalid Content-Length');
      return null;
    }
    final length = int.parse(lengthText);
    if (length > limit) {
      await _error(
        response,
        HttpStatus.requestEntityTooLarge,
        'JSON request exceeds the ${limit ~/ (1024 * 1024)} MiB limit',
      );
      return null;
    }
    if (length == 0) {
      return <String, dynamic>{};
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request.timeout(const Duration(seconds: 30))) {
      builder.add(chunk);
      if (builder.length > limit) {
        await _error(
          response,
          HttpStatus.requestEntityTooLarge,
          'JSON request exceeds the ${limit ~/ (1024 * 1024)} MiB limit',
        );
        return null;
      }
    }
    final bytes = builder.takeBytes();
    if (bytes.length != length) {
      await _error(
        response,
        HttpStatus.badRequest,
        'expected a complete JSON object',
      );
      return null;
    }
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) {
        await _error(
          response,
          HttpStatus.badRequest,
          'expected a complete JSON object',
        );
        return null;
      }
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      await _error(
        response,
        HttpStatus.badRequest,
        'expected a complete JSON object',
      );
      return null;
    }
  }

  String _normalizePath(String path) {
    if (path.length > 1 && path.endsWith('/')) {
      return path.replaceFirst(RegExp(r'/+$'), '');
    }
    return path.isEmpty ? '/' : path;
  }

  String _randomHex(int byteLength) {
    final rng = math.Random.secure();
    final buf = StringBuffer();
    for (var i = 0; i < byteLength; i++) {
      buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  Future<void> _json(
    HttpResponse response,
    Map<String, dynamic> payload, {
    int status = HttpStatus.ok,
  }) => _sendBytes(
    response,
    status,
    utf8.encode(jsonEncode(payload)),
    contentType: 'application/json; charset=utf-8',
  );

  Future<void> _error(HttpResponse response, int status, String message) =>
      _json(response, {'error': message}, status: status);

  Future<void> _sendBytes(
    HttpResponse response,
    int status,
    List<int> body, {
    required String contentType,
  }) async {
    response.statusCode = status;
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    response.headers.set(HttpHeaders.contentLengthHeader, body.length);
    if (body.isNotEmpty) {
      response.add(body);
    }
    await response.close();
  }
}
