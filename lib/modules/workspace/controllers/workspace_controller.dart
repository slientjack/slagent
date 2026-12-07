import 'package:get/get.dart';

import '../../../../data/models/conversation_model.dart';
import '../../../../data/models/workspace_model.dart';
import '../../../../data/repositories/conversation_repository.dart';
import '../../../../data/repositories/workspace_repository.dart';

/// 工作区控制器：列表管理、当前选中、增删切换 + 会话列表管理
class WorkspaceController extends GetxController {
  WorkspaceController({
    required WorkspaceRepository repository,
    required ConversationRepository conversationRepository,
  })  : _repository = repository,
        _conversationRepository = conversationRepository;

  final WorkspaceRepository _repository;
  final ConversationRepository _conversationRepository;

  /// 工作区列表
  final RxList<WorkspaceModel> workspaces = <WorkspaceModel>[].obs;

  /// 当前选中工作区
  final Rxn<WorkspaceModel> currentWorkspace = Rxn<WorkspaceModel>();

  /// 列表加载中
  final RxBool isLoading = false.obs;

  /// 操作错误信息（用于 SnackBar / 对话框提示）
  final RxnString errorMessage = RxnString();

  // ------------------------------------------------------------------
  // 多会话状态
  // ------------------------------------------------------------------

  /// 展开状态的工作区 id 集合（折叠/展开会话子列表）
  final RxSet<String> expandedWorkspaces = <String>{}.obs;

  /// 各工作区的会话列表（key = workspaceId）
  final RxMap<String, List<ConversationModel>> conversationsByWorkspace =
      <String, List<ConversationModel>>{}.obs;

  /// 当前选中会话（聊天区显示其历史）
  final Rxn<ConversationModel> currentConversation = Rxn<ConversationModel>();

  /// 会话列表加载中
  final RxBool isConversationsLoading = false.obs;

  @override
  void onInit() {
    super.onInit();
    // 先加载本地缓存，用于启动时先行渲染
    _loadCache();
  }

  /// 加载本地缓存（失败静默忽略）
  Future<void> _loadCache() async {
    final cached = await _repository.loadCached();
    if (cached.isNotEmpty && workspaces.isEmpty) {
      workspaces.assignAll(cached);
    }
  }

  /// 从后端拉取工作区列表
  Future<void> fetchWorkspaces() async {
    isLoading.value = true;
    errorMessage.value = null;
    try {
      final list = await _repository.fetchWorkspaces();
      workspaces.assignAll(list);
      // 若当前选中已被删除或尚未选中，则默认选中第一个
      if (currentWorkspace.value == null ||
          !list.any((e) => e.id == currentWorkspace.value!.id)) {
        currentWorkspace.value = list.isNotEmpty ? list.first : null;
      }
      // 选中工作区确定后加载其会话列表
      final current = currentWorkspace.value;
      if (current != null) {
        await loadConversations(current.id);
      }
    } catch (e) {
      errorMessage.value = e.toString();
    } finally {
      isLoading.value = false;
    }
  }

  /// 创建工作区
  Future<bool> createWorkspace({
    required String name,
    required String path,
  }) async {
    errorMessage.value = null;
    try {
      final ws = await _repository.createWorkspace(name: name, path: path);
      workspaces.add(ws);
      currentWorkspace.value = ws;
      // 新工作区无会话，清空并加载（首次进入聊天时自动建会话）
      conversationsByWorkspace[ws.id] = [];
      currentConversation.value = null;
      expandedWorkspaces.add(ws.id);
      return true;
    } catch (e) {
      errorMessage.value = e.toString();
      return false;
    }
  }

  /// 删除工作区（仅移除记录，不删除本地文件；后端级联删除其会话数据）
  Future<bool> deleteWorkspace(String id) async {
    errorMessage.value = null;
    try {
      await _repository.deleteWorkspace(id);
      workspaces.removeWhere((e) => e.id == id);
      expandedWorkspaces.remove(id);
      conversationsByWorkspace.remove(id);
      // 若删除的是当前选中，切到剩余的第一个（或空）
      if (currentWorkspace.value?.id == id) {
        currentWorkspace.value =
            workspaces.isNotEmpty ? workspaces.first : null;
        final next = currentWorkspace.value;
        if (next != null) {
          await loadConversations(next.id);
        } else {
          currentConversation.value = null;
        }
      }
      return true;
    } catch (e) {
      errorMessage.value = e.toString();
      return false;
    }
  }

  /// 切换当前工作区：加载会话列表并选中最近活跃的会话，同时展开该工作区
  Future<void> selectWorkspace(WorkspaceModel workspace) async {
    if (currentWorkspace.value?.id == workspace.id) {
      // 重复点击同一工作区：仅切换折叠状态
      toggleExpand(workspace.id);
      return;
    }
    currentWorkspace.value = workspace;
    currentConversation.value = null;
    expandedWorkspaces.add(workspace.id);
    await loadConversations(workspace.id);
    // 默认选中最近更新的第一个会话
    final list = conversationsByWorkspace[workspace.id];
    if (list != null && list.isNotEmpty) {
      currentConversation.value = list.first;
    }
  }

  /// 折叠/展开工作区的会话列表
  void toggleExpand(String workspaceId) {
    if (expandedWorkspaces.contains(workspaceId)) {
      expandedWorkspaces.remove(workspaceId);
    } else {
      expandedWorkspaces.add(workspaceId);
    }
  }

  // ------------------------------------------------------------------
  // 会话操作
  // ------------------------------------------------------------------

  /// 加载工作区的会话列表（按更新时间倒序）
  Future<void> loadConversations(String workspaceId) async {
    isConversationsLoading.value = true;
    try {
      final list = await _conversationRepository.listConversations(workspaceId);
      conversationsByWorkspace[workspaceId] = list;
    } catch (e) {
      errorMessage.value = e.toString();
    } finally {
      isConversationsLoading.value = false;
    }
  }

  /// 确保当前工作区至少有一个会话；无会话时自动创建并选中
  Future<ConversationModel?> ensureConversation() async {
    final ws = currentWorkspace.value;
    if (ws == null) return null;
    var list = conversationsByWorkspace[ws.id];
    if (list == null) {
      await loadConversations(ws.id);
      list = conversationsByWorkspace[ws.id] ?? [];
    }
    if (list.isEmpty) {
      return createConversation();
    }
    return currentConversation.value ?? list.first;
  }

  /// 新建会话并选中（同时展开所属工作区）
  Future<ConversationModel?> createConversation() async {
    final ws = currentWorkspace.value;
    if (ws == null) return null;
    errorMessage.value = null;
    try {
      final conv =
          await _conversationRepository.createConversation(ws.id);
      final list = [
        ...(conversationsByWorkspace[ws.id] ?? const <ConversationModel>[]),
        conv,
      ];
      conversationsByWorkspace[ws.id] = list;
      currentConversation.value = conv;
      expandedWorkspaces.add(ws.id);
      return conv;
    } catch (e) {
      errorMessage.value = e.toString();
      return null;
    }
  }

  /// 重命名会话
  Future<bool> renameConversation(
    ConversationModel conversation, {
    required String title,
  }) async {
    final ws = currentWorkspace.value;
    if (ws == null) return false;
    errorMessage.value = null;
    try {
      final updated = await _conversationRepository.renameConversation(
        ws.id,
        conversation.id,
        title: title,
      );
      _replaceConversation(ws.id, updated);
      if (currentConversation.value?.id == updated.id) {
        currentConversation.value = updated;
      }
      return true;
    } catch (e) {
      errorMessage.value = e.toString();
      return false;
    }
  }

  /// 删除会话；删除当前会话后聊天区切到剩余的第一个（或空）
  Future<bool> deleteConversation(ConversationModel conversation) async {
    final ws = currentWorkspace.value;
    if (ws == null) return false;
    errorMessage.value = null;
    try {
      await _conversationRepository.deleteConversation(ws.id, conversation.id);
      final list = [...(conversationsByWorkspace[ws.id] ?? const <ConversationModel>[])]
        ..removeWhere((c) => c.id == conversation.id);
      conversationsByWorkspace[ws.id] = list;
      if (currentConversation.value?.id == conversation.id) {
        currentConversation.value = list.isNotEmpty ? list.first : null;
      }
      return true;
    } catch (e) {
      errorMessage.value = e.toString();
      return false;
    }
  }

  /// 选中会话
  void selectConversation(ConversationModel conversation) {
    currentConversation.value = conversation;
  }

  /// 会话有新消息后刷新其排序与计数（置顶到列表头）
  Future<void> refreshConversationOrder() async {
    final ws = currentWorkspace.value;
    if (ws == null) return;
    final selectedId = currentConversation.value?.id;
    await loadConversations(ws.id);
    if (selectedId != null) {
      final list = conversationsByWorkspace[ws.id] ?? [];
      final match = list.where((c) => c.id == selectedId).toList();
      if (match.isNotEmpty) currentConversation.value = match.first;
    }
  }

  /// 替换列表中的会话记录（重命名后原地更新）
  void _replaceConversation(String workspaceId, ConversationModel updated) {
    final list = [
      ...(conversationsByWorkspace[workspaceId] ?? const <ConversationModel>[]),
    ];
    final idx = list.indexWhere((c) => c.id == updated.id);
    if (idx >= 0) {
      list[idx] = updated;
      conversationsByWorkspace[workspaceId] = list;
    }
  }
}
