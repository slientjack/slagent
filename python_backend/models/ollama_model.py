"""
Ollama 本地模型提供方。

设计意图：
- 接入用户本机 Ollama 服务（默认 http://127.0.0.1:11434），数据全程不出本机。
- 不需要 API Key：requires_api_key = False，设置页与聊天链路会据此
  跳过 Key 校验。
- 模型名（如 qwen3:8b）与服务地址都存放在 settings.json，前端设置页
  可通过 /api/settings/ollama/models 拉取本机已安装的模型列表。
- 构造失败统一翻译为中文 RuntimeError（含排查建议），由 API 层转 502。
"""

from __future__ import annotations

import logging
from typing import Any

from langchain_core.language_models.chat_models import BaseChatModel
from langchain_ollama import ChatOllama

from models.base_model import BaseModelProvider

logger = logging.getLogger(__name__)

# Ollama 服务默认地址（官方安装默认端口 11434）
DEFAULT_OLLAMA_BASE_URL = "http://127.0.0.1:11434"
# 未配置模型名时的兜底（常用小尺寸中文模型）
DEFAULT_OLLAMA_MODEL = "qwen3:4b"
# 深度思考默认关闭（推理模型的思考 token 极耗时，体感"卡很久"的主因）
DEFAULT_OLLAMA_REASONING = False


class OllamaProvider(BaseModelProvider):
    """Ollama 本地聊天模型提供方（完全离线，无需 API Key）。"""

    model_id = "ollama"
    model_name = "Ollama（本地模型）"
    description = "本机 Ollama 部署的开源模型，无需 API Key，数据不出本机"
    error_label = "Ollama"
    # 本地服务无需鉴权
    requires_api_key = False

    def get_llm(self, api_key: str, settings: dict[str, Any]) -> BaseChatModel:
        """构造 ChatOllama 实例。

        Args:
            api_key: 未使用（Ollama 本地服务无需鉴权，保持接口一致）。
            settings: 应用设置，读取 ollama_base_url / ollama_model / temperature。

        Returns:
            ChatOllama 实例，可直接传给 langchain.agents.create_agent。

        Raises:
            RuntimeError: 构造失败时抛出（含中文说明）。
        """
        base_url = str(
            settings.get("ollama_base_url") or DEFAULT_OLLAMA_BASE_URL
        ).strip()
        model = str(
            settings.get("ollama_model") or DEFAULT_OLLAMA_MODEL
        ).strip()
        temperature = float(settings.get("temperature", 0.7))
        # 深度思考开关：r1/qwen3 等推理模型生成 think 内容极耗时，默认关闭。
        # 注意：部分 Ollama 版本对某些模型（如 r1）think=False 不完全生效，
        # 仍会输出思考 token，此时 num_predict 是第二道防线。
        reasoning = bool(settings.get("ollama_reasoning", DEFAULT_OLLAMA_REASONING))
        try:
            llm: BaseChatModel = ChatOllama(
                base_url=base_url,
                model=model,
                temperature=temperature,
                reasoning=reasoning,
                # 限制最大输出 token 数（思考 + 正文合计）。
                # 推理模型可能生成数百 token 的思考，不限制会让用户等很久。
                # 500 token 约 100 秒（r1:14b @ 200ms/token），足够日常回答。
                num_predict=500,
                # 模型常驻内存 24 小时，避免每次调用都重新加载（8.37GB 模型加载慢）。
                keep_alive="24h",
                # 工具调用失败自动重试一次（部分小模型格式偶发不稳）
                num_retries=1,
                # 本地推理无超时焦虑，但也不能无限等（20 分钟兜底）
                timeout=1200,
            )
            logger.debug(
                "ChatOllama 实例构造完成（model=%s base_url=%s temperature=%.2f reasoning=%s）",
                model, base_url, temperature, reasoning,
            )
            return llm
        except Exception as exc:  # noqa: BLE001 —— SDK 可能抛出各种配置异常
            raise RuntimeError(
                f"Ollama 模型初始化失败：{exc}（请确认已运行 ollama serve，"
                f"且已拉取模型：ollama pull {model}）"
            ) from exc
