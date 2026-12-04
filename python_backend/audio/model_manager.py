"""
语音模型定位（STT / TTS 共用）。

设计意图：
- 模型文件不进版本库、不随 pip 安装，而是内置在发行包的
  python_backend/models/ 目录下（源码运行与 app bundle Resources 布局
  均覆盖同一相对路径）。
- 查找顺序：环境变量 AGENT_MODELS_DIR > 后端根目录下的 models/。
- 找不到模型时返回 None，由调用方（路由层）转成 503 + 中文提示，
  而不是在引擎内部抛异常，保证服务无模型也能正常启动文字聊天。
"""

from __future__ import annotations

import os
import sys
from pathlib import Path


def _backend_root() -> Path:
    """后端根目录：api/ 的上一级（源码运行与 PyInstaller 内均成立）。"""
    return Path(__file__).resolve().parent.parent


def _models_root() -> Path:
    """模型根目录：环境变量 > PyInstaller 产物内置 > 后端根下 models/。"""
    env = os.environ.get("AGENT_MODELS_DIR", "")
    if env:
        return Path(env).expanduser().resolve()

    # PyInstaller frozen 模式：datas 落在可执行文件同级的 _internal/（6+）
    # 或产物根目录，两个候选都探测
    if getattr(sys, "frozen", False):
        base = Path(sys.executable).resolve().parent
        for cand in (base / "_internal" / "models", base / "models"):
            if (cand / "stt").is_dir() or (cand / "tts").is_dir():
                return cand

    return _backend_root() / "models"


def stt_model_dir() -> Path | None:
    """STT 模型目录（models/stt）；缺少关键文件返回 None。

    支持两种布局：
    - SenseVoice：model.onnx / model.int8.onnx + tokens.txt
    - Zipformer：encoder-*.onnx + decoder/joiner + tokens.txt
    """
    d = _models_root() / "stt"
    if not (d / "tokens.txt").is_file():
        return None
    has_sense = (d / "model.int8.onnx").is_file() or (d / "model.onnx").is_file()
    has_zip = any(d.glob("encoder-*.onnx"))
    if not (has_sense or has_zip):
        return None
    return d


def tts_model_dir() -> Path | None:
    """TTS 模型目录（models/tts）；缺少关键文件返回 None。"""
    d = _models_root() / "tts"
    if not (d / "model.onnx").is_file():
        return None
    return d


def voice_models_ready() -> bool:
    """STT 与 TTS 模型是否都已就绪（用于健康状态报告）。"""
    return stt_model_dir() is not None and tts_model_dir() is not None
