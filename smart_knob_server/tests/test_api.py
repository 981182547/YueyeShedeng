from __future__ import annotations

import os
import tempfile
from pathlib import Path

# 测试使用独立临时数据库，不污染开发数据
_tmp = tempfile.TemporaryDirectory()
os.environ["DB_PATH"] = str(Path(_tmp.name) / "test_smart_knob.db")
os.environ["LLM_API_KEY"] = ""  # 显式验证本地多轮语义引擎与记忆持久化
os.environ["DASHSCOPE_API_KEY"] = ""
os.environ["ADMIN_SECRET"] = "test-secret"
os.environ["ENABLE_TEST_ACCESS"] = "true"

from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402


def run_all_tests() -> None:
    with TestClient(app) as client:
        # 1. 健康检查
        r = client.get("/health")
        assert r.status_code == 200 and r.json()["status"] == "ok", r.text

        dev_id = "KNOB-S3-TEST01"

        # 2. 纯射灯设备绑定 + 自动发放首年额度
        r = client.post(
            "/api/v1/devices/bind",
            json={"device_id": dev_id, "alias": "Tank300-Knob", "has_camp_module": False},
        )
        assert r.status_code == 200, r.text
        q = r.json()
        assert q["has_camp_module"] is False
        assert q["today_used"] == 0 and q["month_limit"] == 2000

        # 3. 多轮记忆与指代消解测试（“记住我叫老王，开坦克300” -> “打开顶灯” -> “再暗一点” -> “关掉它”）
        r1 = client.post(
            "/api/v1/voice/chat",
            json={"device_id": dev_id, "text": "记住叫我老王，我开坦克300"},
        )
        assert r1.status_code == 200, r1.text
        assert "老王" in r1.json()["memory_zh"] and "坦克300" in r1.json()["memory_zh"]

        r2 = client.post(
            "/api/v1/voice/chat",
            json={"device_id": dev_id, "text": "帮我打开顶灯"},
        )
        assert r2.status_code == 200
        assert r2.json()["actions"] == [{"type": "group_set", "groups": 8, "act": 1, "duty": None, "on": None}]

        r3 = client.post(
            "/api/v1/voice/chat",
            json={"device_id": dev_id, "text": "关掉它"},
        )
        assert r3.status_code == 200
        # 应准确记忆上一轮目标「顶灯 (bit3 = 8)」
        assert r3.json()["actions"] == [{"type": "group_set", "groups": 8, "act": 0, "duty": None, "on": None}]
        assert r3.json()["today_used"] == 3

        # 4. 纯射灯 vs 露营模块兼容验证
        r_pure = client.post(
            "/api/v1/voice/chat",
            json={"device_id": dev_id, "text": "打开车顶帐篷", "context": {"has_camp_module": False}},
        )
        assert r_pure.status_code == 200
        assert r_pure.json()["actions"] == []
        assert "纯射灯" in r_pure.json()["reply"]

        # 启用露营模块后再说打开车顶帐篷：仅安全跳转露营页，绝不盲目动电机
        r_mod = client.put(
            f"/api/v1/devices/{dev_id}/modules",
            json={"has_camp_module": True},
        )
        assert r_mod.status_code == 200 and r_mod.json()["has_camp_module"] is True

        r_camp = client.post(
            "/api/v1/voice/chat",
            json={"device_id": dev_id, "text": "准备展开车顶帐篷", "context": {"has_camp_module": True, "roll": 9.5}},
        )
        assert r_camp.status_code == 200
        assert r_camp.json()["actions"] == [{"type": "open_camp_tab", "groups": None, "act": None, "duty": None, "on": None}]
        assert "倾角" in r_camp.json()["reply"]

        # 5. 管理员生成卡密 + 用户兑换 + 重复兑换拦截
        r_gen = client.post(
            "/api/v1/admin/codes/generate",
            headers={"X-Admin-Key": "test-secret"},
            json={"count": 1, "plan_type": "annual", "prefix": "VIP"},
        )
        assert r_gen.status_code == 200, r_gen.text
        code = r_gen.json()["codes"][0]["code"]

        r_redeem = client.post(f"/api/v1/devices/{dev_id}/redeem", json={"code": code})
        assert r_redeem.status_code == 200 and r_redeem.json()["ok"] is True

        r_dup = client.post(f"/api/v1/devices/{dev_id}/redeem", json={"code": code})
        assert r_dup.status_code == 409

        # 6. 三块板 OTA 版本检查
        for board in ("knob", "front", "rear"):
            r_ota = client.get(f"/api/v1/ota/latest?current=2.0.0&board={board}")
            assert r_ota.status_code == 200 and r_ota.json()["has_update"] is True

        # 7. 清空记忆
        r_clr = client.delete(f"/api/v1/devices/{dev_id}/memory")
        assert r_clr.status_code == 200
        r_q = client.get(f"/api/v1/devices/{dev_id}/quota")
        assert r_q.json()["memory_zh"] == ""

    print("ALL_FASTAPI_TESTS_PASSED")


if __name__ == "__main__":
    run_all_tests()
