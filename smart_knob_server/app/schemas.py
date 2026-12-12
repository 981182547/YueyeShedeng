from __future__ import annotations

from typing import Any, Literal
from pydantic import BaseModel, Field


class BindDeviceRequest(BaseModel):
    device_id: str = Field(..., min_length=2, max_length=64)
    alias: str = Field(default="Aurora-Knob", max_length=64)
    has_camp_module: bool | None = None


class UpdateModulesRequest(BaseModel):
    has_camp_module: bool


class UpdateAiConfigRequest(BaseModel):
    enabled: bool = True
    role_id: Literal["copilot", "assistant", "pro", "humor"] = "copilot"
    tone_id: str = "zh_male_steady"
    memory_enabled: bool = True


class QuotaResponse(BaseModel):
    device_id: str
    alias: str
    plan_name_zh: str
    plan_name_en: str
    expire_date: str
    expired: bool
    today_used: int
    today_limit: int
    month_used: int
    month_limit: int
    ai_enabled: bool
    role_id: str
    tone_id: str
    memory_enabled: bool
    memory_zh: str
    memory_en: str
    has_camp_module: bool


class RedeemRequest(BaseModel):
    code: str = Field(..., min_length=4, max_length=64)


class RedeemResponse(BaseModel):
    ok: bool
    message: str
    quota: QuotaResponse


class VoiceChatRequest(BaseModel):
    device_id: str = Field(..., min_length=2, max_length=64)
    text: str = Field(..., min_length=1, max_length=500)
    context: dict[str, Any] = Field(default_factory=dict)


class VoiceAction(BaseModel):
    type: str
    groups: int | None = None
    act: int | None = None
    duty: int | None = None
    on: bool | None = None


class TtsRequest(BaseModel):
    device_id: str = Field(..., min_length=2, max_length=64)
    tone_id: str | None = None
    text: str | None = Field(default=None, min_length=1, max_length=500)
    language: str = Field(default="zh", pattern="^(zh|en)$")


class TtsResponse(BaseModel):
    audio_url: str
    tone_id: str
    voice: str
    model: str
    cached: bool = False


class VoiceChatResponse(BaseModel):
    reply: str
    actions: list[VoiceAction] = Field(default_factory=list)
    mode: str  # "llm" or "local_fallback"
    today_used: int
    today_limit: int
    month_used: int
    month_limit: int
    memory_zh: str = ""
    memory_en: str = ""


class OtaLatestResponse(BaseModel):
    board: str
    current: str
    version: str
    has_update: bool
    url: str
    sha256: str = ""
    force: bool = False
    notes_zh: str = ""
    notes_en: str = ""


class AdminGenerateCodesRequest(BaseModel):
    count: int = Field(default=5, ge=1, le=200)
    plan_type: str = Field(default="annual", pattern="^(monthly|annual)$")
    prefix: str = Field(default="AURORA", max_length=12)


class AdminPublishOtaRequest(BaseModel):
    board: str = Field(..., pattern="^(knob|front|rear)$")
    version: str = Field(..., min_length=3, max_length=32)
    url: str = Field(..., min_length=1, max_length=256)
    sha256: str = ""
    force: bool = False
    notes_zh: str = ""
    notes_en: str = ""
