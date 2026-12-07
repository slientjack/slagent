"""
Agent 执行器。

设计意图：
- 封装 LangChain `create_agent` 的完整调用链路，向 API 层暴露一个简单接口：
  run(history_messages, user_message, workspace_root, settings) -> (reply, tool_calls)
- 内部职责：
  1. 通过 ModelFactory 取模型 Provider 并构造 LLM；
  2. 通过 ToolRegistry 构建当前工作区的全部工具；
  3. 用中文系统提示词（注入工作区路径）创建 Agent；
  4. 对话历史按 token 估算裁剪（防超模型上下文窗口）；
  5. invoke 后从结果消息里提取最终回复与工具调用记录；
  6. 把 LLM 厂商异常翻译成带中文说明的 RuntimeError（API 层转 502）。
- 学习要点：LangChain 1.x 的 create_agent 是"预装配"的 Agent 运行时，
  invoke 返回 dict，result["messages"] 是完整消息轨迹
  （HumanMessage / AIMessage / ToolMessage 交替），工具调用信息藏在
  AIMessage.tool_calls（调用请求）与 ToolMessage.content（执行结果）里。
"""

from __future__ import annotations

import logging
import re
from collections.abc import Generator
from pathlib import Path
from typing import Any

from langchain.agents import create_agent
from langchain_core.callbacks import BaseCallbackHandler
from langchain_core.messages import AIMessage, AIMessageChunk, ToolMessage

from agent.prompt_templates import SYSTEM_PROMPT_TEMPLATE
from config import ConfigManager
from models.model_factory import ModelFactory
from tools.base_tool import truncate_output
from tools.permission import PermissionManager
from tools.tool_registry import ToolRegistry

logger = logging.getLogger(__name__)

# 裁剪历史时至少保留的最近消息条数（保证模型至少能看到当前轮上下文）
MIN_KEEP_MESSAGES = 2


def estimate_tokens(text: str) -> int:
    """粗略估算文本的 token 数。

    估算规则（够用即可，无需精确 tokenizer）：
    - CJK 字符（中日韩统一表意文字等）平均 1 字 ≈ 1 token；
    - 其他字符（英文/数字/符号）平均 4 字符 ≈ 1 token（0.25/字符）。

    Args:
        text: 待估算文本。

    Returns:
        估算 token 数（int）。
    """
    if not text:
        return 0
    cjk = 0
    for ch in text:
        # CJK 统一表意文字 + 扩展A + 常用全角标点/假名/谚文区间
        if (
            "\u4e00" <= ch <= "\u9fff"
            or "\u3400" <= ch <= "\u4dbf"
            or "\u3000" <= ch <= "\u30ff"
            or "\uac00" <= ch <= "\ud7af"
        ):
            cjk += 1
    other = len(text) - cjk
    return int(cjk + other * 0.25)


def _estimate_messages_tokens(messages: list[dict[str, Any]]) -> int:
    """估算一组消息记录的总 token 数（只统计 content 正文）。"""
    return sum(estimate_tokens(m.get("content") or "") for m in messages)


def trim_history(messages: list[dict[str, Any]], max_context_length: int) -> list[dict[str, Any]]:
    """按最大上下文长度裁剪历史：从最早的消息开始丢弃。

    规则：
    - 只要总 token 估算超过 max_context_length 且消息数 > MIN_KEEP_MESSAGES，
      就从头部（最早）删除一条；
    - 无论预算多小，都至少保留最近 MIN_KEEP_MESSAGES 条消息，
      保证模型能看到当前对话的即时上下文。

    Args:
        messages: 历史消息记录列表（原地修改）。
        max_context_length: 最大上下文 token 数。

    Returns:
        裁剪后的消息列表（同一对象，便于链式使用）。
    """
    while (
        len(messages) > MIN_KEEP_MESSAGES
        and _estimate_messages_tokens(messages) > max_context_length
    ):
        removed = messages.pop(0)
        logger.debug("历史裁剪：移除早期消息（%s）", removed.get("role"))
    return messages


class _ReasoningCaptureHandler(BaseCallbackHandler):
    """在 token 回调层捕获思考内容（chunk.additional_kwargs.reasoning_content）。

    LangGraph 的 messages 流模式会丢失/清空 chunk 里的 reasoning_content
    （实测经 agent.stream 后只余空串），因此直接在 LLM token 回调中
    捕获思考增量，绕过消息聚合。捕获结果暂存 buffer，由 run_stream
    主循环逐轮排空并转成 thinking 事件。
    """

    def __init__(self) -> None:
        self.buffer: list[str] = []

    def on_llm_new_token(self, token: str, chunk: Any = None, **kwargs: Any) -> None:
        ak = getattr(chunk, "additional_kwargs", None) or {}
        rc = ak.get("reasoning_content")
        if isinstance(rc, str) and rc:
            self.buffer.append(rc)


class AgentExecutor:
    """Agent 执行器：一次 run() 调用完成一轮对话（可能含多次工具调用）。"""

    def __init__(
        self,
        config_manager: ConfigManager,
        permission_manager: PermissionManager | None = None,
    ) -> None:
        """注入配置管理器与权限管理器。

        Args:
            config_manager: 应用配置管理器实例（读取 API Key、白名单等）。
            permission_manager: 权限管理器。注入后文件越界访问与白名单外命令
                会向前端发起实时授权请求；为 None 时保持严格限制。
        """
        self.config_manager = config_manager
        self.permission_manager = permission_manager

    def run(
        self,
        history_messages: list[dict[str, Any]],
        user_message: str,
        workspace_root: Path | str,
        settings: dict[str, Any],
        workspace_id: str | None = None,
    ) -> tuple[str, list[dict[str, Any]]]:
        """执行一轮 Agent 对话。

        Args:
            history_messages: 已持久化的历史消息记录
                （[{"role","content",...}, ...]，assistant 的 tool_calls 不重发给模型）。
            user_message: 本轮用户输入。
            workspace_root: 当前工作区根目录（工具作用域 + 提示词注入）。
            settings: 已合并请求级覆盖后的生效设置
                （model / temperature / max_context_length）。
            workspace_id: 当前工作区 id（权限请求按工作区隔离会话授权）。

        Returns:
            二元组 (reply_text, tool_call_records)：
            - reply_text: 最后一条 AIMessage 的文本内容；
            - tool_call_records: [{"tool","args","result"}, ...]。

        Raises:
            RuntimeError: LLM 初始化或调用失败（含中文说明，API 层转 502）。
        """
        # ---- 1. 历史裁剪：按最大上下文长度从最早轮次开始丢弃 ----
        max_context = int(settings.get("max_context_length", 4096))
        trimmed = trim_history(list(history_messages), max_context)

        # ---- 2. 构造模型与工具 ----
        model_id = settings.get("model", "deepseek")
        provider = ModelFactory.get_provider(model_id)
        api_key = self.config_manager.get_decrypted_api_key()
        if provider.requires_api_key and not api_key:
            # 防御性兜底：正常情况下 API 层已提前校验并返回 400
            raise RuntimeError("请先在设置中配置 API Key")
        llm = provider.get_llm(api_key or "", settings)

        tools = ToolRegistry.build_all_tools(
            workspace_root,
            self.config_manager,
            workspace_id=workspace_id,
            permission_manager=self.permission_manager,
        )

        # ---- 3. 系统提示词：注入当前工作区绝对路径 ----
        system_prompt = SYSTEM_PROMPT_TEMPLATE.format(workspace_path=str(workspace_root))

        # ---- 4. 创建 Agent（LangChain 1.x 预装配运行时）----
        agent = create_agent(llm, tools=tools, system_prompt=system_prompt)

        # ---- 5. 组装输入消息：裁剪后的历史 + 本轮用户消息 ----
        input_messages: list[dict[str, str]] = []
        for msg in trimmed:
            role = msg.get("role")
            content = msg.get("content") or ""
            # 历史里只回放纯文本对话；工具调用过程不重放（避免 token 浪费与格式干扰）
            if role in ("user", "assistant") and content:
                input_messages.append({"role": role, "content": content})
        input_messages.append({"role": "user", "content": user_message})

        # ---- 6. 调用 Agent ----
        logger.info("Agent 开始执行（模型=%s，历史 %d 条，工具 %d 个）",
                    model_id, len(input_messages) - 1, len(tools))
        try:
            result = agent.invoke({"messages": input_messages})
        except RuntimeError:
            # provider 内部已翻译过的中文错误，直接上抛
            raise
        except Exception as exc:  # noqa: BLE001 —— 厂商 SDK 异常类型不可枚举
            # 翻译成中文说明：key 无效（401）、网络错误、超时等都在此统一处理
            label = getattr(provider, "error_label", "LLM API")
            logger.error("Agent 调用失败：%s", exc)
            raise RuntimeError(f"{label} 调用失败：{exc}") from exc

        # ---- 7. 从消息轨迹提取回复与工具调用记录 ----
        reply_text, tool_call_records = self._extract_from_result(result)

        logger.info("Agent 执行完成（回复 %d 字符，工具调用 %d 次）",
                    len(reply_text), len(tool_call_records))
        return reply_text, tool_call_records

    # ------------------------------------------------------------------
    # 流式执行（SSE）：逐 token 推送回复，工具调用与结果实时上报
    # ------------------------------------------------------------------

    def run_stream(
        self,
        history_messages: list[dict[str, Any]],
        user_message: str,
        workspace_root: Path | str,
        settings: dict[str, Any],
        workspace_id: str | None = None,
    ) -> Generator[dict[str, Any], None, None]:
        """流式执行一轮 Agent 对话，逐步 yield 事件 dict。

        事件类型：
        - {"type":"thinking","text":...}   推理模型的思考片段（如 r1 的 <think> 内容）
        - {"type":"token","text":...}      回复正文的增量文本
        - {"type":"tool_start","tool":...,"args":...}   开始调用工具
        - {"type":"tool_result","tool":...,"result":...} 工具执行完成
        - {"type":"done","reply":...,"tool_calls":[...]} 全部结束（权威全文）

        Raises:
            RuntimeError: LLM 初始化或调用失败（中文说明，路由层转 error 事件）。
        """
        # ---- 1~5 与 run() 一致：裁剪历史、构造模型与工具、组装输入 ----
        max_context = int(settings.get("max_context_length", 4096))
        trimmed = trim_history(list(history_messages), max_context)

        model_id = settings.get("model", "deepseek")
        provider = ModelFactory.get_provider(model_id)
        api_key = self.config_manager.get_decrypted_api_key()
        if provider.requires_api_key and not api_key:
            raise RuntimeError("请先在设置中配置 API Key")
        llm = provider.get_llm(api_key or "", settings)

        tools = ToolRegistry.build_all_tools(
            workspace_root,
            self.config_manager,
            workspace_id=workspace_id,
            permission_manager=self.permission_manager,
        )
        system_prompt = SYSTEM_PROMPT_TEMPLATE.format(workspace_path=str(workspace_root))
        agent = create_agent(llm, tools=tools, system_prompt=system_prompt)

        input_messages: list[dict[str, str]] = []
        for msg in trimmed:
            role = msg.get("role")
            content = msg.get("content") or ""
            if role in ("user", "assistant") and content:
                input_messages.append({"role": role, "content": content})
        input_messages.append({"role": "user", "content": user_message})

        logger.info("Agent 开始流式执行（模型=%s，历史 %d 条，工具 %d 个）",
                    model_id, len(input_messages) - 1, len(tools))

        think_filter = _ThinkTagFilter()
        visible_parts: list[str] = []
        records: list[dict[str, Any]] = []
        pending_by_id: dict[str, dict[str, Any]] = {}
        # 思考捕获回调：绕过 LangGraph 消息聚合收集 reasoning_content
        reasoning_capture = _ReasoningCaptureHandler()

        try:
            # messages 模式给 token 级增量；updates 模式给完整的 AIMessage（含
            # tool_calls）与 ToolMessage（工具结果），用于组装权威记录
            for mode, payload in agent.stream(
                {"messages": input_messages},
                config={"callbacks": [reasoning_capture]},
                stream_mode=["messages", "updates"],
            ):
                if mode == "messages":
                    chunk = payload[0]
                    if not isinstance(chunk, AIMessageChunk):
                        continue
                    text = self._chunk_text(chunk.content)
                    # 思考内容两种到达方式：
                    # 1. reasoning=True 时经 additional_kwargs.reasoning_content 独立下发
                    #    （agent.stream 会丢，由 reasoning_capture 回调兜底捕获）；
                    # 2. 默认行为时以 think 标签内联在 content 中（由 ThinkTagFilter 拆分）。
                    kv_thinking = ""
                    rc = (chunk.additional_kwargs or {}).get("reasoning_content")
                    if isinstance(rc, str) and rc:
                        kv_thinking = rc
                    if kv_thinking:
                        yield {"type": "thinking", "text": kv_thinking}
                    if text:
                        visible, thinking = think_filter.feed(text)
                        if thinking:
                            yield {"type": "thinking", "text": thinking}
                        if visible:
                            visible_parts.append(visible)
                            yield {"type": "token", "text": visible}
                elif mode == "updates":
                    for node_update in (payload or {}).values():
                        if not isinstance(node_update, dict):
                            continue
                        for msg in node_update.get("messages") or []:
                            records_msg = self._collect_stream_records(
                                msg, records, pending_by_id)
                            for ev in records_msg:
                                yield ev
                # 排空回调捕获的思考增量（buffer 由回调线程顺序填充）
                if reasoning_capture.buffer:
                    captured = "".join(reasoning_capture.buffer)
                    reasoning_capture.buffer.clear()
                    yield {"type": "thinking", "text": captured}
        except RuntimeError:
            raise
        except Exception as exc:  # noqa: BLE001
            label = getattr(provider, "error_label", "LLM API")
            logger.error("Agent 流式调用失败：%s", exc)
            raise RuntimeError(f"{label} 调用失败：{exc}") from exc

        # ---- 收尾：吐出跨界保留的尾部字符 ----
        tail_visible, tail_thinking = think_filter.flush()
        if tail_thinking:
            yield {"type": "thinking", "text": tail_thinking}
        if tail_visible:
            visible_parts.append(tail_visible)
            yield {"type": "token", "text": tail_visible}

        # ---- 权威全文：对完整文本再跑一遍过滤（处理标签跨 token 的边界）----
        full_text = "".join(visible_parts)
        reply_text = _strip_think_tags(full_text).strip()
        if not reply_text:
            reply_text = "（本轮操作已完成，未返回文本说明）"

        logger.info("Agent 流式执行完成（回复 %d 字符，工具调用 %d 次）",
                    len(reply_text), len(records))
        yield {"type": "done", "reply": reply_text, "tool_calls": records}

    @staticmethod
    def _chunk_text(content: Any) -> str:
        """AIMessageChunk.content 统一取文本（兼容 str 与多模态分块列表）。"""
        if isinstance(content, str):
            return content
        if isinstance(content, list):
            return "".join(
                block.get("text", "") for block in content if isinstance(block, dict)
            )
        return ""

    @staticmethod
    def _collect_stream_records(
        msg: Any,
        records: list[dict[str, Any]],
        pending_by_id: dict[str, dict[str, Any]],
    ) -> list[dict[str, Any]]:
        """从 updates 模式的消息中提取工具调用事件（就地更新 records）。

        Returns:
            需要推送给前端的事件列表（tool_start / tool_result）。
        """
        events: list[dict[str, Any]] = []
        if isinstance(msg, AIMessage):
            for tc in (msg.tool_calls or []):
                record = {
                    "tool": tc.get("name", "unknown"),
                    "args": dict(tc.get("args") or {}),
                    "result": None,
                }
                records.append(record)
                call_id = tc.get("id")
                if call_id:
                    pending_by_id[str(call_id)] = record
                events.append({
                    "type": "tool_start",
                    "tool": record["tool"],
                    "args": record["args"],
                })
        elif isinstance(msg, ToolMessage):
            result = str(msg.content)
            call_id = str(msg.tool_call_id or "")
            record = pending_by_id.pop(call_id, None)
            if record is None and records:
                record = records[-1]
            if record is not None:
                record["result"] = truncate_output(result)
            events.append({
                "type": "tool_result",
                "tool": getattr(msg, "name", None) or (record or {}).get("tool", "tool"),
                "result": result,
            })
        return events

    # ------------------------------------------------------------------

    @staticmethod
    def _extract_from_result(result: dict[str, Any]) -> tuple[str, list[dict[str, Any]]]:
        """从 agent.invoke 的结果中提取最终回复与工具调用记录。

        消息轨迹结构（LangChain 消息对象列表）：
        - HumanMessage: 用户输入；
        - AIMessage: 模型输出；.tool_calls 是工具调用请求列表
          [{name, args, id}, ...]，.content 是文本内容；
        - ToolMessage: 工具执行结果；.tool_call_id 关联到某个调用请求，.content 是结果字符串。

        Args:
            result: agent.invoke 的返回 dict（含 "messages" 键）。

        Returns:
            (最后一条 AIMessage 的文本, 工具调用记录列表)。
        """
        messages = result.get("messages", [])

        # ---- 最终回复：最后一条 AIMessage 的 content ----
        reply_text = ""
        for msg in reversed(messages):
            if isinstance(msg, AIMessage):
                content = msg.content
                # content 可能是 str 或多模态分块列表，统一转字符串
                if isinstance(content, list):
                    content = "".join(
                        block.get("text", "") for block in content if isinstance(block, dict)
                    )
                reply_text = (content or "").strip()
                break
        if not reply_text:
            # 极端情况：模型只调了工具没说话（正常 create_agent 会补总结轮）
            reply_text = "（本轮操作已完成，未返回文本说明）"

        # ---- 工具调用记录：AIMessage.tool_calls 与 ToolMessage 按 id 配对 ----
        tool_call_records: list[dict[str, Any]] = []
        pending: dict[str, dict[str, Any]] = {}  # tool_call_id -> 记录（等待结果回填）
        for msg in messages:
            if isinstance(msg, AIMessage):
                for tc in (msg.tool_calls or []):
                    record = {
                        "tool": tc.get("name", "unknown"),
                        # args 已是 dict；防御性拷贝，避免可变共享
                        "args": dict(tc.get("args") or {}),
                        "result": "",
                    }
                    tool_call_records.append(record)
                    pending[tc.get("id", "")] = record
            elif isinstance(msg, ToolMessage):
                record = pending.get(msg.tool_call_id)
                if record is not None:
                    # 工具结果统一转字符串并截断，防止超长内容撑爆持久化文件
                    record["result"] = truncate_output(str(msg.content))

        return reply_text, tool_call_records


# <think> 开标签长度（推理模型思考块的起始标记）
_THINK_OPEN = "<think>"
# </think> 闭标签长度
_THINK_CLOSE = "</think>"

# 兜底正则：完整文本里剥离 <think>...</think>（含未闭合的情况剥离到末尾）
_THINK_RE = re.compile(r"<think>[\s\S]*?(?:</think>|$)")


def _strip_think_tags(text: str) -> str:
    """从完整文本中剥离推理模型的思考块（<think>...</think>）。"""
    return _THINK_RE.sub("", text).strip()


class _ThinkTagFilter:
    """流式增量文本的 <think> 标签状态机。

    推理模型（Deepseek-R1 / Qwen3 等）会在正文前输出 <think>...</think>
    思考块。此过滤器把增量文本分成两路：思考内容（前端灰色展示）与
    正文内容（正常渲染）。标签可能被切在相邻两个 token 里，因此保留
    少量尾部字符参与下一次匹配。
    """

    def __init__(self) -> None:
        self._in_think = False
        self._tail = ""

    def feed(self, text: str) -> tuple[str, str]:
        """喂入一个增量片段，返回 (正文增量, 思考增量)。"""
        visible = ""
        thinking = ""
        buf = self._tail + text
        self._tail = ""

        while buf:
            if self._in_think:
                idx = buf.find(_THINK_CLOSE)
                if idx >= 0:
                    thinking += buf[:idx]
                    buf = buf[idx + len(_THINK_CLOSE):]
                    self._in_think = False
                else:
                    # 保留可能构成 "</think>" 前缀的尾部
                    keep = min(len(_THINK_CLOSE) - 1, len(buf))
                    thinking += buf[:-keep] if keep else buf
                    self._tail = buf[-keep:] if keep else ""
                    buf = ""
            else:
                idx = buf.find(_THINK_OPEN)
                if idx >= 0:
                    visible += buf[:idx]
                    buf = buf[idx + len(_THINK_OPEN):]
                    self._in_think = True
                else:
                    keep = min(len(_THINK_OPEN) - 1, len(buf))
                    visible += buf[:-keep] if keep else buf
                    self._tail = buf[-keep:] if keep else ""
                    buf = ""

        # 修剪跨界保留导致的空串
        return visible, thinking

    def flush(self) -> tuple[str, str]:
        """流结束时调用：把跨界保留的尾部字符按当前状态吐出。"""
        if not self._tail:
            return "", ""
        if self._in_think:
            out = self._tail
            self._tail = ""
            return "", out
        out = self._tail
        self._tail = ""
        return out, ""
