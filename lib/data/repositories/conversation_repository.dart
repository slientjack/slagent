import 'package:get/get.dart';

import '../../core/constants/api_constants.dart';
import '../models/conversation_model.dart';
import '../models/message_model.dart';
import '../services/backend_service.dart';

/// 会话数据仓库：聊天历史/清空/发送 + 多会话管理
class ConversationRepository extends GetxService {
  ConversationRepository({required BackendService backendService})
      : _backend = backendService;

  final BackendService _backend;

  // ------------------------------------------------------------------
  // 多会话管理
  // ------------------------------------------------------------------

  /// 获取工作区下的会话列表（按更新时间倒序）
  Future<List<ConversationModel>> listConversations(String workspaceId) async {
    final data = await _backend.get(
      ApiConstants.conversations(workspaceId),
    );
    final list = (data['conversations'] as List? ?? []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(ConversationModel.fromJson)
        .toList();
  }

  /// 新建会话
  Future<ConversationModel> createConversation(
    String workspaceId, {
    String title = '新会话',
  }) async {
    final data = await _backend.post(
      ApiConstants.conversations(workspaceId),
      body: {'title': title},
    );
    final conv = data['conversation'];
    if (conv is! Map<String, dynamic>) throw AppException('响应格式错误');
    return ConversationModel.fromJson(conv);
  }

  /// 重命名会话
  Future<ConversationModel> renameConversation(
    String workspaceId,
    String conversationId, {
    required String title,
  }) async {
    final data = await _backend.put(
      ApiConstants.conversationById(workspaceId, conversationId),
      body: {'title': title},
    );
    final conv = data['conversation'];
    if (conv is! Map<String, dynamic>) throw AppException('响应格式错误');
    return ConversationModel.fromJson(conv);
  }

  /// 删除会话
  Future<void> deleteConversation(String workspaceId, String conversationId) async {
    await _backend.delete(
      ApiConstants.conversationById(workspaceId, conversationId),
    );
  }

  /// 获取指定会话的历史消息
  Future<List<MessageModel>> loadConversationMessages(
    String workspaceId,
    String conversationId,
  ) async {
    final data = await _backend.get(
      ApiConstants.conversationMessages(workspaceId, conversationId),
    );
    final list = (data['messages'] as List? ?? []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(MessageModel.fromJson)
        .toList();
  }

  // ------------------------------------------------------------------
  // 消息收发（conversationId 不为空时走多会话存储）
  // ------------------------------------------------------------------

  /// 加载指定工作区（或会话）的聊天历史
  Future<List<MessageModel>> loadHistory(
    String workspaceId, {
    String? conversationId,
  }) async {
    final data = await _backend.get(
      ApiConstants.chatHistory,
      queryParameters: {
        'workspace_id': workspaceId,
        if (conversationId != null) 'conversation_id': conversationId,
      },
    );
    final list = (data['messages'] as List? ?? []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(MessageModel.fromJson)
        .toList();
  }

  /// 清空指定工作区（或会话）的历史
  Future<void> clearHistory(String workspaceId, {String? conversationId}) async {
    await _backend.post(ApiConstants.chatClear, body: {
      'workspace_id': workspaceId,
      if (conversationId != null) 'conversation_id': conversationId,
    });
  }

  /// 发送消息（LLM 可能较慢，超时 600 秒；[handle] 可用于中途取消）
  Future<({String response, List<ToolCallModel> toolCalls})> sendMessage({
    required String message,
    required String workspaceId,
    String? conversationId,
    double? temperature,
    int? maxContextLength,
    RequestHandle? handle,
  }) async {
    final body = <String, dynamic>{
      'message': message,
      'workspace_id': workspaceId,
      if (conversationId != null) 'conversation_id': conversationId,
    };
    final settings = <String, dynamic>{};
    if (temperature != null) settings['temperature'] = temperature;
    if (maxContextLength != null) {
      settings['max_context_length'] = maxContextLength;
    }
    if (settings.isNotEmpty) body['settings'] = settings;

    final data = await _postChat(body, handle);
    final rawToolCalls = data['tool_calls'] as List? ?? [];
    final toolCalls = rawToolCalls
        .whereType<Map<String, dynamic>>()
        .map(ToolCallModel.fromJson)
        .toList();
    return (
      response: data['response']?.toString() ?? '',
      toolCalls: toolCalls,
    );
  }

  /// 流式发送消息：SSE 逐事件回调 [onEvent]
  ///
  /// 事件类型：thinking / token / tool_start / tool_result / done / error。
  Future<void> streamMessage({
    required String message,
    required String workspaceId,
    required void Function(Map<String, dynamic> event) onEvent,
    String? conversationId,
    double? temperature,
    int? maxContextLength,
    RequestHandle? handle,
  }) async {
    final body = <String, dynamic>{
      'message': message,
      'workspace_id': workspaceId,
      if (conversationId != null) 'conversation_id': conversationId,
    };
    final settings = <String, dynamic>{};
    if (temperature != null) settings['temperature'] = temperature;
    if (maxContextLength != null) {
      settings['max_context_length'] = maxContextLength;
    }
    if (settings.isNotEmpty) body['settings'] = settings;

    await _backend.postStreamEvents(
      ApiConstants.chatStream,
      body: body,
      onEvent: onEvent,
      handle: handle,
      timeout: ApiConstants.chatTimeout,
    );
  }

  /// 发送聊天请求（应用长超时）
  Future<Map<String, dynamic>> _postChat(
    Map<String, dynamic> body,
    RequestHandle? handle,
  ) async {
    final result = await _backend.post(
      ApiConstants.chatSend,
      body: body,
      timeout: ApiConstants.chatTimeout,
      handle: handle,
    );
    if (result is Map<String, dynamic>) return result;
    throw AppException('响应格式错误');
  }
}
