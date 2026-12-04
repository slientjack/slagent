import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../../core/constants/api_constants.dart';
import '../../core/utils/logger.dart';
import 'process_manager.dart';

/// 统一业务异常（携带中文消息）
class AppException implements Exception {
  AppException(this.message);

  /// 中文错误信息
  final String message;

  @override
  String toString() => message;
}

/// 请求被用户主动取消（区别于网络错误，UI 不应提示失败）
class RequestCancelled implements Exception {
  @override
  String toString() => '请求已取消';
}

/// 长请求的取消句柄：调用 [cancel] 会中止关联请求并使其以 [RequestCancelled] 结束
class RequestHandle {
  bool cancelled = false;
  HttpClientRequest? _request;

  /// 取消关联的请求（幂等）
  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _request?.abort();
  }
}

/// 后端 HTTP 服务封装：动态端口 baseUrl、统一请求方法与错误解析
class BackendService extends GetxService {
  BackendService({required ProcessManager processManager})
      : _processManager = processManager;

  final ProcessManager _processManager;

  final HttpClient _client = HttpClient();

  /// 动态 baseUrl：http://127.0.0.1:{port}
  String get baseUrl {
    final port = _processManager.port.value;
    if (port == null) {
      throw AppException('后端服务尚未就绪');
    }
    return 'http://${ApiConstants.localHost}:$port';
  }

  /// GET 请求
  Future<dynamic> get(String path, {Map<String, String>? queryParameters}) {
    return _request('GET', path, queryParameters: queryParameters);
  }

  /// POST 请求（[handle] 用于长请求的中途取消，如聊天生成）
  Future<dynamic> post(String path,
      {Map<String, dynamic>? body, Duration? timeout, RequestHandle? handle}) {
    return _request('POST', path, body: body, timeout: timeout, handle: handle);
  }

  /// PUT 请求
  Future<dynamic> put(String path, {Map<String, dynamic>? body}) {
    return _request('PUT', path, body: body);
  }

  /// DELETE 请求
  Future<dynamic> delete(String path) {
    return _request('DELETE', path);
  }

  /// multipart 文件上传（如语音识别的录音上传），返回 JSON
  Future<dynamic> postMultipart(
    String path,
    Uint8List fileBytes, {
    required String field,
    required String filename,
    Duration? timeout,
  }) async {
    final effectiveTimeout = timeout ?? ApiConstants.defaultTimeout;
    try {
      final req = http.MultipartRequest('POST', Uri.parse(baseUrl + path))
        ..files.add(http.MultipartFile.fromBytes(field, fileBytes,
            filename: filename));
      final streamed = await req.send().timeout(effectiveTimeout);
      final response = await http.Response.fromStream(streamed);
      return _handleHttpResponse('POST', path, response.statusCode,
          utf8.decode(response.bodyBytes));
    } on TimeoutException {
      Logger.w('请求超时: POST $path (multipart)');
      throw AppException('请求超时，请稍后重试');
    } on SocketException {
      throw AppException('无法连接后端服务，请确认服务正在运行');
    } catch (e) {
      Logger.w('multipart 请求失败: $path, $e');
      throw AppException('请求失败，请稍后重试');
    }
  }

  /// POST JSON 并返回二进制响应（如语音合成 WAV）
  Future<Uint8List> postForBytes(
    String path, {
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    final effectiveTimeout = timeout ?? ApiConstants.defaultTimeout;
    try {
      final req = http.Request('POST', Uri.parse(baseUrl + path))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body ?? <String, dynamic>{});
      final streamed = await req.send().timeout(effectiveTimeout);
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response.bodyBytes;
      }
      final message = _parseErrorBody(response.statusCode,
          utf8.decode(response.bodyBytes));
      throw message;
    } on TimeoutException {
      Logger.w('请求超时: POST $path (bytes)');
      throw AppException('请求超时，请稍后重试');
    } on SocketException {
      throw AppException('无法连接后端服务，请确认服务正在运行');
    } on AppException {
      rethrow;
    } catch (e) {
      Logger.w('bytes 请求失败: $path, $e');
      throw AppException('请求失败，请稍后重试');
    }
  }

  /// 统一处理 JSON 响应（multipart 与 bytes 请求共用）
  dynamic _handleHttpResponse(
      String method, String path, int statusCode, String text) {
    if (statusCode >= 200 && statusCode < 300) {
      if (text.isEmpty) return <String, dynamic>{};
      return jsonDecode(text);
    }
    throw _parseErrorBody(statusCode, text);
  }

  /// 解析错误响应体（detail 优先，与 _parseError 逻辑一致）
  AppException _parseErrorBody(int statusCode, String body) {
    try {
      final data = jsonDecode(body);
      if (data is Map<String, dynamic> && data['detail'] != null) {
        return AppException(data['detail'].toString());
      }
    } catch (_) {
      // 忽略解析失败，走默认提示
    }
    switch (statusCode) {
      case 400:
        return AppException('请求参数不合法');
      case 404:
        return AppException('资源不存在');
      case 503:
        return AppException('服务暂不可用');
      default:
        return AppException('服务异常（HTTP $statusCode）');
    }
  }

  /// POST JSON 并消费 SSE 事件流（聊天流式输出）
  ///
  /// 后端每条事件为 `data: {json}\n\n`；连接建立后逐条回调 [onEvent]。
  /// [handle] 支持中途取消（abort 连接）；HTTP 非 200 时按普通错误处理。
  Future<void> postStreamEvents(
    String path, {
    Map<String, dynamic>? body,
    required void Function(Map<String, dynamic> event) onEvent,
    RequestHandle? handle,
    Duration? timeout,
  }) async {
    final effectiveTimeout = timeout ?? ApiConstants.chatTimeout;
    HttpClientRequest? request;
    try {
      request = await _client
          .openUrl('POST', Uri.parse(baseUrl + path))
          .timeout(effectiveTimeout);
      // 挂载取消句柄：外部 handle.cancel() 即中止本次流
      if (handle != null) {
        if (handle.cancelled) {
          request.abort();
          throw RequestCancelled();
        }
        handle._request = request;
      }
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body ?? <String, dynamic>{}));

      final response = await request.close().timeout(effectiveTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final text = await response.transform(utf8.decoder).join();
        throw _parseError(response.statusCode, text);
      }

      // 按 SSE 规范切分事件（空行分隔，data: 前缀）
      final buffer = StringBuffer();
      await for (final chunk in response.transform(utf8.decoder)) {
        buffer.write(chunk);
        final text = buffer.toString();
        // 只在最后一个 "\n\n" 之前的事件是完整的
        final end = text.lastIndexOf('\n\n');
        if (end < 0) continue;
        final complete = text.substring(0, end + 2);
        buffer
          ..clear()
          ..write(text.substring(end + 2));
        for (final line in complete.split('\n')) {
          if (!line.startsWith('data: ')) continue;
          final data = line.substring(6).trim();
          if (data.isEmpty) continue;
          try {
            final event = jsonDecode(data);
            if (event is Map<String, dynamic>) onEvent(event);
          } catch (_) {
            // 单条事件解析失败跳过，不影响后续事件
          }
        }
      }
      // 冲刷残留（流可能不以空行结尾）
      final rest = buffer.toString();
      for (final line in rest.split('\n')) {
        if (!line.startsWith('data: ')) continue;
        final data = line.substring(6).trim();
        if (data.isEmpty) continue;
        try {
          final event = jsonDecode(data);
          if (event is Map<String, dynamic>) onEvent(event);
        } catch (_) {}
      }
    } on RequestCancelled {
      rethrow;
    } on SocketException catch (e) {
      if (handle?.cancelled == true) throw RequestCancelled();
      Logger.w('流式连接异常: $e');
      throw AppException('与后端的连接中断，请稍后重试');
    } on TimeoutException {
      Logger.w('流式请求超时: POST $path');
      throw AppException('请求超时，请稍后重试');
    } on HttpException catch (e) {
      if (handle?.cancelled == true) throw RequestCancelled();
      Logger.w('HTTP 异常: $e');
      throw AppException('网络请求异常，请稍后重试');
    } on AppException {
      rethrow;
    } catch (e) {
      if (handle?.cancelled == true) throw RequestCancelled();
      Logger.e('流式请求失败: POST $path', e);
      throw AppException('请求失败，请稍后重试');
    }
  }

  /// 统一请求入口
  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    RequestHandle? handle,
  }) async {
    final effectiveTimeout = timeout ?? ApiConstants.defaultTimeout;
    final uri = Uri.parse(baseUrl + path).replace(
      queryParameters: queryParameters?.isEmpty == true ? null : queryParameters,
    );

    try {
      final request = await _client.openUrl(method, uri).timeout(effectiveTimeout);
      // 挂载取消句柄：外部调用 handle.cancel() 即可中止本次请求
      if (handle != null) {
        if (handle.cancelled) {
          request.abort();
          throw RequestCancelled();
        }
        handle._request = request;
      }
      request.headers.contentType = ContentType.json;
      if (body != null) {
        request.write(jsonEncode(body));
      }
      final response =
          await request.close().timeout(effectiveTimeout);
      final text = await response.transform(utf8.decoder).join();

      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (text.isEmpty) return <String, dynamic>{};
        return jsonDecode(text);
      }

      // 错误响应统一 {"detail":"中文错误信息"}，detail 优先
      throw _parseError(response.statusCode, text);
    } on RequestCancelled {
      rethrow;
    } on SocketException catch (e) {
      // 主动取消时 abort 表现为 SocketException，转换为取消语义
      if (handle?.cancelled == true) throw RequestCancelled();
      Logger.w('网络异常: $e');
      throw AppException('无法连接后端服务，请确认服务正在运行');
    } on TimeoutException {
      Logger.w('请求超时: $method $path');
      throw AppException('请求超时，请稍后重试');
    } on HttpException catch (e) {
      if (handle?.cancelled == true) throw RequestCancelled();
      Logger.w('HTTP 异常: $e');
      throw AppException('网络请求异常，请稍后重试');
    } on AppException {
      rethrow;
    } catch (e) {
      if (handle?.cancelled == true) throw RequestCancelled();
      Logger.e('请求失败: $method $path', e);
      throw AppException('请求失败，请稍后重试');
    }
  }

  /// 解析后端错误响应（detail 优先）
  AppException _parseError(int statusCode, String body) {
    try {
      final data = jsonDecode(body);
      if (data is Map<String, dynamic> && data['detail'] != null) {
        return AppException(data['detail'].toString());
      }
    } catch (_) {
      // 忽略解析失败，走默认提示
    }
    switch (statusCode) {
      case 400:
        return AppException('请求参数不合法');
      case 404:
        return AppException('资源不存在');
      default:
        return AppException('服务异常（HTTP $statusCode）');
    }
  }

  @override
  void onClose() {
    _client.close(force: true);
    super.onClose();
  }
}
