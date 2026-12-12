from __future__ import annotations

from contextlib import asynccontextmanager
from pathlib import Path
import secrets
import logging
from typing import AsyncIterator

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from fastapi.responses import JSONResponse

from .config import settings
from .database import init_db
from .routers import admin, devices, ota, voice, hardware_voice, activation
from .services.identity import principal
from .services.hardware_audio import audio_decoder_available
from .services.http_client import server_http_pool


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    # Only our bounded diagnostics: HTTP client INFO can contain signed audio URLs.
    diagnostics = logging.getLogger("app")
    if not diagnostics.handlers:
        handler = logging.StreamHandler()
        handler.setFormatter(logging.Formatter("%(levelname)s: %(message)s"))
        diagnostics.addHandler(handler)
    diagnostics.setLevel(logging.INFO)
    diagnostics.propagate = False
    init_db()
    audio_decoder_available()
    async with server_http_pool():
        yield


app = FastAPI(
    title="SPOTLIGHT 2.0 Cloud API",
    description="车载智能语音旋钮 2.0（射灯 + 露营机构选配）FastAPI 后端：多轮记忆 AI 对话、套餐卡密与 OTA 管理",
    version="2.3.4",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(devices.router)


@app.middleware("http")
async def test_access_control(request, call_next):
    path = request.url.path
    public = {"/health", "/api/v1/activation/device/challenge", "/api/v1/activation/device/complete",
              "/api/v1/activation/app/challenge", "/api/v1/activation/app/complete"}
    if request.method == "OPTIONS" or path in public:
        return await call_next(request)
    auth = request.headers.get("authorization", "")
    token = auth.removeprefix("Bearer ") if auth.startswith("Bearer ") else ""
    if path.startswith("/api/v1/admin/") and settings.admin_secret not in {"", "aurora-admin-2026", "change-me-in-production"}:
        if secrets.compare_digest(request.headers.get("x-admin-key", "").encode(), settings.admin_secret.encode()):
            return await call_next(request)
    if settings.enable_test_access and (not settings.api_access_token or secrets.compare_digest(token.encode(), settings.api_access_token.encode())):
        return await call_next(request)
    device_id = principal(token)
    if not device_id:
        return JSONResponse({"detail": "请连接设备完成自动绑定验证"}, status_code=401)
    allowed = path in {"/api/v1/voice/voices", "/api/v1/ota/latest"}
    if path.startswith(f"/api/v1/devices/{device_id}/"):
        allowed = path.rsplit("/", 1)[-1] in {"quota", "ai-config", "modules", "memory", "redeem"}
    if path in {"/api/v1/devices/bind", "/api/v1/voice/tts", "/api/v1/voice/chat"}:
        try:
            allowed = (await request.json()).get("device_id") == device_id
        except (ValueError, AttributeError):
            allowed = False
    if not allowed:
        return JSONResponse({"detail": "无权访问其他设备或管理接口"}, status_code=403)
    return await call_next(request)

app.include_router(voice.router)
app.include_router(hardware_voice.router)
app.include_router(ota.router)
app.include_router(admin.router)
app.include_router(activation.router)

fw_dir = Path(settings.firmware_dir)
fw_dir.mkdir(parents=True, exist_ok=True)
app.mount("/firmware", StaticFiles(directory=str(fw_dir)), name="firmware")


@app.get("/health", tags=["System"])
def health() -> dict[str, object]:
    return {
        "status": "ok",
        "version": app.version,
        "llm_mode": "llm" if settings.llm_enabled else "local_fallback",
        "llm_model": settings.llm_model if settings.llm_enabled else None,
        "requires_token": not settings.enable_test_access or bool(settings.api_access_token),
        "activation_version": 1,
        "hardware_audio_ready": audio_decoder_available(),
        "asr_model": settings.asr_model,
        "hardware_llm_model": settings.voice_model if settings.llm_enabled else None,
        "hardware_stream_enabled": settings.hardware_stream and settings.beijing_workspace,
    }
