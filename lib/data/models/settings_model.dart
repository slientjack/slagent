/// 可选模型项
class AvailableModel {
  AvailableModel({required this.id, required this.name});

  /// 模型标识
  final String id;

  /// 模型显示名称
  final String name;

  factory AvailableModel.fromJson(Map<String, dynamic> json) {
    return AvailableModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// 应用设置数据模型
class SettingsModel {
  SettingsModel({
    required this.model,
    required this.temperature,
    required this.maxContextLength,
    required this.apiKeyConfigured,
    this.ollamaBaseUrl = 'http://127.0.0.1:11434',
    this.ollamaModel = 'qwen3:4b',
    this.ollamaReasoning = false,
    this.availableModels = const [],
  });

  /// 当前模型标识
  final String model;

  /// 温度
  final double temperature;

  /// 最大上下文长度
  final int maxContextLength;

  /// 是否已配置 API Key
  final bool apiKeyConfigured;

  /// Ollama 本地服务地址（model == "ollama" 时生效）
  final String ollamaBaseUrl;

  /// Ollama 模型名（如 "qwen3:4b"）
  final String ollamaModel;

  /// 深度思考开关（推理模型生成思考 token 极耗时，默认关闭）
  final bool ollamaReasoning;

  /// 可选模型列表
  final List<AvailableModel> availableModels;

  /// 从 JSON 构造（兼容 GET /api/settings 返回结构）
  factory SettingsModel.fromJson(Map<String, dynamic> json) {
    final settings = (json['settings'] as Map<String, dynamic>?) ?? const {};
    final rawModels = json['available_models'];
    final models = <AvailableModel>[];
    if (rawModels is List) {
      for (final m in rawModels) {
        if (m is Map<String, dynamic>) {
          models.add(AvailableModel.fromJson(m));
        }
      }
    }
    return SettingsModel(
      model: settings['model']?.toString() ?? 'deepseek',
      temperature:
          double.tryParse(settings['temperature']?.toString() ?? '') ?? 0.7,
      maxContextLength:
          int.tryParse(settings['max_context_length']?.toString() ?? '') ??
              4096,
      apiKeyConfigured: settings['api_key_configured'] == true,
      ollamaBaseUrl: settings['ollama_base_url']?.toString() ??
          'http://127.0.0.1:11434',
      ollamaModel: settings['ollama_model']?.toString() ?? 'qwen3:4b',
      ollamaReasoning: settings['ollama_reasoning'] == true,
      availableModels: models,
    );
  }

  /// 序列化为 JSON（保存 settings 部分）
  Map<String, dynamic> toJson() {
    return {
      'settings': {
        'model': model,
        'temperature': temperature,
        'max_context_length': maxContextLength,
        'api_key_configured': apiKeyConfigured,
      },
      'available_models': availableModels.map((e) => e.toJson()).toList(),
    };
  }

  /// 复制并修改部分字段
  SettingsModel copyWith({
    String? model,
    double? temperature,
    int? maxContextLength,
    bool? apiKeyConfigured,
    String? ollamaBaseUrl,
    String? ollamaModel,
    bool? ollamaReasoning,
    List<AvailableModel>? availableModels,
  }) {
    return SettingsModel(
      model: model ?? this.model,
      temperature: temperature ?? this.temperature,
      maxContextLength: maxContextLength ?? this.maxContextLength,
      apiKeyConfigured: apiKeyConfigured ?? this.apiKeyConfigured,
      ollamaBaseUrl: ollamaBaseUrl ?? this.ollamaBaseUrl,
      ollamaModel: ollamaModel ?? this.ollamaModel,
      ollamaReasoning: ollamaReasoning ?? this.ollamaReasoning,
      availableModels: availableModels ?? this.availableModels,
    );
  }
}
