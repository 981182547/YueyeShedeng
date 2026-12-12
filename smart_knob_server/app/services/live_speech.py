"""Low-latency Bailian audio for OJoy. Only completed ASR tasks can issue commands."""
from __future__ import annotations

import asyncio
import json
import logging
import time
import uuid
from contextlib import asynccontextmanager, suppress
from urllib.parse import urlsplit

from .tts import VOICES
from .hardware_audio import SAFE_ASR_CODES
from ..config import settings

logger = logging.getLogger(__name__)
_cooldown: dict[str, float] = {}


def endpoint(kind: str) -> str:
    if not settings.hardware_stream or time.monotonic() < _cooldown.get(kind, 0):
        return ""
    if kind == "asr":
        if settings.asr_url or settings.asr_model != "qwen-audio-3.1-asr-flash" or not settings.asr_api_key:
            return ""
    elif settings.tts_url or settings.tts_model != "qwen-audio-3.1-tts-flash" or not settings.tts_api_key:
        return ""
    if not settings.beijing_workspace:
        return ""
    return f"wss://{urlsplit(settings.llm_base_url).hostname}/api-ws/v1/inference"


class ProviderError(Exception):
    def __init__(self, code):
        self.code = code if code in SAFE_ASR_CODES else "other"


def failure(kind, error, *, fallback=True):
    _cooldown[kind] = time.monotonic() + 60
    logger.warning("Voice stream unavailable kind=%s type=%s code=%s fallback=%s",
                   kind, type(error).__name__, getattr(error, "code", "-") if isinstance(error, ProviderError) else "-",
                   fallback)


def command(task_id, action, **payload):
    return json.dumps({"header": {"action": action, "streaming": "duplex", "task_id": task_id},
                       "payload": {"input": {}, **payload}}, ensure_ascii=False)


def event(raw, task_id):
    msg = json.loads(raw)
    header = msg["header"]
    if header.get("task_id") != task_id:
        raise ValueError("Unexpected audio task")
    name = header["event"]
    if name == "task-failed":
        raise ProviderError(header.get("error_code"))
    return name, msg.get("payload", {})


@asynccontextmanager
async def channel(url, key, kind, model, **params):
    # uvicorn[standard] already provides websockets. Keep older installations
    # on the HTTP path if the optional transport cannot be loaded.
    try:
        from websockets.asyncio.client import connect
        headers = "additional_headers"
    except ImportError:
        from websockets.legacy.client import connect
        headers = "extra_headers"
    task_id = uuid.uuid4().hex
    async with connect(url, **{headers: {"Authorization": "Bearer " + key}},
                       open_timeout=2, close_timeout=0.25, max_size=1048576, compression=None) as ws:
        await ws.send(command(task_id, "run-task", task_group="audio", task=kind, model=model,
                              function="recognition" if kind == "asr" else "SpeechSynthesizer",
                              parameters={"format": "pcm", "sample_rate": 16000, **params}))
        if event(await asyncio.wait_for(ws.recv(), 2), task_id)[0] != "task-started":
            raise ValueError("Missing task-started")
        yield ws, task_id


class LiveRecognition:
    """One bounded turn. Never block the board receive loop on provider I/O."""
    def __init__(self, url):
        self.url = url
        self.audio = asyncio.Queue(maxsize=512)
        self.task = asyncio.create_task(self._recognize())
        self.overflow = False

    def feed(self, pcm):
        if not self.task.done():
            try:
                self.audio.put_nowait(pcm)
            except asyncio.QueueFull:
                self.overflow = True
                self.task.cancel()

    async def cancel(self):
        self.task.cancel()
        with suppress(asyncio.CancelledError, Exception):
            await self.task

    async def _upload(self, ws, task_id):
        pending = bytearray()
        while (packet := await self.audio.get()) is not None:
            pending.extend(packet)
            if len(pending) >= 2880:
                await ws.send(bytes(pending))
                pending.clear()
        if pending:
            await ws.send(bytes(pending))
        await ws.send(command(task_id, "finish-task"))

    async def _recognize(self):
        try:
            async with asyncio.timeout(22), channel(self.url, settings.asr_api_key, "asr",
                    "qwen-audio-3.1-asr-flash-message", intermediate_result_enabled=False) as (ws, task_id):
                upload = asyncio.create_task(self._upload(ws, task_id))
                sentences = {}
                try:
                    while True:
                        name, payload = event(await ws.recv(), task_id)
                        if name == "task-finished":
                            if not upload.done():
                                raise ValueError("Early ASR termination")
                            await upload
                            return "".join(sentences[i] for i in sorted(sentences)).strip()[:500]
                        if name == "result-generated":
                            item = payload["output"]["sentence"]
                            if item.get("sentence_end") is True and not item.get("heartbeat"):
                                sentences[int(item["sentence_id"])] = item["text"]
                finally:
                    upload.cancel()
                    with suppress(asyncio.CancelledError, Exception):
                        await upload
        except Exception as error:
            failure("asr", error)
            return None

    async def finish(self):
        if self.overflow or self.task.cancelled() or self.audio.full():
            await self.cancel()
            return None
        self.feed(None)
        try:
            return await asyncio.wait_for(self.task, min(2.5, settings.asr_timeout_sec))
        except TimeoutError as error:
            failure("asr", error)
            return None


async def speech(url, text, tone):
    """Yield PCM while it arrives. Do not replay a partial answer on failure."""
    async with channel(url, settings.tts_api_key, "tts", settings.tts_model,
                       voice=VOICES[tone]["voice"], text_type="PlainText",
                       volume=50, rate=1, pitch=1, enable_ssml=False) as (ws, task_id):
        await ws.send(command(task_id, "continue-task", input={"text": text}))
        await ws.send(command(task_id, "finish-task"))
        received = 0
        while True:
            data = await asyncio.wait_for(ws.recv(), 4)
            if isinstance(data, bytes):
                received += len(data)
                if received > 32000 * 120 or len(data) % 2:
                    raise ValueError("Invalid PCM stream")
                if data:
                    yield data
            elif event(data, task_id)[0] == "task-finished":
                if not received:
                    raise ValueError("Empty PCM stream")
                return
