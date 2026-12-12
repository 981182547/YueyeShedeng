"""SPOTLIGHT hardware voice: bounded PCM16 audio, commands with device acknowledgements."""
from __future__ import annotations

import asyncio
import json
import logging
import re
import secrets
import time
import unicodedata
from collections import OrderedDict
from contextlib import aclosing, asynccontextmanager, suppress

import httpx

from fastapi import APIRouter, HTTPException, WebSocket, WebSocketDisconnect

from ..config import settings
from ..database import ensure_device, get_conn
from ..schemas import VoiceChatRequest
from ..services import live_speech
from ..services.hardware_audio import AsrError, audio_decoder_available, download_reply, recognize, rms, require_audio_decoder
from ..services.ai_agent import is_fast_light_command
from ..services.persona import persona
from ..services.tts import synthesize
from ..services.identity import principal
from .voice import hardware_voice_chat as voice_chat

router = APIRouter(tags=["Hardware Voice"])
logger = logging.getLogger(__name__)
_online: dict[str, 'Session'] = {}
RPC_TIMEOUT_SEC = 8
GOODBYE = persona("copilot").goodbye
_farewells: dict[tuple[str, str], list[bytes]] = {}
# Only short deterministic light confirmations and prompts. No chat audio.
_prompts: OrderedDict[tuple, tuple[bytes, ...]] = OrderedDict()


def is_exit_phrase(text: str) -> bool:
    # Match complete utterances only. "退出娱乐模式" is a light command.
    text = unicodedata.normalize("NFKC", text).strip().lower()
    text = re.sub(r"[\s,。.!、]+", "", text)
    return bool(re.fullmatch(
        r"(?:好了|好啦|谢谢你?|请你?|小北同学|小北)?(?:拜拜|拜拜啦|再见|回头见|下次聊|不聊了|先这样|"
        r"退出|结束|(?:退出|关闭|结束)(?:当前|这次)?(?:语音(?:模式|助手|对话)?|对话|聊天)|"
        r"bye|byebye|goodbye)(?:吧|了|啦|咯|谢谢)?", text))


def clear_dialog(device_id: str):
    with get_conn() as conn:
        conn.execute("DELETE FROM light_context WHERE device_id=? AND source='dial'", (device_id,))


class HardwareAckError(Exception):
    pass


class Session:
    def __init__(self, ws: WebSocket, device_id: str):
        self.ws, self.device_id = ws, device_id
        self.session_id = secrets.token_hex(12)
        self.send_lock = asyncio.Lock()
        self.rpc_id = 0
        self.pending: dict[int, asyncio.Future] = {}
        self.job: asyncio.Task | None = None
        self.pcm = bytearray()
        self.listening = False
        self.manual = False
        self.continuous = False
        self.last_goodbye = 0
        self.speech = False
        self.quiet_bytes = 0
        self.turn_id = 0
        self.stage = "prepare"
        self.live = None
        self.times = {}
        self.recorded_ms = 0
        self.path = "http"
        self.route = "-"
        self.output = "http"

    @asynccontextmanager
    async def phase(self, stage: str, message: str):
        self.stage = stage
        started = time.monotonic()
        # Fast steps should not queue a chain of BLE status updates ahead of
        # get_state/apply and tts.start. Firmware already shows recognition.
        if stage in {"asr", "llm", "tts"}:
            await self.send({"type": "processing", "stage": stage, "message": message})
        outcome = "ok"
        try:
            yield
        except BaseException:
            outcome = "failed"
            raise
        finally:
            self.times[stage] = int((time.monotonic() - started) * 1000)
            logger.info("Hardware voice stage: session=%s turn=%d stage=%s outcome=%s elapsed_ms=%d",
                self.session_id[:8], self.turn_id, stage, outcome, (time.monotonic() - started) * 1000)

    async def send(self, data):
        async with self.send_lock:
            await self.ws.send_json({"session_id": self.session_id, "turn": self.turn_id, **data})

    async def rpc(self, name: str, arguments: dict):
        self.rpc_id += 1
        identity = self.rpc_id
        future = asyncio.get_running_loop().create_future()
        self.pending[identity] = future
        try:
            await self.send({"type": name, "id": identity, **arguments})
            response = await asyncio.wait_for(future, RPC_TIMEOUT_SEC)
            if response.get("ok") is not True:
                raise HardwareAckError()
            return response.get("state", {})
        finally:
            self.pending.pop(identity, None)

    async def alert(self, message: str, *, code: str = "voice_error", stage: str | None = None):
        await self.send({"type": "alert", "status": "语音服务", "message": message, "emotion": "neutral",
                         "code": code, "stage": stage or self.stage})

    def failure(self, error: Exception) -> tuple[str, str]:
        if isinstance(error, AsrError):
            return error.code, error.detail
        if self.stage in {"device_state", "device_apply"}:
            if isinstance(error, TimeoutError):
                return "hardware_ack_timeout", "设备确认超时，尚未确认控灯结果，请检查硬件连接后重试"
            return "hardware_ack_rejected", "设备未确认操作，尚未确认控灯结果，请检查硬件状态"
        if isinstance(error, HTTPException):
            # Service HTTP errors contain fixed, user-facing messages only.
            return self.stage + "_failed", error.detail
        if isinstance(error, (TimeoutError, httpx.TimeoutException)):
            return self.stage + "_timeout", "语音服务等待超时，请稍后重试"
        messages = {"prepare": "服务器音频组件不可用，请管理员检查依赖",
                    "asr": "语音识别暂时不可用，请稍后重试",
                    "llm": "智能对话暂时不可用，请稍后重试",
                    "tts": "文字回复已完成，语音合成暂时不可用",
                    "audio": "文字回复已完成，语音下载或解码失败，请检查服务器网络及音频组件",
                    "playback": "语音播放中断，可在手机上查看文字回复"}
        return self.stage + "_failed", messages.get(self.stage, "语音处理失败，请稍后重试")

    async def farewell(self, turn: int):
        # No light RPC, model or conversation quota. Only fixed phrases for
        # the configured tone are cached. A new listen cancels playback.
        try:
            with get_conn() as conn:
                device = ensure_device(conn, self.device_id)
                tone = device["tone_id"]
                role = device["role_id"] if "role_id" in device.keys() else "copilot"
            english = tone == "en_female_dora"
            text = "Bye! I'm here if you need me." if english else persona(role).goodbye
            # Even an idle timeout before the first listen can use live TTS.
            source = self.voice_packets(text, tone, False, farewell=True)
            cached = _farewells.get((tone, text))
            saved = []
            async with asyncio.timeout(8), aclosing(source):
                packet = cached[0] if cached else await anext(source)
                await self.send({"type": "goodbye", "turn": turn, "state": "start"})
                await asyncio.sleep(0.08)
                index = 0
                while packet is not None:
                    async with self.send_lock:
                        await self.ws.send_bytes(packet)
                    if not cached:
                        saved.append(packet)
                    await asyncio.sleep(len(packet) / 32000)
                    index += 1
                    if cached:
                        packet = cached[index] if index < len(cached) else None
                    else:
                        packet = await anext(source, None)
            if saved and sum(map(len, saved)) <= 128000:
                _farewells[(tone, text)] = saved
            await self.send({"type": "goodbye", "turn": turn, "state": "stop"})
        except Exception as error:
            logger.warning("Goodbye skipped: %s", type(error).__name__)
            with suppress(Exception):
                await self.send({"type": "goodbye", "turn": turn, "state": "stop"})

    async def voice_packets(self, text, tone, cacheable, *, farewell=False):
        key = (settings.tts_model, tone, text)
        if cacheable and key in _prompts:
            _prompts.move_to_end(key)
            self.output = "cache"
            for packet in _prompts[key]:
                yield packet
            return
        url = live_speech.endpoint("tts") if self.continuous or farewell else ""
        if url:
            sent = False
            saved = bytearray()
            tail = bytearray()
            try:
                async with aclosing(live_speech.speech(url, text, tone)) as audio:
                    # A cold/blocked upstream must not add several serial
                    # connection timeouts before trying the original HTTP path.
                    async with asyncio.timeout(min(2.5, settings.tts_timeout_sec)):
                        chunk = await anext(audio)
                    while chunk is not None:
                        if cacheable and len(saved) + len(chunk) <= 128000:
                            saved.extend(chunk)
                        else:
                            cacheable = False
                        tail.extend(chunk)
                        complete = len(tail) // 640 * 640
                        for offset in range(0, complete, 640):
                            sent = True
                            self.output = "stream"
                            yield bytes(tail[offset:offset+640])
                        del tail[:complete]
                        chunk = await anext(audio, None)
                if tail:
                    self.output = "stream"
                    yield bytes(tail)
                if cacheable and saved:
                    _prompts[key] = tuple(bytes(saved[i:i+640]) for i in range(0, len(saved), 640))
                    while len(_prompts) > 64:
                        _prompts.popitem(last=False)
                return
            except Exception as error:
                live_speech.failure("tts", error, fallback=not sent)
                if sent:
                    raise
        language = "en" if farewell and tone == "en_female_dora" else "zh"
        speech = await synthesize(text, tone, language)
        self.stage = "audio"
        packets = await download_reply(speech.audio_url)
        for packet in packets:
            yield packet

    async def play(self, result, tone, started):
        cacheable = getattr(result, "mode", "") in ("local_fast", "local_status") and len(result.reply) <= 48
        async with aclosing(self.voice_packets(result.reply[:500], tone, cacheable)) as packets:
            async with self.phase("tts", "正在生成语音回复"):
                packet = await anext(packets)
            self.stage = "playback"
            await self.send({"type": "processing", "stage": "playback", "message": "正在播放语音回复"})
            await self.send({"type": "tts", "state": "start"})
            # The dial handles JSON on the control task, binary on the socket
            # task. Let it enter Speaking before sending the first frame.
            await asyncio.sleep(0.045)
            due = time.monotonic()
            first = True
            while packet is not None:
                async with self.send_lock:
                    await self.ws.send_bytes(packet)
                if first:
                    first = False
                    logger.info("Hardware voice first PCM: session=%s turn=%d first_pcm_ms=%d "
                                "record_ms=%d asr=%s asr_ms=%d state_ms=%d route=%s reply_ms=%d "
                                "apply_ms=%d tts=%s tts_ms=%d",
                                self.session_id[:8], self.turn_id, (time.monotonic() - started) * 1000,
                                self.recorded_ms, self.path, self.times.get("asr", 0), self.times.get("device_state", 0),
                                self.route, self.times.get("local_command", self.times.get("llm", 0)),
                                self.times.get("device_apply", 0), self.output, self.times.get("tts", 0))
                due = max(due, time.monotonic() - 0.06) + len(packet) / 32000
                await asyncio.sleep(max(0, due - time.monotonic()))
                packet = await anext(packets, None)
        await self.send({"type": "tts", "state": "stop"})

    async def turn(self, pcm: bytes):
        started = time.monotonic()
        self.times.clear()
        self.path = self.output = "http"
        self.recorded_ms = len(pcm) // 32
        try:
            await self.send({"type": "recording_stop"})
            # Check before ASR/LLM calls, quota consumption or changing any lights.
            async with self.phase("prepare", "正在准备语音识别"):
                require_audio_decoder()
            async with self.phase("asr", "正在识别，请稍候"):
                text = await self.live.finish() if self.live else None
                if text is None:
                    text = await recognize(pcm)
                else:
                    self.path = "stream"
            if not text:
                if self.continuous:
                    await self.send({"type":"no_speech"})
                    return
                await self.send({"type": "tts", "state": "stop"})
                await self.alert("没有听清，请靠近麦克风再说一次", code="asr_empty", stage="asr")
                return
            await self.send({"type": "stt", "text": text})
            if self.continuous and is_exit_phrase(text):
                await self.send({"type": "conversation_exit"})
                return
            async with self.phase("device_state", "正在读取设备状态"):
                snapshot = await self.rpc("get_state", {})
                if not isinstance(snapshot, dict):
                    raise HardwareAckError()
            fast = is_fast_light_command(text)
            async with self.phase("local_command" if fast else "llm", "正在处理控灯指令" if fast else "正在回复，请稍候"):
                result = await voice_chat(VoiceChatRequest(device_id=self.device_id, text=text,
                    context={**snapshot, "has_camp_module": False}))
            self.route = getattr(result, "mode", "unknown")
            if result.actions:
                # Wait for actual device acknowledgement before claiming the action completed.
                async with self.phase("device_apply", "正在等待设备确认"):
                    await self.rpc("apply", {"actions": [a.model_dump(exclude_none=True) for a in result.actions]})
            # Text is ready after ACK; don't leave the display blank during TTS.
            await self.send({"type": "tts", "state": "sentence_start", "text": result.reply})
            with get_conn() as conn:
                device = ensure_device(conn, self.device_id)
                tone = device["tone_id"]
            await self.play(result, tone, started)
        except asyncio.CancelledError:
            raise
        except Exception as error:
            code, message = self.failure(error)
            logger.warning("Hardware voice turn failed: session=%s turn=%d stage=%s code=%s type=%s elapsed_ms=%d pcm_bytes=%d",
                self.session_id[:8], self.turn_id, self.stage, code, type(error).__name__,
                (time.monotonic() - started) * 1000, len(pcm))
            with suppress(Exception):
                await self.send({"type": "tts", "state": "stop"})
                await self.alert(message, code=code)

    async def stop_job(self):
        if self.job and not self.job.done():
            self.job.cancel()
            with suppress(asyncio.CancelledError):
                await self.job
        self.job = None
        if self.live:
            await self.live.cancel()
            self.live = None

    async def finish_recording(self):
        self.listening = False
        logger.info("Hardware recording: session=%s turn=%d pcm_bytes=%d duration_ms=%d rms=%d speech=%s",
            self.session_id[:8], self.turn_id, len(self.pcm), len(self.pcm) * 1000 // 32000,
            rms(bytes(self.pcm)), self.speech)
        if self.live and (len(self.pcm) < 3200 or not self.speech):
            await self.live.cancel()
            self.live = None
        if len(self.pcm) >= 3200 and self.speech:
            self.job = asyncio.create_task(self.turn(bytes(self.pcm[:16000 * 2 * 15])))
        elif self.continuous:
            await self.send({"type": "no_speech"})
        else:
            await self.send({"type": "tts", "state": "stop"})
            await self.alert("没有听清，请靠近麦克风再说一次", code="recording_empty", stage="recording")
        self.pcm.clear()

    async def handle(self, message):
        if message.get("bytes") is not None:
            if not self.listening:
                return
            pcm = message["bytes"]
            if len(pcm) > 4096 or len(pcm) % 2:
                raise ValueError("Invalid PCM16 packet")
            self.pcm.extend(pcm)
            active = rms(pcm) >= settings.voice_vad_rms
            self.speech = self.speech or active
            if self.live:
                self.live.feed(pcm)
            elif self.continuous and self.speech and len(self.pcm) >= 3200:
                url = live_speech.endpoint("asr")
                if url and len(self.pcm) <= 480000 and audio_decoder_available():
                    self.live = live_speech.LiveRecognition(url)
                    self.live.feed(bytes(self.pcm))
            self.quiet_bytes = 0 if active else self.quiet_bytes + len(pcm)
            if len(self.pcm) >= 16000 * 2 * 15 or (not self.manual and self.speech and self.quiet_bytes >= 16000 * 2):
                await self.finish_recording()
            return
        raw = message.get("text", "")
        if len(raw) > 16384:
            raise ValueError("Control message too large")
        data = json.loads(raw)
        kind = data.get("type")
        if kind == "ack":
            future = self.pending.get(data.get("id"))
            if future and not future.done():
                future.set_result(data)
        elif kind == "listen" and data.get("state") == "start":
            await self.stop_job()
            turn = data.get("turn", 0)
            if not isinstance(turn, int) or isinstance(turn, bool) or not 0 <= turn <= 2147483647:
                raise ValueError("Invalid recording turn")
            self.turn_id = turn
            self.stage = "recording"
            self.pcm.clear()
            self.speech, self.quiet_bytes = False, 0
            self.manual = data.get("mode") == "manual"
            self.continuous = data.get("continuous") is True
            self.listening = True
        elif kind == "listen" and data.get("state") == "stop":
            if self.listening:
                await self.finish_recording()
        elif kind == "abort":
            if self.last_goodbye and data.get("goodbye_turn") == self.last_goodbye:
                return
            await self.stop_job()
            self.listening = False
            self.pcm.clear()
            if data.get("end_dialog") is True:
                clear_dialog(self.device_id)
                turn = data.get("goodbye_turn")
                if type(turn) is int and 0 < turn <= 0x3fffffff and turn != self.last_goodbye:
                    self.last_goodbye = turn
                    self.job = asyncio.create_task(self.farewell(turn))
            else:
                await self.send({"type": "tts", "state": "stop"})


@router.websocket("/api/v1/hardware/voice")
async def voice_socket(ws: WebSocket):
    expected = settings.api_access_token
    supplied = ws.headers.get("authorization", "")
    device_id = ws.headers.get("device-id", "").lower()
    token = supplied.removeprefix("Bearer ") if supplied.startswith("Bearer ") else ""
    test_access = settings.enable_test_access and expected and secrets.compare_digest(supplied.encode(), ("Bearer " + expected).encode())
    if not test_access and principal(token, hardware=True) != device_id:
        await ws.close(code=1008)
        return
    if not re.fullmatch(r"(?:[0-9a-f]{2}:){5}[0-9a-f]{2}", device_id) or (device_id not in _online and len(_online) >= 128):
        await ws.close(code=1008)
        return
    previous = _online.get(device_id)
    session = Session(ws, device_id)
    # Reserve before awaiting so simultaneous connections cannot claim the same slot.
    _online[device_id] = session
    try:
        if previous:
            await previous.stop_job()
            with suppress(Exception):
                await previous.ws.close(code=1012)
        await ws.accept()
        hello = await asyncio.wait_for(ws.receive_json(), 10)
        params = hello.get("audio_params", {})
        if hello.get("type") != "hello" or hello.get("version") != 1 or params.get("format") != "pcm" or params.get("sample_rate") != 16000 or params.get("channels") != 1:
            await ws.close(code=1003)
            return
        await session.send({"type": "hello", "transport": "websocket", "audio_params": {
            "format": "pcm", "sample_rate": 16000, "channels": 1, "frame_duration": 20}})
        while True:
            message = await asyncio.wait_for(ws.receive(), 180)
            if message["type"] == "websocket.disconnect":
                break
            if not test_access and principal(token, hardware=True) != device_id:
                await ws.close(code=1008)
                break
            await session.handle(message)
    except (WebSocketDisconnect, asyncio.TimeoutError):
        pass
    except Exception as error:
        logger.warning("Hardware voice socket failed: %s", type(error).__name__)
        with suppress(Exception):
            await ws.close(code=1011)
    finally:
        if _online.get(device_id) is session:
            _online.pop(device_id, None)
        if session:
            await session.stop_job()
