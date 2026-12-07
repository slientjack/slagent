import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';

import '../../../../data/models/workspace_model.dart';
import '../../workspace/controllers/workspace_controller.dart';
import '../controllers/chat_controller.dart';
import '../controllers/permission_controller.dart';
import '../controllers/voice_controller.dart';
import '../widgets/message_input.dart';
import '../widgets/message_list.dart';
import '../widgets/permission_card.dart';

/// 聊天视图：消息列表 + 输入区（含语音）
class ChatView extends StatelessWidget {
  ChatView({super.key, required this.workspace});

  /// 当前工作区
  final WorkspaceModel workspace;

  final ChatController controller = Get.find<ChatController>();

  /// 权限请求控制器（授权卡片数据源）
  final PermissionController permissionController =
      Get.find<PermissionController>();

  /// 语音控制器（录音/朗读）
  final VoiceController voiceController = Get.find<VoiceController>();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // 顶部信息栏：工作区名称 + 路径 + 操作（紧凑，贴近 macOS 工具栏）
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(
              bottom: BorderSide(
                color: Theme.of(context)
                    .colorScheme
                    .outlineVariant
                    .withValues(alpha: 0.5),
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Obx(() {
                      final conv = Get.find<WorkspaceController>()
                          .currentConversation
                          .value;
                      return Text(
                        conv?.title ?? workspace.name,
                        style: Theme.of(context).textTheme.titleSmall,
                      );
                    }),
                    Text(
                      workspace.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              // 朗读开关：开启后 AI 回复自动语音播报
              Obx(() => IconButton(
                    tooltip: voiceController.autoSpeak.value
                        ? '自动朗读已开启，点击关闭'
                        : '开启语音模式：AI 回复自动朗读',
                    icon: Icon(
                      voiceController.autoSpeak.value
                          ? CupertinoIcons.speaker_3
                          : CupertinoIcons.speaker_slash,
                      size: 18,
                    ),
                    onPressed: () {
                      voiceController.autoSpeak.toggle();
                      // 关闭朗读时若正在播放，立即停止
                      if (!voiceController.autoSpeak.value &&
                          voiceController.isSpeaking.value) {
                        voiceController.stopSpeaking();
                      }
                    },
                  )),
              IconButton(
                tooltip: '清空会话',
                icon: const Icon(CupertinoIcons.trash, size: 18),
                onPressed: () => _confirmClear(context),
              ),
            ],
          ),
        ),
        // 消息列表
        Expanded(child: MessageList(controller: controller)),
        // 朗读进行中小条（TTS 播放中显示，可停止）
        Obx(() {
          if (!voiceController.isSpeaking.value) {
            return const SizedBox.shrink();
          }
          return _SpeakingBar(
            onStop: voiceController.stopSpeaking,
          );
        }),
        // 授权卡片：AI 越界操作时内联出现在"思考中…"下方、输入框上方
        Obx(() {
          final request = permissionController.currentRequest.value;
          if (request == null) return const SizedBox.shrink();
          return PermissionCard(
            request: request,
            onDecision: permissionController.submit,
          );
        }),
        // 输入区（思考中按钮切换为停止；麦克风支持语音输入）
        Obx(() => MessageInput(
              onSend: controller.send,
              isEnabled: !controller.isLoading.value,
              isThinking: controller.isLoading.value,
              onStop: controller.stop,
              isRecording: voiceController.isRecording.value,
              isTranscribing: voiceController.isTranscribing.value,
              onMicTap: voiceController.isRecording.value
                  ? voiceController.stopAndSend
                  : voiceController.startRecording,
            )),
      ],
    );
  }

  /// 清空前二次确认
  void _confirmClear(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空会话'),
        content: const Text('确定要清空当前工作区的所有对话记录吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              controller.clear();
            },
            child: const Text('清空'),
          ),
        ],
      ),
    );
  }
}

/// 朗读进行中小条：播报动画 + 停止按钮（Flat 风格内联条）
class _SpeakingBar extends StatelessWidget {
  const _SpeakingBar({required this.onStop});

  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(CupertinoIcons.waveform,
              size: 16, color: colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '正在朗读 AI 回复…',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          TextButton(
            onPressed: onStop,
            child: const Text('停止朗读'),
          ),
        ],
      ),
    );
  }
}
