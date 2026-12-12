"""Role changes over one live dial session, with no paid upstream calls."""
import tempfile
import unittest
from dataclasses import replace
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from app import database
from app.routers import devices, hardware_voice as hw, voice
from app.schemas import UpdateAiConfigRequest, VoiceAction, VoiceChatRequest
from app.services import ai_agent
from app.services.persona import PERSONAS, persona


class PersonaTests(unittest.IsolatedAsyncioTestCase):
    device = "OJOY-ROLE"
    tone = "zh_female_radio"

    def setUp(self):
        temp = self.enterContext(tempfile.TemporaryDirectory())
        self.enterContext(patch.object(database, "settings", replace(
            database.settings, db_path=temp+"/test.db", firmware_dir=temp+"/fw")))
        self.enterContext(patch.object(ai_agent, "settings", replace(
            ai_agent.settings, llm_api_key="offline-test")))
        self.model = self.enterContext(patch.object(ai_agent, "_call_llm", new_callable=AsyncMock))
        database.init_db()
        self.configure(role_id="pro", tone_id=self.tone)

    def configure(self, **fields):
        return devices.update_ai_config(self.device, UpdateAiConfigRequest(**fields))

    async def ask(self, text, hardware=True):
        chat = voice.hardware_voice_chat if hardware else voice.voice_chat
        return await chat(VoiceChatRequest(device_id=self.device, text=text,
                                          context={"test_board": True, "ch_mask": 0}))

    async def test_same_live_socket_switches_both_ways_before_next_speech(self):
        ws = SimpleNamespace(send_json=AsyncMock(), send_bytes=AsyncMock())
        session = hw.Session(ws, self.device)
        session.continuous = True
        session.rpc = AsyncMock(return_value={"test_board": True, "ch_mask": 0})
        session.play = AsyncMock()
        with patch.object(hw, "require_audio_decoder"), patch.object(
                hw, "recognize", new=AsyncMock(return_value="你是谁？")):
            for turn, role in enumerate(("pro", "humor", "pro"), start=1):
                self.configure(role_id=role)
                session.turn_id = turn
                await session.turn(bytes(6400))
                self.assertEqual(session.play.await_count, turn)
                result, tone, _ = session.play.await_args.args
                self.assertEqual((tone, result.reply), (self.tone, persona(role).introduction))
                self.assertEqual(result.actions, [])
                self.assertIn(result.reply, [call.args[0].get("text") for call in
                    ws.send_json.await_args_list if call.args[0].get("turn") == turn])
        self.model.assert_not_awaited()

    async def test_fast_replies_share_actions_but_not_style(self):
        for hardware in (True, False):
            for phrase in ("打开顶灯", "关闭全车灯", "打开娱乐模式", "白光亮度50%", "顶灯换黄光"):
                results = {}
                for role in PERSONAS:
                    self.configure(role_id=role)
                    result = await self.ask(phrase, hardware)
                    self.assertEqual(result.mode, "local_fast", phrase)
                    results[role] = result
                self.assertEqual(len({r.reply for r in results.values()}), 4, phrase)
                self.assertTrue(all(r.actions == results["pro"].actions for r in results.values()))
                self.assertGreater(len(results["humor"].reply), len(results["pro"].reply))
        self.model.assert_not_awaited()

    async def test_followup_survives_switch_and_status_stays_factual(self):
        self.assertFalse((await self.ask("打开一组灯")).actions)
        self.configure(role_id="humor")
        result = await self.ask("2号")
        self.assertEqual(result.actions, [VoiceAction(type="group_set", groups=2, act=1)])
        self.assertIn("A柱直射灯已设为白光", result.reply)
        self.assertIn("几号灯", (await self.ask("爆闪")).reply)
        self.assertFalse((await self.ask("先别打开顶灯")).actions)
        self.assertIn("无法读取", (await self.ask("电瓶电压")).reply)
        self.model.assert_not_awaited()

    async def test_chat_does_not_copy_minimal_persona_or_erase_owner_facts(self):
        self.model.return_value = ("收到。", [])
        await self.ask("记住叫我老王")
        await self.ask("你是谁")
        self.configure(role_id="humor")
        reply = await self.ask("有点无聊，陪我聊聊吧")
        self.assertEqual(self.model.await_count, 2)
        self.assertGreater(len(reply.reply), 10)
        self.assertFalse(reply.actions)
        args = self.model.await_args.kwargs
        prompt = args["system_prompt"]
        self.assertIn("幽默旅途搭子", prompt)
        self.assertNotIn("三十字内", prompt)
        self.assertIn("老王", prompt)
        self.assertIn("记住叫我老王", [msg["content"] for msg in args["history"]])
        self.assertNotIn("收到。", [msg["content"] for msg in args["history"]])
        self.assertNotIn(persona("pro").introduction, [msg["content"] for msg in args["history"]])
        self.model.return_value = ("北京。", [])
        self.assertEqual((await self.ask("中国首都是哪里？", False)).reply, "北京。")
        self.assertIn("幽默旅途搭子", self.model.await_args.kwargs["system_prompt"])
        self.assertEqual(devices.get_quota(self.device).today_used, 4)

    async def test_partial_updates_preserve_other_settings(self):
        self.configure(enabled=False, memory_enabled=False)
        settings = self.configure(role_id="humor")
        self.assertEqual(settings.tone_id, self.tone)
        settings = self.configure(tone_id="zh_female_clear")
        self.assertEqual(settings.role_id, "humor")
        self.assertFalse(settings.ai_enabled)
        self.assertFalse(settings.memory_enabled)
        with self.assertRaises(ValueError):
            self.configure(role_id="typo")
        self.assertEqual(devices.get_quota(self.device).role_id, "humor")

    async def test_goodbye_cache_separates_roles_with_same_tone(self):
        ws = SimpleNamespace(send_json=AsyncMock(), send_bytes=AsyncMock())
        session = hw.Session(ws, self.device)
        requested = []

        async def packets(text, tone, *args, **kwargs):
            requested.append((text, tone))
            yield text.encode()

        with patch.dict(hw._farewells, {}, clear=True), patch.object(session, "voice_packets", packets):
            for turn, role in enumerate(("pro", "humor", "pro"), start=1):
                self.configure(role_id=role)
                await session.farewell(turn)
                self.assertEqual(ws.send_bytes.await_args.args[0], persona(role).goodbye.encode())
        self.assertEqual(requested, [(persona(r).goodbye, self.tone) for r in ("pro", "humor")])
        self.assertEqual(devices.get_quota(self.device).today_used, 0)
