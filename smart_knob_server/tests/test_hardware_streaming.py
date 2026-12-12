"""Offline checks for streaming ASR, playback, cancellation and fallback."""
import asyncio
from contextlib import asynccontextmanager
from dataclasses import replace
import json
from types import SimpleNamespace
import time
import unittest
from unittest.mock import AsyncMock, patch

from app.routers import hardware_voice as hw
from app.schemas import VoiceAction
from app.services import live_speech as live


def response(name, **sentence):
    return json.dumps({"header": {"task_id": "fake", "event": name},
                       "payload": {"output": {"sentence": sentence}}})


class StreamingTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.ws = SimpleNamespace(send_json=AsyncMock(), send_bytes=AsyncMock())
        self.session = hw.Session(self.ws, "mock")
        self.session.continuous = True
        self.session.turn_id = 7
        self.config = replace(live.settings, hardware_model="", llm_model="qwen4-max",
                              llm_base_url="https://ws-test.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
                              hardware_stream=True, asr_url="", tts_url="", llm_api_key="mock",
                              asr_model="qwen-audio-3.1-asr-flash", tts_model="qwen-audio-3.1-tts-flash")
        for p in [patch.object(live, "settings", self.config), patch.dict(live._cooldown, clear=True),
                  patch.dict(hw._prompts, clear=True)]:
            p.start()
            self.addCleanup(p.stop)

    async def test_model_and_endpoint_selection(self):
        self.assertEqual(self.config.llm_model, "qwen4-max")
        self.assertEqual(self.config.voice_model, "qwen3.8-flash")
        self.assertEqual(live.endpoint("asr"), "wss://ws-test.cn-beijing.maas.aliyuncs.com/api-ws/v1/inference")
        for config in [replace(self.config, hardware_stream=False), replace(self.config, asr_url="https://other"),
                       replace(self.config, llm_base_url="https://other.test")]:
            with patch.object(live, "settings", config):
                self.assertFalse(live.endpoint("asr"))
        self.assertEqual(replace(self.config, hardware_model="chosen").voice_model, "chosen")

    async def test_audio_uploaded_before_stop_but_only_final_recognition_used(self):
        incoming = asyncio.Queue()
        sent = asyncio.Event()
        raw = bytearray()
        async def send(packet):
            if isinstance(packet, bytes):
                raw.extend(packet)
                sent.set()
            else:
                self.assertEqual(json.loads(packet)["header"]["action"], "finish-task")
                incoming.put_nowait(response("result-generated", sentence_id=2, sentence_end=True, text="二号"))
                incoming.put_nowait(response("result-generated", sentence_id=1, sentence_end=True, text="打开"))
                incoming.put_nowait(response("task-finished"))

        @asynccontextmanager
        async def channel(*args, **kwargs):
            yield SimpleNamespace(send=send, recv=incoming.get), "fake"

        start = {"type":"listen","state":"start","mode":"manual","turn":8,"continuous":True}
        with patch.object(live, "channel", channel), patch.object(hw, "audio_decoder_available", return_value=True):
            await self.session.handle({"text":json.dumps(start)})
            await self.session.handle({"bytes": bytes(3840)})
            self.assertIsNone(self.session.live)
            incoming.put_nowait(response("result-generated", sentence_id=1, sentence_end=False, text="关闭"))
            voiced = b"\x00\x10\x00\xf0" * 480
            await self.session.handle({"bytes":voiced})
            await asyncio.wait_for(sent.wait(), 1)
            await self.session.handle({"bytes":voiced})
            self.assertEqual(await self.session.live.finish(), "打开二号")
            self.assertEqual(bytes(raw), bytes(3840)+voiced*2)
            await self.session.stop_job()

    async def test_abort_before_end_cancels_stream(self):
        @asynccontextmanager
        async def channel(*args, **kwargs):
            yield SimpleNamespace(send=AsyncMock(), recv=asyncio.Queue().get), "fake"
        with patch.object(live, "channel", channel):
            task = self.session.live = live.LiveRecognition("fake")
            await asyncio.sleep(0)
            await self.session.handle({"text":'{"type":"abort"}'})
            self.assertTrue(task.task.done())
            self.assertIsNone(self.session.live)
            self.ws.send_bytes.assert_not_awaited()

    async def test_first_pcm_does_not_wait_for_end_and_short_prompt_is_cached_by_voice(self):
        first = asyncio.Event()
        async def on_audio(packet):
            first.set()
        self.ws.send_bytes.side_effect = on_audio
        async def blocks(*args):
            yield bytes(130)
            yield bytes(510)
            await asyncio.wait_for(first.wait(), .5)
            yield bytes(220)
        result = SimpleNamespace(reply="要打开几号灯？", mode="local_status")
        with patch.object(live, "speech", blocks), patch.object(hw, "synthesize", new_callable=AsyncMock) as http:
            await self.session.play(result, "zh_male_steady", time.monotonic())
            self.assertEqual(self.session.output, "stream")
            self.assertEqual([len(c.args[0]) for c in self.ws.send_bytes.await_args_list], [640,220])
            await self.session.play(result, "zh_male_steady", time.monotonic())
            self.assertEqual(self.session.output, "cache")
            await self.session.play(result, "zh_female_radio", time.monotonic())
            self.assertEqual(self.session.output, "stream")
            http.assert_not_awaited()

    async def test_no_second_audio_after_partial_failure(self):
        async def failure(*args):
            yield bytes(640)
            raise TimeoutError()
        with patch.object(live, "speech", failure), patch.object(hw, "synthesize", new_callable=AsyncMock) as http:
            with self.assertRaises(TimeoutError):
                async for _ in self.session.voice_packets("hello", "zh_male_steady", True):
                    pass
            http.assert_not_awaited()
            self.assertFalse(hw._prompts)

    async def test_fallback_before_first_audio(self):
        async def failure(*args):
            raise TimeoutError()
            yield
        with patch.object(live, "speech", failure), patch.object(hw, "synthesize",
                new=AsyncMock(return_value=SimpleNamespace(audio_url="mock"))), patch.object(hw, "download_reply",
                new=AsyncMock(return_value=[bytes(640)])):
            out = [p async for p in self.session.voice_packets("hello", "zh_male_steady", False)]
            self.assertEqual(out, [bytes(640)])
            self.assertFalse(live.endpoint("tts"))

    async def test_streamed_goodbye_plays_once_then_reuses_same_tone(self):
        async def chunks(*args):
            yield bytes(640)
            yield bytes(80)
        with patch.dict(hw._farewells, {}, clear=True), patch.object(hw, "get_conn"), \
             patch.object(hw, "ensure_device", return_value={"tone_id":"zh_female_radio"}), \
             patch.object(live, "speech", side_effect=chunks) as tts, \
             patch.object(hw, "synthesize", new_callable=AsyncMock) as http:
            for turn in (8, 10):
                await self.session.farewell(turn)
            self.assertEqual(self.ws.send_bytes.await_count, 4)
            self.assertEqual(tts.call_count, 1)
            self.assertEqual(tts.call_args.args[1:], (hw.GOODBYE, "zh_female_radio"))
            http.assert_not_awaited()

    async def test_wire_to_wire_without_paid_upstream(self):
        # Exercise the real WebSocket client, but only against loopback.
        try:
            from websockets.asyncio.server import serve
        except ImportError:
            from websockets.legacy.server import serve
        got_audio = asyncio.Event()
        captured = []
        trace = []
        errors = []
        async def upstream(socket):
            try:
                run = json.loads(await socket.recv())
                task = run["payload"]["task"]
                task_id = run["header"]["task_id"]
                trace.append(task)
                self.assertEqual(run["header"]["action"], "run-task")
                self.assertEqual(run["payload"]["parameters"]["format"], "pcm")
                self.assertEqual(run["payload"]["parameters"]["sample_rate"], 16000)
                async def emit(name, **sentence):
                    await socket.send(response(name, **sentence).replace('"fake"', json.dumps(task_id)))
                await emit("task-started")
                if task == "asr":
                    self.assertEqual(run["payload"]["model"], "qwen-audio-3.1-asr-flash-message")
                    while isinstance(data := await socket.recv(), bytes):
                        captured.append(data)
                        got_audio.set()
                    self.assertEqual(json.loads(data)["header"]["action"], "finish-task")
                    await emit("result-generated", heartbeat=True, sentence_end=False)
                    await emit("result-generated", sentence_id=1, text="打开顶灯", sentence_end=True)
                else:
                    self.assertEqual(run["payload"]["parameters"]["voice"], "longanhuan_v3.1")
                    text = json.loads(await socket.recv())
                    self.assertEqual(text["header"]["action"], "continue-task")
                    self.assertEqual(text["payload"]["input"]["text"], "已开顶灯。")
                    self.assertEqual(json.loads(await socket.recv())["header"]["action"], "finish-task")
                    await socket.send(bytes(1280))
                await emit("task-finished")
            except Exception as exc:
                errors.append(exc)
                raise

        async def rpc(name, args):
            trace.append(name)
            return {}

        result = SimpleNamespace(mode="local_fast", reply="已开顶灯。", actions=[VoiceAction(type="group_set", groups=8, act=1)])
        async with serve(upstream, "127.0.0.1", 0) as server:
            url = "ws://127.0.0.1:" + str(server.sockets[0].getsockname()[1])
            with patch.object(live, "endpoint", return_value=url), \
                 patch.dict("os.environ", ASR_API_KEY="fixture", TTS_API_KEY="fixture"), \
                 patch.object(hw, "get_conn"), patch.object(hw, "ensure_device", return_value={"tone_id":"zh_female_clear"}), \
                 patch.object(hw, "voice_chat", new=AsyncMock(return_value=result)), \
                 patch.object(self.session, "rpc", new=rpc), \
                 patch.object(hw, "recognize", new_callable=AsyncMock) as old_asr, \
                 patch.object(hw, "synthesize", new_callable=AsyncMock) as old_tts:
                start = {"type":"listen", "state":"start", "turn":9, "continuous":True, "mode":"manual"}
                await self.session.handle({"text":json.dumps(start)})
                frame = b"\x00\x10\x00\xf0" * 240
                for _ in range(8):
                    await self.session.handle({"bytes":frame})
                await asyncio.wait_for(got_audio.wait(), 2)
                self.assertEqual(trace, ["asr"])
                await self.session.handle({"text":'{"type":"listen","state":"stop"}'})
                await asyncio.wait_for(self.session.job, 3)
                self.assertEqual(errors, [])
                self.assertEqual(trace, ["asr", "get_state", "apply", "tts"])
                self.assertEqual(b"".join(captured), frame * 8)
                self.assertEqual(self.ws.send_bytes.await_count, 2)
                self.assertEqual(self.ws.send_json.await_args.args[0]["state"], "stop")
                old_asr.assert_not_awaited()
                old_tts.assert_not_awaited()
                await self.session.stop_job()
