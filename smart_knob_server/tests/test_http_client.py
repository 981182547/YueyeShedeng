import unittest
import httpx
from app.services.http_client import http_client, server_http_pool, _clients


class PoolTests(unittest.IsolatedAsyncioTestCase):
    async def test_server_reuses_client_and_closes_on_shutdown(self):
        async with server_http_pool():
            async with http_client(timeout=1) as first:
                async with http_client(timeout=2) as second:
                    self.assertIs(first, second)
                self.assertFalse(first.is_closed)
        self.assertTrue(first.is_closed)
        self.assertEqual(_clients, {})

    async def test_standalone_client_is_closed(self):
        async with http_client(timeout=1) as client:
            self.assertIsInstance(client, httpx.AsyncClient)
            self.assertFalse(client.is_closed)
        self.assertTrue(client.is_closed)
