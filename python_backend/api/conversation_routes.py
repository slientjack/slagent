"""
会话管理路由（/api/workspaces/{workspace_id}/conversations）。

设计意图：
- 每个工作区支持多个会话；侧栏展示会话树，本模块提供 CRUD。
- 会话文件由 storage.ConversationStore 统一管理（含旧格式自动迁移）。
- 旧单会话格式（conversations/{workspace_id}.json）在首次列表时自动
  迁移为「默认会话」，用户无感知。
"""

from __future__ import annotations

import logging

from fastapi import APIRouter, HTTPException

from config import ConfigManager
from schemas.chat_schema import ChatHistoryResponse, MessageRecord
from schemas.conversation_schema import (
    ConversationCreateRequest,
    ConversationInfo,
    ConversationListResponse,
    ConversationRenameRequest,
    ConversationResponse,
    ConversationStatusResponse,
)
from storage import ConversationStore

logger = logging.getLogger(__name__)


def build_router(config_manager: ConfigManager, store: ConversationStore) -> APIRouter:
    """构建会话管理路由。

    Args:
        config_manager: 配置管理器（校验工作区存在性）。
        store: 会话存储层。

    Returns:
        挂载了会话 CRUD 端点的 APIRouter。
    """
    router = APIRouter(tags=["conversations"])

    def _get_workspace_or_404(workspace_id: str) -> None:
        """校验工作区存在，不存在抛 404（复用 workspaces.json）。"""
        import json

        file = config_manager.workspaces_file
        if file.exists():
            try:
                data = json.loads(file.read_text(encoding="utf-8"))
                raw = data.get("workspaces", []) if isinstance(data, dict) else data
                if isinstance(raw, list):
                    if any(w.get("id") == workspace_id for w in raw):
                        return
            except (json.JSONDecodeError, OSError):
                pass
        raise HTTPException(status_code=404, detail=f"工作区不存在：{workspace_id}")

    def _get_conversation_or_404(workspace_id: str, conversation_id: str) -> dict:
        """加载会话，不存在抛 404。"""
        try:
            return store.load_conversation(workspace_id, conversation_id)
        except FileNotFoundError:
            raise HTTPException(
                status_code=404,
                detail=f"会话不存在：{conversation_id}",
            )

    @router.get(
        "/api/workspaces/{workspace_id}/conversations",
        response_model=ConversationListResponse,
    )
    def list_conversations(workspace_id: str) -> ConversationListResponse:
        """列出工作区的全部会话（按更新时间降序）。"""
        _get_workspace_or_404(workspace_id)
        items = store.list_conversations(workspace_id)
        return ConversationListResponse(
            conversations=[ConversationInfo(**item) for item in items]
        )

    @router.post(
        "/api/workspaces/{workspace_id}/conversations",
        response_model=ConversationResponse,
    )
    def create_conversation(
        workspace_id: str, request: ConversationCreateRequest
    ) -> ConversationResponse:
        """在工作区下新建会话。"""
        _get_workspace_or_404(workspace_id)
        info = store.create_conversation(workspace_id, request.title)
        logger.info("会话已创建（工作区 %s）：%s", workspace_id, info["title"])
        return ConversationResponse(conversation=ConversationInfo(**info))

    @router.put(
        "/api/workspaces/{workspace_id}/conversations/{conversation_id}",
        response_model=ConversationResponse,
    )
    def rename_conversation(
        workspace_id: str,
        conversation_id: str,
        request: ConversationRenameRequest,
    ) -> ConversationResponse:
        """重命名会话。"""
        _get_workspace_or_404(workspace_id)
        title = (request.title or "").strip()
        if not title:
            raise HTTPException(status_code=400, detail="会话名称不能为空")
        _get_conversation_or_404(workspace_id, conversation_id)
        info = store.rename_conversation(workspace_id, conversation_id, title)
        return ConversationResponse(conversation=ConversationInfo(**info))

    @router.delete(
        "/api/workspaces/{workspace_id}/conversations/{conversation_id}",
        response_model=ConversationStatusResponse,
    )
    def delete_conversation(
        workspace_id: str, conversation_id: str
    ) -> ConversationStatusResponse:
        """删除单个会话（含全部消息）。"""
        _get_workspace_or_404(workspace_id)
        _get_conversation_or_404(workspace_id, conversation_id)
        store.delete_conversation(workspace_id, conversation_id)
        logger.info("会话已删除（工作区 %s）：%s", workspace_id, conversation_id)
        return ConversationStatusResponse()

    @router.get(
        "/api/workspaces/{workspace_id}/conversations/{conversation_id}/messages",
        response_model=ChatHistoryResponse,
    )
    def get_conversation_messages(
        workspace_id: str, conversation_id: str
    ) -> ChatHistoryResponse:
        """获取单个会话的消息历史。"""
        _get_workspace_or_404(workspace_id)
        data = _get_conversation_or_404(workspace_id, conversation_id)
        messages = data.get("messages", [])
        if not isinstance(messages, list):
            messages = []
        return ChatHistoryResponse(messages=[MessageRecord(**m) for m in messages])

    return router
