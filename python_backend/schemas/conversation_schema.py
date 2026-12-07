"""
会话管理 Pydantic 模型（多会话 CRUD 契约）。
"""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field


class ConversationCreateRequest(BaseModel):
    """新建会话请求。"""

    title: str = "新会话"


class ConversationRenameRequest(BaseModel):
    """重命名会话请求。"""

    title: str


class ConversationInfo(BaseModel):
    """会话信息（列表项，不含消息正文）。"""

    id: str
    title: str
    created_at: str = ""
    updated_at: str = ""
    message_count: int = 0


class ConversationListResponse(BaseModel):
    """会话列表响应。"""

    conversations: list[ConversationInfo] = Field(default_factory=list)


class ConversationResponse(BaseModel):
    """单个会话响应。"""

    conversation: ConversationInfo


class ConversationStatusResponse(BaseModel):
    """会话操作状态响应。"""

    status: str = "ok"
