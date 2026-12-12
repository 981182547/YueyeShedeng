"""Reply style only. The command parser and the selected TTS voice are independent."""
from __future__ import annotations

from dataclasses import dataclass
import re

from ..schemas import VoiceAction
from .light_language import MODE_NAMES, describe

_BARE_ACK = re.compile(r"(?:嗯+|好[的啊]?|行|收到|明白[了]?|知道了|我在|在呢)[。！!.\s]*")


@dataclass(frozen=True)
class Persona:
    prompt: str
    greeting: str
    introduction: str
    mic_check: str
    goodbye: str


PERSONAS = {
    "copilot": Persona(
        "你是硬派越野领航员。先说结论，再给一条实用建议，干脆利落。",
        "我在，请讲。", "我是你的越野领航员，能控灯，也能查车身姿态。",
        "听得很清楚。", "拜拜，有事再叫我。",
    ),
    "assistant": Persona(
        "你是贴心副驾管家。先回应对方的感受和实际问题，再自然地接话，语气亲切。",
        "我在呢，有什么想聊的？", "我是你的贴心副驾，路上有什么需要，尽管告诉我。",
        "听得很清楚，你慢慢说。", "回头见，一路顺风。",
    ),
    "pro": Persona(
        "你是极简车控助手。指令只确认目标和结果，尽量六个字以内。闲聊简明，必要信息要说完整。",
        "我在。", "极简车控助手。", "听得清。", "回头见。",
    ),
    "humor": Persona(
        "你是幽默旅途搭子，像坐在副驾的老朋友。先接住对方说的具体内容，给出有用的回答，"
        "再顺着话题来个轻松的比喻或俏皮话。通常一两句、十五到四十五字。"
        "不要只回嗯、好、收到，也别每句都叫搭子。举例，车主说路好长，可以说"
        "“这条路像开了单曲循环，咱俩聊点什么给它换首歌？”",
        "在呢，副驾已就位，今天聊点什么？", "我是你的幽默旅途搭子，负责接话，不抢方向盘。",
        "听得清清楚楚，副驾这双耳朵可没打盹。", "拜拜，副驾先歇会儿，有事叫我！",
    ),
}


def persona(role: str) -> Persona:
    return PERSONAS.get(role, PERSONAS["copilot"])


def small_talk(role: str, text: str) -> str | None:
    # Only whole utterances. Never swallow a request following a greeting.
    phrase = re.sub(r"[\s，,。.!！？?]", "", text)
    style = persona(role)
    if phrase in {"你好", "您好", "哈喽", "嗨", "在吗", "你在吗"}:
        return style.greeting
    if phrase in {"听得到吗", "能听见吗", "听得见吗", "能听到吗"}:
        return style.mic_check
    if re.fullmatch(r"你(?:现在)?是(?:谁|什么角色|什么人设|哪个角色)|介绍一下你自己", phrase):
        return style.introduction
    return None


def model_history(history: list[dict[str, str]]) -> list[dict[str, str]]:
    # Keep facts and follow-ups, but don't give the model examples of the
    # previous persona introducing itself or answering with a bare "嗯".
    result = []
    for msg in history:
        if msg["role"] == "assistant" and result and result[-1]["role"] == "user":
            if small_talk("copilot", result[-1]["content"]):
                result.pop()
                continue
            if _BARE_ACK.fullmatch(msg["content"]):
                # Keep the owner's facts and the turn boundary. Never leave a
                # historical request looking like an unanswered instruction.
                msg = {"role": "assistant", "content": "（上一轮已应答，仅作上下文）"}
        result.append(msg)
    return result


def chat_reply(role: str, text: str, reply: str) -> str:
    # Only expand empty acknowledgements. Never pad a short factual answer,
    # imply a successful action, or ask the model for a second completion.
    if role != "humor" or not _BARE_ACK.fullmatch(reply):
        return reply
    if re.search(r"灯|开关|亮度|模式|操作|调节|打开|关掉|关闭", text):
        return "这次没执行操作，我得先听清你的具体要求。"
    if re.search(r"笑话|段子|逗我", text):
        return "导航问我想走哪条路，我说少走点弯路。它给我推荐了地铁。"
    if re.search(r"无聊|陪我|聊聊|聊天", text):
        return "副驾的脱口秀开场了！先聊聊，你开过最离谱的一段路是哪儿？"
    return "我在听呢，刚才差点把天聊成了单选题。再跟我说说？"


def confirmation(role: str, actions: list[VoiceAction], original: str) -> str:
    """Only style a single, validated light action. Preserve warnings and compound results."""
    if len(actions) != 1 or role not in {"pro", "assistant", "humor"}:
        return original
    action = actions[0]
    if action.type in {"group_set", "all_off"}:
        mask, mode = (255, 0) if action.type == "all_off" else (action.groups, action.act)
        name = describe(mask)
        if len(name) > 10:
            name = f"{mask.bit_count()}组灯"
        label = MODE_NAMES[mode]
        if role == "pro":
            if len(name) > 4:
                name = f"{mask.bit_length()}号灯" if mask.bit_count() == 1 else f"{mask.bit_count()}组灯"
            return f"{name}{label}。"
        if role == "assistant":
            return f"帮你关好{name}了。" if not mode else f"已为你把{name}设为{label}。"
        comment = ("让星星接个班", "月亮多了个帮手", "白天也有出场仪式",
                   "给夜色加点暖色滤镜", "这回节奏感拉满了", "给夜色留点面子")[mode]
        result = f"{name}已设为{label}" if mode else f"{name}已关闭"
        return f"{result}，{comment}。"
    if action.type == "brightness":
        if role == "pro":
            return f"白光{action.duty}%。"
        if role == "assistant":
            return f"帮你把白光亮度调到{action.duty}%了。"
        comment = "月亮可以下班了" if action.duty >= 80 else "剩下的交给月亮"
        return f"白光亮度已调到{action.duty}%，{comment}。"
    if action.type == "party":
        if role == "pro":
            return "娱乐已开启。" if action.on else "娱乐已关闭。"
        if role == "assistant":
            return "为你开启了娱乐模式。" if action.on else "帮你退出娱乐模式了。"
        return "娱乐模式已开启，就差你来选歌了。" if action.on else "娱乐模式已退出，灯光师收工啦。"
    return original
