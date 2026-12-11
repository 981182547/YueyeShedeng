"""Bounded PCM16 ASR and MP3 decoding. PyAV wheels include the audio codecs."""
from __future__ import annotations

import base64
import io
import importlib
import logging
import wave
from array import array

import httpx
from fastapi import HTTPException

from ..config import settings

logger = logging.getLogger(__name__)


def require_audio_decoder():
    try:
        return importlib.import_module("av")
    except ImportError as error:
        logger.warning("Hardware audio dependency unavailable: type=%s module=%s",
                       type(error).__name__, getattr(error, "name", "av"))
        raise HTTPException(503, "服务器音频组件 av 未安装或无法加载，请在项目Python环境安装依赖并重启") from None


def audio_decoder_available() -> bool:
    try:
        require_audio_decoder()
        return True
    except HTTPException:
        return False


def rms(pcm: bytes) -> int:
    samples = array("h", pcm)
    if not samples:
        return 0
    mean = sum(samples) / len(samples)
    return int((sum((x - mean) ** 2 for x in samples) / len(samples)) ** 0.5)


async def recognize(pcm: bytes) -> str:
    if not 3200 <= len(pcm) <= 16000 * 2 * 15:
        raise HTTPException(422, "录音长度应为0.1到15秒")
    out = io.BytesIO()
    with wave.open(out, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(16000)
        wav.writeframes(pcm)
    payload = {
        "model": settings.asr_model,
        "messages": [{"role": "user", "content": [{"type": "input_audio", "input_audio": {
            "data": "data:audio/wav;base64," + base64.b64encode(out.getvalue()).decode(),
        }}]}],
        "stream": False,
        "asr_options": {"enable_itn": True},
    }
    try:
        async with httpx.AsyncClient(timeout=60) as client:
            response = await client.post(settings.llm_base_url.rstrip("/") + "/chat/completions",
                json=payload, headers={"Authorization": "Bearer " + settings.llm_api_key})
            response.raise_for_status()
            text = response.json()["choices"][0]["message"]["content"]
        if not isinstance(text, str):
            raise ValueError("Invalid ASR result")
        return text.strip()[:500]
    except (httpx.HTTPError, KeyError, ValueError, IndexError, TypeError) as error:
        status = error.response.status_code if isinstance(error, httpx.HTTPStatusError) else None
        logger.warning("ASR failed: %s status=%s", type(error).__name__, status)
        raise HTTPException(502, "百炼语音识别失败，请检查ASR模型权限和密钥") from None


def encode_reply(mp3: bytes) -> list[bytes]:
    av = require_audio_decoder()
    if len(mp3) > 8 * 1024 * 1024:
        raise ValueError("TTS audio too large")
    resampler = av.AudioResampler(format="s16", layout="mono", rate=16000)
    pcm = bytearray()
    duration = 0
    with av.open(io.BytesIO(mp3)) as source:
        for decoded in source.decode(audio=0):
            for frame in resampler.resample(decoded):
                duration += frame.samples
                if duration > 16000 * 120:
                    raise ValueError("TTS duration exceeds limit")
                pcm.extend(bytes(frame.planes[0])[:frame.samples * 2])
        for frame in resampler.resample(None):
            pcm.extend(bytes(frame.planes[0])[:frame.samples * 2])
    return [bytes(pcm[i:i+640]) for i in range(0,len(pcm),640)]


async def download_reply(url: str) -> list[bytes]:
    async with httpx.AsyncClient(timeout=30, follow_redirects=True) as client:
        async with client.stream("GET", url) as response:
            response.raise_for_status()
            audio = bytearray()
            async for chunk in response.aiter_bytes():
                audio.extend(chunk)
                if len(audio) > 8 * 1024 * 1024:
                    raise ValueError("TTS audio too large")
    import asyncio
    return await asyncio.to_thread(encode_reply, bytes(audio))
