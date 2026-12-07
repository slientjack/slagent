"""
多会话存储层（conversations/{workspace_id}/{conversation_id}.json）。

设计意图：
- 升级前每个工作区只有一个历史文件 conversations/{workspace_id}.json；
  升级后支持每个工作区多个会话，目录结构为
  conversations/{workspace_id}/{conversation_id}.json，
  单文件格式：{"id","title","created_at","updated_at","messages":[...]}。
- 旧格式自动迁移：工作区目录为空而旧文件存在时，迁入为「默认会话」，
  旧文件改名 .bak 保留，避免误删用户数据。
- 供 chat_routes（历史读写）、conversation_routes（CRUD）、
  workspace_routes（级联删除）共用。
"""

from __future__ import annotations

import json
import logging
import shutil
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

logger = logging.getLogger(__name__)


def _now_iso() -> str:
    """当前时间的 ISO8601 UTC 字符串。"""
    return datetime.now(timezone.utc).isoformat()


class ConversationStore:
    """按「工作区 / 会话」两级结构管理对话历史文件。"""

    def __init__(self, conversations_dir: str | Path) -> None:
        self.root = Path(conversations_dir)
        self.root.mkdir(parents=True, exist_ok=True)

    # ------------------------------------------------------------------
    # 路径辅助
    # ------------------------------------------------------------------

    def _ws_dir(self, workspace_id: str) -> Path:
        """工作区的会话目录。"""
        return self.root / workspace_id

    def _conv_file(self, workspace_id: str, conversation_id: str) -> Path:
        """单个会话文件路径。"""
        return self._ws_dir(workspace_id) / f"{conversation_id}.json"

    # ------------------------------------------------------------------
    # 旧格式迁移
    # ------------------------------------------------------------------

    def migrate_legacy(self, workspace_id: str) -> None:
        """旧单文件格式迁移为多会话结构（幂等）。

        条件：工作区会话目录没有任何会话，且旧文件存在。
        迁移后旧文件改名为 .bak 保留。
        """
        legacy = self.root / f"{workspace_id}.json"
        ws_dir = self._ws_dir(workspace_id)
        has_conversations = ws_dir.exists() and any(ws_dir.glob("*.json"))
        if not legacy.exists() or has_conversations:
            return
        try:
            data = json.loads(legacy.read_text(encoding="utf-8"))
            messages = data.get("messages", []) if isinstance(data, dict) else []
            if not isinstance(messages, list):
                messages = []
            ws_dir.mkdir(parents=True, exist_ok=True)
            conv = {
                "id": str(uuid.uuid4()),
                "title": "默认会话",
                "created_at": _now_iso(),
                "updated_at": _now_iso(),
                "messages": messages,
            }
            (ws_dir / f"{conv['id']}.json").write_text(
                json.dumps(conv, ensure_ascii=False, indent=2),
                encoding="utf-8",
            )
            legacy.rename(legacy.with_suffix(".json.bak"))
            logger.info("旧对话历史已迁移为会话结构（工作区 %s，%d 条消息）",
                        workspace_id, len(messages))
        except (json.JSONDecodeError, OSError) as exc:
            logger.warning("旧对话历史迁移失败（工作区 %s）：%s", workspace_id, exc)

    # ------------------------------------------------------------------
    # CRUD
    # ------------------------------------------------------------------

    def list_conversations(self, workspace_id: str) -> list[dict[str, Any]]:
        """列出工作区的全部会话（按 updated_at 降序，含消息数）。"""
        self.migrate_legacy(workspace_id)
        ws_dir = self._ws_dir(workspace_id)
        if not ws_dir.exists():
            return []
        items: list[dict[str, Any]] = []
        for file in ws_dir.glob("*.json"):
            try:
                data = json.loads(file.read_text(encoding="utf-8"))
            except (json.JSONDecodeError, OSError) as exc:
                logger.warning("会话文件损坏，跳过（%s）：%s", file, exc)
                continue
            if not isinstance(data, dict) or not data.get("id"):
                continue
            items.append({
                "id": str(data["id"]),
                "title": str(data.get("title") or "新会话"),
                "created_at": str(data.get("created_at") or ""),
                "updated_at": str(data.get("updated_at") or ""),
                "message_count": len(data.get("messages") or []),
            })
        items.sort(key=lambda x: x["updated_at"], reverse=True)
        return items

    def create_conversation(
        self, workspace_id: str, title: str = "新会话"
    ) -> dict[str, Any]:
        """新建会话，返回会话信息（不含消息）。"""
        ws_dir = self._ws_dir(workspace_id)
        ws_dir.mkdir(parents=True, exist_ok=True)
        conv = {
            "id": str(uuid.uuid4()),
            "title": (title or "新会话").strip() or "新会话",
            "created_at": _now_iso(),
            "updated_at": _now_iso(),
            "messages": [],
        }
        self._conv_file(workspace_id, conv["id"]).write_text(
            json.dumps(conv, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        return {
            "id": conv["id"],
            "title": conv["title"],
            "created_at": conv["created_at"],
            "updated_at": conv["updated_at"],
            "message_count": 0,
        }

    def load_conversation(self, workspace_id: str, conversation_id: str) -> dict[str, Any]:
        """加载单个会话完整数据；不存在抛 FileNotFoundError。"""
        file = self._conv_file(workspace_id, conversation_id)
        if not file.exists():
            raise FileNotFoundError(conversation_id)
        return json.loads(file.read_text(encoding="utf-8"))

    def save_messages(
        self,
        workspace_id: str,
        conversation_id: str,
        messages: list[dict[str, Any]],
    ) -> None:
        """保存会话消息并刷新 updated_at；会话不存在则创建。"""
        ws_dir = self._ws_dir(workspace_id)
        ws_dir.mkdir(parents=True, exist_ok=True)
        file = self._conv_file(workspace_id, conversation_id)
        if file.exists():
            try:
                data = json.loads(file.read_text(encoding="utf-8"))
            except (json.JSONDecodeError, OSError):
                data = {}
        else:
            data = {}
        data.setdefault("id", conversation_id)
        data.setdefault("title", "新会话")
        data.setdefault("created_at", _now_iso())
        data["messages"] = messages
        data["updated_at"] = _now_iso()
        file.write_text(
            json.dumps(data, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )

    def rename_conversation(
        self, workspace_id: str, conversation_id: str, title: str
    ) -> dict[str, Any]:
        """重命名会话；不存在抛 FileNotFoundError。"""
        data = self.load_conversation(workspace_id, conversation_id)
        data["title"] = (title or "").strip() or "新会话"
        data["updated_at"] = _now_iso()
        self._conv_file(workspace_id, conversation_id).write_text(
            json.dumps(data, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        return {
            "id": data["id"],
            "title": data["title"],
            "created_at": data.get("created_at", ""),
            "updated_at": data["updated_at"],
            "message_count": len(data.get("messages") or []),
        }

    def delete_conversation(self, workspace_id: str, conversation_id: str) -> None:
        """删除单个会话文件；不存在抛 FileNotFoundError。"""
        file = self._conv_file(workspace_id, conversation_id)
        if not file.exists():
            raise FileNotFoundError(conversation_id)
        file.unlink()

    def delete_workspace_conversations(self, workspace_id: str) -> None:
        """级联删除工作区的全部会话（含目录与旧格式文件）。"""
        ws_dir = self._ws_dir(workspace_id)
        if ws_dir.exists():
            shutil.rmtree(ws_dir, ignore_errors=True)
        legacy = self.root / f"{workspace_id}.json"
        if legacy.exists():
            legacy.unlink(missing_ok=True)
        legacy_bak = self.root / f"{workspace_id}.json.bak"
        if legacy_bak.exists():
            legacy_bak.unlink(missing_ok=True)
