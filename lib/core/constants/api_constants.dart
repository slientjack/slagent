/// API 相关常量：路径与超时时间
class ApiConstants {
  ApiConstants._();

  /// 本地后端基础地址（端口由后端启动时动态分配）
  static const String localHost = '127.0.0.1';

  /// 健康检查
  static const String health = '/health';

  /// 工作区列表/创建
  static const String workspaces = '/api/workspaces';

  /// 删除指定工作区（拼接 id）
  static String workspaceById(String id) => '/api/workspaces/$id';

  /// 设置读取/更新
  static const String settings = '/api/settings';

  /// 聊天历史
  static const String chatHistory = '/api/chat/history';

  /// 清空会话
  static const String chatClear = '/api/chat/clear';

  /// 发送消息（一次性返回）
  static const String chatSend = '/api/chat/send';

  /// 发送消息（SSE 流式）
  static const String chatStream = '/api/chat/stream';

  /// 会话列表/创建（拼接工作区 id）
  static String conversations(String workspaceId) =>
      '/api/workspaces/$workspaceId/conversations';

  /// 会话重命名/删除（拼接工作区 id 与会话 id）
  static String conversationById(String workspaceId, String conversationId) =>
      '/api/workspaces/$workspaceId/conversations/$conversationId';

  /// 指定会话的历史消息
  static String conversationMessages(String workspaceId, String conversationId) =>
      '/api/workspaces/$workspaceId/conversations/$conversationId/messages';

  /// 待处理的权限请求（轮询）
  static const String permissionPending = '/api/permissions/pending';

  /// 提交权限决策
  static const String permissionRespond = '/api/permissions/respond';

  /// 语音识别（multipart 上传录音）
  static const String voiceStt = '/api/voice/stt';

  /// 语音合成（文本 → WAV）
  static const String voiceTts = '/api/voice/tts';

  /// 普通请求超时时间
  static const Duration defaultTimeout = Duration(seconds: 15);

  /// 发送消息超时时间（LLM 推理 + 等待用户授权，后者最长 300 秒）
  static const Duration chatTimeout = Duration(seconds: 600);

  /// 语音识别超时（模型首次加载 + 推理）
  static const Duration sttTimeout = Duration(seconds: 60);

  /// 语音合成超时（模型首次加载 + 合成）
  static const Duration ttsTimeout = Duration(seconds: 90);

  /// 权限请求轮询间隔
  static const Duration permissionPollInterval = Duration(milliseconds: 800);

  /// 健康检查次数
  static const int healthCheckRetries = 5;

  /// 健康检查间隔
  static const Duration healthCheckInterval = Duration(milliseconds: 500);
}
