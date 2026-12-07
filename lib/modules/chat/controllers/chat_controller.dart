import 'dart:async';

import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../data/models/conversation_model.dart';
import '../../../../data/models/message_model.dart';
import '../../../../data/models/workspace_model.dart';
import '../../../../data/repositories/conversation_repository.dart';
import '../../../../data/services/backend_service.dart';
import '../../workspace/controllers/workspace_controller.dart';
import 'permission_controller.dart';
import 'voice_controller.dart';

/// 聊天控制器：消息列表、发送（乐观更新）、停止生成、历史加载、清空
class ChatController extends GetxController {
  ChatController({
    required ConversationRepository repository,
    required PermissionController permissionController,
    required VoiceController voiceController,
  })  : _repository = repository,
        _permissionController = permissionController,
        _voiceController = voiceController;

  final ConversationRepository _repository;

  /// 权限请求轮询（发送期间负责展示授权卡片）
  final PermissionController _permissionController;

  /// 语音控制器（自动朗读开关由它持有）
  final VoiceController _voiceController;

  /// 当前发送请求的取消句柄（思考中时非空）
  RequestHandle? _activeHandle;

  /// 正在主动停止（取消请求），catch 时据此静默处理
  bool _stopping = false;

  /// 消息列表（时间正序：旧 → 新）
  final RxList<MessageModel> messages = <MessageModel>[].obs;

  /// 是否正在等待 AI 回复（发送中）
  final RxBool isLoading = false.obs;

  /// 是否已开始流式输出（首 token 已到达，气泡在逐步生长）
  final RxBool isStreaming = false.obs;

  /// 流式思考内容（推理模型的思考片段，灰色展示，结束后沉淀进消息）
  final RxString streamingThinking = ''.obs;

  /// 历史加载中
  final RxBool isHistoryLoading = false.obs;

  /// 错误信息
  final RxnString errorMessage = RxnString();

  final Uuid _uuid = const Uuid();

  /// 当前待重试的错误消息（保留原始用户输入，便于重试）
  final RxnString _lastFailedInput = RxnString();

  Worker? _workspaceWorker;
  Worker? _conversationWorker;

  @override
  void onInit() {
    super.onInit();
    // 切换工作区或会话时自动加载对应历史
    final workspaceController = Get.find<WorkspaceController>();
    _workspaceWorker = ever<WorkspaceModel?>(
      workspaceController.currentWorkspace,
      (_) => _reloadForSelection(),
    );
    _conversationWorker = ever<ConversationModel?>(
      workspaceController.currentConversation,
      (_) => _reloadForSelection(),
    );
    // 初始已有选中时直接加载
    if (workspaceController.currentWorkspace.value != null) {
      _reloadForSelection();
    }
  }

  @override
  void onClose() {
    _workspaceWorker?.dispose();
    _conversationWorker?.dispose();
    super.onClose();
  }

  /// 当前会话 id（会话不存在或不属于当前工作区时返回 null，走旧版逻辑）
  String? get _currentConversationId {
    final wc = Get.find<WorkspaceController>();
    final ws = wc.currentWorkspace.value;
    final conv = wc.currentConversation.value;
    if (ws == null || conv == null) return null;
    final list = wc.conversationsByWorkspace[ws.id];
    final belongs = list?.any((c) => c.id == conv.id) ?? false;
    return belongs ? conv.id : null;
  }

  /// 按当前工作区 + 会话选择重新加载历史
  void _reloadForSelection() {
    final wc = Get.find<WorkspaceController>();
    final ws = wc.currentWorkspace.value;
    if (ws == null) {
      messages.clear();
      return;
    }
    loadHistory(ws.id, conversationId: _currentConversationId);
  }

  /// 加载指定工作区（或会话）的聊天历史
  Future<void> loadHistory(
    String workspaceId, {
    String? conversationId,
  }) async {
    isHistoryLoading.value = true;
    errorMessage.value = null;
    try {
      final list =
          await _repository.loadHistory(workspaceId, conversationId: conversationId);
      messages.assignAll(list);
    } catch (e) {
      errorMessage.value = e.toString();
    } finally {
      isHistoryLoading.value = false;
    }
  }

  /// 发送消息（流式）：乐观插入用户气泡 → SSE 逐 token 生长回复气泡；
  /// 失败插入错误气泡（可重试）；主动停止保留已生成的部分
  Future<void> send(String text) async {
    final content = text.trim();
    final ws = Get.find<WorkspaceController>().currentWorkspace.value;
    if (content.isEmpty || ws == null || isLoading.value) return;

    // 确保存在会话（新工作区首次发言时自动创建），再乐观插入气泡
    final wc = Get.find<WorkspaceController>();
    final conversation = await wc.ensureConversation();

    isLoading.value = true;
    isStreaming.value = false;
    streamingThinking.value = '';
    errorMessage.value = null;
    _lastFailedInput.value = null;
    // 发送期间开始监听权限请求（工具越界时会要求用户授权）
    _permissionController.startWatching(ws.id);

    // 乐观追加用户消息
    messages.add(MessageModel(
      id: _uuid.v4(),
      role: 'user',
      content: content,
      timestamp: _nowTimestamp(),
    ));

    // ---- 流式累积状态 ----
    MessageModel? assistant; // 回复气泡（首 token 时创建）
    final toolCalls = <ToolCallModel>[]; // 工具调用记录（实时生长）
    var replyText = ''; // 正文累积
    String? streamError; // 后端 error 事件内容

    // 就地替换最后一条 assistant 气泡触发刷新
    void refreshAssistant() {
      if (assistant == null) return;
      final idx = messages.length - 1;
      messages[idx] = assistant!.copyWith(
        content: replyText,
        toolCalls: toolCalls.isEmpty ? null : List.of(toolCalls),
      );
    }

    // 首个事件到达时创建气泡
    void ensureAssistant() {
      if (assistant != null) return;
      assistant = MessageModel(
        id: _uuid.v4(),
        role: 'assistant',
        content: '',
        timestamp: _nowTimestamp(),
      );
      messages.add(assistant!);
      isStreaming.value = true;
    }

    try {
      final handle = RequestHandle();
      _activeHandle = handle;
      await _repository.streamMessage(
        message: content,
        workspaceId: ws.id,
        conversationId: conversation?.id,
        handle: handle,
        onEvent: (event) {
          switch (event['type']) {
            case 'thinking':
              streamingThinking.value += (event['text'] ?? '').toString();
              // 思考事件到达即进入流式展示（消息列表从"三点 loading"
              // 切换为可折叠的思考过程视图）
              isStreaming.value = true;
            case 'token':
              replyText += (event['text'] ?? '').toString();
              ensureAssistant();
              refreshAssistant();
            case 'tool_start':
              ensureAssistant();
              toolCalls.add(ToolCallModel(
                tool: event['tool']?.toString() ?? 'tool',
                args: event['args'],
                result: '',
              ));
              refreshAssistant();
            case 'tool_result':
              if (toolCalls.isNotEmpty) {
                final last = toolCalls.removeLast();
                toolCalls.add(ToolCallModel(
                  tool: last.tool,
                  args: last.args,
                  result: event['result'],
                ));
                refreshAssistant();
              }
            case 'done':
              // 权威全文与完整工具记录以后端为准；
              // 思考内容沉淀进消息气泡（结束后保留，可折叠查看）
              replyText = (event['reply'] ?? '').toString();
              toolCalls
                ..clear()
                ..addAll((event['tool_calls'] as List? ?? [])
                    .whereType<Map<String, dynamic>>()
                    .map(ToolCallModel.fromJson));
              ensureAssistant();
              assistant = assistant!.copyWith(
                thinking: streamingThinking.value,
              );
              refreshAssistant();
            case 'error':
              streamError = (event['detail'] ?? '生成失败').toString();
          }
        },
      );

      // 流正常结束但后端报错
      if (streamError != null && replyText.isEmpty && assistant == null) {
        throw AppException(streamError!);
      }

      // 最终气泡（含部分生成被中断的情况：保留已生成内容）
      if (assistant != null) {
        refreshAssistant();
        if (streamError != null) {
          Get.snackbar('生成中断', streamError!);
        }
      }
      // 语音模式开启时自动朗读 AI 回复（不阻塞 UI）
      if (replyText.isNotEmpty && _voiceController.autoSpeak.value) {
        unawaited(_voiceController.speak(replyText));
      }
    } catch (e) {
      // 主动停止：不插入错误气泡，已生成的部分保留
      if (_stopping) return;
      // 失败：插入系统错误气泡（红色边框样式，带重试），保留原始输入
      _lastFailedInput.value = content;
      messages.add(MessageModel(
        id: _uuid.v4(),
        role: 'system',
        content: e.toString(),
        timestamp: _nowTimestamp(),
        isError: true,
      ));
    } finally {
      _stopping = false;
      _activeHandle = null;
      isStreaming.value = false;
      streamingThinking.value = '';
      // 回复结束（含失败/超时/停止）后停止权限轮询
      _permissionController.stopWatching();
      isLoading.value = false;
      // 刷新会话列表（更新排序与消息计数，最近活跃的会话置顶）
      unawaited(Get.find<WorkspaceController>().refreshConversationOrder());
    }
  }

  /// 停止本次生成：中止请求 + 关闭授权卡（未作答请求按拒绝回传）+ 恢复输入状态
  void stop() {
    if (!isLoading.value) return;
    _stopping = true;
    _activeHandle?.cancel();
    // 关闭授权卡并兜底拒绝未决请求，让后端工具线程尽快解锁
    _permissionController.stopWatching();
    isLoading.value = false;
  }

  /// 重试上一次失败的发送（移除错误气泡后重新发送）
  Future<void> retryLastFailed() async {
    final input = _lastFailedInput.value;
    if (input == null) return;
    // 移除最后一条错误气泡
    if (messages.isNotEmpty && messages.last.isError) {
      messages.removeLast();
    }
    await send(input);
  }

  /// 清空当前工作区（或会话）的历史
  Future<void> clear() async {
    final ws = Get.find<WorkspaceController>().currentWorkspace.value;
    if (ws == null) return;
    errorMessage.value = null;
    final conversationId = _currentConversationId;
    // 停止权限监听（对应后端也会清空该工作区的会话级授权）
    _permissionController.stopWatching();
    try {
      await _repository.clearHistory(ws.id, conversationId: conversationId);
      messages.clear();
    } catch (e) {
      errorMessage.value = e.toString();
    }
  }

  /// 当前时间戳（ISO 8601）
  String _nowTimestamp() => DateTime.now().toIso8601String();

  /// 格式化时间戳为 HH:mm（供气泡展示）
  static String formatTime(String timestamp) {
    final dt = DateTime.tryParse(timestamp);
    if (dt == null) return '';
    return DateFormat('HH:mm').format(dt);
  }
}
