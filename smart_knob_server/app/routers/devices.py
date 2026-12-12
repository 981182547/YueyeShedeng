from __future__ import annotations

from datetime import datetime
from fastapi import APIRouter

from ..database import ensure_device, get_conn
from ..schemas import (
    BindDeviceRequest,
    QuotaResponse,
    RedeemRequest,
    RedeemResponse,
    UpdateAiConfigRequest,
    UpdateModulesRequest,
)
from ..services.memory import clear_device_memory
from ..services.quota import redeem_activation_code, row_to_quota

router = APIRouter(prefix="/api/v1/devices", tags=["Devices"])


@router.post("/bind", response_model=QuotaResponse)
def bind_device(req: BindDeviceRequest) -> QuotaResponse:
    with get_conn() as conn:
        row = ensure_device(
            conn,
            req.device_id,
            alias=req.alias,
            has_camp_module=req.has_camp_module,
        )
        return row_to_quota(row)


@router.get("/{device_id}/quota", response_model=QuotaResponse)
def get_quota(device_id: str) -> QuotaResponse:
    with get_conn() as conn:
        row = ensure_device(conn, device_id)
        return row_to_quota(row)


@router.put("/{device_id}/ai-config", response_model=QuotaResponse)
def update_ai_config(device_id: str, req: UpdateAiConfigRequest) -> QuotaResponse:
    now = datetime.now().isoformat(timespec="seconds")
    with get_conn() as conn:
        ensure_device(conn, device_id)
        # A role-only update must not reset the selected voice, or vice versa.
        changes = req.model_dump(exclude_unset=True)
        conn.execute(
            """
            UPDATE devices
            SET ai_enabled = COALESCE(?, ai_enabled),
                role_id = COALESCE(?, role_id),
                tone_id = COALESCE(?, tone_id),
                memory_enabled = COALESCE(?, memory_enabled),
                updated_at = ?
            WHERE device_id = ?
            """,
            (
                changes.get("enabled"),
                changes.get("role_id"),
                changes.get("tone_id"),
                changes.get("memory_enabled"),
                now,
                device_id,
            ),
        )
        row = conn.execute(
            "SELECT * FROM devices WHERE device_id = ?", (device_id,)
        ).fetchone()
        return row_to_quota(row)


@router.put("/{device_id}/modules", response_model=QuotaResponse)
def update_modules(device_id: str, req: UpdateModulesRequest) -> QuotaResponse:
    with get_conn() as conn:
        row = ensure_device(
            conn, device_id, has_camp_module=req.has_camp_module
        )
        return row_to_quota(row)


@router.post("/{device_id}/redeem", response_model=RedeemResponse)
def redeem_code(device_id: str, req: RedeemRequest) -> RedeemResponse:
    with get_conn() as conn:
        return redeem_activation_code(conn, device_id, req.code)


@router.delete("/{device_id}/memory")
def clear_memory(device_id: str) -> dict[str, object]:
    with get_conn() as conn:
        ensure_device(conn, device_id)
        clear_device_memory(conn, device_id)
    return {"ok": True, "device_id": device_id}
