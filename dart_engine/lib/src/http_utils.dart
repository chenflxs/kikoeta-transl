import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'cancellation.dart';

/// Build an OpenAI-compatible chat completions URL without duplicating `/v1`.
String completionsUrl(String base) {
  final text = base.trim().replaceFirst(RegExp(r'/+$'), '');
  if (text.endsWith('/chat/completions')) return text;
  if (text.endsWith('/v1')) return '$text/chat/completions';
  return '$text/v1/chat/completions';
}

/// Build an OpenAI-compatible models listing URL.
String modelsUrl(String base) {
  final text = base.trim().replaceFirst(RegExp(r'/+$'), '');
  if (text.endsWith('/chat/completions')) {
    return '${text.substring(0, text.length - '/chat/completions'.length)}/models';
  }
  if (text.endsWith('/models')) return text;
  if (text.endsWith('/v1')) return '$text/models';
  return '$text/v1/models';
}

/// Return true for localhost or RFC1918/private IP endpoints.
bool isLocalEndpoint(String baseUrl) {
  final text = baseUrl.trim();
  if (text.isEmpty) return false;
  final uri = Uri.tryParse(text.contains('://') ? text : 'http://$text');
  final host = (uri?.host ?? '').trim().toLowerCase();
  if (host.isEmpty) return false;
  if (host == 'localhost' || host.endsWith('.localhost')) return true;
  final addr = InternetAddress.tryParse(host);
  if (addr == null) return false;
  if (addr.isLoopback) return true;
  if (addr.type == InternetAddressType.IPv4) {
    final b = addr.rawAddress;
    if (b[0] == 10) return true;
    if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
    if (b[0] == 192 && b[1] == 168) return true;
  } else if (addr.type == InternetAddressType.IPv6) {
    final b = addr.rawAddress;
    if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7
  }
  return false;
}

/// Create an [http.Client] configured with optional HTTP proxy and timeout.
http.Client createHttpClient({
  String proxy = '',
  Duration connectionTimeout = const Duration(seconds: 30),
}) {
  final ioClient = HttpClient()..connectionTimeout = connectionTimeout;
  final trimmed = proxy.trim();
  if (trimmed.isNotEmpty) {
    final uri = Uri.tryParse(
      trimmed.contains('://') ? trimmed : 'http://$trimmed',
    );
    if (uri != null && uri.host.isNotEmpty) {
      final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      ioClient.findProxy = (_) => 'PROXY ${uri.host}:$port';
    }
  }
  return IOClient(ioClient);
}

class ChatResponse {
  const ChatResponse({
    required this.content,
    this.reasoningContent = '',
    this.refusal = '',
    this.finishReason,
    this.usage,
  });

  final String content;
  final String reasoningContent;
  final String refusal;
  final String? finishReason;
  final Map<String, dynamic>? usage;
}

class HttpStatusException implements Exception {
  const HttpStatusException(this.statusCode, this.detail);

  final int statusCode;
  final String detail;

  @override
  String toString() => 'HTTP $statusCode: $detail';
}

/// Extract a useful provider error message without exposing request secrets.
String responseErrorDetail(int statusCode, String bodyText) {
  try {
    final decoded = jsonDecode(bodyText);
    if (decoded is Map) {
      final err = decoded['error'];
      Object? detail;
      if (err is Map) {
        detail = err['message'] ?? err['detail'] ?? err['code'];
      } else {
        detail = err ?? decoded['message'] ?? decoded['detail'];
      }
      if (detail != null && '$detail'.trim().isNotEmpty) {
        final traceId = decoded['traceId'] ?? decoded['trace_id'];
        final suffix = traceId != null ? ' (traceId: $traceId)' : '';
        final text = '$detail';
        final clipped = text.length > 1000 ? text.substring(0, 1000) : text;
        return '$clipped$suffix';
      }
    }
  } catch (_) {}
  final trimmed = bodyText.trim();
  if (trimmed.isEmpty) return '服务端未返回错误详情';
  return trimmed.length > 1000 ? trimmed.substring(0, 1000) : trimmed;
}

/// Send an OpenAI-compatible chat completion request with cancellation,
/// transient HTTP retry, HTTP 400 minimal-payload fallback, and SSE assembly.
Future<ChatResponse> postChatCompletion({
  required String url,
  required Map<String, String> headers,
  required Map<String, dynamic> body,
  String proxy = '',
  Duration timeout = const Duration(seconds: 120),
  Duration streamHardLimit = const Duration(minutes: 10),
  CancellationToken? cancel,
  String label = 'API',
  bool retryOnTransient = true,
  bool fallbackMinimalOn400 = true,
}) async {
  throwIfCancelled(cancel);
  final client = createHttpClient(proxy: proxy);
  void abort() => client.close();
  cancel?.addListener(abort);
  try {
    var result = await _sendWithRetry(
      client: client,
      url: url,
      headers: headers,
      body: body,
      timeout: timeout,
      streamHardLimit: streamHardLimit,
      cancel: cancel,
      label: label,
      retryOnTransient: retryOnTransient,
    );
    if (fallbackMinimalOn400 && result.statusCode == 400) {
      final minimal = <String, dynamic>{
        'model': body['model'],
        'messages': body['messages'],
        'stream': body['stream'] ?? false,
        if (body.containsKey('thinking')) 'thinking': body['thinking'],
      };
      if (jsonEncode(body) != jsonEncode(minimal)) {
        result = await _sendOnce(
          client: client,
          url: url,
          headers: headers,
          body: minimal,
          timeout: timeout,
          streamHardLimit: streamHardLimit,
          cancel: cancel,
          label: label,
        );
      }
    }
    if (result.statusCode >= 400) {
      throw HttpStatusException(
        result.statusCode,
        responseErrorDetail(result.statusCode, result.rawBody),
      );
    }
    return result.chat!;
  } on TaskCancelled {
    rethrow;
  } catch (error) {
    if (cancel?.isCancelled == true) throw const TaskCancelled();
    rethrow;
  } finally {
    cancel?.removeListener(abort);
    client.close();
  }
}

class _RawChatResult {
  const _RawChatResult({
    required this.statusCode,
    this.rawBody = '',
    this.chat,
  });

  final int statusCode;
  final String rawBody;
  final ChatResponse? chat;
}

const Set<int> _transientStatuses = {408, 425, 429, 500, 502, 503, 504};

Future<_RawChatResult> _sendWithRetry({
  required http.Client client,
  required String url,
  required Map<String, String> headers,
  required Map<String, dynamic> body,
  required Duration timeout,
  required Duration streamHardLimit,
  required CancellationToken? cancel,
  required String label,
  required bool retryOnTransient,
}) async {
  final maxAttempts = retryOnTransient ? 2 : 1;
  _RawChatResult? last;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    throwIfCancelled(cancel);
    last = await _sendOnce(
      client: client,
      url: url,
      headers: headers,
      body: body,
      timeout: timeout,
      streamHardLimit: streamHardLimit,
      cancel: cancel,
      label: label,
    );
    if (!_transientStatuses.contains(last.statusCode)) return last;
    if (attempt + 1 < maxAttempts) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
  return last!;
}

Future<_RawChatResult> _sendOnce({
  required http.Client client,
  required String url,
  required Map<String, String> headers,
  required Map<String, dynamic> body,
  required Duration timeout,
  required Duration streamHardLimit,
  required CancellationToken? cancel,
  required String label,
}) async {
  final uri = Uri.parse(url);
  final useStream = body['stream'] == true;
  if (!useStream) {
    final response = await client
        .post(uri, headers: headers, body: jsonEncode(body))
        .timeout(timeout);
    throwIfCancelled(cancel);
    final raw = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode >= 400) {
      return _RawChatResult(statusCode: response.statusCode, rawBody: raw);
    }
    return _RawChatResult(
      statusCode: response.statusCode,
      chat: _parseNonStreamingResponse(raw, label),
    );
  }

  final request = http.Request('POST', uri)
    ..headers.addAll(headers)
    ..body = jsonEncode(body);
  final streamed = await client.send(request).timeout(timeout);
  final contentType = (streamed.headers['content-type'] ?? '').toLowerCase();
  if (streamed.statusCode >= 400 || !contentType.contains('text/event-stream')) {
    final bytes = await streamed.stream.toBytes().timeout(timeout);
    throwIfCancelled(cancel);
    final raw = utf8.decode(bytes, allowMalformed: true);
    if (streamed.statusCode >= 400) {
      return _RawChatResult(statusCode: streamed.statusCode, rawBody: raw);
    }
    return _RawChatResult(
      statusCode: streamed.statusCode,
      chat: _parseNonStreamingResponse(raw, label),
    );
  }

  final lines = streamed.stream
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  final chat = await collectChatStream(
    lines,
    hardLimit: streamHardLimit,
    cancel: cancel,
    label: label,
  );
  return _RawChatResult(statusCode: 200, chat: chat);
}

ChatResponse _parseNonStreamingResponse(String raw, String label) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    throw StateError('$label返回格式无效');
  }
  if (decoded is! Map) {
    throw StateError('$label返回格式无效');
  }
  final choices = decoded['choices'];
  if (choices is! List || choices.isEmpty || choices.first is! Map) {
    throw StateError('$label返回格式不包含 choices[0].message.content');
  }
  final choice = choices.first as Map;
  final message = choice['message'];
  if (message is! Map) {
    throw StateError('$label返回格式不包含有效的 message 对象');
  }
  final usage = decoded['usage'];
  return ChatResponse(
    content: message['content'] is String ? message['content'] as String : '',
    reasoningContent: message['reasoning_content'] is String
        ? message['reasoning_content'] as String
        : '',
    refusal: message['refusal'] is String ? message['refusal'] as String : '',
    finishReason: choice['finish_reason']?.toString(),
    usage: usage is Map ? Map<String, dynamic>.from(usage) : null,
  );
}

/// Reassemble OpenAI SSE lines, keeping reasoning separate from body content.
Future<ChatResponse> collectChatStream(
  Stream<String> lines, {
  Duration hardLimit = const Duration(minutes: 10),
  CancellationToken? cancel,
  String label = 'API',
}) async {
  final stopwatch = Stopwatch()..start();
  final content = StringBuffer();
  final reasoning = StringBuffer();
  final refusal = StringBuffer();
  String? finishReason;
  Map<String, dynamic>? usage;
  final eventLines = <String>[];
  var done = false;

  void consume() {
    if (eventLines.isEmpty) return;
    final raw = eventLines.join('\n');
    eventLines.clear();
    if (raw.trim() == '[DONE]') {
      done = true;
      return;
    }
    final Object? chunk;
    try {
      chunk = jsonDecode(raw);
    } on FormatException {
      throw StateError('$label返回无效的流式 JSON');
    }
    if (chunk is! Map) {
      throw StateError('$label返回无效的流式事件');
    }
    if (chunk['error'] != null) {
      final err = chunk['error'];
      throw StateError('$label在流式响应中报告错误：${err is Map ? (err['message'] ?? err) : err}');
    }
    if (chunk['usage'] is Map) {
      usage = Map<String, dynamic>.from(chunk['usage'] as Map);
    }
    final choices = chunk['choices'];
    if (choices is List) {
      for (final item in choices) {
        if (item is! Map) continue;
        final idx = item['index'];
        if (idx is int && idx != 0) continue;
        final delta = item['delta'];
        if (delta is Map) {
          if (delta['content'] is String) content.write(delta['content']);
          if (delta['reasoning_content'] is String) {
            reasoning.write(delta['reasoning_content']);
          }
          if (delta['refusal'] is String) refusal.write(delta['refusal']);
        }
        final fr = item['finish_reason'];
        if (fr != null) finishReason = '$fr';
      }
    }
  }

  await for (final line in lines) {
    throwIfCancelled(cancel);
    if (stopwatch.elapsed > hardLimit) {
      throw StateError('$label流式响应超时，已停止等待');
    }
    if (line.isEmpty) {
      consume();
      if (done) break;
    } else if (line.startsWith('data:')) {
      final value = line.substring(5);
      eventLines.add(value.startsWith(' ') ? value.substring(1) : value);
    }
  }
  if (eventLines.isNotEmpty) consume();
  if (!done && finishReason == null) {
    throw StateError('$label流式响应中断，未收到结束标记');
  }
  return ChatResponse(
    content: content.toString(),
    reasoningContent: reasoning.toString(),
    refusal: refusal.toString(),
    finishReason: finishReason,
    usage: usage,
  );
}

/// Extract usable text content or throw an informative error.
String extractChatContent(ChatResponse data, {String label = '矫正模型'}) {
  if (data.finishReason == 'content_filter') {
    throw StateError('$label因内容安全策略拒绝该批次');
  }
  if (data.content.trim().isNotEmpty) {
    return data.content;
  }
  if (data.refusal.trim().isNotEmpty) {
    final clipped = data.refusal.length > 300
        ? data.refusal.substring(0, 300)
        : data.refusal;
    throw StateError('$label拒绝请求：$clipped');
  }
  if (data.finishReason == 'length') {
    throw StateError('$label输出上限耗尽，未返回正文；请提高 max_tokens');
  }
  throw StateError(
    '$label返回空内容（finish_reason=${data.finishReason}，'
    '推理字符数=${data.reasoningContent.length}）；请检查网关思考开关及模型输出预算',
  );
}

/// List available model IDs from an OpenAI-compatible `/v1/models` endpoint.
Future<List<String>> listOpenAiModelsRemote({
  required String baseUrl,
  String apiKey = '',
  String proxy = '',
  Duration timeout = const Duration(seconds: 20),
}) async {
  final trimmedBase = baseUrl.trim();
  if (trimmedBase.isEmpty) {
    throw StateError('请先填写 API 地址');
  }
  final uri = Uri.parse(modelsUrl(trimmedBase));
  final headers = <String, String>{
    'accept': 'application/json',
    if (apiKey.trim().isNotEmpty) 'authorization': 'Bearer ${apiKey.trim()}',
  };
  final client = createHttpClient(proxy: proxy);
  try {
    final response = await client.get(uri, headers: headers).timeout(timeout);
    final raw = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode >= 400) {
      throw HttpStatusException(
        response.statusCode,
        responseErrorDetail(response.statusCode, raw),
      );
    }
    final decoded = jsonDecode(raw);
    final list = decoded is Map ? decoded['data'] : decoded;
    if (list is! List) return const [];
    final ids = <String>{};
    for (final item in list) {
      if (item is Map && item['id'] != null) {
        final id = '${item['id']}'.trim();
        if (id.isNotEmpty) ids.add(id);
      } else if (item is String && item.trim().isNotEmpty) {
        ids.add(item.trim());
      }
    }
    final sorted = ids.toList()..sort();
    return sorted;
  } finally {
    client.close();
  }
}
