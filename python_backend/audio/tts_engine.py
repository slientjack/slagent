"""
语音合成（TTS）引擎：sherpa-onnx 离线 VITS（MeloTTS 中英混合音色）。

设计意图：
- 全本地合成：输入文本，输出 WAV bytes，不经任何外部服务。
- 懒加载 + 单例 + 锁：模型加载耗时较长，首次调用才初始化。
- 文本预处理：Markdown 代码块/表格符号会读出噪音，先剥离；
  过长文本截断（合成耗时与文本长度成正比，避免一次请求数十秒）。
"""

from __future__ import annotations

import io
import logging
import re
import threading
import wave

import numpy as np

from audio.model_manager import tts_model_dir

logger = logging.getLogger(__name__)

# 单次合成的最大文本长度（超出截断，保护响应时间）
MAX_TTS_CHARS = 800


class TtsEngine:
    """离线语音合成引擎（单例由路由层持有）。"""

    def __init__(self) -> None:
        self._tts = None
        self._lock = threading.Lock()

    # ------------------------------------------------------------------
    # 初始化
    # ------------------------------------------------------------------

    def _ensure_loaded(self) -> None:
        """确保合成器已加载；失败抛 RuntimeError（中文错误）。"""
        if self._tts is not None:
            return
        with self._lock:
            if self._tts is not None:
                return

            import sherpa_onnx  # 延迟导入

            d = tts_model_dir()
            if d is None:
                raise RuntimeError("语音合成模型未安装（models/tts 目录缺失）")

            try:
                tts_config = sherpa_onnx.OfflineTtsConfig(
                    model=sherpa_onnx.OfflineTtsModelConfig(
                        vits=sherpa_onnx.OfflineTtsVitsModelConfig(
                            model=str(d / "model.onnx"),
                            tokens=str(d / "tokens.txt"),
                            lexicon=str(d / "lexicon.txt"),
                            data_dir="",
                        ),
                        num_threads=2,
                        debug=False,
                        provider="cpu",
                    ),
                )
                self._tts = sherpa_onnx.OfflineTts(tts_config)
                logger.info("TTS 引擎已加载：speaker=%d", self._tts.num_speakers)
            except Exception as exc:  # noqa: BLE001
                logger.exception("TTS 模型加载失败")
                raise RuntimeError(f"语音合成模型加载失败：{exc}") from exc

    # ------------------------------------------------------------------
    # 合成
    # ------------------------------------------------------------------

    def synthesize(self, text: str) -> bytes:
        """文本 → WAV bytes（16bit PCM，采样率由模型决定）。"""
        clean = self._preprocess(text)
        if not clean:
            raise RuntimeError("没有可朗读的内容")

        self._ensure_loaded()

        # 多音色模型优先 1 号（中文女声），失败回退 0 号
        audio = None
        speakers = getattr(self._tts, "num_speakers", 1)
        for sid in ([1, 0] if speakers > 1 else [0]):
            try:
                audio = self._tts.generate(clean, sid=sid, speed=1.0)
                break
            except Exception:  # noqa: BLE001
                logger.warning("TTS 音色 %d 合成失败，尝试回退", sid)
        if audio is None or not audio.samples:
            raise RuntimeError("语音合成失败")

        logger.info("TTS 合成完成：%.1f 字符 / %.1f 秒音频",
                    len(clean), len(audio.samples) / audio.sample_rate)
        return self._pcm_to_wav(
            samples=audio.samples, sample_rate=audio.sample_rate)

    # ------------------------------------------------------------------
    # 文本预处理
    # ------------------------------------------------------------------

    @staticmethod
    def _preprocess(text: str) -> str:
        """剥离 Markdown 噪音：代码块整段跳过、行内符号与链接清理。"""
        # 代码块（含围栏、缩进块）直接丢弃——朗读代码没有意义
        cleaned = re.sub(r"```[\s\S]*?```", "（代码略）", text)
        cleaned = re.sub(r"`[^`\n]+`", "（代码）", cleaned)
        # 链接只留锚文本；图片丢弃
        cleaned = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", cleaned)
        cleaned = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", cleaned)
        # Markdown 强调/标题/表格符号
        cleaned = re.sub(r"[*_#>|]+", " ", cleaned)
        # 折叠多余空白
        cleaned = re.sub(r"\s+", " ", cleaned).strip()
        if len(cleaned) > MAX_TTS_CHARS:
            cleaned = cleaned[:MAX_TTS_CHARS] + "……（后文略）"
        return cleaned

    # ------------------------------------------------------------------
    # WAV 封装
    # ------------------------------------------------------------------

    @staticmethod
    def _pcm_to_wav(samples: list, sample_rate: int) -> bytes:
        """float 采样列表 → 16bit PCM WAV bytes。"""
        arr = np.asarray(samples, dtype=np.float32)
        np.clip(arr, -32768.0, 32767.0, out=arr)
        pcm = arr.astype("<i2").tobytes()
        with io.BytesIO() as buf:
            with wave.open(buf, "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(sample_rate)
                w.writeframes(pcm)
            return buf.getvalue()
