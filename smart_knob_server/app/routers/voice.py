from __future__ import annotations

import logging

from fastapi import APIRouter

from ..database import ensure_device, get_conn
from ..schemas import VoiceChatRequest, VoiceChatResponse, TtsRequest, TtsResponse
from ..services.tts import VOICES, synthesize
from ..services.ai_agent import run_voice_agent
from ..services.memory import (
    append_turn,
    load_recent_messages,
    update_long_term_memory,
)
from ..services.quota import assert_quota_available, consume_one_quota

router = APIRouter(prefix="/api/v1/voice", tags=["AI Voice"])
logger = logging.getLogger(__name__)


@router.get("/voices")
def list_voices() -> dict:
    return {"voices": [{"id": key, **value} for key, value in VOICES.items()]}


@router.post("/tts", response_model=TtsResponse)
async def text_to_speech(req: TtsRequest) -> TtsResponse:
    with get_conn() as conn:
        device = ensure_device(conn, req.device_id)
        tone_id = req.tone_id or device["tone_id"]
    # A separate request lets light actions execute before audio synthesis finishes.
    return await synthesize(req.text, tone_id, req.language)


@router.post("/chat", response_model=VoiceChatResponse)
async def voice_chat(req: VoiceChatRequest) -> VoiceChatResponse:
    return await _voice_chat(req, hardware=False)


async def hardware_voice_chat(req: VoiceChatRequest) -> VoiceChatResponse:
    return await _voice_chat(req, hardware=True)


async def _voice_chat(req: VoiceChatRequest, *, hardware: bool) -> VoiceChatResponse:
    ctx_camp = req.context.get("has_camp_module")
    camp_flag = bool(ctx_camp) if isinstance(ctx_camp, bool) else None

    with get_conn() as conn:
        # A voice snapshot describes this turn. It must not rewrite the kit
        # selected through the device binding / modules endpoints.
        row = ensure_device(conn, req.device_id)
        assert_quota_available(row)
        history = load_recent_messages(conn, req.device_id)
        has_camp = bool(row["has_camp_module"]) and camp_flag is not False

        mem_zh = row["memory_zh"]
        mem_en = row["memory_en"]
        if row["memory_enabled"]:
            mem_zh, mem_en = update_long_term_memory(
                conn, req.device_id, mem_zh, mem_en, req.text
            )
            row = conn.execute(
                "SELECT * FROM devices WHERE device_id = ?", (req.device_id,)
            ).fetchone()

        reply, actions, mode = await run_voice_agent(
            conn=conn,
            device_row=row,
            history=history,
            user_text=req.text,
            has_camp_module=has_camp,
            context=req.context,
            hardware=hardware,
        )

        # An in-flight model call may have yielded to a different client.
        # Recheck and charge in a single short transaction, never past a limit.
        if not conn.in_transaction:
            conn.execute("BEGIN IMMEDIATE")
        current = ensure_device(conn, req.device_id)
        assert_quota_available(current)
        if current["memory_enabled"] and row["memory_enabled"]:
            append_turn(conn, req.device_id, req.text, reply)
        updated = consume_one_quota(conn, req.device_id)
        logger.info("Voice reply: source=%s role=%s route=%s chars=%d",
                    "dial" if hardware else "phone", row["role_id"], mode, len(reply))

        return VoiceChatResponse(
            reply=reply,
            actions=actions,
            mode=mode,
            today_used=updated["today_used"],
            today_limit=updated["today_limit"],
            month_used=updated["month_used"],
            month_limit=updated["month_limit"],
            memory_zh=updated["memory_zh"],
            memory_en=updated["memory_en"],
        )
