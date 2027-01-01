import 'dart:io';

import 'package:kt_engine/kt_engine.dart';

import 'dart_engine_client.dart';
import 'python_engine_client.dart';

const List<String> desktopFallbackAsrBackends = [
  'qwen3-1.7b',
  'haas',
  'haas-ja-v1.5',
  'whisper',
];

const List<String> mobileFallbackAsrBackends = [
  'kanaria',
  'haas-ja-v1.0-dialogue',
  'haas-ja-v1.5',
];

List<String> get fallbackAsrBackends => EngineClient.useDartEngine
    ? mobileFallbackAsrBackends
    : desktopFallbackAsrBackends;

abstract class EngineClient {
  static const int port = 18765;

  /// Only mobile (Android / iOS) runs the pure Dart `kt_engine` + `sherpa-onnx`.
  /// Windows and other desktop platforms continue using the Python backend.
  static bool get useDartEngine => Platform.isAndroid || Platform.isIOS;

  factory EngineClient({
    String? baseUrl,
    SherpaRuntime? sherpaRuntime,
    AudioDecoder? audioDecoder,
  }) {
    if (useDartEngine) {
      return DartEngineClient(
        baseUrl: baseUrl ?? 'in-process://kt-dart-engine',
        sherpaRuntime: sherpaRuntime,
        audioDecoder: audioDecoder,
      );
    }
    return PythonEngineClient(baseUrl: baseUrl ?? 'http://127.0.0.1:$port');
  }

  String get baseUrl;
  set baseUrl(String value);

  String? get startupError;
  set startupError(String? value);

  Future<bool> health({Duration timeout = const Duration(seconds: 2)});
  Future<bool> ensureStarted();
  Future<bool> restart();
  Future<void> shutdown();
  Future<void> forceShutdown();
  Future<Map<String, dynamic>> settings();
  Future<Map<String, dynamic>> crispAsrStatus();
  Future<Map<String, dynamic>> crispAsrReleases();
  Future<Map<String, dynamic>> crispAsrUpdateStatus();
  Future<Map<String, dynamic>> installCrispAsr(int assetId);
  Future<Map<String, dynamic>> cancelCrispAsrUpdate();
  Future<Map<String, dynamic>> ffmpegStatus();
  Future<Map<String, dynamic>> ffmpegReleases();
  Future<Map<String, dynamic>> ffmpegUpdateStatus();
  Future<Map<String, dynamic>> installFfmpeg({int? assetId});
  Future<Map<String, dynamic>> cancelFfmpegUpdate();
  Future<Map<String, dynamic>> sherpaStatus();
  Future<Map<String, dynamic>> sherpaReleases();
  Future<Map<String, dynamic>> sherpaUpdateStatus();
  Future<Map<String, dynamic>> installSherpa({
    bool includeVad = true,
    String flavor = 'auto',
  });
  Future<Map<String, dynamic>> cancelSherpaUpdate();
  Future<Map<String, dynamic>> crispAsrModelCatalog();
  Future<Map<String, dynamic>> crispAsrModelDownloadStatus();
  Future<Map<String, dynamic>> downloadCrispAsrModel(
    String modelId, {
    bool useMirror = false,
  });
  Future<Map<String, dynamic>> cancelCrispAsrModelDownload();
  Future<Map<String, dynamic>> sherpaModelCatalog();
  Future<Map<String, dynamic>> sherpaModelDownloadStatus();
  Future<Map<String, dynamic>> downloadSherpaModel(
    String modelId, {
    bool useMirror = false,
  });
  Future<Map<String, dynamic>> cancelSherpaModelDownload();
  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> body);
  Future<Map<String, dynamic>> tools();
  Future<List<String>> listOpenAiModels({
    required String baseUrl,
    String apiKey = '',
    String kind = '',
  });
  Future<Map<String, dynamic>> createJob({
    required List<String> files,
    required bool enableCorrect,
    required bool enableTranslate,
    String additionalText = '',
    List<String> additionalFiles = const [],
  });
  Future<Map<String, dynamic>> job(String id);
  Future<List<Map<String, dynamic>>> jobs();
  Future<List<Map<String, dynamic>>> recentJobs();
  Future<int> deleteRecentCache(String jobId);
  Future<void> deleteRecentJob(String jobId);
  Future<int> deleteAllRecentJobs();
  Future<List<Map<String, dynamic>>> llsCache();
  Future<void> pushLlsCachedFile(String jobId, int index);
  Future<Map<String, dynamic>> events(String id, int after);
  Future<void> cancel(String id);
  Map<String, dynamic> scanBundled();
  bool get hasRepo;
}
