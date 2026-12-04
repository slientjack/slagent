# 语音模型文件目录（不进 Git）

STT / TTS 模型体积大（数百 MB），不随版本库分发。此目录结构：

```
models/
├── stt/                     # 语音识别模型（SenseVoice int8）
│   ├── model.int8.onnx      # ~239MB
│   └── tokens.txt
└── tts/                     # 语音合成模型（vits-melo 中英语气）
    ├── model.onnx           # ~162MB
    ├── tokens.txt
    └── lexicon.txt
```

## 下载来源

GitHub 直连不畅时可用 hf-mirror.com 镜像（把 `github.com` 域名换成镜像域名同理）。

- SenseVoice STT（中/英/日/韩/粤，含 ITN 数字规整）：
  https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17
  （取 `model.int8.onnx` + `tokens.txt`）
- vits-melo TTS（中英混合）：
  https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-melo-tts-zh_en.tar.bz2

## 兼容布局

STT 也支持 Zipformer 布局（`encoder-*.onnx` + `decoder-*` + `joiner-*` + `tokens.txt`），
代码会自动探测（见 `audio/stt_engine.py`）。TTS 仅支持 vits 布局
（`model.onnx` + `tokens.txt` + `lexicon.txt`）。

运行时可用环境变量 `AGENT_MODELS_DIR` 重定向模型根目录（默认 `python_backend/models/`）。
模型缺失不影响文字聊天，语音端点返回 503 + 中文提示。
