import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import '../../../../data/models/workspace_model.dart';

/// 工作区列表项：选中高亮；chevron 折叠/展开会话；右键弹出操作菜单
class WorkspaceListItem extends StatelessWidget {
  const WorkspaceListItem({
    super.key,
    required this.workspace,
    required this.isSelected,
    required this.isExpanded,
    required this.onTap,
    required this.onDelete,
    required this.onCreateConversation,
  });

  final WorkspaceModel workspace;

  /// 是否为当前选中项
  final bool isSelected;

  /// 会话子列表是否展开
  final bool isExpanded;

  /// 单击选中（并切换展开）
  final VoidCallback onTap;

  /// 删除动作（含二次确认，由调用方实现）
  final VoidCallback onDelete;

  /// 新建会话
  final VoidCallback onCreateConversation;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // macOS 源列表选中样式（sidebars.md › Desktop）：整行圆角半透明高亮，
    // 不用 iOS 式左侧指示条；行高贴近 macOS 侧栏紧凑行
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        color: isSelected
            ? colorScheme.primary.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          onSecondaryTapUp: (details) =>
              _showContextMenu(context, details.globalPosition),
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              children: [
                // 折叠指示 chevron（outline 视图样式）
                Icon(
                  isExpanded
                      ? CupertinoIcons.chevron_down
                      : CupertinoIcons.chevron_right,
                  size: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Icon(
                  CupertinoIcons.folder,
                  size: 16,
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    workspace.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: isSelected
                              ? colorScheme.onSurface
                              : null,
                          // macOS 选中行用中等字重，不用粗体
                          fontWeight:
                              isSelected ? FontWeight.w500 : FontWeight.w400,
                        ),
                  ),
                ),
                // 新建会话按钮
                _IconAction(
                  icon: CupertinoIcons.plus_square,
                  tooltip: '新建会话',
                  onTap: onCreateConversation,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 右键菜单（当前提供删除动作；删除的二次确认由上层触发）
  void _showContextMenu(BuildContext context, Offset position) {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlay.size.width - position.dx,
        overlay.size.height - position.dy,
      ),
      items: const [
        PopupMenuItem(
          value: 'delete',
          height: 40,
          child: Row(
            children: [
              Icon(CupertinoIcons.delete, size: 18),
              SizedBox(width: 8),
              Text('删除工作区'),
            ],
          ),
        ),
      ],
    ).then((value) {
      if (value == 'delete') {
        onDelete();
      }
    });
  }
}

/// 会话列表项：缩进展示在工作区下方；右键重命名/删除
class ConversationListItem extends StatelessWidget {
  const ConversationListItem({
    super.key,
    required this.title,
    required this.isSelected,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final String title;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 8, top: 1, bottom: 1),
      child: Material(
        color: isSelected
            ? colorScheme.primary.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          onSecondaryTapUp: (details) =>
              _showContextMenu(context, details.globalPosition),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.chat_bubble,
                  size: 14,
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: isSelected
                              ? colorScheme.onSurface
                              : colorScheme.onSurfaceVariant,
                          fontWeight:
                              isSelected ? FontWeight.w500 : FontWeight.w400,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 右键菜单：重命名 / 删除
  void _showContextMenu(BuildContext context, Offset position) {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlay.size.width - position.dx,
        overlay.size.height - position.dy,
      ),
      items: const [
        PopupMenuItem(
          value: 'rename',
          height: 40,
          child: Row(
            children: [
              Icon(CupertinoIcons.pencil, size: 18),
              SizedBox(width: 8),
              Text('重命名'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          height: 40,
          child: Row(
            children: [
              Icon(CupertinoIcons.delete, size: 18),
              SizedBox(width: 8),
              Text('删除会话'),
            ],
          ),
        ),
      ],
    ).then((value) {
      if (value == 'rename') {
        onRename();
      } else if (value == 'delete') {
        onDelete();
      }
    });
  }
}

/// 行内小图标按钮（新建会话等次要动作）
class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Icon(
            icon,
            size: 14,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
