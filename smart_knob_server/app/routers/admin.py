from __future__ import annotations

from datetime import datetime
from fastapi import APIRouter, Depends, Header, HTTPException

from ..config import settings
from ..database import get_conn
from ..schemas import AdminGenerateCodesRequest, AdminPublishOtaRequest
from ..services.quota import generate_activation_codes, row_to_quota

router = APIRouter(prefix="/api/v1/admin", tags=["Admin"])


def require_admin(x_admin_key: str = Header(default="")) -> None:
    if x_admin_key != settings.admin_secret:
        raise HTTPException(status_code=401, detail="无效的管理员密钥 (X-Admin-Key)")


@router.post("/codes/generate", dependencies=[Depends(require_admin)])
def admin_generate_codes(req: AdminGenerateCodesRequest) -> dict[str, object]:
    with get_conn() as conn:
        items = generate_activation_codes(
            conn, req.count, req.plan_type, req.prefix
        )
    return {"count": len(items), "codes": items}


@router.get("/devices", dependencies=[Depends(require_admin)])
def admin_list_devices() -> dict[str, object]:
    with get_conn() as conn:
        rows = conn.execute(
            "SELECT * FROM devices ORDER BY updated_at DESC LIMIT 200"
        ).fetchall()
    return {
        "count": len(rows),
        "devices": [row_to_quota(r).model_dump() for r in rows],
    }


@router.post("/ota/publish", dependencies=[Depends(require_admin)])
def admin_publish_ota(req: AdminPublishOtaRequest) -> dict[str, object]:
    now = datetime.now().isoformat(timespec="seconds")
    with get_conn() as conn:
        conn.execute(
            """
            INSERT INTO ota_releases
            (board, version, url, sha256, force, notes_zh, notes_en, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                req.board,
                req.version,
                req.url,
                req.sha256,
                1 if req.force else 0,
                req.notes_zh,
                req.notes_en,
                now,
            ),
        )
    return {"ok": True, "board": req.board, "version": req.version}
