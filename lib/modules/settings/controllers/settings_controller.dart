import 'package:get/get.dart';

import '../../../../data/models/settings_model.dart';
import '../../../../data/services/backend_service.dart';

/// 设置控制器：加载/保存模型设置
class SettingsController extends GetxService {
  SettingsController({required BackendService backendService})
      : _backend = backendService;

  final BackendService _backend;

  /// 当前设置（含可选模型列表）
  final Rxn<SettingsModel> settings = Rxn<SettingsModel>();

  /// 加载中
  final RxBool isLoading = false.obs;

  /// 保存中
  final RxBool isSaving = false.obs;

  @override
  void onInit() {
    super.onInit();
    loadSettings();
  }

  /// 是否已配置 API Key
  bool get apiKeyConfigured => settings.value?.apiKeyConfigured ?? false;

  /// Ollama 本机已安装模型名列表（设置页下拉框数据源）
  final RxList<String> ollamaModels = <String>[].obs;

  /// 是否正在拉取 Ollama 模型列表
  final RxBool isLoadingOllamaModels = false.obs;

  /// 从后端加载设置
  Future<void> loadSettings() async {
    isLoading.value = true;
    try {
      final data = await _backend.get('/api/settings');
      Map<String, dynamic> map;
      if (data is Map<String, dynamic>) {
        map = data;
      } else {
        map = const {};
      }
      settings.value = SettingsModel.fromJson(map);
    } catch (_) {
      // 加载失败保持 null，页面显示错误提示
      settings.value = null;
    } finally {
      isLoading.value = false;
    }
  }

  /// 保存设置（部分更新：api_key / model / temperature / max_context_length / ollama_*）
  Future<String?> saveSettings({
    String? apiKey,
    String? model,
    double? temperature,
    int? maxContextLength,
    String? ollamaBaseUrl,
    String? ollamaModel,
    bool? ollamaReasoning,
  }) async {
    isSaving.value = true;
    try {
      final body = <String, dynamic>{};
      if (apiKey != null && apiKey.trim().isNotEmpty) body['api_key'] = apiKey.trim();
      if (model != null) body['model'] = model;
      if (temperature != null) body['temperature'] = temperature;
      if (maxContextLength != null) body['max_context_length'] = maxContextLength;
      if (ollamaBaseUrl != null && ollamaBaseUrl.trim().isNotEmpty) {
        body['ollama_base_url'] = ollamaBaseUrl.trim();
      }
      if (ollamaModel != null && ollamaModel.trim().isNotEmpty) {
        body['ollama_model'] = ollamaModel.trim();
      }
      if (ollamaReasoning != null) body['ollama_reasoning'] = ollamaReasoning;

      await _backend.put('/api/settings', body: body);
      // 保存成功后刷新一次设置状态
      await loadSettings();
      return null;
    } catch (e) {
      return e.toString();
    } finally {
      isSaving.value = false;
    }
  }

  /// 拉取本机 Ollama 已安装模型列表（同时验证服务连通性）
  ///
  /// 返回 null 表示成功；否则返回中文错误信息。
  Future<String?> fetchOllamaModels({String? baseUrl}) async {
    isLoadingOllamaModels.value = true;
    try {
      final query = baseUrl == null || baseUrl.trim().isEmpty
          ? ''
          : '?base_url=${Uri.encodeComponent(baseUrl.trim())}';
      final data = await _backend.get('/api/settings/ollama/models$query');
      final list = <String>[];
      if (data is Map<String, dynamic> && data['models'] is List) {
        for (final m in data['models'] as List) {
          list.add(m.toString());
        }
      }
      ollamaModels.assignAll(list);
      return null;
    } catch (e) {
      ollamaModels.clear();
      // AppException.toString() 带 "AppException: " 前缀，去掉更友好
      return e.toString().replaceFirst(RegExp(r'^[A-Za-z]+:\s*'), '');
    } finally {
      isLoadingOllamaModels.value = false;
    }
  }
}
