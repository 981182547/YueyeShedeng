from dataclasses import replace
from unittest.mock import patch
import importlib
import os
import tempfile
import unittest

from fastapi.testclient import TestClient

_tmp = tempfile.TemporaryDirectory()
os.environ['DB_PATH'] = _tmp.name + '/access.db'
module = importlib.import_module('app.main')


class AccessTests(unittest.TestCase):
    def test_cloud_token_protects_routes(self):
        token = 'cloud-test-token-123456'
        with patch.object(module, 'settings', replace(module.settings, api_access_token=token, enable_test_access=True)):
            with TestClient(module.app) as client:
                health = client.get('/health')
                self.assertEqual(health.status_code, 200)
                self.assertTrue(health.json()['requires_token'])
                for path in ('/api/v1/voice/voices', '/api/v1/devices/test/quota', '/docs'):
                    self.assertEqual(client.get(path).status_code, 401)
                self.assertEqual(client.get('/api/v1/voice/voices', headers={'Authorization': 'Bearer wrong'}).status_code, 401)
                self.assertEqual(client.get('/api/v1/voice/voices', headers={'Authorization': f'Bearer {token}'}).status_code, 200)

    def test_local_mode_stays_compatible(self):
        with patch.object(module, 'settings', replace(module.settings, api_access_token='', enable_test_access=True)):
            with TestClient(module.app) as client:
                self.assertEqual(client.get('/api/v1/voice/voices').status_code, 200)


if __name__ == '__main__':
    unittest.main()
