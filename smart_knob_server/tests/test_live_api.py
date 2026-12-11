"""Smoke-test a running server using new test-only device records.

Run from smart_knob_server: python tests/test_live_api.py
No activation codes are consumed and no firmware releases are published.
"""

from __future__ import annotations

import argparse
import json
import uuid
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener


def run(base_url: str) -> None:
    opener = build_opener(ProxyHandler({}))
    prefix = f"HTTP-TEST-{uuid.uuid4().hex[:12]}"
    lights_id = f"{prefix}-LIGHTS"
    camp_id = f"{prefix}-CAMP"

    def request(method: str, path: str, body=None, expected: int = 200):
        data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
        req = Request(
            base_url.rstrip("/") + path,
            data=data,
            headers={"Content-Type": "application/json", "Accept": "application/json"},
            method=method,
        )
        try:
            response = opener.open(req, timeout=30)
        except HTTPError as error:
            response = error
        with response:
            status = response.code
            raw = response.read().decode("utf-8")
        assert status == expected, f"{method} {path}: expected {expected}, got {status}: {raw}"
        return json.loads(raw)

    def chat(device_id: str, text: str, **context):
        result = request("POST", "/api/v1/voice/chat", {
            "device_id": device_id, "text": text, "context": context,
        })
        actions = [{key: value for key, value in action.items() if value is not None}
                   for action in result["actions"]]
        print(json.dumps({"text": text, "reply": result["reply"], "actions": actions}, ensure_ascii=False))
        return result, actions

    health = request("GET", "/health")
    assert health["status"] == "ok"
    print(f"PASS health; mode={health['llm_mode']}")
    if health["llm_mode"] != "local_fallback":
        raise RuntimeError("This deterministic smoke test requires local_fallback mode; no paid model calls were made.")

    for device_id, has_camp in ((lights_id, False), (camp_id, True)):
        quota = request("POST", "/api/v1/devices/bind", {
            "device_id": device_id, "alias": "HTTP smoke test", "has_camp_module": has_camp,
        })
        assert quota["has_camp_module"] is has_camp
        assert quota["today_used"] == 0 and quota["month_used"] == 0
        assert not quota["expired"]
    print("PASS new-knob lights-only and camp binding")

    result, _ = chat(lights_id, "记住叫我老王，我开坦克300")
    assert "老王" in result["memory_zh"] and "坦克300" in result["memory_zh"]
    _, actions = chat(lights_id, "打开顶灯")
    assert actions == [{"type": "group_set", "groups": 8, "act": 1}]
    _, actions = chat(lights_id, "再暗一点", brightness=80)
    assert actions == [{"type": "brightness", "duty": 55}]
    _, actions = chat(lights_id, "关掉它")
    assert actions == [{"type": "group_set", "groups": 8, "act": 0}]
    quota = request("GET", f"/api/v1/devices/{lights_id}/quota")
    assert quota["today_used"] == 4 and quota["month_used"] == 4
    print("PASS multi-turn target, owner memory and quota accounting")

    result, actions = chat(lights_id, "打开车顶帐篷", has_camp_module=False)
    assert actions == [] and "纯射灯" in result["reply"]
    result, actions = chat(camp_id, "展开车顶帐篷", has_camp_module=True, roll=9.5, pitch=0, parked=True)
    assert actions == [{"type": "open_camp_tab"}] and "倾角" in result["reply"]
    request("PUT", f"/api/v1/devices/{camp_id}/modules", {"has_camp_module": False})
    _, actions = chat(camp_id, "收回侧边帐")
    assert actions == []
    print("PASS module distinction and camp page-only actions")

    request("PUT", f"/api/v1/devices/{lights_id}/ai-config", {
        "enabled": False, "role_id": "copilot", "tone_id": "zh_male_steady", "memory_enabled": True,
    })
    request("POST", "/api/v1/voice/chat", {"device_id": lights_id, "text": "打开主灯"}, expected=403)
    request("POST", f"/api/v1/devices/{lights_id}/redeem", {"code": f"INVALID-{uuid.uuid4().hex}"}, expected=404)
    request("GET", "/api/v1/admin/devices", expected=401)
    request("POST", "/api/v1/voice/chat", {"device_id": lights_id, "text": ""}, expected=422)
    print("PASS disabled AI, invalid card, admin auth and input validation")

    for board in ("knob", "front", "rear"):
        ota = request("GET", f"/api/v1/ota/latest?current=2.0.0&board={board}")
        assert ota["board"] == board
        print(json.dumps({"board": board, "version": ota["version"], "url": ota["url"]}, ensure_ascii=False))
        if ota["has_update"] and ota["url"].startswith("/"):
            try:
                with opener.open(base_url.rstrip("/") + ota["url"], timeout=10) as response:
                    response.read(1)
                print(f"PASS firmware download: {board}")
            except HTTPError as error:
                print(f"NOT_READY firmware download: {board}, HTTP {error.code}")

    for device_id in (lights_id, camp_id):
        request("DELETE", f"/api/v1/devices/{device_id}/memory")
        quota = request("GET", f"/api/v1/devices/{device_id}/quota")
        assert quota["memory_zh"] == "" and quota["memory_en"] == ""
    print("PASS clear memory")
    print(f"TEST_DEVICE_RECORDS: {lights_id}, {camp_id}")
    print("ALL_LIVE_API_CHECKS_PASSED (firmware download readiness reported separately)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-url", default="http://127.0.0.1:8000")
    run(parser.parse_args().base_url)
