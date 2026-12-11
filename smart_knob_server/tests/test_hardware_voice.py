import asyncio
from dataclasses import replace
import io
import json
import math
import struct
import wave
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect
from app.main import app
from app.routers import hardware_voice as hw
from app.schemas import VoiceAction
from app.services.hardware_audio import encode_reply, rms
from app.services import hardware_audio

TOKEN = "hardware-test-token-123456"
HELLO = {"type":"hello", "version":1,"audio_params":{"format":"pcm","sample_rate":16000,"channels":1}}
HEADERS = {"Authorization":"Bearer "+TOKEN,"Device-Id":"02:11:22:33:44:55"}

class HardwareTests(unittest.TestCase):
    def setUp(self):
        self.settings = patch.object(hw,"settings",replace(hw.settings,api_access_token=TOKEN,enable_test_access=True))
        self.settings.start()
        self.client = TestClient(app)
        self.client.__enter__()

    def tearDown(self):
        self.client.__exit__(None,None,None)
        self.settings.stop()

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
                self.assertEqual(socket.receive_json()['state'], 'stop')
                alert = socket.receive_json()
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
                self.assertEqual(socket.receive_json()['text'],'打开顶灯')
                query=socket.receive_json(); self.assertEqual(query['type'],'get_state')
                socket.send_json({'type':'ack','id':query['id'],'ok':True,'state':{}})
                action=socket.receive_json(); self.assertEqual(action['actions'][0]['groups'],8)
                socket.send_json({'type':'ack','id':action['id'],'ok':True,'state':{}})
                self.assertEqual(socket.receive_json()['state'],'start')
                self.assertEqual(socket.receive_json()['text'],'顶灯已打开')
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

if __name__=='__main__': unittest.main()
