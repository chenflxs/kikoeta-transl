import 'dart:async';
import 'dart:io';

import 'package:kt_engine/kt_engine.dart';
import 'package:path/path.dart' as p;

const String kSileroVadId = 'silero-vad';
const String kSileroVadFileName = 'silero_vad.onnx';
const int kSileroVadExpectedBytes = 643854;
const String kSileroVadUrl =
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx';
const String kSileroVadMirrorUrl =
    'https://gh-proxy.com/https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx';

class MobileModelFile {
  const MobileModelFile({
    required this.relativePath,
    required this.expectedBytes,
  });

  final String relativePath;
  final int expectedBytes;
}

class MobileSherpaModelSpec {
  const MobileSherpaModelSpec({
    required this.id,
    required this.name,
    required this.shortName,
    required this.backend,
    required this.folder,
    required this.repo,
    required this.paramsLabel,
    required this.sizeLabel,
    required this.speedHint,
    required this.memoryHint,
    required this.description,
    required this.files,
  });

  final String id;
  final String name;
  final String shortName;
  final String backend;
  final String folder;
  final String repo;
  final String paramsLabel;
  final String sizeLabel;
  final String speedHint;
  final String memoryHint;
  final String description;
  final List<MobileModelFile> files;
}

const List<MobileSherpaModelSpec> kMobileSherpaModels = [
  MobileSherpaModelSpec(
    id: 'kanaria',
    name: 'Kanaria v1.0',
    shortName: 'Kanaria',
    backend: 'kanaria',
    folder: 'kanaria-v1.0',
    repo: 'Parakeet-Inc/kanaria',
    paramsLabel: '262M · INT8',
    sizeLabel: '~268 MB',
    speedHint: '6×–12× 实时',
    memoryHint: '~0.35 GB',
    description: '最轻最快、发热最低，适合长轨离线与配合 LLM 校对。',
    files: [
      MobileModelFile(
        relativePath: 'onnx/v1_0/encoder.q8.onnx',
        expectedBytes: 264416316,
      ),
      MobileModelFile(
        relativePath: 'onnx/v1_0/decoder.onnx',
        expectedBytes: 11796276,
      ),
      MobileModelFile(
        relativePath: 'onnx/v1_0/joiner.onnx',
        expectedBytes: 10748942,
      ),
      MobileModelFile(
        relativePath: 'onnx/v1_0/tokens.txt',
        expectedBytes: 45861,
      ),
    ],
  ),
  MobileSherpaModelSpec(
    id: 'haas-ja-v1.5',
    name: 'Haas-ja v1.5 (INT8)',
    shortName: 'Haas v1.5',
    backend: 'haas-ja-v1.5',
    folder: 'haas-ja-v1.5',
    repo: 'mikasa0231/Haas-ja-v1.5-sherpa-onnx-int8-fast',
    paramsLabel: '616M · INT8',
    sizeLabel: '~610 MB',
    speedHint: '3×–6× 实时',
    memoryHint: '~0.70 GB',
    description: '综合精度最高，耳语 / ASMR 与强抗噪表现突出。',
    files: [
      MobileModelFile(
        relativePath: 'encoder.tuned.onnx',
        expectedBytes: 653411861,
      ),
      MobileModelFile(
        relativePath: 'decoder.onnx',
        expectedBytes: 15793936,
      ),
      MobileModelFile(
        relativePath: 'joiner.onnx',
        expectedBytes: 12158641,
      ),
      MobileModelFile(
        relativePath: 'tokens.txt',
        expectedBytes: 28704,
      ),
    ],
  ),
];

MobileSherpaModelSpec? findMobileSherpaModel(String id) {
  final normalized = id.trim().toLowerCase();
  for (final spec in kMobileSherpaModels) {
    if (spec.id.toLowerCase() == normalized ||
        spec.backend.toLowerCase() == normalized ||
        spec.folder.toLowerCase() == normalized) {
      return spec;
    }
  }
  return null;
}

class MobileModelManager {
  MobileModelManager({
    HttpClient Function()? httpClientFactory,
    this.hfBaseUrlOverride,
    this.vadUrlOverride,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final HttpClient Function() _httpClientFactory;
  final String? hfBaseUrlOverride;
  final String? vadUrlOverride;

  String _phase = 'idle';
  String _modelId = '';
  double _progress = 0;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  String _currentFile = '';
  String _error = '';
  bool _cancelRequested = false;
  HttpClient? _activeClient;
  Future<void>? _activeTask;

  static const Set<int> _redirectStatuses = {301, 302, 303, 307, 308};

  bool get isBusy => _phase == 'downloading';

  Map<String, dynamic> status() => <String, dynamic>{
    'phase': _phase,
    'model_id': _modelId,
    'progress': _progress.clamp(0.0, 1.0),
    'downloaded_bytes': _downloadedBytes,
    'total_bytes': _totalBytes,
    'current_file': _currentFile,
    'error': _error,
  };

  Map<String, dynamic> sherpaStatus(Directory modelsDir) {
    final scan = scanSherpaModels(modelsDir);
    return <String, dynamic>{
      'installed': true,
      'version': 'built-in',
      'dir': modelsDir.path,
      'vad_installed': scan.vadModelPath.isNotEmpty,
      'vad_path': scan.vadModelPath,
      'model_count': scan.models.length,
    };
  }

  Map<String, dynamic> catalog(Directory modelsDir) {
    final scan = scanSherpaModels(modelsDir);
    final byId = <String, SherpaModelSpec>{};
    for (final spec in scan.models) {
      byId[spec.id.toLowerCase()] = spec;
      byId[spec.backendName.toLowerCase()] = spec;
    }
    final models = <Map<String, dynamic>>[];
    for (final entry in kMobileSherpaModels) {
      final localDir = Directory(p.join(modelsDir.path, entry.folder));
      final inspected = inspectSherpaModelDir(
        localDir,
        backendHint: entry.backend,
      );
      final matched =
          inspected ??
          byId[entry.id.toLowerCase()] ??
          byId[entry.backend.toLowerCase()];
      models.add(<String, dynamic>{
        'id': entry.id,
        'name': entry.name,
        'short_name': entry.shortName,
        'backend': entry.backend,
        'folder': entry.folder,
        'params_label': entry.paramsLabel,
        'size_label': entry.sizeLabel,
        'speed_hint': entry.speedHint,
        'memory_hint': entry.memoryHint,
        'description': entry.description,
        'installed': matched != null,
        'dir': matched?.dirPath ?? localDir.path,
      });
    }
    return <String, dynamic>{
      'sherpa_dir': modelsDir.path,
      'vad_installed': scan.vadModelPath.isNotEmpty,
      'vad_path': scan.vadModelPath,
      'models': models,
    };
  }

  Map<String, dynamic> startDownload(
    String modelId,
    Directory modelsDir, {
    bool useMirror = false,
    bool ensureVad = true,
  }) {
    if (isBusy) return status();
    final isVadOnly = modelId == kSileroVadId;
    final spec = isVadOnly ? null : findMobileSherpaModel(modelId);
    if (!isVadOnly && spec == null) {
      throw ArgumentError('未知的移动端模型：$modelId');
    }

    _phase = 'downloading';
    _modelId = modelId;
    _progress = 0;
    _downloadedBytes = 0;
    _totalBytes = 0;
    _currentFile = '准备下载…';
    _error = '';
    _cancelRequested = false;

    final task = _runDownload(
      isVadOnly: isVadOnly,
      spec: spec,
      modelsDir: modelsDir,
      useMirror: useMirror,
      ensureVad: ensureVad,
    );
    _activeTask = task;
    unawaited(
      task.whenComplete(() {
        if (identical(_activeTask, task)) {
          _activeTask = null;
        }
      }),
    );
    return status();
  }

  Future<void> waitForActiveDownload() async {
    final active = _activeTask;
    if (active != null) await active;
  }

  Map<String, dynamic> cancelDownload() {
    if (!isBusy) return status();
    _cancelRequested = true;
    _currentFile = '正在取消…';
    try {
      _activeClient?.close(force: true);
    } catch (_) {}
    _activeClient = null;
    return status();
  }

  Future<Map<String, dynamic>> importLocalDirectory(
    String sourceDirPath,
    Directory modelsDir,
  ) async {
    final sourceDir = Directory(sourceDirPath.trim());
    if (!sourceDir.existsSync()) {
      throw FileSystemException('未找到所选目录', sourceDirPath);
    }
    await modelsDir.create(recursive: true);

    final inspected = inspectSherpaModelDir(sourceDir);
    if (inspected != null) {
      final matched =
          findMobileSherpaModel(inspected.id) ??
          findMobileSherpaModel(inspected.backendName);
      final targetFolder = matched?.folder ?? inspected.id;
      final destDir = Directory(p.join(modelsDir.path, targetFolder));
      await destDir.create(recursive: true);
      final filesToCopy = [
        inspected.encoderPath,
        inspected.decoderPath,
        inspected.joinerPath,
        inspected.tokensPath,
      ];
      for (final filePath in filesToCopy) {
        final targetPath = p.join(destDir.path, p.basename(filePath));
        if (p.normalize(File(filePath).absolute.path) !=
            p.normalize(File(targetPath).absolute.path)) {
          await File(filePath).copy(targetPath);
        }
      }
      final copied = inspectSherpaModelDir(
        destDir,
        backendHint: matched?.backend,
      );
      if (copied == null) {
        throw const FormatException('导入后校验模型文件失败');
      }
      return copied.toMap();
    }

    final directVad = File(p.join(sourceDir.path, kSileroVadFileName));
    if (directVad.existsSync()) {
      final destVad = File(p.join(modelsDir.path, kSileroVadFileName));
      if (p.normalize(directVad.absolute.path) !=
          p.normalize(destVad.absolute.path)) {
        await directVad.copy(destVad.path);
      }
      return <String, dynamic>{
        'id': kSileroVadId,
        'backend': kSileroVadId,
        'vad_model_path': destVad.path,
      };
    }

    throw const FormatException(
      '所选目录中未找到完整的 sherpa-onnx 模型文件（需要 encoder / decoder / joiner .onnx 与 tokens.txt）或 silero_vad.onnx',
    );
  }

  Future<void> deleteModel(String modelId, Directory modelsDir) async {
    if (modelId == kSileroVadId) {
      final vadFile = File(p.join(modelsDir.path, kSileroVadFileName));
      if (vadFile.existsSync()) await vadFile.delete();
      return;
    }
    final spec = findMobileSherpaModel(modelId);
    final normalizedTarget = modelId.trim().toLowerCase();
    final targetBackend = spec?.backend.toLowerCase();
    final candidatePaths = <String>{
      if (spec != null) p.join(modelsDir.path, spec.folder),
      p.join(modelsDir.path, modelId),
      for (final scanned in scanSherpaModels(modelsDir).models)
        if (scanned.id.toLowerCase() == normalizedTarget ||
            scanned.backendName.toLowerCase() == normalizedTarget ||
            (targetBackend != null &&
                scanned.backendName.toLowerCase() == targetBackend))
          scanned.dirPath,
    };
    for (final dirPath in candidatePaths) {
      final dir = Directory(dirPath);
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
    }
  }

  Future<void> _runDownload({
    required bool isVadOnly,
    required MobileSherpaModelSpec? spec,
    required Directory modelsDir,
    required bool useMirror,
    required bool ensureVad,
  }) async {
    final createdPartFiles = <File>[];
    try {
      await modelsDir.create(recursive: true);
      final queue =
          <({
            List<String> urls,
            File dest,
            int expectedBytes,
            String label,
          })>[];

      final vadFile = File(p.join(modelsDir.path, kSileroVadFileName));
      if (isVadOnly || (ensureVad && !vadFile.existsSync())) {
        final vadUrls = vadUrlOverride != null
            ? [vadUrlOverride!]
            : (useMirror
                  ? const [kSileroVadMirrorUrl, kSileroVadUrl]
                  : const [kSileroVadUrl, kSileroVadMirrorUrl]);
        queue.add((
          urls: vadUrls,
          dest: vadFile,
          expectedBytes: kSileroVadExpectedBytes,
          label: kSileroVadFileName,
        ));
      }

      if (spec != null) {
        final hfBases = hfBaseUrlOverride != null
            ? [hfBaseUrlOverride!]
            : (useMirror
                  ? const ['https://hf-mirror.com', 'https://huggingface.co']
                  : const ['https://huggingface.co', 'https://hf-mirror.com']);
        final modelDir = Directory(p.join(modelsDir.path, spec.folder));
        await modelDir.create(recursive: true);
        for (final entry in spec.files) {
          final fileName = p.basename(entry.relativePath);
          final dest = File(p.join(modelDir.path, fileName));
          if (dest.existsSync() &&
              (entry.expectedBytes <= 0 ||
                  dest.lengthSync() == entry.expectedBytes)) {
            continue;
          }
          final encodedRel = entry.relativePath
              .split('/')
              .map(Uri.encodeComponent)
              .join('/');
          queue.add((
            urls: [
              for (final base in hfBases)
                '$base/${spec.repo}/resolve/main/$encodedRel?download=true',
            ],
            dest: dest,
            expectedBytes: entry.expectedBytes,
            label: fileName,
          ));
        }
      }

      if (queue.isEmpty) {
        _phase = 'done';
        _progress = 1.0;
        _currentFile = '已是最新';
        return;
      }

      _totalBytes = queue.fold<int>(
        0,
        (sum, item) => sum + (item.expectedBytes > 0 ? item.expectedBytes : 0),
      );
      _downloadedBytes = 0;

      for (final (idx, item) in queue.indexed) {
        _throwIfCancelled();
        _currentFile = item.label;
        final partFile = File('${item.dest.path}.part');
        createdPartFiles.add(partFile);
        final downloadedForFile = await _downloadWithFallback(
          urls: item.urls,
          partFile: partFile,
          priorBytes: _downloadedBytes,
          fileIndex: idx,
          fileCount: queue.length,
        );
        _throwIfCancelled();
        if (item.dest.existsSync()) {
          await item.dest.delete();
        }
        await partFile.rename(item.dest.path);
        createdPartFiles.remove(partFile);
        _downloadedBytes += downloadedForFile;
        if (_totalBytes > 0) {
          _progress = (_downloadedBytes / _totalBytes).clamp(0.0, 1.0);
        } else {
          _progress = ((idx + 1) / queue.length).clamp(0.0, 1.0);
        }
      }

      _phase = 'done';
      _progress = 1.0;
      _currentFile = '下载完成';
    } on _DownloadCancelledException {
      _phase = 'cancelled';
      _error = '已取消下载';
      _currentFile = '';
    } catch (error) {
      if (_cancelRequested) {
        _phase = 'cancelled';
        _error = '已取消下载';
        _currentFile = '';
      } else {
        _phase = 'error';
        _error = '$error';
        _currentFile = '';
      }
    } finally {
      for (final part in createdPartFiles) {
        try {
          if (part.existsSync()) await part.delete();
        } catch (_) {}
      }
      try {
        _activeClient?.close(force: true);
      } catch (_) {}
      _activeClient = null;
    }
  }

  Future<int> _downloadWithFallback({
    required List<String> urls,
    required File partFile,
    required int priorBytes,
    required int fileIndex,
    required int fileCount,
  }) async {
    Object? lastError;
    for (final url in urls) {
      _throwIfCancelled();
      try {
        return await _downloadSingleFile(
          url: url,
          partFile: partFile,
          priorBytes: priorBytes,
          fileIndex: fileIndex,
          fileCount: fileCount,
        );
      } on _DownloadCancelledException {
        rethrow;
      } catch (error) {
        lastError = error;
        try {
          if (partFile.existsSync()) await partFile.delete();
        } catch (_) {}
      }
    }
    throw lastError ?? StateError('所有下载地址均失败');
  }

  Future<HttpClientResponse> _openUrlWithRedirects(
    HttpClient client,
    String initialUrl, {
    int maxRedirects = 10,
  }) async {
    var current = Uri.parse(initialUrl);
    for (var hop = 0; hop <= maxRedirects; hop++) {
      _throwIfCancelled();
      final req = await client.getUrl(current);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'kikoeta-transl-mobile');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (_redirectStatuses.contains(res.statusCode)) {
        final location = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (location == null || location.trim().isEmpty) {
          throw HttpException('重定向缺少 Location（HTTP ${res.statusCode}）', uri: current);
        }
        current = current.resolve(location.trim());
        continue;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>();
        throw HttpException('下载失败（HTTP ${res.statusCode}）', uri: current);
      }
      return res;
    }
    throw HttpException('重定向次数过多', uri: current);
  }

  Future<int> _downloadSingleFile({
    required String url,
    required File partFile,
    required int priorBytes,
    required int fileIndex,
    required int fileCount,
  }) async {
    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 20);
    _activeClient = client;
    IOSink? sink;
    var written = 0;
    try {
      final res = await _openUrlWithRedirects(client, url);
      if (_totalBytes <= 0 && res.contentLength > 0 && fileCount == 1) {
        _totalBytes = res.contentLength;
      }
      sink = partFile.openWrite();
      await for (final chunk in res) {
        _throwIfCancelled();
        sink.add(chunk);
        written += chunk.length;
        _downloadedBytes = priorBytes + written;
        if (_totalBytes > 0) {
          _progress = (_downloadedBytes / _totalBytes).clamp(0.0, 1.0);
        } else {
          final fileFrac = res.contentLength > 0
              ? (written / res.contentLength).clamp(0.0, 1.0)
              : 0.0;
          _progress = ((fileIndex + fileFrac) / fileCount).clamp(0.0, 1.0);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      return written;
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        client.close(force: true);
      } catch (_) {}
      if (identical(_activeClient, client)) _activeClient = null;
    }
  }

  void _throwIfCancelled() {
    if (_cancelRequested) throw const _DownloadCancelledException();
  }
}

class _DownloadCancelledException implements Exception {
  const _DownloadCancelledException();
}
