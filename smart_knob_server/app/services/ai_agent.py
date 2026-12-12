from __future__ import annotations

import asyncio
import json
import logging
import math
import re
import sqlite3
from typing import Any

import httpx

from ..config import settings
from ..schemas import VoiceAction
from .http_client import http_client
from .light_language import NAMES, is_fast_light_command as is_fast_light_command, remember_model_question, resolve
from .persona import chat_reply, confirmation, model_history, persona, small_talk

logger = logging.getLogger(__name__)


def _reading(context, key, low, high):
    value = context.get(key)
    if type(value) not in (int, float) or not low <= value <= high or not math.isfinite(value):
        return None
    return value


def _state_lines(context):
    def fmt(key, low, high, unit):
        value = _reading(context, key, low, high)
        return f"{value:g}{unit}" if value is not None else "未知"

    parked = context.get("parked")
    state = [
        f"圆屏电量{fmt('battery_pct', 0, 100, '%')}",
        f"车辆电瓶{fmt('battery_v', 0, 60, 'V')}",
        f"全局白光亮度{fmt('brightness', 0, 100, '%')}",
        f"侧倾{fmt('roll', -180, 180, '°')}",
        f"俯仰{fmt('pitch', -90, 90, '°')}",
        "已驻车" if parked is True else "行驶中" if parked is False else "驻车状态未知",
    ]
    mask = context.get("ch_mask")
    if type(mask) is int and 0 <= mask <= 0x77777777 and not (mask & 0x88888888):
        flash, dim = context.get("flash_mask"), context.get("dim_mask")
        lamps = []
        for i, name in enumerate(NAMES):
            bits = (mask >> (i * 4)) & 7
            mode = "+".join(label for j, label in enumerate(("白光", "日行", "黄光")) if bits & (1 << j))
            if type(flash) is int and flash & (1 << i):
                mode = "爆闪"
            elif type(dim) is int and dim & (1 << i):
                mode = "微亮"
            if mode:
                lamps.append(name + mode)
        state.append("娱乐模式中" if context.get("party") is True else "灯组设置为" + ("、".join(lamps) or "全关"))
    if context.get("test_board") is True:
        state.append("当前为测试圆屏，仅报告设置，不代表实车灯已亮")
    return "，".join(state)


def _build_system_prompt(
    role_id: str,
    memory_zh: str,
    has_camp_module: bool,
    context: dict[str, Any],
) -> str:
    lines = [
        "你运行在车载智能语音旋钮 2.0 系统中，用户正在驾驶或露营。",
        "当前读数为" + _state_lines(context) + "。未上报或未知的状态不可猜测。白光亮度全局共享。",
        "查询、否定、条件句禁止调用控制工具。只在收到明确指令时操作。",
        "一次只答用户问的内容，不要主动播报整车读数。缺少目标只追问要操作几号灯。",
        "射灯分组（bitmask）：0=前杠灯(1), 1=A柱直射(2), 2=A柱侧位(4), 3=顶灯(8), 4=前杠内侧(16), 5=前杠外侧(32), 6=右侧灯(64), 7=左侧灯(128)；主灯=15，辅助灯=240，全部=255。",
        "灯模式 act：0=关, 1=白光, 2=日行灯, 3=暖黄氛围灯, 4=爆闪, 5=微亮。",
        "用户要求开关灯、调亮度、开娱乐模式时，优先调用对应工具并准确确认目标和结果。",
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
    lines.extend((
        "沿用历史对话中的事实和话题，忽略过去的角色和回复长短。说话风格以本轮人设为准。",
        persona(role_id).prompt,
        "涉及行车风险、异常或缺失读数时直接准确说明，别开玩笑。",
    ))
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
        "model": settings.voice_model if hardware else settings.llm_model,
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
    async with asyncio.timeout(min(settings.llm_timeout_sec, 12) if hardware else settings.llm_timeout_sec):
        try:
            msg = await _request_llm_message(url, headers, payload)
        except httpx.HTTPStatusError as exc:
            # A workspace may restrict model access. Never retry an accepted
            # response, a billing error, a rate limit or a timed-out call.
            if not hardware or payload["model"] == settings.llm_model or exc.response.status_code not in (400, 403, 404):
                raise
            try:
                body = exc.response.json()
                code = body.get("error", body).get("code")
            except (ValueError, AttributeError, httpx.ResponseNotRead):
                raise exc from None
            if code not in ("model_not_found", "ModelNotFound", "ModelNotSupported", "AccessDenied",
                            "UnsupportedModel", "InvalidModel", "ModelAccessDenied"):
                raise
            logger.warning("Voice model unavailable, using configured chat model")
            payload["model"] = settings.llm_model
            msg = await _request_llm_message(url, headers, payload)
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
    """Handle deterministic commands and read-only fallback without guessing state."""
    lower = user_text.lower()
    actions: list[VoiceAction] = []
    bat = _reading(context, "battery_v", 0, 60)
    pct = _reading(context, "battery_pct", 0, 100)
    roll = _reading(context, "roll", -180, 180)
    pitch = _reading(context, "pitch", -90, 90)

    # 1. 露营帐篷 / 侧边帐 / 车尾收缩意图（严格遵循安全铁律）
    if any(k in lower for k in ("帐篷", "侧边帐", "侧帐", "车尾", "收缩", "露营机构", "tent", "awning")):
        if has_camp_module:
            actions.append(VoiceAction(type="open_camp_tab"))
            warn = f"（当前倾角 {max(abs(roll or 0), abs(pitch or 0)):.1f}°，建议先找平）" if max(abs(roll or 0), abs(pitch or 0)) > 8 else ""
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
        if "电瓶" not in lower and "电压" not in lower:
            return (f"圆屏剩余电量 {pct:g}%。" if pct is not None else "暂时无法读取圆屏电量。", [])
        return (f"当前车辆电瓶电压 {bat:.1f}V。" if bat is not None else "暂时无法读取车辆电瓶电压。", [])
    if any(k in lower for k in ("坡度", "倾角", "水平", "侧倾", "俯仰", "姿态角")):
        if roll is None or pitch is None:
            return ("暂时无法读取姿态。", [])
        return (f"当前侧倾 {roll:+.1f}°，俯仰 {pitch:+.1f}°。", [])

    if device_row["memory_enabled"] and device_row["memory_zh"] and any(
        k in lower for k in ("我是谁", "记住", "我开什么车", "你记得")
    ):
        return (f"我记得{device_row['memory_zh']}。", [])
    return ("暂时无法理解这句话，请明确指定操作和灯组。", [])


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
    role = device_row["role_id"]
    parsed = resolve(conn, device_row, user_text, context, hardware=hardware)
    if parsed is not None:
        reply, actions = parsed
        if actions:
            return confirmation(role, actions, reply), actions, "local_fast"
        if role == "humor" and reply.endswith("？") and "几号灯" in reply:
            reply = "点个名吧，" + reply
        elif role == "assistant" and reply.endswith("？"):
            reply = "我确认一下，" + reply
        return reply, [], "local_status"
    if re.fullmatch(
        r"(?:请问|查看|查询|现在|当前|圆屏|设备|车身|的)*(?:电量|电瓶电压|电压|侧倾|俯仰|姿态角|倾角|坡度)"
        r"(?:还剩|是|有|为|多少|几度|度|呢|啊)*[?？。]?", user_text.strip()
    ):
        reply, _ = _local_fallback_chat(conn, device_row, user_text, has_camp_module, context)
        return reply, [], "local_status"
    greeting = small_talk(role, user_text)
    if greeting:
        return greeting, [], "local_status"
    if settings.llm_enabled:
        prompt = _build_system_prompt(
            role_id=role,
            memory_zh=device_row["memory_zh"] if device_row["memory_enabled"] else "",
            has_camp_module=has_camp_module,
            context=context,
        )
        if hardware:
            prompt += "\n这是实时语音对话，用自然口语直接回答，不输出思考过程或排版标记。"
        # Persist the short-lived dialogue state before yielding. Holding a
        # SQLite writer during network I/O blocks unrelated fast commands.
        if conn is not None and conn.in_transaction:
            conn.commit()
        try:
            reply, actions = await _call_llm(
                system_prompt=prompt,
                history=model_history(history) if device_row["memory_enabled"] else [],
                user_text=user_text,
                has_camp_module=has_camp_module,
                hardware=hardware,
            )
            if actions and (
                any(a.type == "group_set" and a.act == 4 for a in actions)
                and not re.search(r"爆闪|频闪|strobe|flash", user_text, re.I)
                or any(a.type == "party" for a in actions)
                and not re.search(r"娱乐|派对|party", user_text, re.I)
                or re.search(r"[不未莫勿禁否别吗呢么没？?]|取消|如果|假如|要是|当.+时|有没有|多少|哪些|告诉我|查询|看看|"
                          r"\b(?:not|never|don['’]?t|if|is|are|what|which|why|how)\b", user_text, re.I)
                or re.search(r"等会|之后|之前|以后|明天|一会|稍后|定时|或者|还是|万一|已经|打开过|关闭过|(?<![左右内外两])侧灯", user_text)
                or not re.search(r"打开|关掉|关闭|开启|开灯|关灯|全开|全关|切换|换成|设为|设置|调|亮一点|暗一点|"
                                 r"点亮|熄灭|只留|展开|收回|启动|停止|退出|\b(?:turn|switch|dim|set|enable|disable)\b", user_text, re.I)
            ):
                return "灯光保持不变。请说灯组和动作。", [], "read_only"
            if actions:
                reply = confirmation(role, actions, reply)
            else:
                remember_model_question(conn, device_row, user_text, reply, context, hardware=hardware)
                reply = chat_reply(role, user_text, reply)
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
        # No implicit hardware action when the model is unavailable.
        return "智能对话尚未配置，请先使用明确的开关灯指令。", [], "local_fallback"

    reply, actions = _local_fallback_chat(
        conn=conn,
        device_row=device_row,
        user_text=user_text,
        has_camp_module=has_camp_module,
        context=context,
    )
    return reply, actions, "local_fallback"
