import importlib
import os
from dataclasses import replace
import tempfile
import time
import unittest
from unittest.mock import patch

_tmp = tempfile.TemporaryDirectory()
os.environ['DB_PATH'] = _tmp.name + '/identity.db'
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect
from app.database import get_conn
from app.services import identity
from app.routers import hardware_voice as hw
main = importlib.import_module('app.main')

MAC = '02:11:22:33:44:55'
OTHER = '02:11:22:33:44:66'
KEY = 'ab' * 32
CLIENT = 'cd' * 16


class IdentityTests(unittest.TestCase):
    def setUp(self):
        self.config = patch.object(main, 'settings', replace(main.settings, enable_test_access=False))
        self.config.start()
        self.client = TestClient(main.app)
        self.client.__enter__()
        identity._attempts.clear()
        with get_conn() as conn:
            for table in ('identity_challenges', 'app_sessions', 'device_identity'):
                conn.execute(f'DELETE FROM {table}')
            conn.execute('INSERT INTO device_identity(device_id, factory_key) VALUES (?, ?)', (MAC, KEY))

    def tearDown(self):
        self.client.__exit__(None, None, None)
        self.config.stop()

    def challenge(self, purpose='device', client_id=CLIENT):
        body = {'device_id': MAC}
        if purpose == 'app': body['client_id'] = client_id
        result = self.client.post(f'/api/v1/activation/{purpose}/challenge', json=body)
        self.assertEqual(result.status_code, 200, result.text)
        return result.json()

    def complete(self, challenge, purpose='device', client_id=CLIENT):
        proof = identity.sign(KEY, identity.message('activate' if purpose == 'device' else 'bind',
                              MAC, challenge['challenge_id'], challenge['nonce'], '' if purpose == 'device' else client_id))
        return self.client.post(f'/api/v1/activation/{purpose}/complete',
                                json={'challenge_id': challenge['challenge_id'], 'proof': proof})

    def test_activation_then_app_binding_and_scope(self):
        device_token = self.complete(self.challenge()).json()['access_token']
        self.assertEqual(identity.principal(device_token, hardware=True), MAC)
        challenge = self.challenge('app')
        result = self.complete(challenge, 'app').json()
        self.assertEqual(result['ble_key'], identity.sign(KEY, f'owner|{CLIENT}'))
        self.assertEqual(result['receipt'], identity.sign(KEY, identity.message('bound', MAC, challenge['challenge_id'], challenge['nonce'], CLIENT)))
        auth = {'Authorization': 'Bearer ' + result['access_token']}
        self.assertEqual(self.client.post('/api/v1/devices/bind', headers=auth, json={'device_id': MAC, 'alias': 'OJoy'}).status_code, 200)
        self.assertEqual(self.client.get(f'/api/v1/devices/{MAC}/quota', headers=auth).status_code, 200)
        self.assertEqual(self.client.get(f'/api/v1/devices/{OTHER}/quota', headers=auth).status_code, 403)
        self.assertEqual(self.client.post('/api/v1/voice/chat', headers=auth, json={'device_id': OTHER, 'text': '打开灯'}).status_code, 403)
        self.assertEqual(self.client.get('/api/v1/admin/devices', headers=auth).status_code, 403)
        self.assertEqual(self.client.get('/api/v1/voice/voices', headers={'Authorization': 'Bearer '+device_token}).status_code, 401)

    def test_mac_alone_forgery_replay_and_expiry_fail(self):
        self.assertEqual(self.client.post('/api/v1/activation/device/challenge', json={'device_id': OTHER}).status_code, 403)
        ch = self.challenge()
        fake = {'challenge_id': ch['challenge_id'], 'proof': '00'*32}
        self.assertEqual(self.client.post('/api/v1/activation/device/complete', json=fake).status_code, 401)
        self.assertEqual(self.complete(ch).status_code, 200)
        self.assertEqual(self.complete(ch).status_code, 401)
        ch = self.challenge()
        with get_conn() as conn: conn.execute('UPDATE identity_challenges SET expires=0')
        self.assertEqual(self.complete(ch).status_code, 401)

    def test_binding_requires_activation_and_replacement_revokes_old_phone(self):
        self.assertEqual(self.client.post('/api/v1/activation/app/challenge', json={'device_id': MAC, 'client_id': CLIENT}).status_code, 409)
        self.complete(self.challenge())
        old = self.complete(self.challenge('app'), 'app').json()['access_token']
        other_client = 'ef'*16
        new = self.complete(self.challenge('app', other_client), 'app', other_client).json()['access_token']
        self.assertIsNone(identity.principal(old))
        self.assertEqual(identity.principal(new), MAC)
        with get_conn() as conn: conn.execute('UPDATE app_sessions SET expires=?', (int(time.time())-1,))
        self.assertIsNone(identity.principal(new))

    def test_ws_device_token_and_revocation(self):
        token = self.complete(self.challenge()).json()['access_token']
        with patch.object(hw, 'settings', replace(hw.settings, enable_test_access=False)):
            with self.client.websocket_connect('/api/v1/hardware/voice', headers={'Authorization':'Bearer '+token, 'Device-Id':MAC}) as ws:
                ws.send_json({'type':'hello','version':1,'audio_params':{'format':'pcm','sample_rate':16000,'channels':1}})
                self.assertEqual(ws.receive_json()['type'], 'hello')
                with get_conn() as conn: conn.execute('UPDATE device_identity SET disabled=1')
                ws.send_json({'type':'abort'})
                with self.assertRaises(WebSocketDisconnect): ws.receive_json()

    def test_rate_limit_and_no_open_access_without_shared_token(self):
        self.assertEqual(self.client.get('/api/v1/voice/voices').status_code, 401)
        for _ in range(30): identity.limited('test-limit')
        from fastapi import HTTPException
        with self.assertRaises(HTTPException): identity.limited('test-limit')

    def test_restart_replaces_stale_socket_without_waiting_for_idle_timeout(self):
        token = self.complete(self.challenge()).json()['access_token']
        hello = {'type':'hello','version':1,'audio_params':{'format':'pcm','sample_rate':16000,'channels':1}}
        with patch.object(hw, 'settings', replace(hw.settings, enable_test_access=False)):
            with self.client.websocket_connect('/api/v1/hardware/voice', headers={'Authorization':'Bearer '+token, 'Device-Id':MAC}) as old:
                old.send_json(hello)
                self.assertEqual(old.receive_json()['type'], 'hello')
                fresh_token = self.complete(self.challenge()).json()['access_token']
                with self.client.websocket_connect('/api/v1/hardware/voice', headers={'Authorization':'Bearer '+fresh_token, 'Device-Id':MAC}) as new:
                    new.send_json(hello)
                    self.assertEqual(new.receive_json()['type'], 'hello')
                    with self.assertRaises(WebSocketDisconnect): old.receive_json()
                    self.assertIsNotNone(hw._online.get(MAC))
                    new.send_json({'type':'abort'})
                    self.assertEqual(new.receive_json()['state'], 'stop')


if __name__ == '__main__': unittest.main()
