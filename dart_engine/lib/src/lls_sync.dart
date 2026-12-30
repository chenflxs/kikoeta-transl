import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'http_utils.dart';
import 'kikoeta_cache.dart';
import 'models.dart';
import 'stages/export.dart';

final RegExp _workIdRe = RegExp(r'^(?:RJ|VJ|BJ)[0-9]+$', caseSensitive: false);
final RegExp _keyRe = RegExp(r'^[A-Za-z0-9]{12}$');
final RegExp _invalidPartRe = RegExp(r'[<>:"/\\|?*\x00-\x1f]');
const Set<String> _lyricExts = {'.lrc', '.srt', '.vtt', '.ass', '.ssa', '.txt'};
const int _maxFileBytes = 8 * 1024 * 1024;

String _safePart(String value) => value
    .replaceAll(_invalidPartRe, '_')
    .replaceFirst(RegExp(r'[. ]+$'), '')
    .trim();

String lyricRelativePath(
  String trackPath,
  String extension,
  String targetLang,
) {
  final parts = trackPath
      .replaceAll('\\', '/')
      .split('/')
      .where((part) => part.isNotEmpty && part != '.' && part != '..')
      .map(_safePart)
      .where((part) => part.isNotEmpty)
      .toList();
  final leaf = parts.isNotEmpty ? parts.removeLast() : 'track';
  final dotIdx = leaf.lastIndexOf('.');
  final stem = dotIdx > 0 ? leaf.substring(0, dotIdx) : leaf;
  final suffixRaw = _safePart(languageSuffix(targetLang));
  final suffix = suffixRaw.isNotEmpty ? suffixRaw : '.target';
  parts.add('${stem.isNotEmpty ? stem : 'track'}$suffix$extension');
  return parts.join('/');
}

String _endpoint(String value) {
  final base = value.trim().isNotEmpty ? value.trim() : 'http://127.0.0.1:2377';
  final uri = Uri.tryParse(base);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw ArgumentError('Kikoeta-LLS 地址必须是 HTTP 或 HTTPS 服务地址');
  }
  return '${base.replaceFirst(RegExp(r'/+$'), '')}/api/v1/lyrics';
}

String _authorization(OutputSettings output) {
  if (output.llsAuthMode == 'basic') {
    if (output.llsUsername.isEmpty || output.llsPassword.isEmpty) {
      throw ArgumentError('请配置 Kikoeta-LLS 上传账号和密码');
    }
    final token = base64Encode(
      utf8.encode('${output.llsUsername}:${output.llsPassword}'),
    );
    return 'Basic $token';
  }
  if (!_keyRe.hasMatch(output.llsKey)) {
    throw ArgumentError('请配置 12 位 Kikoeta-LLS 上传密钥');
  }
  return 'Bearer ${output.llsKey}';
}

Future<void> _uploadLyric({
  required String endpoint,
  required String authorization,
  required String workId,
  required String relativePath,
  required Uint8List content,
}) async {
  if (content.isEmpty || content.length > _maxFileBytes) {
    throw ArgumentError('歌词文件大小无效：$relativePath');
  }
  final client = createHttpClient(connectionTimeout: const Duration(seconds: 20));
  try {
    final res = await client
        .post(
          Uri.parse(endpoint),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': authorization,
          },
          body: jsonEncode({
            'workId': workId,
            'files': [
              {
                'relativePath': relativePath,
                'content': base64Encode(content),
              },
            ],
          }),
        )
        .timeout(const Duration(seconds: 60));
    if (res.statusCode >= 400) {
      throw StateError('Kikoeta-LLS 上传失败（HTTP ${res.statusCode}）');
    }
  } finally {
    client.close();
  }
}

Future<void> syncCachedLyric({
  required KikoetaCacheStore cacheStore,
  required String jobId,
  required int index,
  required OutputSettings output,
}) async {
  final endpoint = _endpoint(output.llsUrl);
  final authorization = _authorization(output);
  final cached = cacheStore.readCachedLyric(jobId, index);
  final workId = cached.workId.trim().toUpperCase();
  if (!_workIdRe.hasMatch(workId)) {
    throw ArgumentError('缓存缺少有效的 RJ/VJ/BJ 作品号，无法推送到 LLS');
  }
  await _uploadLyric(
    endpoint: endpoint,
    authorization: authorization,
    workId: workId,
    relativePath: lyricRelativePath(cached.trackPath, '.lrc', cached.targetLang),
    content: cached.bytes,
  );
}

Future<int> syncCompletedJob({
  required String source,
  required String status,
  required Map<String, dynamic> cacheContext,
  required List<FileResult> results,
  required String targetLang,
  required OutputSettings output,
}) async {
  if (!output.llsSync || source != 'kikoeta' || status != 'completed') {
    return 0;
  }
  final workId = '${cacheContext['work_id'] ?? ''}'.trim().toUpperCase();
  final trackPaths = cacheContext['track_paths'];
  if (!_workIdRe.hasMatch(workId) || trackPaths is! List) {
    throw ArgumentError('Kikoeta 请求缺少有效作品号或曲目路径，无法同步到 LLS');
  }
  final endpoint = _endpoint(output.llsUrl);
  final authorization = _authorization(output);
  var uploaded = 0;
  for (var i = 0; i < results.length; i++) {
    final trackPath = i < trackPaths.length ? '${trackPaths[i]}' : '';
    if (trackPath.isEmpty) continue;
    final usedPaths = <String>{};
    for (final outputPath in results[i].outputs) {
      final file = File(outputPath);
      final ext = p.extension(file.path).toLowerCase();
      if (!_lyricExts.contains(ext) || !file.existsSync()) continue;
      var rel = lyricRelativePath(trackPath, ext, targetLang);
      if (usedPaths.contains(rel)) {
        rel =
            '${rel.substring(0, rel.length - ext.length)}-${usedPaths.length}$ext';
      }
      usedPaths.add(rel);
      await _uploadLyric(
        endpoint: endpoint,
        authorization: authorization,
        workId: workId,
        relativePath: rel,
        content: await file.readAsBytes(),
      );
      uploaded++;
    }
  }
  return uploaded;
}
