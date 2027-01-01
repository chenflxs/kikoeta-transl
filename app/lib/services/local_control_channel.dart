import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kt_engine/kt_engine.dart';

import '../app_state.dart';
import 'dart_engine_client.dart';

/// Dart side of the Android local IPC control channel (`com.kikoeta.transl/local_control`).
///
/// Bound before `runApp()` so headless `bindService()` cold starts can spin up
/// the pure-Dart loopback `/api/v1/*` server without requiring a visible Activity.
class KtLocalControlChannel {
  KtLocalControlChannel._();

  static final KtLocalControlChannel instance = KtLocalControlChannel._();
  static const MethodChannel _channel = MethodChannel(
    'com.kikoeta.transl/local_control',
  );

  AppState? _appState;
  KtLocalApiServer? _server;
  Future<Map<String, Object>>? _starting;
  bool _bound = false;
  bool _lastRunning = false;
  int _lastProgressPct = -1;

  void bind(AppState appState) {
    if (!Platform.isAndroid || _bound) return;
    _bound = true;
    _appState = appState;
    _channel.setMethodCallHandler(_handleMethodCall);
    appState.addListener(_syncForegroundState);
    unawaited(_signalReady());
  }

  Future<void> _signalReady() async {
    try {
      await _channel.invokeMethod<void>('channelReady');
    } catch (_) {
      // Ignore if running without KtEngineHost (e.g. unit/widget tests).
    }
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'ensureServerStarted':
        return _ensureServerStarted();
      default:
        throw MissingPluginException('Not implemented: ${call.method}');
    }
  }

  Future<Map<String, Object>> _ensureServerStarted() {
    final existing = _server;
    if (existing != null && existing.isRunning) {
      return Future<Map<String, Object>>.value(_sessionPayload(existing));
    }
    final inFlight = _starting;
    if (inFlight != null) return inFlight;
    final future = _startServer();
    _starting = future;
    return future.whenComplete(() => _starting = null);
  }

  Future<Map<String, Object>> _startServer() async {
    final state = _appState;
    if (state == null) {
      throw StateError('AppState is not bound');
    }
    final ok = await state.engine.ensureStarted();
    final client = state.engine;
    if (!ok || client is! DartEngineClient || client.rawEngine == null) {
      throw StateError(state.engine.startupError ?? 'Dart engine failed to start');
    }
    final existing = _server;
    if (existing != null && existing.isRunning) {
      return _sessionPayload(existing);
    }
    final server = KtLocalApiServer(engine: client.rawEngine!);
    await server.start();
    _server = server;
    return _sessionPayload(server);
  }

  Map<String, Object> _sessionPayload(KtLocalApiServer server) => {
    'port': server.port,
    'endpoint': server.endpoint,
    'token': server.sessionToken,
    'capabilities': const ['settings_v1'],
  };

  void _syncForegroundState() {
    final state = _appState;
    if (state == null) return;
    final running = state.hasActiveJob;
    final progressPct = (state.jobProgress.clamp(0.0, 1.0) * 100).round();
    if (running == _lastRunning && (!running || progressPct == _lastProgressPct)) {
      return;
    }
    _lastRunning = running;
    _lastProgressPct = running ? progressPct : -1;
    unawaited(
      _channel
          .invokeMethod<void>('updateForegroundState', {
            'running': running,
            'title': 'Kikoeta Transl',
            'progress': state.jobProgress,
          })
          .catchError((_) {}),
    );
  }

  Future<void> dispose() async {
    _appState?.removeListener(_syncForegroundState);
    final server = _server;
    _server = null;
    if (server != null) {
      await server.stop();
    }
  }
}
