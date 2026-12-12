from __future__ import annotations

import asyncio
import logging
import time
from collections import OrderedDict
from urllib.parse import urlsplit

import httpx
from fastapi import HTTPException

from ..config import settings
from ..schemas import TtsResponse
from .http_client import http_client

logger = logging.getLogger(__name__)

# Stable app tone IDs map to voices in the selected Bailian TTS model.
VOICES = {
    "zh_male_steady": {"voice": "xunanchuan_v3.1", "name_zh": "磁性男声 · 许南川", "name_en": "Male · Xunanchuan"},
    "zh_female_clear": {"voice": "longanhuan_v3.1", "name_zh": "活力女声 · 龙安欢", "name_en": "Lively Female · Anhuan"},
    "zh_female_radio": {"voice": "longanfengyue_v3.1", "name_zh": "女声播报 · 龙安风悦", "name_en": "Broadcast · Fengyue"},
    "en_female_dora": {"voice": "loongbella_v3.1", "name_zh": "英语女声 · Bella", "name_en": "English · Bella"},
}
PREVIEW_ZH = "你好，我是你的越野领航员。顶灯白光已打开，当前电瓶十二点六伏，祝你旅途平安。"
PREVIEW_EN = "Hello, I am your off-road copilot. Roof lights are on. Battery voltage is twelve point six volts. Have a safe trip."
_cache: OrderedDict[tuple, tuple[float, TtsResponse]] = OrderedDict()


def endpoint() -> str:
    if settings.tts_url:
        return settings.tts_url
    base = urlsplit(settings.llm_base_url)
    return f"{base.scheme}://{base.netloc}/api/v1/services/audio/tts/SpeechSynthesizer"


async def synthesize(text: str | None, tone_id: str, language: str) -> TtsResponse:
    if tone_id not in VOICES:
        raise HTTPException(422, "不支持的音色，请重新选择")
    if not settings.tts_api_key:
        raise HTTPException(503, "尚未配置百炼语音合成密钥")
    text = text.strip() if text is not None else (PREVIEW_EN if language == "en" or tone_id == "en_female_dora" else PREVIEW_ZH)
    if not text:
        raise HTTPException(422, "合成文本不能为空")
    voice = VOICES[tone_id]["voice"]
    key = (endpoint(), settings.tts_model, voice, text, language)
    cached = _cache.get(key)
    if cached and cached[0] > time.monotonic():
        _cache.move_to_end(key)
        return cached[1].model_copy(update={"cached": True})

    payload = {"model": settings.tts_model, "input": {
        "text": text, "voice": voice, "format": "mp3", "sample_rate": 24000,
    }}
    try:
        async with http_client(timeout=settings.tts_timeout_sec) as client:
            response = await asyncio.wait_for(client.post(
                endpoint(), json=payload,
                headers={"Authorization": f"Bearer {settings.tts_api_key}"},
                timeout=settings.tts_timeout_sec,
            ), timeout=settings.tts_timeout_sec)
            response.raise_for_status()
            result = response.json()
        audio_url = result.get("output", {}).get("audio", {}).get("url", "")
        # Bailian OSS links may be returned as HTTP; OSS also serves the same signed URL over TLS.
        audio_parts = urlsplit(audio_url)
        if audio_parts.scheme == "http" and (audio_parts.hostname or "").endswith(".aliyuncs.com"):
            audio_url = "https:" + audio_url[5:]
        if urlsplit(audio_url).scheme != "https" or not urlsplit(audio_url).netloc:
            raise ValueError("Missing HTTPS audio URL")
    except (httpx.TimeoutException, TimeoutError):
        raise HTTPException(504, "语音合成超时，请稍后重试") from None
    except (httpx.HTTPError, ValueError, TypeError, AttributeError) as error:
        status = error.response.status_code if isinstance(error, httpx.HTTPStatusError) else None
        logger.warning("TTS failed: %s, status=%s", type(error).__name__, status)
        raise HTTPException(502, "百炼语音合成失败，请检查语音模型权限、密钥与音色配置") from None

    audio = TtsResponse(audio_url=audio_url, tone_id=tone_id, voice=voice, model=settings.tts_model)
    _cache[key] = (time.monotonic() + 12 * 3600, audio)
    _cache.move_to_end(key)
    while len(_cache) > 128:
        _cache.popitem(last=False)
    return audio
