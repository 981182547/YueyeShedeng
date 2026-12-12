"""ASR wire protocol, sanitized diagnostics and bounded PCM cache; no network."""
import asyncio
import base64
import io
import json
import os
import unittest
import wave
from dataclasses import replace
from unittest.mock import patch

import httpx
from fastapi import HTTPException
from app.services import hardware_audio as audio

HTTP_CLIENT = httpx.AsyncClient
PCM = b'\x01\x00' * 3200


class AudioTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.config = patch.object(audio, 'settings', replace(audio.settings,
            llm_api_key='test-only', llm_base_url='https://workspace.example/compatible-mode/v1',
            asr_model='qwen3-asr-flash', asr_url='', asr_timeout_sec=1))
        self.config.start()
        self.env = patch.dict(os.environ, {'ASR_API_KEY': ''})
        self.env.start()
        audio._pcm_cache.clear()
        audio._pcm_cache_bytes = 0

    def tearDown(self):
        self.config.stop()
        self.env.stop()
        audio._pcm_cache.clear()
        audio._pcm_cache_bytes = 0

    def upstream(self, handler):
        return patch.object(audio.httpx, 'AsyncClient', side_effect=lambda **kw:
            HTTP_CLIENT(transport=httpx.MockTransport(handler), **kw))

    async def test_wav_header_matches_actual_pcm_and_openai_protocol(self):
        def handler(request):
            self.assertEqual(str(request.url), 'https://workspace.example/compatible-mode/v1/chat/completions')
            body = json.loads(request.content)
            self.assertFalse(body['stream'])
            self.assertEqual(body['model'], 'qwen3-asr-flash')
            uri = body['messages'][0]['content'][0]['input_audio']['data']
            prefix, data = uri.split(',', 1)
            self.assertEqual(prefix, 'data:audio/wav;base64')
            with wave.open(io.BytesIO(base64.b64decode(data))) as wav:
                self.assertEqual((wav.getframerate(), wav.getnchannels(), wav.getsampwidth()), (16000, 1, 2))
                self.assertEqual(wav.readframes(wav.getnframes()), PCM)
            return httpx.Response(200, json={'choices': [{'message': {'content': ' 打开顶灯 '}}]})
        with self.upstream(handler):
            self.assertEqual(await audio.recognize(PCM), '打开顶灯')

    async def test_audio_31_model_uses_native_wire_protocol(self):
        def handler(request):
            self.assertEqual(request.url.path, '/api/v1/services/aigc/multimodal-generation/generation')
            body = json.loads(request.content)
            self.assertEqual(body['parameters'], {'format': 'wav', 'sample_rate': '16000'})
            self.assertIn('input', body)
            self.assertNotIn('messages', body)
            return httpx.Response(200, json={'output': {'text': '打开顶灯'}})
        with patch.object(audio, 'settings', replace(audio.settings, asr_model='qwen-audio-3.1-asr-flash')), self.upstream(handler):
            self.assertEqual(await audio.recognize(PCM), '打开顶灯')

    async def test_billing_400_is_explicit_and_never_retried_or_leaked(self):
        count = 0
        secret = 'PRIVATE_UPSTREAM_TOKEN_URL_AUDIO'
        def handler(request):
            nonlocal count
            count += 1
            return httpx.Response(400, json={'error': {'code': 'Arrearage', 'message': secret}})
        with self.upstream(handler), self.assertLogs(audio.logger, level='WARNING') as logs:
            with self.assertRaises(audio.AsrError) as caught:
                await audio.recognize(PCM)
        self.assertEqual(caught.exception.code, 'asr_billing')
        self.assertEqual(caught.exception.status_code, 503)
        self.assertIn('欠费', caught.exception.detail)
        self.assertIn('provider_code=Arrearage', ' '.join(logs.output))
        self.assertNotIn(secret, ' '.join(logs.output) + caught.exception.detail)
        self.assertEqual(count, 1)

    async def test_error_categories_and_untrusted_provider_code(self):
        for status, code in ((401, 'asr_access'), (429, 'asr_rate_limit'), (400, 'asr_request'), (500, 'asr_upstream')):
            failure = audio.asr_failure(httpx.Response(status, json={'error': {
                'code': 'sk-private-value', 'message': 'Invalid audio format private-url'}}))
            self.assertEqual(failure.code, code)
            self.assertEqual(failure.provider_code, 'other')
            self.assertEqual(failure.reason, 'audio_format' if status == 400 else code)
        for body in ({'error': {'code': {}}}, [], None):
            self.assertEqual(audio.asr_failure(httpx.Response(400, json=body)).code, 'asr_request')
        self.assertEqual(audio.asr_failure(httpx.Response(400, text='not-json')).code, 'asr_request')

    async def test_timeout_and_invalid_response(self):
        async def slow(request):
            await asyncio.sleep(1)
        with patch.object(audio, 'settings', replace(audio.settings, asr_timeout_sec=.01)), self.upstream(slow):
            with self.assertRaises(audio.AsrError) as caught:
                await audio.recognize(PCM)
            self.assertEqual(caught.exception.code, 'asr_timeout')
        for body in ({}, {'choices': [{'message': {'content': None}}]}):
            with self.upstream(lambda r: httpx.Response(200, json=body)):
                with self.assertRaises(audio.AsrError) as caught:
                    await audio.recognize(PCM)
                self.assertEqual(caught.exception.code, 'asr_response')

    async def test_bad_pcm_or_incompatible_model_fails_before_network(self):
        with patch.object(audio.httpx, 'AsyncClient') as client:
            for pcm in (b'', PCM + b'\x00', b'RIFF' + PCM, PCM * 100):
                with self.assertRaises(HTTPException):
                    await audio.recognize(pcm)
            for model in ('qwen3-asr-flash-realtime', 'qwen3-asr-flash-filetrans', 'qwen-audio-3.1-asr-flash-streaming'):
                with patch.object(audio, 'settings', replace(audio.settings, asr_model=model)):
                    with self.assertRaises(audio.AsrError):
                        await audio.recognize(PCM)
            client.assert_not_called()

    async def test_pcm_cache_hit_copies_container_and_ttl_expiry(self):
        requests = []
        def handler(request):
            requests.append(request)
            return httpx.Response(200, content=b'mp3')
        url = 'https://audio.example/sample?private-signature=never-log'
        with self.upstream(handler), patch.object(audio, 'encode_reply', side_effect=lambda _: [PCM]) as decode:
            first = await audio.download_reply(url)
            first.clear()
            self.assertEqual(await audio.download_reply(url), [PCM])
            self.assertEqual(len(requests), 1)
            self.assertEqual(decode.call_count, 1)
            expires, packets, size = audio._pcm_cache[url]
            audio._pcm_cache[url] = (0, packets, size)
            self.assertEqual(await audio.download_reply(url), [PCM])
            self.assertEqual(len(requests), 2)

    async def test_pcm_cache_lru_and_total_memory_bound(self):
        with self.upstream(lambda r: httpx.Response(200, content=b'mp3')), \
             patch.object(audio, 'encode_reply', return_value=[PCM]), \
             patch.object(audio, 'PCM_CACHE_MAX_ENTRIES', 2), \
             patch.object(audio, 'PCM_CACHE_MAX_BYTES', len(PCM) * 2):
            for key in ('a', 'b', 'a', 'c'):
                await audio.download_reply('https://audio.example/' + key)
            self.assertEqual(list(audio._pcm_cache), ['https://audio.example/a', 'https://audio.example/c'])
            self.assertEqual(audio._pcm_cache_bytes, len(PCM) * 2)
            self.assertLessEqual(audio._pcm_cache_bytes, audio.PCM_CACHE_MAX_BYTES)


if __name__ == '__main__':
    unittest.main()
