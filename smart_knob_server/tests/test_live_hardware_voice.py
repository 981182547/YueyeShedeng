"""Explicit live integration test. Uses existing .env keys without printing them."""
import asyncio
from dataclasses import replace
import os
import tempfile
import time


def main():
    with tempfile.TemporaryDirectory() as temp:
        os.environ['DB_PATH'] = temp + '/hardware.db'
        from fastapi.testclient import TestClient
        from unittest.mock import patch
        from app.main import app
        from app.routers import hardware_voice as hw
        from app.services.tts import synthesize
        from app.services.hardware_audio import download_reply, rms

        async def sample():
            voice = await synthesize('请打开顶灯', 'zh_female_clear', 'zh')
            return b''.join(await download_reply(voice.audio_url))

        pcm = asyncio.run(sample())
        print('LIVE_SOURCE_TTS_OK', len(pcm), flush=True)
        token = 'live-hardware-test-token'
        headers = {'Authorization':'Bearer '+token,'Device-Id':'02:11:22:33:44:66'}
        with patch.object(hw,'settings',replace(hw.settings,api_access_token=token,enable_test_access=True)):
            with TestClient(app) as client:
                with client.websocket_connect('/api/v1/hardware/voice',headers=headers) as socket:
                    socket.send_json({'type':'hello','version':1,'audio_params':{'format':'pcm','sample_rate':16000,'channels':1}})
                    assert socket.receive_json()['type']=='hello'
                    socket.send_json({'type':'listen','state':'start','mode':'manual','turn':1})
                    for offset in range(0,len(pcm),960): socket.send_bytes(pcm[offset:offset+960])
                    started = time.monotonic()
                    socket.send_json({'type':'listen','state':'stop'})
                    transcript = ''
                    actions = []
                    audio = bytearray()
                    while True:
                        event = socket.receive()
                        if event.get('bytes') is not None:
                            if not audio:
                                print('LIVE_FIRST_PCM_MS', round((time.monotonic()-started)*1000), flush=True)
                            audio.extend(event['bytes'])
                            continue
                        import json
                        data=json.loads(event['text'])
                        kind=data.get('type')
                        if kind=='stt':
                            print('LIVE_ASR_MS', round((time.monotonic()-started)*1000), flush=True)
                            transcript=data['text']; print('LIVE_ASR:',transcript,flush=True)
                        elif kind=='get_state':
                            socket.send_json({'type':'ack','id':data['id'],'ok':True,'state':{'brightness':100,'test_board':True}})
                        elif kind=='apply':
                            actions=data['actions']; print('LIVE_ACTIONS:',actions,flush=True)
                            socket.send_json({'type':'ack','id':data['id'],'ok':True,'state':{}})
                        elif kind=='alert':
                            raise AssertionError(data.get('message'))
                        elif kind=='tts' and data.get('state')=='stop': break
                    assert '顶灯' in transcript
                    assert any(a.get('type')=='group_set' and a.get('groups')==8 for a in actions)
                    assert len(audio)>3200 and rms(bytes(audio))>20
                    print('LIVE_HARDWARE_VOICE_PASSED reply_pcm_bytes=',len(audio),flush=True)


if __name__=='__main__': main()
