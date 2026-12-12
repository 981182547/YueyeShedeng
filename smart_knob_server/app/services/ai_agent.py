from __future__ import annotations

import asyncio
import json
import logging
import re
import sqlite3
from typing import Any

import httpx

from ..config import settings
from ..schemas import VoiceAction
from .http_client import http_client

logger = logging.getLogger(__name__)

# 8 组灯掩码（与 Flutter App / 2.0 固件完全一致）
GROUP_KEYWORDS: list[tuple[list[str], int, str]] = [
    (["前杠内侧", "中网", "上排灯条", "bar upper"], 1 << 4, "前杠内侧"),
    (["前杠外侧", "下排灯条", "bar lower"], 1 << 5, "前杠外侧"),
    (["前杠灯", "前杠", "bumper"], 1 << 0, "前杠灯"),
    (["a柱直射", "内侧a柱", "pillar spot"], 1 << 1, "A柱直射"),
    (["a柱侧位", "外侧a柱", "pillar side"], 1 << 2, "A柱侧位"),
    (["a柱"], (1 << 1) | (1 << 2), "A柱射灯"),
    (["顶灯", "车顶灯", "roof"], 1 << 3, "顶灯"),
    (["右侧灯", "右边灯", "右灯", "right"], 1 << 6, "右侧灯"),
    (["左侧灯", "左边灯", "左灯", "left"], 1 << 7, "左侧灯"),
    (["主灯", "main"], 0x0F, "主灯"),
    (["辅助灯", "辅灯", "aux"], 0xF0, "辅助灯"),
    (["全车", "全部", "所有", "全灯", "all"], 0xFF, "全部射灯"),
]

ROLE_PROMPTS: dict[str, str] = {
    "copilot": "你是硬派越野领航员，说话干脆利落（20-45字），擅长控灯、坡度与电瓶提醒。",
    "assistant": "你是贴心副驾管家，语气亲切自然，擅长多轮连续聊天和贴心提醒。",
    "pro": "你是极简车控助手，每次回复尽量不超过12个字，行车零打扰。",
    "humor": "你是幽默的越野旅途搭子，风趣简短，记住车主的用车习惯。",
}


def _build_system_prompt(
    role_id: str,
    memory_zh: str,
    has_camp_module: bool,
    context: dict[str, Any],
) -> str:
    persona = ROLE_PROMPTS.get(role_id, ROLE_PROMPTS["copilot"])
    bat = context.get("battery_v", 12.6)
    roll = context.get("roll", 0.0)
    pitch = context.get("pitch", 0.0)
    parked = context.get("parked", True)
    bright = context.get("brightness", 85)

    lines = [
        f"{persona}",
        "你运行在车载智能语音旋钮 2.0 系统中，用户正在驾驶或露营。",
        f"当前车辆状态：电瓶 {bat}V，白光亮度 {bright}%，侧倾 {roll}°，俯仰 {pitch}°，{'已驻车' if parked else '行驶中'}。",
        "射灯分组（bitmask）：0=前杠灯(1), 1=A柱直射(2), 2=A柱侧位(4), 3=顶灯(8), 4=前杠内侧(16), 5=前杠外侧(32), 6=右侧灯(64), 7=左侧灯(128)；主灯=15，辅助灯=240，全部=255。",
        "灯模式 act：0=关, 1=白光, 2=日行灯, 3=暖黄氛围灯, 4=爆闪, 5=微亮。",
        "用户要求开关灯、调亮度、开娱乐模式时，优先调用对应工具并给出简短确认回复。",
    ]
    if has_camp_module:
        lines.append(
            "本车选配了「露营电机盒」（车顶帐篷/侧面帐篷/车尾收缩）。"
            "【安全铁律】：绝对禁止用语音直接自动升降/伸缩电机！当用户提到展开或收回帐篷/侧边帐/车尾时，"
            "只能调用 open_camp_control 切换到露营控制页，并提醒车主确认上方及周围无障碍物后长按点动操作。"
        )
    else:
        lines.append("本车为【纯射灯版本】，未安装车尾露营电机盒。如用户问到帐篷控制，请告知未安装露营扩展模块。")

    if memory_zh:
        lines.append(f"车主长期记忆（请在对话中自然运用）：{memory_zh}")
    return "\n".join(lines)


def _build_tools(has_camp_module: bool) -> list[dict[str, Any]]:
    tools: list[dict[str, Any]] = [
        {
            "type": "function",
            "function": {
                "name": "control_lights",
                "description": "控制指定射灯分组的开关与灯光模式（白光/日行/氛围/爆闪/微亮/关闭）",
                "parameters": {
                    "type": "object",
                    "properties": {
                        "groups": {
                            "type": "integer",
                            "minimum": 1,
                            "maximum": 255,
                            "description": "8-bit 组掩码 1~255（主灯=15, 辅助灯=240, 顶灯=8, 全部=255）",
                        },
                        "act": {
                            "type": "integer",
                            "minimum": 0,
                            "maximum": 5,
                            "description": "0=关, 1=白光, 2=日行, 3=氛围黄光, 4=爆闪, 5=微亮",
                        },
                    },
                    "required": ["groups", "act"],
                },
            },
        },
        {
            "type": "function",
            "function": {
                "name": "set_brightness",
                "description": "调节射灯白光亮度百分比 0~100",
                "parameters": {
                    "type": "object",
                    "properties": {"duty": {"type": "integer", "minimum": 0, "maximum": 100}},
                    "required": ["duty"],
                },
            },
        },
        {
            "type": "function",
            "function": {
                "name": "set_party_mode",
                "description": "开关娱乐模式（8 组射灯轮流爆闪）",
                "parameters": {
                    "type": "object",
                    "properties": {"on": {"type": "boolean"}},
                    "required": ["on"],
                },
            },
        },
        {
            "type": "function",
            "function": {
                "name": "turn_all_lights_off",
                "description": "一键关闭全部外置射灯",
                "parameters": {"type": "object", "properties": {}},
            },
        },
    ]
    if has_camp_module:
        tools.append(
            {
                "type": "function",
                "function": {
                    "name": "open_camp_control",
                    "description": "切换到车顶帐篷/侧边帐/车尾收缩的安全点动控制页（不自动驱动电机）",
                    "parameters": {"type": "object", "properties": {}},
                },
            }
        )
    return tools


async def _request_llm_message(url: str, headers: dict, payload: dict) -> dict:
    async with http_client(timeout=settings.llm_timeout_sec) as client:
        if not settings.llm_stream:
            resp = await client.post(url, json=payload, headers=headers, timeout=settings.llm_timeout_sec)
            resp.raise_for_status()
            choice = resp.json()["choices"][0]
            if choice.get("finish_reason") not in {"stop", "tool_calls"}:
                raise ValueError("Incomplete model response")
            return choice["message"]

        content: list[str] = []
        calls: dict[int, dict] = {}
        finish_reason = None
        async with client.stream("POST", url, json=payload, headers=headers, timeout=settings.llm_timeout_sec) as resp:
            if resp.is_error:
                await resp.aread()
            resp.raise_for_status()
            async for line in resp.aiter_lines():
                if not line.startswith("data:"):
                    continue
                event = line[5:].strip()
                if event == "[DONE]":
                    break
                if not event:
                    continue
                chunk = json.loads(event)
                if chunk.get("error"):
                    raise ValueError("Upstream stream error")
                choices = chunk.get("choices") or []
                if not choices:
                    continue
                choice = choices[0]
                delta = choice.get("delta") or {}
                # Exclude reasoning_content from user replies and chat history.
                if delta.get("content"):
                    content.append(delta["content"])
                for fragment in delta.get("tool_calls") or []:
                    index = fragment["index"]
                    call = calls.setdefault(index, {"function": {"name": "", "arguments": ""}})
                    function = fragment.get("function") or {}
                    for key in ("name", "arguments"):
                        call["function"][key] += function.get(key) or ""
                if choice.get("finish_reason") is not None:
                    finish_reason = choice["finish_reason"]
        if finish_reason not in {"stop", "tool_calls"}:
            raise ValueError("Incomplete model stream")
        return {"content": "".join(content), "tool_calls": [calls[i] for i in sorted(calls)]}


async def _call_llm(
    system_prompt: str,
    history: list[dict[str, str]],
    user_text: str,
    has_camp_module: bool,
    *,
    hardware: bool = False,
) -> tuple[str, list[VoiceAction]]:
    url = settings.llm_base_url.rstrip("/") + "/chat/completions"
    messages = [{"role": "system", "content": system_prompt}, *history, {"role": "user", "content": user_text}]
    payload = {
        "model": settings.llm_model,
        "messages": messages,
        "tools": _build_tools(has_camp_module),
        "tool_choice": "auto",
        "temperature": 0.4,
        "max_tokens": min(settings.llm_max_tokens, 128) if hardware else settings.llm_max_tokens,
        "stream": settings.llm_stream,
    }
    # The SDK extra_body fields belong at the top level in direct HTTP requests.
    if hardware:
        payload["enable_thinking"] = False
    elif settings.llm_enable_thinking is not None:
        payload["enable_thinking"] = settings.llm_enable_thinking
    headers = {
        "Authorization": f"Bearer {settings.llm_api_key}",
        "Content-Type": "application/json",
    }
    msg = await asyncio.wait_for(
        _request_llm_message(url, headers, payload), timeout=min(settings.llm_timeout_sec, 20) if hardware else settings.llm_timeout_sec
    )
    actions: list[VoiceAction] = []
    for tc in msg.get("tool_calls") or []:
        fn = tc.get("function", {})
        name = fn.get("name", "")
        args = json.loads(fn.get("arguments") or "{}")
        if not isinstance(args, dict):
            raise ValueError("Invalid tool arguments")
        if name == "control_lights":
            groups, act = args.get("groups"), args.get("act")
            if type(groups) is not int or not 1 <= groups <= 255 or type(act) is not int or not 0 <= act <= 5:
                raise ValueError("Invalid light control arguments")
            actions.append(
                VoiceAction(
                    type="group_set",
                    groups=groups,
                    act=act,
                )
            )
        elif name == "set_brightness":
            duty = args.get("duty")
            if type(duty) is not int or not 0 <= duty <= 100:
                raise ValueError("Invalid brightness arguments")
            actions.append(
                VoiceAction(type="brightness", duty=duty)
            )
        elif name == "set_party_mode":
            if type(args.get("on")) is not bool:
                raise ValueError("Invalid party mode arguments")
            actions.append(VoiceAction(type="party", on=args["on"]))
        elif name == "turn_all_lights_off":
            actions.append(VoiceAction(type="all_off"))
        elif name == "open_camp_control" and has_camp_module:
            actions.append(VoiceAction(type="open_camp_tab"))

    reply = (msg.get("content") or "").strip()
    if not reply:
        if not actions:
            raise ValueError("Empty model response")
        reply = _summarize_actions(actions, has_camp_module)
    return reply, actions


def _summarize_actions(actions: list[VoiceAction], has_camp_module: bool) -> str:
    if not actions:
        return "收到，随时为您待命。"
    parts: list[str] = []
    for a in actions:
        if a.type == "all_off":
            parts.append("已关闭全部外置射灯")
        elif a.type == "party":
            parts.append("已开启娱乐模式" if a.on else "已关闭娱乐模式")
        elif a.type == "brightness":
            parts.append(f"白光亮度已调至 {a.duty}%")
        elif a.type == "open_camp_tab" and has_camp_module:
            parts.append("已切换到露营安全点动页，请确认周围无障碍物后长按操作")
        elif a.type == "group_set":
            act_map = {0: "关闭", 1: "白光", 2: "日行灯", 3: "暖黄氛围灯", 4: "爆闪", 5: "微亮"}
            parts.append(f"已切换为{act_map.get(a.act, '开启')}")
    return "，".join(parts) + "。"


def _local_fallback_chat(
    conn: sqlite3.Connection,
    device_row: sqlite3.Row,
    user_text: str,
    has_camp_module: bool,
    context: dict[str, Any],
) -> tuple[str, list[VoiceAction]]:
    """无 LLM API Key 时的内置中文多轮语义控灯引擎（支持指代上下文，如“顶灯”→“再暗一点/关掉它”）。"""
    lower = user_text.lower()
    actions: list[VoiceAction] = []
    bat = context.get("battery_v", 12.6)
    roll = context.get("roll", 0.0)
    pitch = context.get("pitch", 0.0)
    cur_bright = int(context.get("brightness", 80))

    # 1. 露营帐篷 / 侧边帐 / 车尾收缩意图（严格遵循安全铁律）
    if any(k in lower for k in ("帐篷", "侧边帐", "侧帐", "车尾", "收缩", "露营机构", "tent", "awning")):
        if has_camp_module:
            actions.append(VoiceAction(type="open_camp_tab"))
            warn = f"（当前倾角 {max(abs(roll), abs(pitch)):.1f}°，建议先找平）" if max(abs(roll), abs(pitch)) > 8 else ""
            return (
                f"已为您切换到露营控制页{warn}，为防撞顶夹手请确认周围无障碍物后长按点动操作。",
                actions,
            )
        return (
            "当前车辆为纯射灯模式，未检测到车尾露营电机盒；如已加装可在设备页开启露营扩展模块。",
            [],
        )

    # 2. 车辆电瓶 / 坡度状态查询
    if any(k in lower for k in ("电压", "电瓶", "电量", "battery")):
        tip = "电压偏低，建议先着车补电。" if float(bat) < 11.8 else "供电状态正常。"
        return (f"当前前舱电瓶电压 {float(bat):.1f}V，{tip}", [])
    if any(k in lower for k in ("坡度", "倾角", "水平", "侧倾", "俯仰")):
        return (f"当前车身侧倾 {float(roll):+.1f}°，俯仰 {float(pitch):+.1f}°。", [])

    # 3. 娱乐模式
    if any(k in lower for k in ("娱乐", "派对", "跑马", "party")):
        turn_off = any(k in lower for k in ("关", "停", "退出", "off"))
        actions.append(VoiceAction(type="party", on=not turn_off))
        return ("已关闭娱乐模式。" if turn_off else "娱乐模式已启动，8 组射灯轮流爆闪！", actions)

    # 4. 识别目标灯组（未提及时沿用上一轮 last_group_mask，实现“下句接上句”）
    matched_mask: int | None = None
    matched_name = ""
    for keys, mask, label in GROUP_KEYWORDS:
        if any(k in lower for k in keys):
            matched_mask = mask
            matched_name = label
            break

    last_mask = int(device_row["last_group_mask"] or 0x0F)
    target_mask = matched_mask if matched_mask is not None else last_mask
    if matched_mask is not None:
        conn.execute(
            "UPDATE devices SET last_group_mask = ? WHERE device_id = ?",
            (matched_mask, device_row["device_id"]),
        )
    target_label = matched_name or "刚才操作的灯组"

    # 5. 亮度调节（绝对值 / 相对“暗一点/亮一点”）
    m_pct = re.search(r"(\d{1,3})\s*%?", user_text)
    if any(k in lower for k in ("亮度", "调暗", "调亮", "暗一点", "亮一点", "百分之", "bright", "dim")):
        if m_pct:
            duty = max(5, min(100, int(m_pct.group(1))))
        elif any(k in lower for k in ("暗", "低", "小", "dim")):
            duty = max(10, cur_bright - 25)
        else:
            duty = min(100, cur_bright + 25)
        actions.append(VoiceAction(type="brightness", duty=duty))
        if matched_mask is not None:
            actions.append(VoiceAction(type="group_set", groups=target_mask, act=1))
            return (f"收到，已将{target_label}点亮并调节白光亮度至 {duty}%。", actions)
        return (f"好的，已将白光亮度调节至 {duty}%。", actions)

    # 6. 全关 / 单组关
    if any(k in lower for k in ("全关", "全部关", "都关", "all off")):
        actions.append(VoiceAction(type="all_off"))
        return ("已关闭全部外置射灯。", actions)
    if any(k in lower for k in ("关掉", "关闭", "关了", "熄灭", "turn off")):
        if matched_mask is None and any(k in lower for k in ("灯", "射灯")) and "它" not in lower:
            actions.append(VoiceAction(type="all_off"))
            return ("已关闭全部外置射灯。", actions)
        actions.append(VoiceAction(type="group_set", groups=target_mask, act=0))
        return (f"好的，已关闭{target_label}。", actions)

    # 7. 模式切换（氛围 / 爆闪 / 日行 / 微亮 / 白光）
    if any(k in lower for k in ("氛围", "黄光", "营地", "amber")):
        g = matched_mask if matched_mask is not None else 0xFF
        actions.append(VoiceAction(type="group_set", groups=g, act=3))
        return (f"好的，已将{matched_name or '全车射灯'}切换为暖黄氛围灯。", actions)
    if any(k in lower for k in ("爆闪", "警示", "闪烁", "strobe", "flash")):
        g = matched_mask if matched_mask is not None else 0x0F
        actions.append(VoiceAction(type="group_set", groups=g, act=4))
        return (f"收到，已开启{matched_name or '主灯'}爆闪模式。", actions)
    if any(k in lower for k in ("日行", "drl")):
        g = matched_mask if matched_mask is not None else 0x0F
        actions.append(VoiceAction(type="group_set", groups=g, act=2))
        return (f"好的，已开启{matched_name or '主灯'}日行灯。", actions)
    if any(k in lower for k in ("微亮", "夜灯")):
        g = matched_mask if matched_mask is not None else 0x0F
        actions.append(VoiceAction(type="group_set", groups=g, act=5))
        return (f"好的，已切换{matched_name or '主灯'}为微亮模式。", actions)
    if matched_mask is not None or any(k in lower for k in ("白光", "开灯", "打开", "点亮")):
        g = matched_mask if matched_mask is not None else 0x0F
        actions.append(VoiceAction(type="group_set", groups=g, act=1))
        return (f"收到，已为您点亮{matched_name or '主灯'}白光。", actions)

    # 8. 闲聊 / 记忆回应
    mem = device_row["memory_zh"] or ""
    if any(k in lower for k in ("我是谁", "记住", "我开什么车", "你记得")):
        if mem:
            return (f"我记得：{mem}。有什么控灯需要随时吩咐！", [])
        return ("我已经记下了，后续对话会自动结合您的习惯为您控灯。", [])

    role_id = device_row["role_id"]
    if role_id == "pro":
        return ("收到，待命中。", [])
    return (
        f"收到（当前使用本地语义引擎，填入 LLM_API_KEY 后可开启大模型自由对话）。当前电瓶 {float(bat):.1f}V。",
        [],
    )


def is_fast_light_command(text: str) -> bool:
    """Closed grammar: questions, negations and compound instructions stay with LLM."""
    text = re.sub(r"\s+", "", text.lower()).rstrip("。！!.")
    text = re.sub(r"^(?:请帮我|帮我|请)", "", text)
    if len(text) > 32:
        return False
    targets = [key for keys, _, _ in GROUP_KEYWORDS for key in keys if re.search(r"[\u4e00-\u9fff]", key)]
    targets += ["所有灯", "全部灯", "全车射灯", "全部射灯", "所有射灯"]
    target = "(?:" + "|".join(re.escape(k) for k in sorted(targets, key=len, reverse=True)) + ")"
    operation = r"(?:打开|开启|点亮|关闭|关掉|熄灭)"
    return bool(
        re.fullmatch(operation + target + r"(?:白光)?", text)
        or re.fullmatch(target + operation, text)
        or re.fullmatch(r"(?:全关|全部关灯|关闭全部射灯|关掉它|关闭它|再暗一点|再亮一点|暗一点|亮一点)", text)
        or re.fullmatch(r"(?:把)?(?:白光)?亮度(?:调到|调至|设为|设置为)?(?:[5-9]|[1-9][0-9]|100)%?", text)
    )


async def run_voice_agent(
    conn: sqlite3.Connection,
    device_row: sqlite3.Row,
    history: list[dict[str, str]],
    user_text: str,
    has_camp_module: bool,
    context: dict[str, Any],
    *,
    hardware: bool = False,
) -> tuple[str, list[VoiceAction], str]:
    if hardware and is_fast_light_command(user_text):
        reply, actions = _local_fallback_chat(conn, device_row, user_text, has_camp_module, context)
        return reply, actions, "local_fast"
    if settings.llm_enabled:
        prompt = _build_system_prompt(
            role_id=device_row["role_id"],
            memory_zh=device_row["memory_zh"] if device_row["memory_enabled"] else "",
            has_camp_module=has_camp_module,
            context=context,
        )
        if hardware:
            prompt += "\n这是硬件语音对话，请立即给出简短口语回复，最多两句，不输出思考过程。"
        try:
            reply, actions = await _call_llm(
                system_prompt=prompt,
                history=history if device_row["memory_enabled"] else [],
                user_text=user_text,
                has_camp_module=has_camp_module,
                hardware=hardware,
            )
            return reply, actions, "llm"
        except Exception as error:
            # 上游 LLM 异常时自动平滑降级到本地语义引擎，避免车内控灯不可用
            status = error.response.status_code if isinstance(error, httpx.HTTPStatusError) else None
            logger.warning("LLM fallback: %s, status=%s", type(error).__name__, status)
            if hardware:
                from fastapi import HTTPException
                if isinstance(error, httpx.HTTPStatusError):
                    try:
                        body = error.response.json()
                        detail = body.get("error", body)
                        code = detail.get("code") if isinstance(detail, dict) else None
                    except (ValueError, httpx.ResponseNotRead):
                        code = None
                    if code in {"Arrearage", "ArrearageError", "InsufficientBalance", "insufficient_quota"}:
                        raise HTTPException(503, "聊天模型额度或计费状态异常，请管理员检查百炼；明确的控灯指令仍可使用") from None
                timeout = isinstance(error, (httpx.TimeoutException, TimeoutError))
                raise HTTPException(504 if timeout else 502,
                    "智能对话超时，请稍后重试" if timeout else "智能对话暂时不可用，请稍后重试") from None

    if hardware:
        # The general fallback matches mentions of lights, even in negated chat.
        # Only the closed grammar above may execute locally on hardware.
        return "智能对话尚未配置，请先使用明确的开关灯指令。", [], "local_fallback"

    reply, actions = _local_fallback_chat(
        conn=conn,
        device_row=device_row,
        user_text=user_text,
        has_camp_module=has_camp_module,
        context=context,
    )
    return reply, actions, "local_fallback"
