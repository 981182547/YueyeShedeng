import asyncio
from dataclasses import replace
import io
import json
import math
import struct
import wave
import unittest
import tempfile
import httpx
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect
from app.main import app
from app.routers import hardware_voice as hw
from app.schemas import VoiceAction
from app.services.hardware_audio import encode_reply, rms
from app.services import hardware_audio
from app.services import ai_agent
from app import database

TOKEN = "hardware-test-token-123456"
HELLO = {"type":"hello", "version":1,"audio_params":{"format":"pcm","sample_rate":16000,"channels":1}}
HEADERS = {"Authorization":"Bearer "+TOKEN,"Device-Id":"02:11:22:33:44:55"}

def receive_event(socket):
    while True:
        event = socket.receive_json()
        if event.get('type') != 'processing':
            return event

class HardwareTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.database = patch.object(database, 'settings', replace(database.settings,
            db_path=self.temp.name + '/hardware.db', firmware_dir=self.temp.name + '/firmware'))
        self.database.start()
        self.settings = patch.object(hw,"settings",replace(hw.settings,api_access_token=TOKEN,enable_test_access=True))
        self.settings.start()
        self.client = TestClient(app)
        self.client.__enter__()

    def tearDown(self):
        self.client.__exit__(None,None,None)
        self.settings.stop()
        self.database.stop()
        self.temp.cleanup()

    def test_unauthorized_and_invalid_identity(self):
        for headers in ({}, {**HEADERS,"Authorization":"Bearer wrong"}, {**HEADERS,"Device-Id":"UNBOUND"}):
            with self.assertRaises(WebSocketDisconnect):
                with self.client.websocket_connect('/api/v1/hardware/voice',headers=headers): pass

    def test_missing_decoder_reports_dependency_before_cloud_calls_or_actions(self):
        with patch.object(hardware_audio.importlib, 'import_module', side_effect=ModuleNotFoundError(name='av')), \
             patch.object(hw, 'recognize', new_callable=AsyncMock) as recognize, \
             patch.object(hw, 'voice_chat', new_callable=AsyncMock) as chat:
            self.assertFalse(self.client.get('/health').json()['hardware_audio_ready'])
            with self.client.websocket_connect('/api/v1/hardware/voice', headers=HEADERS) as socket:
                socket.send_json(HELLO)
                socket.receive_json()
                socket.send_json({'type':'listen','state':'start','mode':'manual','turn':1})
                for _ in range(10):
                    socket.send_bytes(struct.pack('<'+'h'*320, *([2000,-2000]*160)))
                socket.send_json({'type':'listen','state':'stop'})
                self.assertEqual(socket.receive_json()['type'], 'recording_stop')
                self.assertEqual(receive_event(socket)['state'], 'stop')
                alert = receive_event(socket)
                self.assertEqual(alert['type'], 'alert')
                self.assertIn('av', alert['message'])
            recognize.assert_not_awaited()
            chat.assert_not_awaited()

    def test_hello_and_silence_no_cloud_spend(self):
        with patch.object(hw,'recognize',new_callable=AsyncMock) as recognize:
            with self.client.websocket_connect('/api/v1/hardware/voice',headers=HEADERS) as socket:
                socket.send_json(HELLO)
                self.assertEqual(socket.receive_json()['audio_params']['sample_rate'],16000)
                socket.send_json({'type':'listen','state':'start','mode':'manual','turn':7})
                for _ in range(10): socket.send_bytes(bytes(640))
                socket.send_json({'type':'listen','state':'stop'})
                stop=socket.receive_json()
                self.assertEqual((stop['type'],stop['state'],stop['turn']),('tts','stop',7))
                self.assertEqual(socket.receive_json()['type'],'alert')
            recognize.assert_not_awaited()

    def test_app_saves_persona_between_continuous_turns_without_reconnecting(self):
        device_id = HEADERS["Device-Id"]
        tone = "zh_female_radio"
        with patch("app.main.principal", return_value=device_id), \
             patch.object(hw.live_speech, "endpoint", return_value=""), \
             patch.object(hw, "recognize", new=AsyncMock(return_value="打开顶灯")), \
             patch.object(ai_agent, "_call_llm", new_callable=AsyncMock) as model, \
             patch.object(hw, "synthesize", new=AsyncMock(return_value=SimpleNamespace(audio_url="fake"))) as tts, \
             patch.object(hw, "download_reply", new=AsyncMock(return_value=[bytes(640)])), \
             self.client.websocket_connect("/api/v1/hardware/voice", headers=HEADERS) as socket:
            socket.send_json(HELLO)
            session = socket.receive_json()["session_id"]
            for turn, role in enumerate(("pro", "humor", "pro"), start=1):
                saved = self.client.put(f"/api/v1/devices/{device_id}/ai-config", json={
                    "enabled": True, "role_id": role, "tone_id": tone, "memory_enabled": True})
                self.assertEqual(saved.status_code, 200)
                self.assertEqual(saved.json()["role_id"], role)
                socket.send_json({"type":"listen", "state":"start", "mode":"manual",
                                  "continuous":True, "turn":turn})
                for _ in range(6):
                    socket.send_bytes(struct.pack("<320h", *([2000, -2000]*160)))
                socket.send_json({"type":"listen", "state":"stop"})
                self.assertEqual(receive_event(socket)["type"], "recording_stop")
                self.assertEqual(receive_event(socket)["type"], "stt")
                for kind in ("get_state", "apply"):
                    req = receive_event(socket)
                    self.assertEqual((req["session_id"], req["type"]), (session, kind))
                    if kind == "apply":
                        self.assertEqual(req["actions"], [{"type":"group_set", "groups":8, "act":1}])
                    socket.send_json({"type":"ack", "id":req["id"], "ok":True, "state":{"test_board":True}})
                reply = receive_event(socket)["text"]
                self.assertEqual(reply, "顶灯白光。" if role == "pro" else "顶灯已设为白光，月亮多了个帮手。")
                self.assertEqual(receive_event(socket)["state"], "start")
                tts.assert_awaited_with(reply, tone, "zh")
                self.assertEqual(socket.receive_bytes(), bytes(640))
                self.assertEqual(receive_event(socket)["state"], "stop")
            model.assert_not_awaited()

    def test_complete_turn_waits_for_device_ack(self):
        result=SimpleNamespace(reply='顶灯已打开',actions=[VoiceAction(type='group_set',groups=8,act=1)])
        with patch.object(hw,'recognize',new=AsyncMock(return_value='打开顶灯')), \
             patch.object(hw,'voice_chat',new=AsyncMock(return_value=result)), \
             patch.object(hw,'synthesize',new=AsyncMock(return_value=SimpleNamespace(audio_url='https://audio.test/a.mp3'))), \
             patch.object(hw,'download_reply',new=AsyncMock(return_value=[b'\x01\x00'*320])):
            with self.client.websocket_connect('/api/v1/hardware/voice',headers=HEADERS) as socket:
                socket.send_json(HELLO); socket.receive_json()
                socket.send_json({'type':'listen','state':'start','mode':'manual','turn':1})
                for _ in range(10): socket.send_bytes(struct.pack('<'+'h'*320,*([2000,-2000]*160)))
                socket.send_json({'type':'listen','state':'stop'})
                self.assertEqual(socket.receive_json()['type'],'recording_stop')
                self.assertEqual(receive_event(socket)['text'],'打开顶灯')
                query=receive_event(socket); self.assertEqual(query['type'],'get_state')
                socket.send_json({'type':'ack','id':query['id'],'ok':True,'state':{}})
                action=receive_event(socket); self.assertEqual(action['actions'][0]['groups'],8)
                socket.send_json({'type':'ack','id':action['id'],'ok':True,'state':{}})
                self.assertEqual(receive_event(socket)['text'],'顶灯已打开')
                self.assertEqual(receive_event(socket)['state'],'start')
                self.assertEqual(len(socket.receive_bytes()),640)
                self.assertEqual(socket.receive_json()['state'],'stop')

    def test_pcm_resample_and_dc_meter(self):
        pcm=struct.pack('<'+'h'*3200,*([1000]*3200))
        self.assertEqual(rms(pcm),0)
        output=io.BytesIO()
        with wave.open(output,'wb') as wav:
            wav.setnchannels(1);wav.setsampwidth(2);wav.setframerate(24000)
            wav.writeframes(struct.pack('<'+'h'*24000,*[int(2000*math.sin(i/10)) for i in range(24000)]))
        chunks=encode_reply(output.getvalue())
        self.assertEqual(sum(map(len,chunks)),32000)
        self.assertTrue(all(len(chunk)<=640 and len(chunk)%2==0 for chunk in chunks))

class TurnTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.ws = SimpleNamespace(send_json=AsyncMock(), send_bytes=AsyncMock())
        self.session = hw.Session(self.ws, HEADERS['Device-Id'])
        self.session.turn_id = 5

    def events(self):
        return [call.args[0] for call in self.ws.send_json.await_args_list]

    async def test_exit_is_exact_and_never_runs_a_control_or_chat(self):
        self.session.continuous = True
        for word in ("拜拜。", "再见！", "退出语音", "结束对话", "退出", "好了，拜拜"):
            self.assertTrue(hw.is_exit_phrase(word), word)
        for word in ("别退出", "退出娱乐模式", "你说拜拜是什么意思", "退出吗？", "关闭顶灯"):
            self.assertFalse(hw.is_exit_phrase(word), word)
        with patch.object(hw, "require_audio_decoder"), \
             patch.object(hw, "recognize", new=AsyncMock(return_value="拜拜。")), \
             patch.object(self.session, "rpc", new_callable=AsyncMock) as rpc, \
             patch.object(hw, "voice_chat", new_callable=AsyncMock) as chat:
            await self.session.turn(bytes(6400))
            self.assertEqual(self.events()[-1]["type"], "conversation_exit")
            rpc.assert_not_awaited()
            chat.assert_not_awaited()

    async def test_empty_follow_up_resumes_without_chat(self):
        self.session.continuous = True
        with patch.object(hw, "require_audio_decoder"), \
             patch.object(hw, "recognize", new=AsyncMock(return_value="")), \
             patch.object(hw, "voice_chat", new_callable=AsyncMock) as chat:
            await self.session.turn(bytes(6400))
            self.assertEqual(self.events()[-1]["type"], "no_speech")
            chat.assert_not_awaited()

    async def test_goodbye_uses_selected_tone_once_without_new_turn(self):
        with patch.object(hw.live_speech, "endpoint", return_value=""), \
             patch.dict(hw._farewells, {}, clear=True), patch.object(hw, "clear_dialog") as clear, \
             patch.object(hw, "get_conn"), patch.object(hw, "ensure_device", return_value={"tone_id":"zh_female_radio"}), \
             patch.object(hw, "synthesize", new=AsyncMock(return_value=SimpleNamespace(audio_url="fake"))) as tts, \
             patch.object(hw, "download_reply", new=AsyncMock(return_value=[bytes(640)])):
            for turn in (6, 6, 8):
                await self.session.handle({"text": json.dumps(
                    {"type":"abort", "end_dialog":True, "goodbye_turn":turn})})
                if self.session.job:
                    await self.session.job
            tts.assert_awaited_once_with(hw.GOODBYE, "zh_female_radio", "zh")
            self.assertEqual(self.ws.send_bytes.await_count, 2)
            self.assertEqual([(e["turn"], e["state"]) for e in self.events()],
                             [(6, "start"), (6, "stop"), (8, "start"), (8, "stop")])
            self.assertFalse(self.session.listening)
            clear.assert_called_with(self.session.device_id)

    async def test_billing_error_stage_and_turn_without_fake_stt(self):
        with patch.object(hw, 'require_audio_decoder'), patch.object(hw, 'recognize',
            new=AsyncMock(side_effect=hardware_audio.AsrError(503, 'asr_billing', '语音识别服务欠费'))), \
            patch.object(hw, 'voice_chat', new_callable=AsyncMock) as chat:
            await self.session.turn(b'\x01\x00' * 3200)
        events = self.events()
        self.assertTrue(all(e['turn'] == 5 for e in events))
        self.assertTrue(any(e.get('type') == 'processing' and e['stage'] == 'asr' for e in events))
        self.assertFalse(any(e.get('type') == 'stt' for e in events))
        self.assertEqual((events[-1]['code'], events[-1]['stage']), ('asr_billing', 'asr'))
        chat.assert_not_awaited()

    async def test_hardware_ack_timeout_is_distinct_from_asr(self):
        with patch.object(hw, 'require_audio_decoder'), patch.object(hw, 'recognize', new=AsyncMock(return_value='打开顶灯')), \
             patch.object(hw, 'RPC_TIMEOUT_SEC', .01), patch.object(hw, 'voice_chat', new_callable=AsyncMock) as chat:
            await self.session.turn(b'\x01\x00' * 3200)
        self.assertEqual(self.events()[-1]['code'], 'hardware_ack_timeout')
        self.assertEqual(self.events()[-1]['stage'], 'device_state')
        self.assertEqual(self.session.pending, {})
        chat.assert_not_awaited()

    async def test_nack_never_claims_success_or_starts_tts(self):
        result = SimpleNamespace(reply='顶灯已打开', actions=[VoiceAction(type='group_set', groups=8, act=1)])
        with patch.object(hw, 'require_audio_decoder'), patch.object(hw, 'recognize', new=AsyncMock(return_value='打开顶灯')), \
             patch.object(self.session, 'rpc', new=AsyncMock(side_effect=[{}, hw.HardwareAckError()])), \
             patch.object(hw, 'voice_chat', new=AsyncMock(return_value=result)), \
             patch.object(hw, 'synthesize', new_callable=AsyncMock) as synth:
            await self.session.turn(b'\x01\x00' * 3200)
        self.assertEqual(self.events()[-1]['code'], 'hardware_ack_rejected')
        self.assertFalse(any(e.get('state') == 'sentence_start' for e in self.events()))
        synth.assert_not_awaited()

    async def test_new_turn_cancels_old_asr_and_ignores_late_pcm(self):
        entered = asyncio.Event()
        async def recognize(pcm):
            entered.set()
            await asyncio.Event().wait()
        with patch.object(hw, 'require_audio_decoder'), patch.object(hw, 'recognize', side_effect=recognize):
            self.session.job = asyncio.create_task(self.session.turn(b'\x01\x00' * 3200))
            await entered.wait()
            await self.session.handle({'text': json.dumps({'type': 'listen', 'state': 'start', 'turn': 6, 'mode': 'manual'})})
            self.assertIsNone(self.session.job)
            self.assertEqual(self.session.turn_id, 6)
            self.session.listening = False
            await self.session.handle({'bytes': b'\x01\x00' * 320})
            self.assertEqual(self.session.pcm, b'')
        self.assertFalse(any(e.get('type') == 'stt' for e in self.events()))


class FastCommandTests(unittest.IsolatedAsyncioTestCase):
    async def test_closed_grammar_and_local_path_with_cloud_enabled(self):
        for text in ('打开顶灯', '请打开顶灯白光', '关闭A柱直射', '关掉它', '再暗一点', '把亮度调到50%'):
            self.assertTrue(ai_agent.is_fast_light_command(text), text)
        for text in ('不要打开顶灯', '打开顶灯好吗', '顶灯是什么', '打开顶灯和左侧灯', '如果下雨就打开顶灯'):
            self.assertFalse(ai_agent.is_fast_light_command(text), text)
        with tempfile.TemporaryDirectory() as temp, \
             patch.object(database, 'settings', replace(database.settings, db_path=temp+'/test.db', firmware_dir=temp+'/fw')), \
             patch.object(ai_agent, 'settings', replace(ai_agent.settings, llm_api_key='test-only')), \
             patch.object(ai_agent, '_call_llm', new_callable=AsyncMock) as llm:
            database.init_db()
            with database.get_conn() as conn:
                device = database.ensure_device(conn, 'FAST-TEST')
                reply, actions, mode = await ai_agent.run_voice_agent(conn, device, [], '打开顶灯', False, {}, hardware=True)
                self.assertEqual(mode, 'local_fast')
                self.assertEqual((actions[0].groups, actions[0].act), (8, 1))
            llm.assert_not_awaited()

    async def test_failed_ambiguous_chat_never_falls_into_local_light_control(self):
        with patch.object(ai_agent, 'settings', replace(ai_agent.settings, llm_api_key='test-only')), \
             patch.object(ai_agent, '_call_llm', new=AsyncMock(side_effect=TimeoutError)):
            with self.assertRaises(hw.HTTPException) as caught:
                await ai_agent.run_voice_agent(None, {'role_id': 'pro', 'memory_enabled': False}, [],
                    '如果以后要去山里，顶灯怎么选', False, {}, hardware=True)
            self.assertEqual(caught.exception.status_code, 504)

    async def test_spoken_commands_are_local_and_clarification_is_scoped(self):
        with tempfile.TemporaryDirectory() as temp, \
             patch.object(database, "settings", replace(database.settings, db_path=temp+"/test.db", firmware_dir=temp+"/fw")), \
             patch.object(ai_agent, "_call_llm", new_callable=AsyncMock) as llm:
            database.init_db()
            with database.get_conn() as conn:
                device = database.ensure_device(conn, "SPEECH-TEST")
                async def speak(text, hardware=True):
                    return await ai_agent.run_voice_agent(conn, device, [], text, False,
                        {"brightness": 60, "ch_mask": 4096}, hardware=hardware)
                for phrase, mask, act in (
                    ("麻烦你把车顶那个灯开一下吧", 8, 1), ("顶登开一下", 8, 1),
                    ("车顶灯换成白光模式", 8, 1), ("八号灯开白光", 128, 1),
                    ("顶灯打开黄光", 8, 3), ("关一下左边的", 128, 0), ("把前杠上的灯打开", 1, 1),
                    ("开上排灯条", 16, 1), ("关下排灯条", 32, 0),
                    ("打开第四组灯", 8, 1), ("帮我打开一下中网灯", 16, 1),
                    ("把灯都打开", 255, 1), ("开个顶灯", 8, 1),
                    ("开一下A柱内侧灯", 2, 1), ("顶灯换黄光", 8, 3),
                    ("帮我把车顶上的灯打开一下", 8, 1), ("顶灯开下", 8, 1),
                    ("请打开车顶摄灯", 8, 1), ("打开四号灯", 8, 1),
                    ("把4号灯换成黄光", 8, 3), ("关一下左边的灯", 128, 0),
                    ("把右边那个灯关掉", 64, 0), ("打开前杠内测灯", 16, 1),
                    ("帮我开一下八号日行", 128, 2), ("A柱侧位灯打开", 4, 1),
                ):
                    result = await speak(phrase)
                    self.assertEqual(len(result[1]), 1, phrase)
                    self.assertEqual((result[1][0].groups, result[1][0].act), (mask, act))
                self.assertEqual((await speak("灯光暗一点"))[1][0].duty, 45)
                self.assertEqual((await speak("亮度调到百分之五十"))[1][0].duty, 50)
                self.assertIn("开启", (await speak("顶灯开了没"))[0])
                self.assertEqual((await speak("把灯换成黄光"))[1][0].groups, 8)
                self.assertFalse((await speak("把前面的灯打开"))[1])
                self.assertFalse((await speak("左边"))[1])
                self.assertEqual((await speak("内侧"))[1][0].groups, 16)
                self.assertFalse((await speak("左边"))[1])
                self.assertEqual((await speak("关闭"))[1][0].groups, 128)
                self.assertFalse((await speak("打开"))[1])
                self.assertFalse((await speak("不要打开顶灯"))[1])
                self.assertFalse((await speak("打开九号灯"))[1])
                self.assertFalse((await speak("打开车顶尾灯"))[1])
                for phrase, base, act in (("开顶灯", 3, 3), ("开顶灯白光", 3, 1), ("开顶灯", 4, 1)):
                    result = await ai_agent.run_voice_agent(conn, device, [], phrase, False, {"mode": base})
                    self.assertEqual(result[1][0].act, act)
                self.assertFalse((await speak("开侧灯"))[1])
                self.assertEqual((await speak("亮度调到一半"))[1][0].duty, 50)
                self.assertIn("60%", (await speak("现在亮度多少？"))[0])
                self.assertFalse((await speak("侧灯换黄光"))[1])
                self.assertEqual((await speak("两边"))[1][0].act, 3)
                self.assertEqual((await speak("把它切成白光"))[1][0].groups, 192)
                self.assertFalse((await speak("开侧灯"))[1])
                self.assertFalse((await speak("左边", False))[1])
                self.assertEqual((await speak("右边"))[1][0].groups, 64)
                self.assertFalse((await speak("右边"))[1])
                await speak("开侧灯")
                with patch("app.services.light_language.time.time", return_value=1e11):
                    self.assertFalse((await speak("左边"))[1])
                llm.assert_not_awaited()

    async def test_short_replies_reuse_only_the_live_question(self):
        with tempfile.TemporaryDirectory() as temp, \
             patch.object(database, "settings", replace(database.settings, db_path=temp+"/test.db", firmware_dir=temp+"/fw")), \
             patch.object(ai_agent, "settings", replace(ai_agent.settings, llm_api_key="test-only")), \
             patch.object(ai_agent, "_call_llm", new_callable=AsyncMock) as llm:
            database.init_db()
            with database.get_conn() as conn:
                device = database.ensure_device(conn, "SHORT")
                async def ask(text, hw=True, mask=0, base=1):
                    result = await ai_agent.run_voice_agent(conn, device, [], text, False,
                        {"test_board": True, "ch_mask": mask, "mode": base, "battery_pct": 9}, hardware=hw)
                    self.assertNotIn("圆屏电量", result[0])
                    return [(a.groups, a.act) for a in result[1]]

                for hw in (True, False):
                    for i, numeral in enumerate("一二三四五六七八", 1):
                        for target in (f"{i}号。", f"{numeral}号灯", str(i)):
                            self.assertFalse(await ask("打开一组灯", hw, base=3))
                            self.assertEqual(await ask(target, hw), [(1 << (i - 1), 3)])
                    self.assertFalse(await ask("关闭", hw))
                    self.assertEqual(await ask("就选二号", hw), [(2, 0)])
                    self.assertFalse(await ask("顶灯", hw))
                    self.assertEqual(await ask("爆闪。", hw, 0x44444444), [(8, 4)])
                    self.assertEqual(await ask("爆闪。", hw, 0x44444444), [(255, 4)])
                    self.assertEqual(await ask("黄光", hw, 0x1001), [(9, 3)])
                    self.assertFalse(await ask("爆闪", hw))
                    self.assertFalse(await ask("9号", hw))
                    self.assertEqual(await ask("2号", hw), [(2, 4)])
                    self.assertFalse(await ask("打开侧灯", hw))
                    self.assertFalse(await ask("2号", hw))
                    self.assertFalse(await ask("日行", hw, 0x1))
                    self.assertEqual(await ask("七号", hw), [(64, 2)])
                    self.assertFalse(await ask("打开", hw))
                    self.assertFalse(await ask("取消", hw))
                    self.assertFalse(await ask("2号", hw))
                    self.assertEqual(await ask("关掉", hw), [(2, 0)])
                    with patch("app.services.light_language.time.time", return_value=1):
                        self.assertFalse(await ask("打开", hw))
                    self.assertFalse(await ask("2号", hw))
                    self.assertFalse(await ask("取消", hw))
                await ask("打开", True)
                await ask("关闭", False)
                self.assertEqual(await ask("2号", True), [(2, 1)])
                self.assertEqual(await ask("2号", False), [(2, 0)])
                self.assertFalse(await ask("不要爆闪"))
                llm.assert_not_awaited()

                llm.return_value = ("你想打开几号灯？", [])
                self.assertFalse(await ask("我想打开一组辅助照明灯试试"))
                self.assertEqual(await ask("2号。"), [(2, 1)])
                llm.assert_awaited_once()
                llm.return_value = ("好的", [VoiceAction(type="group_set", groups=2, act=4)])
                self.assertFalse(await ask("如果下雨就打开顶灯"))

    async def test_slow_model_does_not_block_light_commands_or_overdraw_quota(self):
        from app.routers import voice
        from app.schemas import VoiceChatRequest

        async def slow_model(**kwargs):
            # An immediate write on a separate connection must succeed while
            # the model is running. Only one reply may use the last turn.
            with database.get_conn() as other:
                other.execute("PRAGMA busy_timeout=0")
                other.execute("BEGIN IMMEDIATE")
            fast = await voice.hardware_voice_chat(VoiceChatRequest(
                device_id="RACE", text="打开顶灯", context={"has_camp_module": False}))
            self.assertEqual(fast.actions[0].groups, 8)
            return "你好", []

        with tempfile.TemporaryDirectory() as temp, \
             patch.object(database, "settings", replace(database.settings, db_path=temp+"/test.db", firmware_dir=temp+"/fw")), \
             patch.object(ai_agent, "settings", replace(ai_agent.settings, llm_api_key="test-only")), \
             patch.object(ai_agent, "_call_llm", new=slow_model):
            database.init_db()
            with database.get_conn() as conn:
                database.ensure_device(conn, "RACE", has_camp_module=True)
                conn.execute("UPDATE devices SET today_limit=1")
            with self.assertRaises(hw.HTTPException) as denied:
                await voice.voice_chat(VoiceChatRequest(device_id="RACE", text="记住叫我小王"))
            self.assertEqual(denied.exception.status_code, 429)
            with database.get_conn() as conn:
                row = database.ensure_device(conn, "RACE")
                self.assertEqual((row["today_used"], row["has_camp_module"]), (1, 1))

    async def test_model_cannot_invent_strobe_party_or_conditional_actions(self):
        row = {"role_id": "pro", "memory_enabled": False}
        for phrase, action in (("打开顶灯和左侧灯", VoiceAction(type="group_set", groups=8, act=4)),
                               ("打开顶灯和左侧灯", VoiceAction(type="party", on=True)),
                               ("如果下雨就打开顶灯", VoiceAction(type="group_set", groups=8, act=1))):
            with patch.object(ai_agent, "settings", replace(ai_agent.settings, llm_api_key="test-only")), \
                 patch.object(ai_agent, "_call_llm", new=AsyncMock(return_value=("好的", [action]))):
                result = await ai_agent.run_voice_agent(None, row, [], phrase, False, {})
                self.assertEqual(result[1], [], phrase)

    async def test_phone_fallback_never_turns_a_mention_into_a_command(self):
        row = {"role_id": "pro", "memory_enabled": False}
        with patch.object(ai_agent, "settings", replace(ai_agent.settings, llm_api_key="test-only")), \
             patch.object(ai_agent, "_call_llm", new=AsyncMock(side_effect=TimeoutError)):
            for text in ("不要打开顶灯", "顶灯亮着吗", "娱乐模式是什么", "别全关", "打开顶灯和左侧灯"):
                _, actions, _ = await ai_agent.run_voice_agent(None, row, [], text, False, {})
                self.assertEqual(actions, [], text)

    async def test_unavailable_readings_and_actual_pose(self):
        row = {"role_id": "pro", "memory_enabled": False}
        with patch.object(ai_agent, "_call_llm", new_callable=AsyncMock) as llm:
            for hardware in (True, False):
                for text in ("现在侧倾多少", "圆屏电量", "电瓶电压"):
                    answer, actions, _ = await ai_agent.run_voice_agent(
                        None, row, [], text, False, {"battery_v": None, "roll": None}, hardware=hardware)
                    self.assertIn("无法读取", answer)
                    self.assertFalse(actions)
                state = {"roll": 7.4, "pitch": -2.0, "battery_pct": 37, "ch_mask": 4096}
                self.assertIn("顶灯白光", ai_agent._state_lines(state))
                for text, value in (("当前俯仰多少度", "-2.0°"), ("电量还剩多少", "37%")):
                    result = await ai_agent.run_voice_agent(None, row, [], text, False, state, hardware=hardware)
                    self.assertIn(value, result[0])
            llm.assert_not_awaited()

    async def test_billing_failure_has_actionable_message_without_fallback_actions(self):
        response = httpx.Response(400, json={'error': {'code': 'Arrearage'}},
                                 request=httpx.Request('POST', 'https://model.example/chat'))
        error = httpx.HTTPStatusError('upstream failed', request=response.request, response=response)
        with patch.object(ai_agent, 'settings', replace(ai_agent.settings, llm_api_key='test-only')), \
             patch.object(ai_agent, '_call_llm', new=AsyncMock(side_effect=error)):
            with self.assertRaises(hw.HTTPException) as caught:
                await ai_agent.run_voice_agent(None, {'role_id': 'pro', 'memory_enabled': False}, [],
                    '今天路上有什么好玩的', False, {}, hardware=True)
            self.assertEqual(caught.exception.status_code, 503)
            self.assertIn('计费', caught.exception.detail)


if __name__=='__main__': unittest.main()
