"""LLM adapter tests with a mock HTTP upstream; no API keys or billing."""
from __future__ import annotations

import json
import os
import unittest
from dataclasses import replace
from unittest.mock import patch

import httpx

from app.config import _llm_api_key, _optional_bool, settings
from app.services import ai_agent

HTTP_CLIENT = httpx.AsyncClient


def sse(delta: dict, finish=None) -> str:
    return "data: " + json.dumps({"choices": [{"delta": delta, "finish_reason": finish}]}) + "\n\n"


class ConfigTests(unittest.TestCase):
    def test_key_alias_and_precedence(self):
        with patch.dict(os.environ, {"LLM_API_KEY": "", "DASHSCOPE_API_KEY": "test-dashscope"}):
            self.assertEqual(_llm_api_key(), "test-dashscope")
            os.environ["LLM_API_KEY"] = "test-generic"
            self.assertEqual(_llm_api_key(), "test-generic")

    def test_optional_thinking(self):
        for value, expected in (("", None), ("true", True), ("false", False)):
            with patch.dict(os.environ, {"LLM_ENABLE_THINKING": value}):
                self.assertIs(_optional_bool("LLM_ENABLE_THINKING"), expected)


class AdapterTests(unittest.IsolatedAsyncioTestCase):
    async def test_hardware_disables_thinking_keeps_model_and_bounds_reply(self):
        seen = []
        def upstream(request):
            seen.append(json.loads(request.content))
            return httpx.Response(200, json={'choices': [{'finish_reason': 'stop', 'message': {'content': '您好'}}]})
        with patch.object(ai_agent, 'settings', replace(settings, llm_api_key='test-only', llm_model='qwen4-max',
            llm_base_url='https://test.invalid', hardware_model='', llm_stream=False, llm_enable_thinking=True)), patch.object(ai_agent.httpx, 'AsyncClient',
            side_effect=lambda **kw: HTTP_CLIENT(transport=httpx.MockTransport(upstream), **kw)):
            await ai_agent._call_llm('test', [], '你好', False, hardware=True)
        self.assertEqual(seen[0]['model'], 'qwen4-max')
        self.assertIs(seen[0]['enable_thinking'], False)
        self.assertLessEqual(seen[0]['max_tokens'], 128)
        self.assertNotIn('extra_body', seen[0])

    async def test_dial_flash_fallback_only_on_model_rejection(self):
        config = replace(settings, llm_model="qwen4-max", hardware_model="qwen3.8-flash",
                         llm_api_key="mock", llm_stream=False)
        calls = []
        def handle(request):
            calls.append(json.loads(request.content)["model"])
            if len(calls) == 1:
                return httpx.Response(404, json={"error":{"code":"model_not_found"}})
            return httpx.Response(200, json={"choices":[{"finish_reason":"stop","message":{"content":"你好"}}]})
        with patch.object(ai_agent, "settings", config), patch.object(ai_agent.httpx, "AsyncClient",
                side_effect=lambda **kw: HTTP_CLIENT(transport=httpx.MockTransport(handle), **kw)):
            await ai_agent._call_llm("test", [], "hello", False, hardware=True)
            await ai_agent._call_llm("test", [], "hello", False)
        self.assertEqual(calls, ["qwen3.8-flash", "qwen4-max", "qwen4-max"])

    async def invoke(self, response, *, stream=True, camp=False, timeout=2):
        def upstream(request):
            body = json.loads(request.content)
            self.assertEqual(body["model"], "qwen4-max")
            self.assertEqual(body["enable_thinking"], True)
            self.assertNotIn("extra_body", body)
            self.assertEqual(body["tool_choice"], "auto")
            self.assertEqual(body["stream"], stream)
            tool_names = [tool["function"]["name"] for tool in body["tools"]]
            self.assertEqual("open_camp_control" in tool_names, camp)
            return response

        config = replace(settings, llm_api_key="test-only", llm_model="qwen4-max",
                         llm_stream=stream, llm_enable_thinking=True, llm_timeout_sec=timeout)
        with patch.object(ai_agent, "settings", config), patch.object(
            ai_agent.httpx, "AsyncClient",
            side_effect=lambda **kwargs: HTTP_CLIENT(transport=httpx.MockTransport(upstream), **kwargs),
        ):
            return await ai_agent._call_llm("test", [], "打开顶灯", camp)

    async def test_streamed_content_excludes_reasoning(self):
        text = sse({"reasoning_content": "test reasoning, not a user reply"})
        text += 'data: {"choices": [], "usage": {}}\n\n'
        text += sse({"content": "您好"}) + sse({"content": "！"}, "stop")
        text += "data: [DONE]\n\n"
        reply, actions = await self.invoke(httpx.Response(200, text=text))
        self.assertEqual(reply, "您好！")
        self.assertEqual(actions, [])

    async def test_fragmented_parallel_tools(self):
        text = sse({"tool_calls": [
            {"index": 0, "function": {"name": "control_lights", "arguments": '{"groups":'}},
            {"index": 1, "function": {"name": "set_brightness", "arguments": '{"duty":'}},
        ]})
        text += sse({"tool_calls": [
            {"index": 1, "function": {"arguments": '55}'}},
            {"index": 0, "function": {"arguments": '8,"act":0}'}},
        ]}, "tool_calls")
        reply, actions = await self.invoke(httpx.Response(200, text=text))
        self.assertEqual(actions[0].groups, 8)
        self.assertEqual(actions[0].act, 0)
        self.assertEqual(actions[1].duty, 55)
        self.assertIn("关闭", reply)

    async def test_non_streamed_response(self):
        reply, _ = await self.invoke(httpx.Response(200, json={
            "choices": [{"finish_reason": "stop", "message": {"content": "您好"}}],
        }), stream=False)
        self.assertEqual(reply, "您好")

    async def test_truncated_response_is_rejected(self):
        for finish in ("length", None):
            with self.subTest(finish=finish), self.assertRaises(ValueError):
                await self.invoke(httpx.Response(200, text=sse({"content": "partial"}, finish)))

    async def test_invalid_arguments_are_rejected(self):
        for args in ('{', '{}', '{"groups":256,"act":1}', '{"groups":8,"act":9}'):
            text = sse({"tool_calls": [{"index": 0, "function": {
                "name": "control_lights", "arguments": args,
            }}]}, "tool_calls")
            with self.subTest(args=args), self.assertRaises(ValueError):
                await self.invoke(httpx.Response(200, text=text))

    async def test_camp_is_page_navigation_only(self):
        text = sse({"tool_calls": [{"index": 0, "function": {
            "name": "open_camp_control", "arguments": '{}',
        }}]}, "tool_calls")
        _, actions = await self.invoke(httpx.Response(200, text=text), camp=True)
        self.assertEqual(actions[0].type, "open_camp_tab")
        with self.assertRaises(ValueError):
            await self.invoke(httpx.Response(200, text=text), camp=False)

    async def test_upstream_auth_error_is_not_success(self):
        with self.assertRaises(httpx.HTTPStatusError):
            await self.invoke(httpx.Response(401, json={"error": "Invalid API key"}))


if __name__ == "__main__":
    unittest.main()
