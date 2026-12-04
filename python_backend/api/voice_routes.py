"""
语音路由（/api/voice）。

设计意图：
- STT：multipart 上传录音（16k/mono WAV），返回识别文本。前端拿到文本
  后走既有的 /api/chat/send 链路，因此文字聊天的权限卡/停止/历史逻辑
  完全复用，无需改动。
- TTS：JSON 传回复文本，返回 WAV 二进制供前端播放。
- 两端点均为同步 def（跑在线程池），模型加载与推理不阻塞事件循环；
  模型未安装或加载失败统一 503 + 中文提示，前端可给出可读错误。
"""

from __future__ import annotations

import logging

from fastapi import APIRouter, File, HTTPException, UploadFile
from fastapi.responses import Response
from pydantic import BaseModel, Field

from audio.stt_engine import SttEngine
from audio.tts_engine import TtsEngine

logger = logging.getLogger(__name__)

# STT 上传大小上限（10MB 足够数分钟 16k/mono WAV，防误传超大文件）
MAX_AUDIO_BYTES = 10 * 1024 * 1024


class SttResponse(BaseModel):
    """STT 识别结果。"""

    text: str = Field(default="", description="识别出的文本")


class TtsRequest(BaseModel):
    """TTS 合成请求。"""

    text: str = Field(..., min_length=1, max_length=2000, description="待合成文本")


def build_router(stt_engine: SttEngine, tts_engine: TtsEngine) -> APIRouter:
    """构建语音路由（依赖注入引擎实例）。"""

    router = APIRouter(prefix="/api/voice", tags=["voice"])

    @router.post("/stt", response_model=SttResponse)
    def speech_to_text(file: UploadFile = File(...)) -> SttResponse:
        """录音 → 文字。模型缺失返回 503。"""
        data = file.file.read()
        if not data:
            raise HTTPException(status_code=400, detail="音频内容为空")
        if len(data) > MAX_AUDIO_BYTES:
            raise HTTPException(status_code=413, detail="音频文件过大（上限 10MB）")

        try:
            text = stt_engine.transcribe(data)
        except RuntimeError as exc:
            logger.warning("STT 失败：%s", exc)
            raise HTTPException(status_code=503, detail=str(exc)) from exc
        except Exception as exc:  # noqa: BLE001
            logger.exception("STT 未知异常")
            raise HTTPException(status_code=500, detail=f"语音识别失败：{exc}") from exc
        return SttResponse(text=text)

    @router.post("/tts")
    def text_to_speech(request: TtsRequest) -> Response:
        """文本 → WAV 音频。模型缺失返回 503。"""
        try:
            wav = tts_engine.synthesize(request.text)
        except RuntimeError as exc:
            logger.warning("TTS 失败：%s", exc)
            raise HTTPException(status_code=503, detail=str(exc)) from exc
        except Exception as exc:  # noqa: BLE001
            logger.exception("TTS 未知异常")
            raise HTTPException(status_code=500, detail=f"语音合成失败：{exc}") from exc
        return Response(content=wav, media_type="audio/wav")

    return router
