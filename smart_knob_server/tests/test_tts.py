from __future__ import annotations

import os
import importlib
import tempfile
import unittest
from contextlib import contextmanager
from dataclasses import replace
from unittest.mock import patch

import httpx
from fastapi.testclient import TestClient

_tmp = tempfile.TemporaryDirectory()
os.environ["DB_PATH"] = _tmp.name + "/tts.db"

from app.main import app
from app.services import tts
from app.services import http_client as transport
main = importlib.import_module('app.main')

HTTP_CLIENT = httpx.AsyncClient


class TtsTests(unittest.TestCase):
    def setUp(self):
        tts._cache.clear()
        self.config = patch.object(tts, "settings", replace(tts.settings, llm_api_key="mock-key"))
        self.config.start()
        self.access = patch.object(main, 'settings', replace(main.settings, enable_test_access=True, api_access_token=''))
        self.access.start()
        self.client = TestClient(app)
        self.client.__enter__()

    def tearDown(self):
        self.client.__exit__(None, None, None)
        self.config.stop()
        self.access.stop()

    @contextmanager
    def mock_upstream(self, response, seen):
        def handler(request):
            seen.append(request)
            return response
        with patch.dict(transport._clients, clear=True), patch.object(tts.httpx, "AsyncClient", side_effect=lambda **kwargs:
                            HTTP_CLIENT(transport=httpx.MockTransport(handler), **kwargs)):
            yield

    def test_all_tones_and_preview_cache(self):
        self.assertEqual(len(self.client.get('/api/v1/voice/voices').json()['voices']), 4)
        seen = []
        with self.mock_upstream(httpx.Response(200, json={"output": {"audio": {
            "url": "https://audio.example.com/sample.mp3"}}}), seen):
            for tone in tts.VOICES:
                body = {"device_id": "TTS-TEST", "tone_id": tone}
                result = self.client.post('/api/v1/voice/tts', json=body)
                self.assertEqual(result.status_code, 200, result.text)
                self.assertEqual(result.json()['voice'], tts.VOICES[tone]['voice'])
                again = self.client.post('/api/v1/voice/tts', json=body)
                self.assertTrue(again.json()['cached'])
        self.assertEqual(len(seen), 4)

    def test_selected_tone_and_no_chat_quota_charge(self):
        device = "TTS-SELECT"
        self.client.put(f'/api/v1/devices/{device}/ai-config', json={"tone_id": "zh_female_clear"})
        seen = []
        with self.mock_upstream(httpx.Response(200, json={"output": {"audio": {
            "url": "https://audio.example.com/reply.mp3"}}}), seen):
            result = self.client.post('/api/v1/voice/tts', json={"device_id": device, "text": "顶灯已开启"})
        self.assertEqual(result.json()['tone_id'], 'zh_female_clear')
        self.assertEqual(self.client.get(f'/api/v1/devices/{device}/quota').json()['today_used'], 0)

    def test_bad_input(self):
        for extra in ({"tone_id": "missing"}, {"text": " "}, {"text": "x" * 501}, {"language": "invalid"}):
            result = self.client.post('/api/v1/voice/tts', json={"device_id": "TTS-TEST", **extra})
            self.assertEqual(result.status_code, 422, result.text)

    def test_oss_url_is_upgraded_to_https(self):
        with self.mock_upstream(httpx.Response(200, json={"output": {"audio": {
            "url": "http://dashscope-result-bj.oss-cn-beijing.aliyuncs.com/sample.mp3?sig=test"}}}), []):
            result = self.client.post('/api/v1/voice/tts', json={"device_id": "TTS-TEST"})
        self.assertEqual(result.status_code, 200)
        self.assertTrue(result.json()['audio_url'].startswith('https://'))

    def test_upstream_error_is_sanitized(self):
        with self.mock_upstream(httpx.Response(403, text="secret upstream details"), []):
            result = self.client.post('/api/v1/voice/tts', json={"device_id": "TTS-TEST"})
        self.assertEqual(result.status_code, 502)
        self.assertNotIn("secret", result.text)


if __name__ == '__main__':
    unittest.main()
