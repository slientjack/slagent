import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';

import '../../../app/routes/app_routes.dart';
import '../../../../data/models/conversation_model.dart';
import '../../chat/views/chat_view.dart';
import '../../settings/controllers/settings_controller.dart';
import '../controllers/workspace_controller.dart';
import '../widgets/create_workspace_dialog.dart';
import '../widgets/workspace_list_item.dart';

/// 主界面骨架：左侧栏（工作区列表+新建+设置入口）+ 右侧聊天区
class WorkspaceView extends GetView<WorkspaceController> {
  const WorkspaceView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          // 未配置 API Key 的醒目横幅
          _ApiKeyBanner(),
          Expanded(
            child: Row(
              children: [
                // 左侧栏
                _Sidebar(controller: controller),
                const VerticalDivider(width: 1),
                // 右侧内容区
                Expanded(child: Obx(() {
                  final ws = controller.currentWorkspace.value;
                  if (ws == null) {
                    return const _EmptyWorkspaceGuide();
                  }
                  return ChatView(workspace: ws);
                })),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// API Key 未配置横幅：点击跳转设置页
class _ApiKeyBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final settingsController = Get.find<SettingsController>();
    return Obx(() {
      // 设置尚未加载完成或已配置 Key 时不显示
      final settings = settingsController.settings.value;
      if (settings == null || settings.apiKeyConfigured) {
        return const SizedBox.shrink();
      }
      return Material(
        color: colorScheme.errorContainer,
        child: InkWell(
          onTap: () => Get.toNamed<void>(AppRoutes.settings),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Icon(CupertinoIcons.lock_slash, size: 18, color: colorScheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '尚未配置 API Key，点击设置',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onErrorContainer,
                        ),
                  ),
                ),
                Icon(CupertinoIcons.chevron_right,
                    size: 20, color: colorScheme.onErrorContainer),
              ],
            ),
          ),
        ),
      );
    });
  }
}

/// 左侧栏：标题 + 新建按钮 + 工作区列表 + 底部设置齿轮
class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      // macOS 源列表宽度约 180-220pt（sidebars.md › Desktop）
      width: 220,
      color: colorScheme.surfaceContainerLow,
      child: Column(
        children: [
          // 品牌区：应用标识（紧凑化）
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    CupertinoIcons.sparkles,
                    size: 16,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'slagent',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                      ),
                ),
                const Spacer(),
                Text(
                  '本地 AI 助手',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          // 分区标题 + 新建按钮（分区头 11pt，贴近 macOS 侧栏分区头）
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '工作区',
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: const VisualDensity(
                      horizontal: VisualDensity.minimumDensity,
                      vertical: VisualDensity.minimumDensity,
                    ),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: const Size(0, 26),
                  ),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const CreateWorkspaceDialog(),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.add, size: 14),
                      SizedBox(width: 3),
                      Text('新建', style: TextStyle(fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 工作区列表
          Expanded(
            child: Obx(() {
              if (controller.workspaces.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      controller.isLoading.value ? '加载中…' : '暂无工作区\n点击右上角 + 创建',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                );
              }
              return ListView.builder(
                itemCount: controller.workspaces.length,
                itemBuilder: (context, index) {
                  final ws = controller.workspaces[index];
                  return Obx(() {
                    final isExpanded =
                        controller.expandedWorkspaces.contains(ws.id);
                    final conversations =
                        controller.conversationsByWorkspace[ws.id] ?? const [];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        WorkspaceListItem(
                          workspace: ws,
                          isSelected:
                              controller.currentWorkspace.value?.id == ws.id,
                          isExpanded: isExpanded,
                          onTap: () => controller.selectWorkspace(ws),
                          onDelete: () => _confirmDelete(context, ws.name, ws.id),
                          onCreateConversation: () => controller.createConversation(),
                        ),
                        // 会话子列表（折叠时不渲染）
                        if (isExpanded)
                          for (final conv in conversations)
                            ConversationListItem(
                              title: conv.title,
                              isSelected:
                                  controller.currentConversation.value?.id ==
                                      conv.id,
                              onTap: () => controller.selectConversation(conv),
                              onRename: () =>
                                  _showRenameDialog(context, conv),
                              onDelete: () => _confirmDeleteConversation(
                                  context, conv.title, conv),
                            ),
                      ],
                    );
                  });
                },
              );
            }),
          ),
          // 底部设置入口（用户指定位置；HIG 提示侧栏底部不放关键操作，
          // 已通过常驻文字标签保证可发现性）
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => Get.toNamed<void>(AppRoutes.settings),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.gear_alt,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '设置',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 删除二次确认：仅移除记录，不删除本地文件
  void _confirmDelete(BuildContext context, String name, String id) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除工作区'),
        content: Text('确定删除工作区「$name」吗？\n仅移除记录，不删除本地文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              controller.deleteWorkspace(id);
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  /// 会话重命名对话框
  Future<void> _showRenameDialog(
    BuildContext context,
    ConversationModel conversation,
  ) async {
    final textController = TextEditingController(text: conversation.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名会话'),
        content: TextField(
          controller: textController,
          autofocus: true,
          maxLength: 50,
          onSubmitted: (value) =>
              Navigator.of(ctx).pop(value.trim()),
          decoration: const InputDecoration(hintText: '会话名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(ctx).pop(textController.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (title != null && title.isNotEmpty && title != conversation.title) {
      await controller.renameConversation(conversation, title: title);
    }
  }

  /// 删除会话二次确认
  void _confirmDeleteConversation(
    BuildContext context,
    String title,
    ConversationModel conversation,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除会话'),
        content: Text('确定删除会话「$title」吗？\n该会话的全部消息将被清除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              controller.deleteConversation(conversation);
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }
}

/// 未选中工作区时的引导
class _EmptyWorkspaceGuide extends StatelessWidget {
  const _EmptyWorkspaceGuide();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            CupertinoIcons.folder_badge_plus,
            size: 64,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 16),
          Text('还没有选中的工作区',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            '在左侧栏选择一个工作区，或点击「+」创建新的工作区开始使用',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }
}
