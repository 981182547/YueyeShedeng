"""Per-unit factory identity; customer credentials are never derived from MAC alone."""
from __future__ import annotations

import hashlib
import hmac
import secrets
import time
from collections import OrderedDict
from threading import Lock

from fastapi import HTTPException

from ..database import get_conn

MAC = r"(?:[0-9a-f]{2}:){5}[0-9a-f]{2}"
CLIENT = r"[0-9a-f]{32}"
_attempts: OrderedDict[str, list[float]] = OrderedDict()
_lock = Lock()


def limited(ip: str) -> None:
    now = time.monotonic()
    with _lock:
        hits = [t for t in _attempts.pop(ip, []) if now - t < 60]
        _attempts[ip] = hits
        while len(_attempts) > 4096:
            _attempts.popitem(last=False)
        if len(hits) >= 30:
            raise HTTPException(429, "操作过于频繁，请稍后重试")
        hits.append(now)


def digest(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def sign(key: str, message: str) -> str:
    return hmac.new(bytes.fromhex(key), message.encode(), hashlib.sha256).hexdigest()


def message(purpose: str, device_id: str, identity: str, nonce: str, client_id: str = "") -> str:
    return f"spotlight-v1|{purpose}|{device_id}|{identity}|{nonce}|{client_id}"


def principal(token: str, *, hardware: bool = False) -> str | None:
    if not token:
        return None
    with get_conn() as conn:
        if hardware:
            row = conn.execute("SELECT device_id FROM device_identity WHERE device_token_hash=? AND disabled=0",
                               (digest(token),)).fetchone()
        else:
            row = conn.execute("SELECT s.device_id FROM app_sessions s JOIN device_identity d USING(device_id) "
                               "WHERE s.token_hash=? AND s.expires>? AND d.disabled=0 AND s.client_id=d.owner_id",
                               (digest(token), int(time.time()))).fetchone()
        return row[0] if row else None


def challenge(device_id: str, purpose: str, client_id: str = "") -> dict:
    now = int(time.time())
    with get_conn() as conn:
        conn.execute("BEGIN IMMEDIATE")
        conn.execute("DELETE FROM identity_challenges WHERE expires<=?", (now,))
        row = conn.execute("SELECT disabled, device_token_hash FROM device_identity WHERE device_id=?", (device_id,)).fetchone()
        if not row or row[0]:
            raise HTTPException(403, "设备未登记或已停用，请联系售后")
        if purpose == "bind" and not row[1]:
            raise HTTPException(409, "设备正在激活，请稍候")
        count = conn.execute("SELECT COUNT(*) FROM identity_challenges WHERE device_id=?", (device_id,)).fetchone()[0]
        if count >= 10:
            raise HTTPException(429, "请稍后重试激活")
        identity, nonce = secrets.token_hex(16), secrets.token_hex(32)
        conn.execute("INSERT INTO identity_challenges VALUES (?, ?, ?, ?, ?, ?)",
                     (identity, device_id, purpose, client_id, nonce, now + 120))
    return {"challenge_id": identity, "nonce": nonce, "device_id": device_id, "expires_in": 120}


def complete(identity: str, proof: str, purpose: str) -> dict:
    now = int(time.time())
    with get_conn() as conn:
        conn.execute("BEGIN IMMEDIATE")
        row = conn.execute("SELECT c.*, d.factory_key, d.disabled FROM identity_challenges c "
                           "JOIN device_identity d USING(device_id) WHERE c.id=?", (identity,)).fetchone()
        if not row or row["purpose"] != purpose or row["expires"] <= now or row["disabled"]:
            raise HTTPException(401, "验证已过期，请重试")
        expected = sign(row["factory_key"], message(purpose, row["device_id"], identity, row["nonce"], row["client_id"]))
        if not secrets.compare_digest(expected, proof):
            raise HTTPException(401, "设备身份验证失败")
        conn.execute("DELETE FROM identity_challenges WHERE id=?", (identity,))
        token = secrets.token_urlsafe(32)
        result = {"device_id": row["device_id"], "access_token": token}
        if purpose == "activate":
            conn.execute("UPDATE device_identity SET device_token_hash=? WHERE device_id=?", (digest(token), row["device_id"]))
        else:
            # Only the device can authorize a new client; replacement revokes all previous cloud sessions.
            conn.execute("DELETE FROM app_sessions WHERE device_id=?", (row["device_id"],))
            conn.execute("UPDATE device_identity SET owner_id=? WHERE device_id=?", (row["client_id"], row["device_id"]))
            conn.execute("INSERT INTO app_sessions VALUES (?, ?, ?, ?)",
                         (digest(token), row["device_id"], row["client_id"], now + 90 * 86400))
            result.update(expires_at=now + 90 * 86400,
                          ble_key=sign(row["factory_key"], f"owner|{row['client_id']}"),
                          receipt=sign(row["factory_key"], message("bound", row["device_id"], identity, row["nonce"], row["client_id"])))
    return result
