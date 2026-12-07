import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// 多行消息输入框（1~6 行）+ 麦克风 + 发送/停止按钮
/// Enter 发送，Shift+Enter 换行；思考中按钮变为"停止"并可终止生成；
/// 点击麦克风开始录音，再点结束并识别发送
class MessageInput extends StatefulWidget {
  const MessageInput({
    super.key,
    required this.onSend,
    this.isEnabled = true,
    this.isThinking = false,
    this.onStop,
    this.isRecording = false,
    this.isTranscribing = false,
    this.onMicTap,
    this.hintText,
  });

  /// 发送回调
  final ValueChanged<String> onSend;

  /// 是否可用（loading 时禁用输入）
  final bool isEnabled;

  /// 模型是否正在思考（按钮切换为停止图标）
  final bool isThinking;

  /// 停止生成本次回复的回调（思考中点击按钮触发）
  final VoidCallback? onStop;

  /// 正在录音（麦克风按钮变为红色停止态）
  final bool isRecording;

  /// 录音结束后正在识别（麦克风按钮显示转圈）
  final bool isTranscribing;

  /// 点击麦克风：录音中→结束识别发送；空闲→开始录音
  final VoidCallback? onMicTap;

  /// 占位提示
  final String? hintText;

  @override
  State<MessageInput> createState() => _MessageInputState();
}

class _MessageInputState extends State<MessageInput> {
  final TextEditingController _controller = TextEditingController();

  final FocusNode _focusNode = FocusNode();

  final RxBool _canSend = false.obs;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      _canSend.value = widget.isEnabled && _controller.text.trim().isNotEmpty;
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// 发送并清空输入
  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty || !widget.isEnabled) return;
    widget.onSend(text);
    _controller.clear();
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            // Enter（无修饰键）发送；Shift+Enter 走默认行为（插入换行）
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): _send,
                const SingleActivator(LogicalKeyboardKey.numpadEnter): _send,
              },
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                enabled: widget.isEnabled,
                // 高度随内容从 1 行增长到最多 6 行，超出后内部滚动
                maxLines: 6,
                minLines: 1,
                style: Theme.of(context).textTheme.bodyMedium,
                decoration: InputDecoration(
                  hintText: widget.hintText ?? '输入消息，Enter 发送，Shift+Enter 换行',
                  suffixIcon: widget.isEnabled
                      ? null
                      : const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child:
                                CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // 麦克风按钮：录音中红色停止态、识别中转圈、空闲可点击开始
          _MicButton(
            isRecording: widget.isRecording,
            isTranscribing: widget.isTranscribing,
            isDisabled: widget.isThinking,
            onTap: widget.onMicTap,
          ),
          const SizedBox(width: 8),
          // 思考中显示"停止"按钮（终止本次生成），否则显示发送按钮
          Obx(() {
            // 无条件读取：Obx 要求回调内至少访问一个响应式变量
            final canSend = _canSend.value;
            // 桌面紧凑尺寸（accessibility.md › Desktop：控件 28-32pt）
            final compact = IconButton.styleFrom(
              minimumSize: const Size(32, 32),
              maximumSize: const Size(32, 32),
              padding: EdgeInsets.zero,
              iconSize: 18,
            );
            if (widget.isThinking) {
              return IconButton.filled(
                onPressed: widget.onStop,
                icon: const Icon(CupertinoIcons.stop_fill),
                tooltip: '停止生成',
                style: compact.copyWith(
                  backgroundColor:
                      WidgetStatePropertyAll(colorScheme.errorContainer),
                  foregroundColor:
                      WidgetStatePropertyAll(colorScheme.onErrorContainer),
                ),
              );
            }
            return IconButton.filled(
              onPressed: canSend ? _send : null,
              icon: const Icon(CupertinoIcons.paperplane_fill),
              tooltip: '发送',
              style: compact,
            );
          }),
        ],
      ),
    );
  }
}

/// 麦克风按钮：空闲（麦克风图标）/ 录音中（红色方块，点击结束）/
/// 识别中（转圈不可点）/ 思考中（禁用）
class _MicButton extends StatelessWidget {
  const _MicButton({
    required this.isRecording,
    required this.isTranscribing,
    required this.isDisabled,
    required this.onTap,
  });

  final bool isRecording;
  final bool isTranscribing;
  final bool isDisabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (isTranscribing) {
      // 识别中：小转圈，不可交互
      return const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    if (isRecording) {
      // 录音中：红色方块图标，点击结束并识别发送
      return IconButton.filled(
        onPressed: onTap,
        icon: const Icon(CupertinoIcons.stop_fill),
        tooltip: '结束录音并发送',
        style: IconButton.styleFrom(
          minimumSize: const Size(32, 32),
          maximumSize: const Size(32, 32),
          padding: EdgeInsets.zero,
          iconSize: 18,
          backgroundColor: colorScheme.errorContainer,
          foregroundColor: colorScheme.onErrorContainer,
        ),
      );
    }

    // 空闲：浅底 + 次要色麦克风图标（与主操作发送按钮形成主次区分）
    return IconButton.filled(
      onPressed: isDisabled ? null : onTap,
      icon: Icon(
        CupertinoIcons.mic_fill,
        size: 18,
        color: isDisabled
            ? colorScheme.onSurfaceVariant.withValues(alpha: 0.5)
            : colorScheme.onSurfaceVariant,
      ),
      tooltip: '点击开始语音输入',
      style: IconButton.styleFrom(
        minimumSize: const Size(32, 32),
        maximumSize: const Size(32, 32),
        padding: EdgeInsets.zero,
        backgroundColor: colorScheme.surfaceContainerHighest,
      ),
    );
  }
}
