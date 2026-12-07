import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';

import '../../../../shared/widgets/loading_indicator.dart';
import '../controllers/chat_controller.dart';
import 'message_bubble.dart';

/// 消息列表：reverse 布局（新消息在底部，天然自动滚到底），虚拟化构建
class MessageList extends StatelessWidget {
  const MessageList({super.key, required this.controller});

  final ChatController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final messages = controller.messages;
      final isLoading = controller.isLoading.value;

      // 空态引导
      if (messages.isEmpty && !isLoading) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.chat_bubble,
                size: 56,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                '开始新的对话吧',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                '在下方输入框中发送消息，AI 助手可以读写当前工作区目录中的文件',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        );
      }

      // typing 指示占用列表首项（reverse 布局下即视觉最底部）
      final itemCount = messages.length + (isLoading ? 1 : 0);

      return ListView.builder(
        reverse: true,
        padding: const EdgeInsets.symmetric(vertical: 12),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          if (isLoading && index == 0) {
            // 尚未开始输出：通用 loading
            if (!controller.isStreaming.value) {
              return const Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                  child: LoadingIndicator(label: '思考中…'),
                ),
              );
            }
            // 已开始流式输出：展示推理模型的思考片段（灰色，不入历史）
            final thinking = controller.streamingThinking.value;
            if (thinking.isEmpty) return const SizedBox.shrink();
            return _ThinkingView(text: thinking);
          }
          // 消息按时间正序存储，reverse 列表需倒序取（最新在 index 0）
          final msgIndex =
              isLoading ? index - 1 : index;
          final message = messages[messages.length - 1 - msgIndex];
          return MessageBubble(
            message: message,
            onRetry: message.isError ? controller.retryLastFailed : null,
          );
        },
      );
    });
  }
}

/// 流式思考视图：推理模型（如 r1）的思考片段实时展示（灰色折叠区）
class _ThinkingView extends StatelessWidget {
  const _ThinkingView({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // 只展示末尾内容，避免长思考把列表撑爆
    final tail = text.length > 600 ? '…${text.substring(text.length - 600)}' : text;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 480),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(CupertinoIcons.ellipsis_circle,
                    size: 14, color: colorScheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(
                  '思考中',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tail,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontStyle: FontStyle.italic,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
