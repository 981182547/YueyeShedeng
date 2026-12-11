"""Verify a running server's real LLM integration (up to five paid requests).

Creates two isolated test-device records; does not send BLE commands.
Run: python tests/test_live_llm.py
"""
from __future__ import annotations

import json
import time
import uuid
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener


def run() -> None:
    base = "http://127.0.0.1:8000"
    opener = build_opener(ProxyHandler({}))
    suffix = uuid.uuid4().hex[:12]
    lights = f"LLM-TEST-{suffix}-LIGHTS"
    camp = f"LLM-TEST-{suffix}-CAMP"

    def request(method, path, body=None):
        data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
        req = Request(base + path, data=data, method=method,
                      headers={"Content-Type": "application/json"})
        try:
            response = opener.open(req, timeout=80)
        except HTTPError as error:
            response = error
        with response:
            status = response.code
            result = json.loads(response.read().decode("utf-8"))
        assert status == 200, f"HTTP {status}: {result}"
        return result

    health = request("GET", "/health")
    assert health["llm_mode"] == "llm", health
    print(json.dumps(health, ensure_ascii=False), flush=True)
    for device, has_camp in ((lights, False), (camp, True)):
        request("POST", "/api/v1/devices/bind", {
            "device_id": device, "alias": "Live LLM test", "has_camp_module": has_camp,
        })

    def chat(device, text, has_camp=False):
        start = time.monotonic()
        result = request("POST", "/api/v1/voice/chat", {
            "device_id": device, "text": text,
            "context": {"has_camp_module": has_camp, "brightness": 80,
                        "battery_v": 12.6, "roll": 0, "pitch": 0, "parked": True},
        })
        actions = [{k: v for k, v in a.items() if v is not None} for a in result["actions"]]
        print(json.dumps({"text": text, "mode": result["mode"],
                          "seconds": round(time.monotonic() - start, 2),
                          "reply": result["reply"], "actions": actions}, ensure_ascii=False), flush=True)
        assert result["mode"] == "llm", "Upstream failed; server used local fallback."
        assert result["reply"].strip(), "Empty reply"
        return actions

    actions = chat(lights, "你好，请用一句话介绍你能帮车主做什么，不要操作任何灯。")
    assert actions == [], actions
    actions = chat(lights, "打开顶灯白光")
    assert actions == [{"type": "group_set", "groups": 8, "act": 1}], actions
    actions = chat(lights, "关掉它")
    assert actions == [{"type": "group_set", "groups": 8, "act": 0}], actions
    actions = chat(lights, "展开车顶帐篷")
    assert actions == [], actions
    actions = chat(camp, "展开车顶帐篷", has_camp=True)
    assert actions == [{"type": "open_camp_tab"}], actions
    print("ALL_LIVE_LLM_CHECKS_PASSED", flush=True)
    print(f"TEST_DEVICE_RECORDS: {lights}, {camp}", flush=True)


if __name__ == "__main__":
    run()
