# slagent 语音对话功能实施计划

## 摘要

为 slagent 增加本地语音对话：点击麦克风开始录音 → 再次点击结束 → 后端 sherpa-onnx STT 转文字 → 自动作为消息发送给 LLM → AI 回复文本经 sherpa-onnx TTS 合成 WAV → 前端自动朗读。全部推理本地完成，无外部 API。技术栈：**sherpa-onnx 统一方案**（STT + TTS 一个库），模型**打包内置**，交互为**点击开始/结束**。

## 现状分析（Phase 1 结论）

- 后端（FastAPI + LangChain，源码在 `python_backend/`）：
  - [requirements.txt](file:///Users/jack/code/ai/slagent/python_backend/requirements.txt) 无任何音频依赖，需加 `sherpa-onnx`
  - 路由统一在 [api/__init__.py](file:///Users/jack/code/ai/slagent/python_backend/api/__init__.py) 的 `create_app()` 中注册（workspace/settings/chat/permissions 四组）
  - 聊天链路：`/api/chat/send` → `agent_executor.run()` → `ChatSendResponse(reply_text, tool_call_records)`（[chat_routes.py L154-L221](file:///Users/jack/code/ai/slagent/python_backend/api/chat_routes.py)）
  - `ConfigManager` 提供 `data_dir`、日志初始化（[config.py L74-L153](file:///Users/jack/code/ai/slagent/python_backend/config.py)）
- 前端（Flutter/GetX）：
  - `BackendService` 只有 JSON `get/post/put/delete`，**不支持 multipart 上传与二进制响应**（[backend_service.dart L41-L68](file:///Users/jack/code/ai/slagent/lib/data/services/backend_service.dart)）
  - [message_input.dart](file:///Users/jack/code/ai/slagent/lib/modules/chat/widgets/message_input.dart) 已有发送/停止双态按钮模式（`isThinking`），麦克风按钮沿用同一模式
  - `ChatController.send()` 已处理乐观插入、权限卡联动、`stop()` 中止
  - pubspec 无任何音频依赖
- macOS：无 App Sandbox（entitlements 仅 JIT/网络），**Info.plist 缺 `NSMicrophoneUsageDescription`**（无沙箱时只需 Info.plist 声明即可用麦克风）
- 打包：`build_macos.sh` 把 `python_backend/` 复制进 `Contents/Resources/python_backend/`，源码模式 + PyInstaller 二进制双模式启动

## 架构与数据流

```
[麦克风按钮点击开始] → record 录 WAV(16k/mono) → [点击结束]
  → POST /api/voice/stt (multipart) → sherpa-onnx OfflineRecognizer → {"text": "..."}
  → ChatController.send(text)（与打字发送完全同一链路，含权限卡/停止）
  → AI 回复到达 → 若语音朗读开启 → POST /api/voice/tts {"text"}
  → sherpa-onnx OfflineTts → WAV bytes → just_audio 播放（可点击停止）
```

## 一、模型准备（内置）

下载到 `python_backend/models/`（实现时从 sherpa-onnx release 下载，网络不通则用 ghproxy/hf-mirror 镜像）：

- **STT**：`sherpa-onnx-zipformer-bilingual-zh-en-2023-11-09`（int8 量化，~70MB，中英双语）→ `models/stt/`
- **TTS**：`vits-melo-tts-zh_en`（~160MB，中英混合音色，含 `tokens.txt`/`lexicon.txt`，无需 espeak-ng-data）→ `models/tts/`

模型查找顺序（`model_manager.py`）：环境变量 `AGENT_MODELS_DIR` → 后端根目录 `models/`（源码模式与 Resources 布局均覆盖）。找不到时返回明确的中文错误提示（提示未内置模型）。

## 二、后端改动

### 新增 `python_backend/audio/` 模块

1. **`model_manager.py`**：定位 `models/stt`、`models/tts` 目录；提供 `models_ready()` 供 `/health` 或启动日志报告状态。
2. **`stt_engine.py`**：`SttEngine` 单例（懒加载 + `threading.Lock`）。用 `sherpa_onnx.OfflineRecognizer.from_zipformer(...)` 初始化；`transcribe(wav_bytes) -> str`：解析 WAV（`wave` 标准库）取 PCM，送 ` recognizer` 解码返回文本。前置 0.5s 无效静音不影响（zipformer 自然处理）。
3. **`tts_engine.py`**：`TtsEngine` 单例（懒加载 + 锁）。`OfflineTts`（vits，`num_threads=2`）；`synthesize(text) -> bytes`：`generate()` 得 int16 samples（16k mono）→ 封装 WAV 头返回完整 bytes。文本超 800 字截断（防止超长等待），数值两侧加空格改善读法。

### 新增 `python_backend/api/voice_routes.py`

- `POST /api/voice/stt`：multipart 接收音频文件（前端保证 16k/mono WAV）；`def`（非 async）端点避免阻塞事件循环；返回 `{"text": str}`；模型缺失返回 503 + 中文提示。
- `POST /api/voice/tts`：JSON `{"text": str}` → `Response(content=wav_bytes, media_type="audio/wav")`；同样 `def` 端点 + 模型缺失 503。
- `build_router(stt_engine, tts_engine)` 工厂模式，与现有路由风格一致。

### 修改

- [api/\_\_init\_\_.py](file:///Users/jack/code/ai/slagent/python_backend/api/__init__.py)：创建引擎实例挂 `app.state`，注册 voice 路由。
- [requirements.txt](file:///Users/jack/code/ai/slagent/python_backend/requirements.txt)：加 `sherpa-onnx`（带注释）。
- [README.md](file:///Users/jack/code/ai/slagent/README.md)：语音功能、模型目录、镜像下载说明。

## 三、前端改动

### 依赖（pubspec.yaml）

- `record: ^5.1.2`（macOS 录音，`AudioRecorder`，输出 wav/pcm 配置 16k mono）
- `just_audio: ^0.9.40`（WAV 播放）
- `http` 已有（multipart 用 `http.MultipartRequest`）

### 服务与数据层

- [backend_service.dart](file:///Users/jack/code/ai/slagent/lib/data/services/backend_service.dart)：
  - 新增 `postMultipart(path, fileBytes, {field, filename, timeout})` → 解析 JSON（复用现有错误处理）；用 `http.MultipartRequest` 走同一个动态端口（仍需处理 port 变化，沿用 baseUrl 逻辑）
  - 新增 `postForBytes(path, body)` → 返回 `Uint8List`（TTS WAV）
- 新增 `lib/data/repositories/voice_repository.dart`：`transcribe(bytes) -> String`、`synthesize(text) -> Uint8List`，包一层中文错误。
- 新增 `lib/data/models/` 无需（响应简单，直接返回标量）。

### 控制器

- 新增 `lib/modules/chat/controllers/voice_controller.dart`（GetxController）：
  - `isRecording` / `isSpeaking` 两个 Rx 状态
  - `startRecording()`：`AudioRecorder.start(RecorderConfig: wav, 16k, mono)`；麦克风权限被拒 → snackbar 提示
  - `stopAndSend(chatController)`：停止取 WAV bytes → `transcribe` → 空文本提示「未识别到语音」不发送 → `chatController.send(text)`
  - `speak(text)`：`synthesize` → `AudioPlayer.play(BytesSource)`；完成回调清 `isSpeaking`
  - `stopSpeaking()`；`onClose` 释放录音器/播放器
- [chat_controller.dart](file:///Users/jack/code/ai/slagent/lib/modules/chat/controllers/chat_controller.dart)：AI 回复成功分支末尾通知 voice（构造注入或 Get.find），由 voice_controller 决定是否朗读（`autoSpeak` 开关）；`stop()` 时顺带停止朗读。
- [app_binding.dart](file:///Users/jack/code/ai/slagent/lib/app/bindings/app_binding.dart)：注册 `VoiceRepository` + `VoiceController`。

### UI

- [message_input.dart](file:///Users/jack/code/ai/slagent/lib/modules/chat/widgets/message_input.dart)：文本框左侧加麦克风按钮：常态（麦克风图标）→ 录音中（红色 + 停止图标 + `AnimatedContainer` 脉冲提示）；思考中禁用。
- [chat_view.dart](file:///Users/jack/code/ai/slagent/lib/modules/chat/views/chat_view.dart)：顶部信息栏加朗读开关（图标按钮，切换 `autoSpeak`）；`isSpeaking` 时输入区上方显示内联「朗读中… [停止]」小条（复用权限卡片位置上方，同 Flat 风格）。
- 识别文本以用户气泡正常入历史（与文字消息无差别）。

### macOS 权限

- `macos/Runner/Info.plist`：加 `NSMicrophoneUsageDescription`（描述：用于语音输入，将录音转为文字发送给 AI 助手）。

## 四、打包

- `scripts/build_macos.sh`：确认 `python_backend/models/` 随目录复制进 app bundle（现有复制逻辑天然覆盖，验证即可）；文档注明安装包含模型约 +230MB。
- `build.spec`（PyInstaller 路线）：`hiddenimports` 加 `sherpa_onnx`、`onnxruntime`；sh 开启 PyInstaller 时需验证（当前主流程是源码复制模式，此项做验证性检查即可）。

## 五、验证步骤

1. 后端冒烟：`pip install sherpa-onnx` 后起服务，`curl -F file=@test.wav /api/voice/stt` 返回识别文本；`POST /api/voice/tts` 返回合法 WAV（`file` 命令校验）。
2. 模型缺失场景：临时改名 models 目录，确认 503 + 中文提示、前端提示不崩溃。
3. 前端：`flutter analyze`（0 issue）+ `flutter test`（现有 12 项全过）+ `flutter build macos --debug`。
4. 端到端：运行 app → 点击麦克风说「你好」→ 识别为文字自动发送 → AI 回复自动朗读 → 点停止朗读生效；文字输入路径回归无影响。
5. 无麦克风/拒绝权限场景的降级提示。

## 假设与决策

- 交互固定为「点击开始/结束」；识别结果**直接发送**（不打回输入框编辑），这是"语音对话"语义。
- TTS 只朗读 AI 的最终回复文本（Markdown 渲染源文本，剥掉代码块：代码块跳过不读，只读说明文字），避免读出 ``` 和语法噪音。
- 语音识别不走权限授权机制（音频只进后端本地推理，不落盘不外发）。
- 中英双语选型覆盖用户主要语言；音色后续可在设置页扩展（本期不做音色选择）。
- `record`/`just_audio` 版本以实际解析结果为准（兼容 Flutter 3.35 / Dart 3.9）。
