from __future__ import annotations

import secrets
import sqlite3
import string
from datetime import date, datetime, timedelta

from fastapi import HTTPException

from ..database import ensure_device
from ..schemas import QuotaResponse, RedeemResponse

_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


def is_expired(expire_date_str: str) -> bool:
    try:
        return date.fromisoformat(expire_date_str) < date.today()
    except ValueError:
        return True


def row_to_quota(row: sqlite3.Row) -> QuotaResponse:
    return QuotaResponse(
        device_id=row["device_id"],
        alias=row["alias"],
        plan_name_zh=row["plan_name_zh"],
        plan_name_en=row["plan_name_en"],
        expire_date=row["expire_date"],
        expired=is_expired(row["expire_date"]),
        today_used=row["today_used"],
        today_limit=row["today_limit"],
        month_used=row["month_used"],
        month_limit=row["month_limit"],
        ai_enabled=bool(row["ai_enabled"]),
        role_id=row["role_id"],
        tone_id=row["tone_id"],
        memory_enabled=bool(row["memory_enabled"]),
        memory_zh=row["memory_zh"],
        memory_en=row["memory_en"],
        has_camp_module=bool(row["has_camp_module"]),
    )


def assert_quota_available(row: sqlite3.Row) -> None:
    if not row["ai_enabled"]:
        raise HTTPException(status_code=403, detail="设备已关闭在线 AI 语音功能")
    if is_expired(row["expire_date"]):
        raise HTTPException(
            status_code=402,
            detail="在线 AI 语音套餐已到期，请续费或兑换激活码（离线语音与蓝牙控灯不受影响）",
        )
    if row["today_used"] >= row["today_limit"]:
        raise HTTPException(status_code=429, detail="今日在线 AI 对话次数已用完，明日零点自动恢复")
    if row["month_used"] >= row["month_limit"]:
        raise HTTPException(status_code=429, detail="本月在线 AI 对话额度已用完，可兑换卡密扩容")


def consume_one_quota(conn: sqlite3.Connection, device_id: str) -> sqlite3.Row:
    now = datetime.now().isoformat(timespec="seconds")
    conn.execute(
        """
        UPDATE devices
        SET today_used = today_used + 1,
            month_used = month_used + 1,
            updated_at = ?
        WHERE device_id = ?
        """,
        (now, device_id),
    )
    return conn.execute(
        "SELECT * FROM devices WHERE device_id = ?", (device_id,)
    ).fetchone()


def redeem_activation_code(
    conn: sqlite3.Connection, device_id: str, raw_code: str
) -> RedeemResponse:
    code = raw_code.strip().upper()
    dev = ensure_device(conn, device_id)
    card = conn.execute(
        "SELECT * FROM activation_codes WHERE code = ?", (code,)
    ).fetchone()
    if card is None:
        raise HTTPException(status_code=404, detail="激活码不存在，请核对后重试")
    if card["used_by"] is not None:
        raise HTTPException(status_code=409, detail="该激活码已被使用")

    today = date.today()
    try:
        cur_exp = date.fromisoformat(dev["expire_date"])
    except ValueError:
        cur_exp = today
    base_date = cur_exp if cur_exp > today else today
    new_exp = (base_date + timedelta(days=int(card["add_days"]))).isoformat()
    new_month_limit = max(int(dev["month_limit"]), int(card["month_limit"]))
    new_today_limit = max(int(dev["today_limit"]), int(card["today_limit"]))
    now = datetime.now().isoformat(timespec="seconds")

    conn.execute(
        """
        UPDATE activation_codes
        SET used_by = ?, used_at = ?
        WHERE code = ?
        """,
        (device_id, now, code),
    )
    conn.execute(
        """
        UPDATE devices
        SET plan_name_zh = ?,
            plan_name_en = ?,
            expire_date = ?,
            month_limit = ?,
            today_limit = ?,
            updated_at = ?
        WHERE device_id = ?
        """,
        (
            f"{card['plan_name_zh']} · 已续期",
            f"{card['plan_name_en']} · Renewed",
            new_exp,
            new_month_limit,
            new_today_limit,
            now,
            device_id,
        ),
    )
    updated = conn.execute(
        "SELECT * FROM devices WHERE device_id = ?", (device_id,)
    ).fetchone()
    return RedeemResponse(
        ok=True,
        message=f"兑换成功，有效期已延至 {new_exp}",
        quota=row_to_quota(updated),
    )


def generate_activation_codes(
    conn: sqlite3.Connection, count: int, plan_type: str, prefix: str
) -> list[dict[str, object]]:
    is_annual = plan_type == "annual"
    pzh = "尊享年卡" if is_annual else "畅聊月卡"
    pen = "Annual Plan" if is_annual else "Monthly Plan"
    add_days = 365 if is_annual else 30
    month_limit = 2000 if is_annual else 1500
    today_limit = 150 if is_annual else 100
    clean_prefix = "".join(c for c in prefix.upper() if c in string.ascii_uppercase + string.digits) or "AURORA"
    tag = "YR" if is_annual else "MO"
    now = datetime.now().isoformat(timespec="seconds")

    created: list[dict[str, object]] = []
    for _ in range(count):
        part1 = "".join(secrets.choice(_ALPHABET) for _ in range(4))
        part2 = "".join(secrets.choice(_ALPHABET) for _ in range(4))
        code = f"{clean_prefix}-{tag}-{part1}-{part2}"
        conn.execute(
            """
            INSERT INTO activation_codes
            (code, plan_name_zh, plan_name_en, add_days, month_limit, today_limit, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            (code, pzh, pen, add_days, month_limit, today_limit, now),
        )
        created.append(
            {
                "code": code,
                "plan_name_zh": pzh,
                "add_days": add_days,
                "month_limit": month_limit,
            }
        )
    return created
