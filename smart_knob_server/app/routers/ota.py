from __future__ import annotations

from fastapi import APIRouter, Query

from ..database import get_conn
from ..schemas import OtaLatestResponse

router = APIRouter(prefix="/api/v1/ota", tags=["OTA"])


def _ver_tuple(v: str) -> tuple[int, ...]:
    nums: list[int] = []
    for part in v.lstrip("vV").split("."):
        digits = "".join(ch for ch in part if ch.isdigit())
        nums.append(int(digits) if digits else 0)
    return tuple(nums)


@router.get("/latest", response_model=OtaLatestResponse)
def get_latest_ota(
    current: str = Query(default="2.0.0"),
    board: str = Query(default="knob", pattern="^(knob|front|rear)$"),
) -> OtaLatestResponse:
    with get_conn() as conn:
        row = conn.execute(
            """
            SELECT * FROM ota_releases
            WHERE board = ?
            ORDER BY id DESC
            LIMIT 1
            """,
            (board,),
        ).fetchone()

    if row is None:
        return OtaLatestResponse(
            board=board,
            current=current,
            version=current,
            has_update=False,
            url="",
        )

    latest = row["version"]
    return OtaLatestResponse(
        board=board,
        current=current,
        version=latest,
        has_update=_ver_tuple(latest) > _ver_tuple(current),
        url=row["url"],
        sha256=row["sha256"],
        force=bool(row["force"]),
        notes_zh=row["notes_zh"],
        notes_en=row["notes_en"],
    )
