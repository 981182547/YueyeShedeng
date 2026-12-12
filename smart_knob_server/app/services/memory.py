from __future__ import annotations

import re
import sqlite3
from datetime import datetime

from ..config import settings

# 常见偏好/称呼/车型提取规则，便于在未消耗额外 LLM 调用的情况下持续沉淀长期记忆。
_CAR_MODELS = [
    "坦克300", "坦克400", "坦克500", "坦克700",
    "牧马人", "卫士", "烈马", "普拉多", "陆巡", "兰德酷路泽",
    "方程豹", "豹5", "豹8", "BJ40", "BJ60", "大狗", "猛龙", "帕杰罗", "吉姆尼",
]


def load_recent_messages(
    conn: sqlite3.Connection, device_id: str, max_turns: int | None = None
) -> list[dict[str, str]]:
    turns = max_turns or settings.memory_window_turns
    rows = conn.execute(
        """
        SELECT role, content
        FROM chat_messages
        WHERE device_id = ?
        ORDER BY id DESC
        LIMIT ?
        """,
        (device_id, turns * 2),
    ).fetchall()
    return [{"role": r["role"], "content": r["content"]} for r in reversed(rows)]


def append_turn(
    conn: sqlite3.Connection,
    device_id: str,
    user_text: str,
    assistant_reply: str,
) -> None:
    now = datetime.now().isoformat(timespec="seconds")
    conn.execute(
        "INSERT INTO chat_messages (device_id, role, content, created_at) VALUES (?, 'user', ?, ?)",
        (device_id, user_text, now),
    )
    conn.execute(
        "INSERT INTO chat_messages (device_id, role, content, created_at) VALUES (?, 'assistant', ?, ?)",
        (device_id, assistant_reply, now),
    )
    # 仅保留最近 100 条明细防止单设备表膨胀
    conn.execute(
        """
        DELETE FROM chat_messages
        WHERE device_id = ?
          AND id NOT IN (
            SELECT id FROM chat_messages WHERE device_id = ? ORDER BY id DESC LIMIT 100
          )
        """,
        (device_id, device_id),
    )


def update_long_term_memory(
    conn: sqlite3.Connection,
    device_id: str,
    existing_zh: str,
    existing_en: str,
    user_text: str,
) -> tuple[str, str]:
    """从自然语言中提取车主称呼、车型、控灯偏好并增量写入长期记忆。"""
    facts_zh: list[str] = [p.strip() for p in existing_zh.split("；") if p.strip()]
    facts_en: list[str] = [p.strip() for p in existing_en.split(";") if p.strip()]

    def _add(zh_fact: str, en_fact: str) -> None:
        if zh_fact not in facts_zh:
            facts_zh.append(zh_fact)
        if en_fact not in facts_en:
            facts_en.append(en_fact)

    m_name = re.search(r"(?:叫我|我是|称呼我)([\u4e00-\u9fa5A-Za-z0-9]{1,8})", user_text)
    if m_name:
        name = m_name.group(1)
        facts_zh = [f for f in facts_zh if not f.startswith("车主称呼：")]
        facts_en = [f for f in facts_en if not f.startswith("Owner:")]
        _add(f"车主称呼：{name}", f"Owner: {name}")

    for car in _CAR_MODELS:
        if car in user_text:
            facts_zh = [f for f in facts_zh if not f.startswith("车型：")]
            facts_en = [f for f in facts_en if not f.startswith("Vehicle:")]
            _add(f"车型：{car}", f"Vehicle: {car}")
            break

    if any(k in user_text for k in ("记住", "以后都", "习惯", "偏好")):
        cleaned = user_text.replace("记住", "").strip("，。,. ：:")
        if 2 <= len(cleaned) <= 40:
            _add(f"偏好：{cleaned}", f"Preference: {cleaned}")

    new_zh = "；".join(facts_zh[-6:])
    new_en = "; ".join(facts_en[-6:])

    if new_zh != existing_zh or new_en != existing_en:
        now = datetime.now().isoformat(timespec="seconds")
        conn.execute(
            "UPDATE devices SET memory_zh = ?, memory_en = ?, updated_at = ? WHERE device_id = ?",
            (new_zh, new_en, now, device_id),
        )
    return new_zh, new_en


def clear_device_memory(conn: sqlite3.Connection, device_id: str) -> None:
    now = datetime.now().isoformat(timespec="seconds")
    conn.execute("DELETE FROM chat_messages WHERE device_id = ?", (device_id,))
    conn.execute("DELETE FROM light_context WHERE device_id = ?", (device_id,))
    conn.execute(
        "UPDATE devices SET memory_zh = '', memory_en = '', updated_at = ? WHERE device_id = ?",
        (now, device_id),
    )
