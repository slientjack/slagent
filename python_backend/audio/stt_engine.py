"""
语音识别（STT）引擎：sherpa-onnx 离线 Zipformer 双语模型。

设计意图：
- 全本地推理：音频不落盘、不外发，转文字后即丢弃。
- 懒加载 + 进程内单例：模型加载约需 1~2 秒，首次调用才初始化，
  之后常驻内存；线程锁保证并发请求只初始化一次。
- 输入约定：前端上传 16kHz 单声道 16bit WAV（record 插件配置保证），
  这里做宽松校验并适配声道数。
"""

from __future__ import annotations

import logging
import threading
import wave
from pathlib import Path

import numpy as np

from audio.model_manager import stt_model_dir

logger = logging.getLogger(__name__)


class SttEngine:
    """离线语音识别引擎（单例由路由层持有）。"""

    def __init__(self) -> None:
        self._recognizer = None
        self._lock = threading.Lock()
        self._init_error: str | None = None

    # ------------------------------------------------------------------
    # 初始化
    # ------------------------------------------------------------------

    def _ensure_loaded(self) -> None:
        """确保识别器已加载；失败抛 RuntimeError（中文错误）。"""
        if self._recognizer is not None:
            return
        with self._lock:
            if self._recognizer is not None:
                return

            import sherpa_onnx  # 延迟导入：无语音需求时不加载库

            model_dir = stt_model_dir()
            if model_dir is None:
                self._init_error = "语音识别模型未安装（models/stt 目录缺失）"
                raise RuntimeError(self._init_error)

            d = Path(model_dir)
            try:
                # SenseVoice 布局：单模型 + tokens（中英日韩粤，含数字规整）
                sense = d / "model.int8.onnx"
                if not sense.is_file():
                    sense = d / "model.onnx"
                if sense.is_file():
                    self._recognizer = sherpa_onnx.OfflineRecognizer.from_sense_voice(
                        model=str(sense),
                        tokens=str(d / "tokens.txt"),
                        use_itn=True,
                        num_threads=2,
                    )
                    logger.info("STT 引擎已加载：SenseVoice（%s）", sense.name)
                    return

                # Zipformer 布局：encoder/decoder/joiner（int8 优先）
                enc = d / "encoder-epoch-99-avg-1.int8.onnx"
                if not enc.is_file():
                    enc = d / "encoder-epoch-99-avg-1.onnx"
                self._recognizer = sherpa_onnx.OfflineRecognizer.from_zipformer(
                    encoder=str(enc),
                    decoder=str(d / "decoder-epoch-99-avg-1.onnx"),
                    joiner=str(d / "joiner-epoch-99-avg-1.onnx"),
                    tokens=str(d / "tokens.txt"),
                    num_threads=2,
                )
                logger.info("STT 引擎已加载：Zipformer（%s）", enc.name)
            except Exception as exc:  # noqa: BLE001
                self._init_error = f"语音识别模型加载失败：{exc}"
                logger.exception("STT 模型加载失败")
                raise RuntimeError(self._init_error) from exc

    # ------------------------------------------------------------------
    # 推理
    # ------------------------------------------------------------------

    def transcribe(self, wav_bytes: bytes) -> str:
        """把 WAV 音频转成文字；空音频/加载失败按异常上抛。"""
        samples, sample_rate = self._decode_wav(wav_bytes)
        if samples.size == 0:
            return ""

        self._ensure_loaded()
        # sherpa-onnx 约定模型输入 16kHz；非 16k 录音线性重采样适配
        target_rate = 16000
        if sample_rate != target_rate:
            dur = samples.shape[0] / sample_rate
            n = int(dur * target_rate)
            idx = np.clip(
                (np.arange(n) * (sample_rate / target_rate)).astype(np.int64),
                0, samples.shape[0] - 1,
            )
            samples = samples[idx]
        stream = self._recognizer.create_stream()
        stream.accept_waveform(target_rate, samples.tolist())
        self._recognizer.decode_stream(stream)
        text = (stream.result.text or "").strip()
        logger.info("STT 识别结果：%s", text[:80])
        return text

    # ------------------------------------------------------------------
    # WAV 解析
    # ------------------------------------------------------------------

    @staticmethod
    def _decode_wav(wav_bytes: bytes) -> tuple[np.ndarray, int]:
        """解析 WAV 为 float32 单声道采样（支持多声道取首道）。"""
        import io

        with wave.open(io.BytesIO(wav_bytes), "rb") as w:
            n_channels = w.getnchannels()
            sample_width = w.getsampwidth()
            sample_rate = w.getframerate()
            frames = w.readframes(w.getnframes())

        if sample_width != 2:
            # 前端保证 16bit；遇到其他位宽给出可读错误
            raise RuntimeError(f"音频格式不受支持（位宽 {sample_width * 8} bit）")

        pcm = np.frombuffer(frames, dtype=np.int16)
        if n_channels > 1:
            pcm = pcm.reshape(-1, n_channels)[:, 0]
        samples = pcm.astype(np.float32) / 32768.0
        return samples, sample_rate
