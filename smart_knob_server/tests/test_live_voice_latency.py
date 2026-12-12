"""Explicit low-cost probe: one real LLM, one real TTS, one native ASR probe.

The two WebSocket turns use fixture STT and simulated ACK, so they measure the
post-ASR first-PCM path, NOT a successful physical-device ASR round trip.
All data stays in memory or a temporary database. Never prints signed URLs/keys.
Run from server directory: python -c "import runpy; runpy.run_path('tests/test_live_voice_latency.py', run_name='__main__')"
"""
import asyncio
import json
import logging
import os
import tempfile
import time
from dataclasses import replace
from unittest.mock import AsyncMock, patch


def main():
    logging.getLogger('httpx').setLevel(logging.WARNING)
    with tempfile.TemporaryDirectory() as temp:
        os.environ['DB_PATH'] = temp + '/latency.db'
        os.environ['FIRMWARE_DIR'] = temp + '/firmware'
        from fastapi.testclient import TestClient
        from app.main import app
        from app.routers import hardware_voice as hw
        from app.services import ai_agent, hardware_audio as audio
        from app.services.http_client import server_http_pool

        token = 'latency-test-token'
        headers = {'Authorization': 'Bearer ' + token, 'Device-Id': '02:11:22:33:44:77'}
        received_pcm = bytearray()
        with patch.object(hw, 'settings', replace(hw.settings, api_access_token=token, enable_test_access=True)), \
             patch.object(hw, 'recognize', new=AsyncMock(return_value='打开顶灯')):
            with TestClient(app) as client:
                with client.websocket_connect('/api/v1/hardware/voice', headers=headers) as socket:
                    socket.send_json({'type': 'hello', 'version': 1,
                        'audio_params': {'format': 'pcm', 'sample_rate': 16000, 'channels': 1}})
                    assert socket.receive_json()['type'] == 'hello'
                    for turn in (1, 2):
                        socket.send_json({'type': 'listen', 'state': 'start', 'mode': 'manual', 'turn': turn})
                        for _ in range(10):
                            socket.send_bytes(b'\xd0\x07\x30\xf8' * 160)
                        start = time.monotonic()
                        socket.send_json({'type': 'listen', 'state': 'stop'})
                        stages = {}
                        current = None
                        stage_start = start
                        first_pcm = None
                        text_ms = None
                        binary = bytearray()
                        while True:
                            event = socket.receive()
                            now = time.monotonic()
                            if event.get('bytes') is not None:
                                if first_pcm is None:
                                    first_pcm = round((now - start) * 1000, 1)
                                binary.extend(event['bytes'])
                                continue
                            data = json.loads(event['text'])
                            assert data['turn'] == turn
                            kind = data.get('type')
                            if kind == 'processing':
                                if current:
                                    stages[current] = round((now - stage_start) * 1000, 1)
                                current, stage_start = data['stage'], now
                            elif kind in ('get_state', 'apply'):
                                socket.send_json({'type': 'ack', 'id': data['id'], 'ok': True, 'state': {'brightness': 80}})
                            elif kind == 'alert':
                                raise AssertionError('sanitized_voice_error:' + data.get('code', 'unknown'))
                            elif kind == 'tts' and data.get('state') == 'sentence_start':
                                text_ms = round((now - start) * 1000, 1)
                            elif kind == 'tts' and data.get('state') == 'stop' and binary:
                                break
                        assert first_pcm is not None and len(binary) > 3200 and audio.rms(bytes(binary)) > 20
                        if turn == 1:
                            received_pcm.extend(binary)
                        print(json.dumps({'probe': 'websocket_post_asr', 'asr': 'fixture', 'ack': 'simulated',
                            'cache': 'cold' if turn == 1 else 'warm', 'first_pcm_ms': first_pcm,
                            'reply_text_ms': text_ms, 'stage_ms': stages, 'pcm_bytes': len(binary)}), flush=True)

        async def probes():
            async with server_http_pool():
                started = time.monotonic()
                try:
                    reply, actions = await ai_agent._call_llm('请只用一句简短中文回答，不控制设备。', [], '你好', False, hardware=True)
                    print(json.dumps({'probe': 'live_llm', 'elapsed_ms': round((time.monotonic()-started)*1000, 1),
                        'reply_chars': len(reply), 'actions': len(actions)}), flush=True)
                except Exception as error:
                    print(json.dumps({'probe': 'live_llm', 'elapsed_ms': round((time.monotonic()-started)*1000, 1),
                        'error_type': type(error).__name__}), flush=True)
                started = time.monotonic()
                with patch.object(audio, 'settings', replace(audio.settings, asr_model='qwen-audio-3.1-asr-flash')):
                    try:
                        text = await audio.recognize(bytes(received_pcm[:480000]))
                        print(json.dumps({'probe': 'live_native_asr_31', 'elapsed_ms': round((time.monotonic()-started)*1000, 1),
                            'recognized_roof': '顶灯' in text}), flush=True)
                    except audio.AsrError as error:
                        print(json.dumps({'probe': 'live_native_asr_31', 'elapsed_ms': round((time.monotonic()-started)*1000, 1),
                            'code': error.code, 'provider_code': error.provider_code, 'reason': error.reason}), flush=True)
        asyncio.run(probes())


if __name__ == '__main__':
    main()
