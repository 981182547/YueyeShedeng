from __future__ import annotations

from contextlib import asynccontextmanager
from pathlib import Path
from typing import AsyncIterator

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from .config import settings
from .database import init_db
from .routers import admin, devices, ota, voice


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    init_db()
    yield


app = FastAPI(
    title="SPOTLIGHT 2.0 Cloud API",
    description="车载智能语音旋钮 2.0（射灯 + 露营机构选配）FastAPI 后端：多轮记忆 AI 对话、套餐卡密与 OTA 管理",
    version="2.1.0",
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
app.include_router(voice.router)
app.include_router(ota.router)
app.include_router(admin.router)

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
    }
