/// 会话模型：工作区下的一个独立对话（多会话支持）
class ConversationModel {
  const ConversationModel({
    required this.id,
    required this.title,
    required this.messageCount,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final int messageCount;
  final String createdAt;
  final String updatedAt;

  factory ConversationModel.fromJson(Map<String, dynamic> json) {
    return ConversationModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '新会话',
      messageCount: (json['message_count'] as num?)?.toInt() ?? 0,
      createdAt: json['created_at']?.toString() ?? '',
      updatedAt: json['updated_at']?.toString() ?? '',
    );
  }
}
