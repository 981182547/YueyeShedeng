"""One connection pool per running server loop; standalone callers close their own client."""
from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager

import httpx

_clients: dict[asyncio.AbstractEventLoop, httpx.AsyncClient] = {}


@asynccontextmanager
async def server_http_pool():
    loop = asyncio.get_running_loop()
    async with httpx.AsyncClient(limits=httpx.Limits(
        max_connections=32, max_keepalive_connections=16, keepalive_expiry=60
    )) as client:
        _clients[loop] = client
        try:
            yield
        finally:
            _clients.pop(loop, None)


@asynccontextmanager
async def http_client(*, timeout: float):
    client = _clients.get(asyncio.get_running_loop())
    if client is not None:
        yield client
    else:
        async with httpx.AsyncClient(timeout=timeout) as standalone:
            yield standalone
