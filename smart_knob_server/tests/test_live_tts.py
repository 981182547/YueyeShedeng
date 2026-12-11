"""Use real Bailian credentials for four voice previews and one AI reply.

Creates an isolated temporary database; saves MP3s under ignored data/tts_samples.
"""
from __future__ import annotations

import os
import tempfile
import time
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

_tmp = tempfile.TemporaryDirectory()
os.environ["DB_PATH"] = str(Path(_tmp.name) / "live_tts.db")

from app.main import app


def run():
    output = Path(__file__).resolve().parents[1] / "data" / "tts_samples"
    output.mkdir(parents=True, exist_ok=True)
    with TestClient(app) as client, httpx.Client(timeout=30, follow_redirects=True) as downloader:
        voices = client.get('/api/v1/voice/voices').json()['voices']
        for tone in voices:
            start = time.monotonic()
            result = client.post('/api/v1/voice/tts', json={
                "device_id": "LIVE-TTS-TEST", "tone_id": tone['id'],
            })
            assert result.status_code == 200, result.text
            audio = downloader.get(result.json()['audio_url'])
            audio.raise_for_status()
            assert len(audio.content) > 1000, "Empty audio"
            assert audio.content[:3] == b'ID3' or audio.content[0] == 0xFF, "Not an MP3"
            target = output / (tone['id'] + '.mp3')
            target.write_bytes(audio.content)
            again = client.post('/api/v1/voice/tts', json={"device_id": "LIVE-TTS-TEST", "tone_id": tone['id']})
            assert again.json()['cached'] is True
            print(f"PASS {tone['id']} voice={result.json()['voice']} bytes={len(audio.content)} seconds={time.monotonic()-start:.2f}", flush=True)

        client.put('/api/v1/devices/LIVE-TTS-TEST/ai-config', json={"tone_id": "zh_female_clear"})
        chat = client.post('/api/v1/voice/chat', json={"device_id": "LIVE-TTS-TEST", "text": "打开顶灯白光"})
        assert chat.status_code == 200, chat.text
        assert chat.json()['mode'] == 'llm', chat.text
        assert chat.json()['actions'][0]['groups'] == 8, chat.text
        speech = client.post('/api/v1/voice/tts', json={"device_id": "LIVE-TTS-TEST", "text": chat.json()['reply']})
        assert speech.status_code == 200, speech.text
        assert speech.json()['tone_id'] == 'zh_female_clear'
        audio = downloader.get(speech.json()['audio_url'])
        audio.raise_for_status()
        assert len(audio.content) > 1000
        (output / 'ai_reply.mp3').write_bytes(audio.content)
        print(f"PASS AI reply -> selected voice, bytes={len(audio.content)}", flush=True)
    print("ALL_LIVE_TTS_CHECKS_PASSED", flush=True)


if __name__ == '__main__':
    run()
