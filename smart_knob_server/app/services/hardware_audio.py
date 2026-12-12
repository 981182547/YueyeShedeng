"""Bounded PCM16 ASR and MP3 decoding. PyAV wheels include the audio codecs."""
from __future__ import annotations

import base64
import asyncio
import io
import importlib
import logging
import sys
import time
import wave
from array import array
from collections import OrderedDict
from urllib.parse import urlsplit

import httpx
from fastapi import HTTPException

from ..config import settings
from .http_client import http_client

logger = logging.getLogger(__name__)
PCM_CACHE_TTL_SEC = 600
PCM_CACHE_MAX_BYTES = 16 * 1024 * 1024
PCM_CACHE_MAX_ENTRIES = 128
_pcm_cache: OrderedDict[str, tuple[float, tuple[bytes, ...], int]] = OrderedDict()
_pcm_cache_bytes = 0

SAFE_ASR_CODES = frozenset({"Arrearage", "ArrearageError", "InsufficientBalance", "insufficient_quota",
    "InvalidApiKey", "AccessDenied", "Unauthorized", "InvalidParameter", "InvalidParameterValue",
    "InvalidInput", "invalid_request_error", "invalid_parameter_error", "BadRequest", "ModelNotFound",
    "model_not_found", "UnsupportedModel", "ModelNotSupported", "DataInspectionFailed", "Throttling"})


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
    if sys.byteorder != "little":
        samples.byteswap()
    if not samples:
        return 0
    mean = sum(samples) / len(samples)
    return int((sum((x - mean) ** 2 for x in samples) / len(samples)) ** 0.5)


class AsrError(HTTPException):
    """Only server-owned diagnostics may reach the device or logs."""

    def __init__(self, status: int, code: str, message: str):
        super().__init__(status, message)
        self.code = code
        self.provider_code = "none"
        self.reason = code


def asr_request(audio_uri: str) -> tuple[str, dict, str]:
    model = settings.asr_model
    # Realtime and filetrans require different protocols, not chat/completions.
    if model.startswith("qwen3-asr-flash") and not any(k in model for k in ("realtime", "filetrans")):
        protocol = "openai"
        payload = {"model": model, "messages": [{"role": "user", "content": [
            {"type": "input_audio", "input_audio": {"data": audio_uri}}
        ]}], "stream": False, "asr_options": {"enable_itn": True}}
        url = settings.llm_base_url.rstrip("/") + "/chat/completions"
    elif model.startswith(("qwen-audio-3.0-asr-flash", "qwen-audio-3.1-asr-flash")) and not any(
        k in model for k in ("filetrans", "streaming", "message")
    ):
        protocol = "dashscope"
        payload = {"model": model, "input": {"messages": [{"role": "user", "content": [
            {"type": "input_audio", "input_audio": {"data": audio_uri}}
        ]}]}, "parameters": {"format": "wav", "sample_rate": "16000"}}
        base = urlsplit(settings.llm_base_url)
        url = f"{base.scheme}://{base.netloc}/api/v1/services/aigc/multimodal-generation/generation"
    else:
        raise AsrError(503, "asr_model_incompatible", "ASR模型与短录音接口不兼容，请配置非实时Flash识别模型")
    return settings.asr_url or url, payload, protocol


def asr_failure(response: httpx.Response) -> AsrError:
    # Never log provider messages: they may echo credentials, URLs or audio data.
    error = {}
    try:
        body = response.json()
        error = body.get("error", body)
        code = error.get("code", "") if isinstance(error, dict) else ""
    except (ValueError, AttributeError):
        code = ""
    if not isinstance(code, str):
        code = ""
    def failure(status: int, category: str, message: str) -> AsrError:
        result = AsrError(status, category, message)
        result.provider_code = code if code in SAFE_ASR_CODES else "other"
        # Inspect only to assign fixed categories; never retain or print the text.
        detail = error.get("message", "") if isinstance(error, dict) else ""
        detail = detail.lower() if isinstance(detail, str) else ""
        result.reason = next((reason for token, reason in (
            ("decode", "audio_decode"), ("format", "audio_format"), ("sample_rate", "audio_sample_rate"),
            ("model", "model_compatibility"), ("parameter", "request_parameter")
        ) if category == "asr_request" and token in detail), category)
        return result
    if code in {"Arrearage", "ArrearageError", "InsufficientBalance", "insufficient_quota"}:
        return failure(503, "asr_billing", "语音识别服务欠费或额度不足，请管理员检查百炼账单与模型额度")
    if response.status_code in {401, 403} or code in {"InvalidApiKey", "AccessDenied", "Unauthorized"}:
        return failure(503, "asr_access", "语音识别未授权，请管理员检查ASR密钥、地域和模型权限")
    if response.status_code == 429:
        return failure(503, "asr_rate_limit", "语音识别服务繁忙，请稍后重试")
    if response.status_code in {400, 404, 422}:
        return failure(502, "asr_request", "语音识别请求不兼容，请管理员检查ASR模型、接口和WAV音频格式")
    return failure(502, "asr_upstream", "语音识别服务暂时不可用，请稍后重试")


async def recognize(pcm: bytes) -> str:
    if not 3200 <= len(pcm) <= 16000 * 2 * 15 or len(pcm) % 2:
        raise HTTPException(422, "录音长度应为0.1到15秒")
    if pcm.startswith((b"RIFF", b"OggS", b"ID3")):
        raise AsrError(422, "asr_audio_format", "设备应上传16kHz单声道PCM16原始音频，不能重复封装音频文件")
    if not settings.asr_api_key:
        raise AsrError(503, "asr_not_configured", "尚未配置语音识别密钥")
    out = io.BytesIO()
    with wave.open(out, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(16000)
        wav.writeframes(pcm)
    url, payload, protocol = asr_request("data:audio/wav;base64," + base64.b64encode(out.getvalue()).decode())
    started = time.monotonic()
    try:
        async with http_client(timeout=settings.asr_timeout_sec) as client:
            response = await asyncio.wait_for(client.post(url, json=payload,
                headers={"Authorization": "Bearer " + settings.asr_api_key, "X-DashScope-SSE": "disable"},
                timeout=settings.asr_timeout_sec),
                timeout=settings.asr_timeout_sec)
            if not response.is_success:
                failure = asr_failure(response)
                logger.warning("ASR failed: code=%s provider_code=%s reason=%s status=%s protocol=%s elapsed_ms=%d pcm_bytes=%d",
                    failure.code, failure.provider_code, failure.reason, response.status_code, protocol,
                    (time.monotonic() - started) * 1000, len(pcm))
                raise failure
            body = response.json()
            text = body["choices"][0]["message"]["content"] if protocol == "openai" else body["output"]["text"]
        if not isinstance(text, str):
            raise ValueError("Invalid ASR result")
        logger.info("ASR completed: protocol=%s elapsed_ms=%d pcm_bytes=%d text_chars=%d",
            protocol, (time.monotonic() - started) * 1000, len(pcm), len(text))
        return text.strip()[:500]
    except (httpx.TimeoutException, TimeoutError):
        logger.warning("ASR failed: code=asr_timeout protocol=%s elapsed_ms=%d", protocol, (time.monotonic() - started) * 1000)
        raise AsrError(504, "asr_timeout", "语音识别超时，请检查服务器网络后重试") from None
    except (httpx.HTTPError, KeyError, ValueError, IndexError, TypeError) as error:
        status = error.response.status_code if isinstance(error, httpx.HTTPStatusError) else None
        code = "asr_network" if isinstance(error, httpx.HTTPError) else "asr_response"
        logger.warning("ASR failed: code=%s type=%s status=%s protocol=%s elapsed_ms=%d",
            code, type(error).__name__, status, protocol, (time.monotonic() - started) * 1000)
        raise AsrError(502, code, "语音识别网络或响应异常，请稍后重试") from None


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
    if not pcm:
        raise ValueError("TTS audio is empty")
    return [bytes(pcm[i:i+640]) for i in range(0,len(pcm),640)]


async def download_reply(url: str) -> list[bytes]:
    global _pcm_cache_bytes
    now = time.monotonic()
    for key, (expires, _, size) in list(_pcm_cache.items()):
        if expires <= now:
            _pcm_cache.pop(key)
            _pcm_cache_bytes -= size
    cached = _pcm_cache.get(url)
    if cached:
        _pcm_cache.move_to_end(url)
        return list(cached[1])
    async with http_client(timeout=30) as client:
        async with client.stream("GET", url, timeout=30, follow_redirects=True) as response:
            response.raise_for_status()
            audio = bytearray()
            async for chunk in response.aiter_bytes():
                audio.extend(chunk)
                if len(audio) > 8 * 1024 * 1024:
                    raise ValueError("TTS audio too large")
    packets = await asyncio.to_thread(encode_reply, bytes(audio))
    size = sum(map(len, packets))
    if 0 < size <= PCM_CACHE_MAX_BYTES:
        previous = _pcm_cache.pop(url, None)
        if previous:
            _pcm_cache_bytes -= previous[2]
        while _pcm_cache and (len(_pcm_cache) >= PCM_CACHE_MAX_ENTRIES or _pcm_cache_bytes + size > PCM_CACHE_MAX_BYTES):
            _, (_, _, removed) = _pcm_cache.popitem(last=False)
            _pcm_cache_bytes -= removed
        _pcm_cache[url] = (time.monotonic() + PCM_CACHE_TTL_SEC, tuple(packets), size)
        _pcm_cache_bytes += size
    return packets
