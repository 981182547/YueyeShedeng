from __future__ import annotations

import sqlite3
from contextlib import contextmanager
from datetime import date, datetime, timedelta
from pathlib import Path
from typing import Iterator

from .config import settings

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS device_identity (
    device_id TEXT PRIMARY KEY,
    factory_key TEXT NOT NULL,
    device_token_hash TEXT UNIQUE,
    owner_id TEXT NOT NULL DEFAULT '',
    disabled INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS identity_challenges (
    id TEXT PRIMARY KEY,
    device_id TEXT NOT NULL,
    purpose TEXT NOT NULL,
    client_id TEXT NOT NULL DEFAULT '',
    nonce TEXT NOT NULL,
    expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS app_sessions (
    token_hash TEXT PRIMARY KEY,
    device_id TEXT NOT NULL,
    client_id TEXT NOT NULL,
    expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS devices (
    device_id TEXT PRIMARY KEY,
    alias TEXT NOT NULL DEFAULT 'Aurora-Knob',
    has_camp_module INTEGER NOT NULL DEFAULT 0,
    ai_enabled INTEGER NOT NULL DEFAULT 1,
    role_id TEXT NOT NULL DEFAULT 'copilot',
    tone_id TEXT NOT NULL DEFAULT 'zh_male_steady',
    memory_enabled INTEGER NOT NULL DEFAULT 1,
    memory_zh TEXT NOT NULL DEFAULT '',
    memory_en TEXT NOT NULL DEFAULT '',
    plan_name_zh TEXT NOT NULL DEFAULT '首年赠送 · 尊享年卡',
    plan_name_en TEXT NOT NULL DEFAULT '1st Year Free · Annual Plan',
    expire_date TEXT NOT NULL,
    today_used INTEGER NOT NULL DEFAULT 0,
    today_limit INTEGER NOT NULL DEFAULT 100,
    today_date TEXT NOT NULL,
    month_used INTEGER NOT NULL DEFAULT 0,
    month_limit INTEGER NOT NULL DEFAULT 2000,
    month_key TEXT NOT NULL,
    last_group_mask INTEGER NOT NULL DEFAULT 15,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS light_context (
    device_id TEXT NOT NULL REFERENCES devices(device_id) ON DELETE CASCADE,
    source TEXT NOT NULL,
    mask INTEGER NOT NULL,
    pending INTEGER,
    expires INTEGER NOT NULL,
    PRIMARY KEY (device_id, source)
);

CREATE TABLE IF NOT EXISTS chat_messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id TEXT NOT NULL,
    role TEXT NOT NULL,
    content TEXT NOT NULL,
    created_at TEXT NOT NULL,
    FOREIGN KEY(device_id) REFERENCES devices(device_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_chat_device_id ON chat_messages(device_id, id DESC);

CREATE TABLE IF NOT EXISTS activation_codes (
    code TEXT PRIMARY KEY,
    plan_name_zh TEXT NOT NULL,
    plan_name_en TEXT NOT NULL,
    add_days INTEGER NOT NULL,
    month_limit INTEGER NOT NULL,
    today_limit INTEGER NOT NULL DEFAULT 100,
    used_by TEXT,
    used_at TEXT,
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS ota_releases (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    board TEXT NOT NULL,
    version TEXT NOT NULL,
    url TEXT NOT NULL,
    sha256 TEXT NOT NULL DEFAULT '',
    force INTEGER NOT NULL DEFAULT 0,
    notes_zh TEXT NOT NULL DEFAULT '',
    notes_en TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_ota_board ON ota_releases(board, id DESC);
"""


def _db_file(db_path: str | None = None) -> Path:
    p = Path(db_path or settings.db_path)
    p.parent.mkdir(parents=True, exist_ok=True)
    return p


@contextmanager
def get_conn(db_path: str | None = None) -> Iterator[sqlite3.Connection]:
    conn = sqlite3.connect(str(_db_file(db_path)), timeout=10.0)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA foreign_keys=ON;")
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def init_db(db_path: str | None = None) -> None:
    Path(settings.firmware_dir).mkdir(parents=True, exist_ok=True)
    now = datetime.now().isoformat(timespec="seconds")
    with get_conn(db_path) as conn:
        conn.executescript(SCHEMA_SQL)

        # 初始化两条便于本地测试的默认演示卡密（幂等）
        demo_codes = [
            ("AURORA-MONTH-DEMO", "畅聊月卡", "Monthly Plan", 30, 1500, 100),
            ("AURORA-YEAR-DEMO", "尊享年卡", "Annual Plan", 365, 2000, 150),
        ]
        for code, pzh, pen, days, mlim, tlim in demo_codes:
            conn.execute(
                """
                INSERT OR IGNORE INTO activation_codes
                (code, plan_name_zh, plan_name_en, add_days, month_limit, today_limit, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (code, pzh, pen, days, mlim, tlim, now),
            )

        # 初始化三块板子的默认 OTA 版本记录（仅表为空时写入）
        count = conn.execute("SELECT COUNT(*) FROM ota_releases").fetchone()[0]
        if count == 0:
            defaults = [
                (
                    "knob",
                    "2.1.0",
                    "/firmware/knob_v2.1.0.bin",
                    "• 新增车尾露营电机盒 BLE 1 拖多互联\n• 新增 6 套 AMOLED 圆屏表盘\n• 优化车内风噪下的 AI 语音打断灵敏度",
                    "• Added BLE 1-to-many link for rear camping motor box\n• Added 6 AMOLED round dial themes\n• Improved voice barge-in under cabin noise",
                ),
                (
                    "front",
                    "2.0.1",
                    "/firmware/front_v2.0.1.bin",
                    "• 优化 24 路 PWM 调光平滑曲线与低电压保护",
                    "• Smoother 24-ch PWM dimming curve & low-volt protection",
                ),
                (
                    "rear",
                    "2.0.1",
                    "/firmware/rear_v2.0.1.bin",
                    "• 新增 3 路 SPDT 继电器 600ms 断连急停保护与驻车互锁",
                    "• Added 600ms heartbeat failsafe & park interlock for 3-ch relays",
                ),
            ]
            for board, ver, url, nzh, nen in defaults:
                conn.execute(
                    """
                    INSERT INTO ota_releases
                    (board, version, url, notes_zh, notes_en, created_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    (board, ver, url, nzh, nen, now),
                )


def ensure_device(
    conn: sqlite3.Connection,
    device_id: str,
    alias: str | None = None,
    has_camp_module: bool | None = None,
) -> sqlite3.Row:
    """保证设备存在并自动完成按日 / 按月额度清零。"""
    today = date.today()
    today_str = today.isoformat()
    month_str = today.strftime("%Y-%m")
    now = datetime.now().isoformat(timespec="seconds")

    row = conn.execute(
        "SELECT * FROM devices WHERE device_id = ?", (device_id,)
    ).fetchone()
    if row is None:
        exp = (today + timedelta(days=settings.default_free_days)).isoformat()
        conn.execute(
            """
            INSERT INTO devices (
                device_id, alias, has_camp_module, expire_date,
                today_limit, today_date, month_limit, month_key,
                created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                device_id,
                alias or "Aurora-Knob",
                1 if has_camp_module else 0,
                exp,
                settings.default_today_limit,
                today_str,
                settings.default_month_limit,
                month_str,
                now,
                now,
            ),
        )
        row = conn.execute(
            "SELECT * FROM devices WHERE device_id = ?", (device_id,)
        ).fetchone()
        return row

    updates: dict[str, object] = {}
    if row["today_date"] != today_str:
        updates["today_used"] = 0
        updates["today_date"] = today_str
    if row["month_key"] != month_str:
        updates["month_used"] = 0
        updates["month_key"] = month_str
    if alias:
        updates["alias"] = alias
    if has_camp_module is not None:
        updates["has_camp_module"] = 1 if has_camp_module else 0

    if updates:
        updates["updated_at"] = now
        cols = ", ".join(f"{k} = ?" for k in updates)
        conn.execute(
            f"UPDATE devices SET {cols} WHERE device_id = ?",
            [*updates.values(), device_id],
        )
        row = conn.execute(
            "SELECT * FROM devices WHERE device_id = ?", (device_id,)
        ).fetchone()

    return row
