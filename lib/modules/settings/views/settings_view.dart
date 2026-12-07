import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';

import '../../../core/constants/app_constants.dart';
import '../controllers/settings_controller.dart';

/// 设置页：API Key / 模型 / 温度 / 上下文长度
class SettingsView extends GetView<SettingsController> {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
      ),
      body: Obx(() {
        if (controller.isLoading.value && controller.settings.value == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final settings = controller.settings.value;
        if (settings == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('设置加载失败'),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: controller.loadSettings,
                  icon: const Icon(CupertinoIcons.refresh, size: 18),
                  label: const Text('重试'),
                ),
              ],
            ),
          );
        }
        return _SettingsForm(controller: controller);
      }),
    );
  }
}

/// 设置表单
class _SettingsForm extends StatefulWidget {
  const _SettingsForm({required this.controller});

  final SettingsController controller;

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  final TextEditingController _apiKeyController = TextEditingController();

  final TextEditingController _ollamaBaseUrlController =
      TextEditingController();

  final TextEditingController _ollamaModelController = TextEditingController();

  /// 深度思考开关（本地状态，保存时提交）
  late bool _ollamaReasoning;

  final RxBool _obscureApiKey = true.obs;

  late String? _selectedModel;

  late double _temperature;

  late int _maxContextLength;

  /// Ollama 模型列表拉取错误提示（null 表示最近一次成功或未拉取）
  String? _ollamaError;

  String? _saveError;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings.value!;
    _selectedModel = s.model;
    _temperature = s.temperature;
    _maxContextLength = s.maxContextLength;
    _ollamaBaseUrlController.text = s.ollamaBaseUrl;
    _ollamaModelController.text = s.ollamaModel;
    _ollamaReasoning = s.ollamaReasoning;
    // 当前已是 Ollama 时，进入页面自动拉取一次本机模型列表
    if (s.model == 'ollama') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadOllamaModels());
    }
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _ollamaBaseUrlController.dispose();
    _ollamaModelController.dispose();
    super.dispose();
  }

  /// 拉取本机 Ollama 模型列表（以输入框中的地址为准）
  Future<void> _loadOllamaModels() async {
    final error = await widget.controller.fetchOllamaModels(
      baseUrl: _ollamaBaseUrlController.text,
    );
    if (!mounted) return;
    setState(() => _ollamaError = error);
    // 拉取成功且当前模型名为空时，自动选中第一个
    if (error == null &&
        _ollamaModelController.text.trim().isEmpty &&
        widget.controller.ollamaModels.isNotEmpty) {
      _ollamaModelController.text = widget.controller.ollamaModels.first;
    }
  }

  /// 保存设置
  Future<void> _save() async {
    final isOllama = _selectedModel == 'ollama';
    final error = await widget.controller.saveSettings(
      apiKey: isOllama ? null : _apiKeyController.text.trim().isEmpty
          ? null
          : _apiKeyController.text.trim(),
      model: _selectedModel,
      temperature: _temperature,
      maxContextLength: _maxContextLength,
      ollamaBaseUrl: isOllama ? _ollamaBaseUrlController.text : null,
      ollamaModel: isOllama ? _ollamaModelController.text : null,
      ollamaReasoning: isOllama ? _ollamaReasoning : null,
    );
    if (!mounted) return;
    if (error == null) {
      setState(() => _saveError = null);
      _apiKeyController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('设置已保存')),
      );
    } else {
      setState(() => _saveError = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.controller.settings.value!;
    final models = settings.availableModels;
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: const EdgeInsets.all(24),
        child: ListView(
          shrinkWrap: true,
          children: [
            // 分组一：API Key（Ollama 本地模型无需 Key，显示提示条）
            if (_selectedModel == 'ollama')
              _groupCard(
                context,
                icon: CupertinoIcons.desktopcomputer,
                title: '本地模型',
                child: Row(
                  children: [
                    Icon(CupertinoIcons.check_mark_circled,
                        size: 16, color: colorScheme.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '使用本机 Ollama 模型，无需配置 API Key，数据不出本机',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              )
            else
              _groupCard(
                context,
                icon: CupertinoIcons.lock_fill,
                title: 'API Key',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      settings.apiKeyConfigured
                          ? '已配置，留空则保持不变'
                          : '尚未配置，请输入模型服务 API Key',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: settings.apiKeyConfigured
                                ? colorScheme.onSurfaceVariant
                                : colorScheme.error,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Obx(() => TextField(
                          controller: _apiKeyController,
                          obscureText: _obscureApiKey.value,
                          decoration: InputDecoration(
                            hintText: 'sk-...',
                            suffixIcon: IconButton(
                              tooltip: _obscureApiKey.value ? '显示' : '隐藏',
                              icon: Icon(
                                _obscureApiKey.value
                                    ? CupertinoIcons.eye
                                    : CupertinoIcons.eye_slash,
                              ),
                              onPressed: () => _obscureApiKey.toggle(),
                            ),
                          ),
                        )),
                  ],
                ),
              ),
            const SizedBox(height: 16),

            // 分组二：模型与生成参数
            _groupCard(
              context,
              icon: CupertinoIcons.slider_horizontal_3,
              title: '模型与生成参数',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: _selectedModel,
                    decoration: const InputDecoration(labelText: '模型'),
                    items: models
                        .map((m) => DropdownMenuItem(
                              value: m.id,
                              child: Text(m.name),
                            ))
                        .toList(),
                    onChanged: (v) {
                      setState(() => _selectedModel = v);
                      // 切到 Ollama 时自动探测本机服务与模型列表
                      if (v == 'ollama') _loadOllamaModels();
                    },
                  ),
                  // Ollama 专属配置：服务地址 + 模型名
                  if (_selectedModel == 'ollama') ...[
                    const SizedBox(height: 16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _ollamaBaseUrlController,
                            decoration: const InputDecoration(
                              labelText: 'Ollama 服务地址',
                              hintText: 'http://127.0.0.1:11434',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Obx(() => OutlinedButton.icon(
                                onPressed:
                                    widget.controller.isLoadingOllamaModels.value
                                        ? null
                                        : _loadOllamaModels,
                                icon: widget
                                        .controller.isLoadingOllamaModels.value
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : const Icon(CupertinoIcons.refresh, size: 16),
                                label: const Text('加载模型'),
                              )),
                        ),
                      ],
                    ),
                    if (_ollamaError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _ollamaError!,
                        style: TextStyle(
                            color: colorScheme.error, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 12),
                    // 已拉取到模型列表时用下拉框，否则允许手动输入
                    Obx(() => widget.controller.ollamaModels.isNotEmpty
                        ? DropdownButtonFormField<String>(
                            initialValue:
                                widget.controller.ollamaModels.contains(
                              _ollamaModelController.text.trim(),
                            )
                                    ? _ollamaModelController.text.trim()
                                    : null,
                            decoration: const InputDecoration(
                              labelText: 'Ollama 模型',
                            ),
                            items: widget.controller.ollamaModels
                                .map((m) => DropdownMenuItem(
                                      value: m,
                                      child: Text(m),
                                    ))
                                .toList(),
                            onChanged: (v) => setState(
                                () => _ollamaModelController.text = v ?? ''),
                          )
                        : TextField(
                            controller: _ollamaModelController,
                            decoration: const InputDecoration(
                              labelText: 'Ollama 模型名',
                              hintText: '如 qwen3:4b（ollama pull 后填写）',
                            ),
                          )),
                  const SizedBox(height: 8),
                  // 深度思考开关：推理模型（r1/qwen3）打开后思考 token 极耗时
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('深度思考'),
                    subtitle: Text(
                      _ollamaReasoning
                          ? '开启：回答前先推理，质量更高但显著变慢'
                          : '关闭：直接回答，速度快（推荐日常使用）',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    value: _ollamaReasoning,
                    onChanged: (v) => setState(() => _ollamaReasoning = v),
                  ),
                  ],
                  const SizedBox(height: 16),
                  Text('温度（temperature）',
                      style: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  Row(
                    children: [
                      Expanded(
                        child: Slider(
                          value: _temperature.clamp(AppConstants.minTemperature,
                              AppConstants.maxTemperature),
                          min: AppConstants.minTemperature,
                          max: AppConstants.maxTemperature,
                          divisions: AppConstants.temperatureDivisions,
                          label: _temperature.toStringAsFixed(1),
                          onChanged: (v) => setState(() => _temperature = v),
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          _temperature.toStringAsFixed(1),
                          textAlign: TextAlign.end,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: AppConstants.contextLengthOptions
                            .contains(_maxContextLength)
                        ? _maxContextLength
                        : AppConstants.contextLengthOptions.first,
                    decoration:
                        const InputDecoration(labelText: '上下文长度'),
                    items: AppConstants.contextLengthOptions
                        .map((len) => DropdownMenuItem(
                              value: len,
                              child: Text(len.toString()),
                            ))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _maxContextLength = v ?? _maxContextLength),
                  ),
                ],
              ),
            ),

            // 保存错误提示
            if (_saveError != null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(CupertinoIcons.exclamationmark_circle,
                      size: 16, color: colorScheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _saveError!,
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 20),

            // 保存按钮
            Obx(() => FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(160, 44),
                  ),
                  onPressed:
                      widget.controller.isSaving.value ? null : _save,
                  icon: widget.controller.isSaving.value
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child:
                              CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(CupertinoIcons.floppy_disk, size: 18),
                  label: const Text('保存设置'),
                )),
          ],
        ),
      ),
    );
  }

  /// 分组卡片：图标 + 标题 + 内容
  ///
  /// 用 Material 而非带背景色的 Container：ListTile/SwitchListTile 的墨水
  /// 效果绘制在最近的 Material 祖先上，DecoratedBox 背景会遮住它
  /// （Flutter 3.50 起对此直接抛出断言）。
  Widget _groupCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required Widget child,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: colorScheme.primary),
              const SizedBox(width: 8),
              Text(
                title,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
        ),
      ),
    );
  }
}
