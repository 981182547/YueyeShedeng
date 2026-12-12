"""Bounded spoken-light grammar. Only the target admits approximate matches."""
from dataclasses import dataclass
import re
import time
import unicodedata

from ..schemas import VoiceAction


GROUPS = (
    ("前杠灯", "前杠", "前保险杠", "前保险杠灯", "前包围", "前包围灯", "前刚灯", "前杠射灯", "前杠上灯", "保险杠灯", "防撞杠灯", "前杠两头灯", "保险杠两头的圆灯", "bumper"),
    ("A柱直射灯", "a柱直射", "a柱正面", "a柱正前方", "a柱前灯", "a柱正面灯", "a柱前射灯", "内侧a柱", "a柱内侧", "a柱内侧灯", "a柱里侧灯", "a柱上靠里的一对", "pillarspot"),
    ("A柱侧位灯", "a柱侧位", "a柱侧灯", "a柱侧面", "a柱侧面灯", "a柱侧射灯", "外侧a柱", "a柱外侧", "a柱外侧灯", "a柱上靠外的一对", "pillarside"),
    ("顶灯", "车顶灯", "车顶", "车顶射灯", "上面灯", "上边灯", "顶部灯", "车顶中间灯", "车顶灯架中间两只", "车顶上面灯", "顶上面灯", "车顶上射灯", "顶上射灯", "顶上灯", "顶上", "车顶灯条", "车顶上灯", "车顶上", "顶棚灯", "顶登", "顶等", "顶邓", "顶灯条", "roof", "rooflights"),
    ("前杠内侧灯", "前杠内侧", "前杠里面", "前杠内灯", "中网", "中网灯", "上排灯", "上排灯条", "中网前上排灯条", "中网灯条", "前杠里面灯", "前杠内测灯"),
    ("前杠外侧灯", "前杠外侧", "前杠外面", "前杠外灯", "下排灯条", "下排灯", "防撞杠下排灯条", "前杠外面灯", "前杠外测灯"),
    ("右侧灯", "右侧", "右边灯", "右边", "右灯", "右面灯", "车右侧灯", "车顶右侧灯", "右侧射灯", "右边射灯", "车顶灯架右端", "右测灯", "rightlight"),
    ("左侧灯", "左侧", "左边灯", "左边", "左灯", "左面灯", "车左侧灯", "车顶左侧灯", "左侧射灯", "左边射灯", "车顶灯架左端", "左测灯", "leftlight"),
)
NAMES = [row[0] for row in GROUPS]
ALIASES = {alias.lower(): 1 << i for i, names in enumerate(GROUPS) for alias in names}
for i, number in enumerate("一二三四五六七八"):
    for n in (number, str(i + 1), "两" if i == 1 else number):
        for suffix in ("号", "号灯", "号射灯", "号灯组"):
            ALIASES[n + suffix] = 1 << i
        if n != "两":
            for suffix in ("组", "组灯", "盏灯", "个灯"):
                ALIASES["第" + n + suffix] = 1 << i

SETS = {
    6: ("a柱", "a柱灯", "a柱射灯", "两个a柱灯"),
    15: ("主灯", "主射灯", "主灯组", "mainlights"),
    240: ("辅助灯", "辅助", "辅灯", "副灯", "辅助灯组", "auxlights"),
    192: ("两侧灯", "左右侧灯", "两边的灯", "两边灯", "左右灯", "左右两侧灯", "两边", "两侧", "左右两边灯"),
    255: ("所有灯", "全部灯", "全部", "所有", "全车", "全灯", "全车灯", "全车灯光", "所有射灯", "全部射灯", "全车射灯", "alllights"),
}
for mask, names in SETS.items():
    ALIASES.update(dict.fromkeys(names, mask))

MODES = {"白光": 1, "白灯": 1, "日行": 2, "日行灯": 2, "日间行车灯": 2,
         "黄光": 3, "黄灯": 3, "暖黄": 3, "氛围": 3, "氛围灯": 3, "黄色": 3,
         "白色": 1, "爆闪": 4, "微亮": 5}
MODES.update({name + "模式": mode for name, mode in MODES.items()})
FRONT = 1 | 16 | 32
MODE_NAMES = ("关闭", "白光", "日行", "黄光", "爆闪", "微亮")
ON = r"打开|开启|点亮|开起来|开一下|开下(?!排)|开上(?!排)|开|turnon|switchon"
OFF = r"关掉|关闭|关起来|关上(?!排)|关一下|关下(?!排)|熄灭|关|turnoff|switchoff"
CHANGE = r"切换到|切换成|切成|切到|换成|换到|调到|调成|设为|改成|切换|切|换"
OP = re.compile(f"({ON}|{OFF}|{CHANGE})")
BLOCK = re.compile(r"[否莫勿禁未别不没吗呢么？?]|如果|万一|等到|以后|之前|假如|需要时|再说|有没有|是不是|"
                   r"要是|取消|多少|什么|怎么|哪些|告诉我|查询|看看|一会|稍后|先别|能否|为啥|是否|要不要|"
                   r"不要|除非|为什么|可能|已经|开了|关了|打开过|关闭过")
DIGITS = "零一二三四五六七八九"


@dataclass(frozen=True)
class Intent:
    kind: str
    mask: int = 0
    value: int = 0


def normalize(text: str) -> str:
    t = unicodedata.normalize("NFKC", text).strip().lower()
    t = re.sub(r"[\s,，、]+", "", t).rstrip("。!.")
    t = re.sub(r"^(?:(?:麻烦你?|请你?|帮我|给我|帮忙|劳驾|一下子|把|将|来个|小北同学))+", "", t)
    t = re.sub(r"(?:一下儿?|下吧|一下子|吧|啊|呀|啦|哈|呗|谢谢)+$", "", t)
    t = re.sub(r"([车顶左右杠侧面边上])(?:的)?(?:那个|那组|这组|这个|那盏|这盏|那排|那条|那两个|那一组|那边的|那一排)", r"\1", t)
    t = re.sub(r"(?:那个|这个|这组|那组|那盏|这盏)(?=顶灯|前杠|左侧|右侧|车顶)", "", t)
    t = re.sub(r"(?:a住|a注|诶柱|艾柱|a助)", "a柱", t)
    t = re.sub(r"(?<=[号顶侧杠边])[登等邓](?=$|开|关|打|换|切)", "灯", t)
    t = re.sub(r"^(打开|开启|开|关闭|关掉|关|点亮)(?:一个|一组|一盏|某个|某组|一只|一对)(?:灯|射灯)$", r"\1", t)
    t = re.sub(r"^(打开|开启|开|关闭|关掉|关|点亮)(?:一下子?|一个|一组|一盏|个)(?=.)", r"\1", t)
    t = re.sub(r"^(?:射灯|灯光|灯)(?:都|全部|全)(?=关(?!了)|打|开|熄|点)", "全车灯", t)
    t = re.sub(r"(?<=灯)(?:都|全部|全)(?=关(?!了)|打|开|熄|点)", "", t)
    t = t.replace("车顶上的射灯", "车顶上射灯").replace("的射灯", "射灯")
    t = re.sub(r"(?<=灯)(?:给我|帮我|帮忙|麻烦你)(?=开|关|打|调|换|切)", "", t)
    t = re.sub(r"(?<=灯)(?:开下|开一开|开开)$", "打开", t)
    t = re.sub(r"(?<=灯)(?:关下|关一关|关关)$", "关闭", t)
    t = t.replace("前扛", "前杠").replace("的灯", "灯").replace("侧位登", "侧位灯")
    # Keep a query or a negative intact. Only collapse filler around a named side.
    t = re.sub(r"(左边|右边|左侧|右侧|两边|两侧)的(?=开|关|打|点|熄|$)", r"\1", t)
    return t


def resolve_target(t: str) -> int:
    if t in ALIASES:
        return ALIASES[t]
    if len(t) < 4 or not re.fullmatch(r"[a一-鿿]+灯", t):
        return 0
    # One uncertain syllable is allowed only in a long, distinctive name.
    # Direction, location, numbers and type must always match.
    similar = ("射摄社设", "保宝", "杠刚扛", "位味为", "照兆", "险显", "棚蓬", "面麵", "条调", "测侧")
    choices = set()
    for name, mask in ALIASES.items():
        if len(name) != len(t) or name[0] != t[0] or name[-1] != t[-1] or mask.bit_count() != 1:
            continue
        different = [(x, y) for x, y in zip(t, name) if x != y]
        if len(different) == 1 and any(set(different[0]) <= set(pair) for pair in similar):
            choices.add(mask)
    return next(iter(choices)) if len(choices) == 1 else 0


def percent(t: str) -> int | None:
    if t.isdecimal():
        return int(t)
    if t == "一百":
        return 100
    if len(t) == 1 and t in DIGITS:
        return DIGITS.index(t)
    if re.fullmatch(r"[一二三四五六七八九]?十[一二三四五六七八九]?", t):
        a, b = t.split("十")
        return (DIGITS.index(a) if a else 1) * 10 + (DIGITS.index(b) if b else 0)
    return None


def parse(text: str, default: int = 1) -> Intent | None:
    if not text or len(text) > 96:
        return None
    t = normalize(text)
    if t in ("全部关灯", "全部灯都关了", "所有灯都关了", "灯都给我关了", "射灯全关了", "全关", "全关灯",
             "关灯", "灯都关了", "全都关掉", "全部关掉"):
        return Intent("set", 255, 0)
    if t in ("进营地了只留氛围灯", "进营地只留氛围灯", "campmodeambientonly"):
        return Intent("set", 255, 3)
    if t in ("全开", "全开灯", "全部开灯", "全都打开", "全部打开"):
        return Intent("set", 255, default)
    if t in ("开灯", "灯打开", "来点光", "开下灯"):
        return Intent("set", 15, default)
    if re.fullmatch(r"(?:现在|当前|看看|查下|查询|告诉我)*(?:哪些灯亮着|哪些灯开着|开了哪些灯|灯光状态|灯的状态)[?]?", t):
        return Intent("query", 255)
    query = re.fullmatch(r"(?:现在|当前|看看|查下|查询|告诉我)*(.+?)(?:现在|还)?(?:开了没|开没|开没开|有没有开|有开吗|打开了吗|打开了没|亮了没|开了吗|开着吗|亮着吗|亮没亮|关了吗|关了没|什么状态|的状态|状态|是开是关|开着还是关着|亮吗)[?]?", t)
    if query and (mask := resolve_target(query[1])):
        return Intent("query", mask)
    if re.fullmatch(r"(?:现在|当前)?(?:白光|灯光|射灯)?亮度(?:现在|当前)?(?:是|有)?多少%?\??", t):
        return Intent("level")
    if BLOCK.search(t) or re.search(r"等会|之后|之前|然后|或者|但|改天|和|一起|还是|或是", t):
        return None
    if t in ("enablepartymode", "打开娱乐模式", "开启娱乐模式", "开启派对模式", "打开派对模式", "娱乐模式打开"):
        return Intent("party", value=1)
    if t in ("disablepartymode", "关闭娱乐模式", "退出娱乐模式", "关掉娱乐模式", "关闭派对模式", "娱乐模式关掉"):
        return Intent("party")
    if t in ("亮度拉满", "亮度调到最大", "亮度开到最大", "白光亮度拉满"):
        return Intent("brightness", value=100)
    if re.fullmatch(r"(?:白光|灯光|射灯)?亮度(?:调到|调成|设为|调)?一半", t):
        return Intent("brightness", value=50)
    if t == "setwhitebrightness50%":
        return Intent("brightness", value=50)
    relative = re.fullmatch(r"(?:白光亮度|白光|亮度|灯光|灯|射灯)?(?:再)?(?:稍微)?(?:给我)?(?:调|弄)?(亮|暗|高|低)(?:一点点?|点儿?|一些|些)", t)
    if relative and (relative[1] in "亮暗" or t.startswith(("白光", "亮度", "灯", "射灯"))):
        return Intent("delta", value=15 if relative[1] in "亮高" else -15)
    amount = re.fullmatch(r"(?:白光亮度|白光|亮度|灯光亮度|灯光|射灯亮度)(?:调到|调至|设为|设置为|调成|调亮到|调暗到|改成|给到)?(?:百分之)?([0-9零一二三四五六七八九十百]{1,3})%?", t)
    if amount:
        value = percent(amount[1])
        return Intent("brightness", value=value) if value is not None and 0 <= value <= 100 else Intent("range")
    # ASR often returns just a mode or a location + mode. Match the whole
    # utterance after the question/negation guard, never a substring.
    for name in sorted(MODES, key=len, reverse=True):
        if name in ("白色", "黄色") or not t.endswith(name):
            continue
        target = t[:-len(name)].removesuffix("的")
        if not target:
            return Intent("mode", value=MODES[name])
        if target in ALIASES:
            return Intent("set", ALIASES[target], MODES[name])
    if OP.fullmatch(t):
        return None
    start = OP.match(t)
    end = re.fullmatch(rf"(.+?)({ON}|{OFF})", t)
    change = re.fullmatch(rf"(.+?)({CHANGE}|打开|开启|开)(.+)", t)
    if start:
        op, target = start[0], t[start.end():]
    elif end:
        op, target = end[2], end[1]
    elif change and change[3] in MODES:
        op, target = change[2], change[1] + change[3]
    else:
        return None
    on = not re.fullmatch(OFF, op)
    switching = re.fullmatch(CHANGE, op)
    if switching and not target.endswith(tuple(MODES)):
        return None
    if target in ("灯", "灯光", "射灯"):
        return Intent("set", 15 if on else 255, default if on else 0)
    if target in MODES:
        if not on:
            return None
        return Intent("mode", value=MODES[target])
    mode = None
    for name in sorted(MODES, key=len, reverse=True):
        if target.endswith(name):
            target = target[:-len(name)].removesuffix("的")
            mode = MODES[name]
            break
    if not on and mode is not None:
        return None
    if mode and target in ("灯", "灯光", "射灯", "亮着灯", "开着灯"):
        return Intent("mode", value=mode)
    if target in ("前方灯", "前面灯", "前灯", "前边灯", "车前灯", "前面", "车头灯"):
        return Intent("front", value=(mode or default) if on else 0)
    if target in ("侧灯", "边灯", "侧边灯", "侧面灯", "侧边", "旁边灯", "侧面"):
        return Intent("clarify", value=(mode or default) if on else 0)
    if target in ("它", "它们", "刚才那个", "刚才那组", "刚刚那组", "刚才灯"):
        return Intent("previous", value=(mode or default) if on else 0)
    mask = resolve_target(target)
    if mask:
        return Intent("set", mask, (mode or default) if on else 0)
    return None


def describe(mask: int) -> str:
    return {15: "主灯", 240: "辅助灯", 255: "全车灯", 192: "两侧灯", 6: "A柱灯"}.get(
        mask, "、".join(name for i, name in enumerate(NAMES) if mask & (1 << i)))


def lit_mask(ctx: dict) -> int | None:
    channels = ctx.get("ch_mask")
    if type(channels) is not int or not 0 <= channels <= 0x77777777 or channels & 0x88888888:
        return None
    return sum(1 << i for i in range(8) if (channels >> (4 * i)) & 7)


def is_fast_light_command(text: str) -> bool:
    cmd = parse(text)
    return cmd is not None and cmd.kind not in ("query", "level", "clarify", "front", "range")


# Keep pending controls separate from free-form chat history. A question can
# hold an action (0..5) or a target (-1). Answers expire and are source-bound.
ALL = 255
SIDES = 192
WAIT_ACTION = -1
SHORT_LOCATIONS = {"左": 128, "右": 64, "圆灯": 1, "内侧": 16, "里面": 16,
                   "内侧灯": 16, "外侧": 32, "外面": 32, "外侧灯": 32}
CANCEL = {"取消", "算了", "不用了", "不需要了", "先不", "停", "别开了", "不用", "不改了", "算了不用了"}


def _store(conn, key, mask, pending=None):
    if key:
        expires = int(time.time()) + (45 if pending is not None else 60)
        conn.execute("INSERT OR REPLACE INTO light_context(device_id,source,mask,pending,expires) VALUES(?,?,?,?,?)",
                     (*key, mask, pending, expires))


def _reply_target(short: str, prompted: bool) -> int:
    target = re.sub(r"^(?:就选|选|就是|就|是|用|要|那个)", "", short)
    if target in ALIASES:
        return ALIASES[target]
    target = target.removeprefix("第")
    if prompted and re.fullmatch(r"[1-8一二三四五六七八两]", target):
        target += "号"
    return ALIASES.get(target) or SHORT_LOCATIONS.get(target, 0)


def _target_question(action: int) -> str:
    if action == 0:
        return "要关闭几号灯？"
    return f"要把几号灯设为{MODE_NAMES[action]}？"


def remember_model_question(conn, device, text, reply, ctx, *, hardware):
    # A model may ask for the missing target. Only carry forward an explicit
    # action from the user's own utterance, never one invented by the model.
    if conn is None or not re.search(
        r"(?:几号|哪(?:一)?[个组盏路号])(?:的|射|车|辅助|主)?灯|(?:开|关|切换|调)(?:到)?(?:几号|哪一?组)|"
        r"(?:请说|请指定|请告诉我|请提供).{0,12}(?:灯组|灯号|灯的编号)", reply
    ):
        return
    short = normalize(text)
    if (BLOCK.search(short) or not re.search(r"灯|白光|黄光|爆闪|日行|微亮", short)
            or re.search(r"等会|之后|然后|或者|改天|和|一起|还是|明天|定时|再|时|说|问|教", short)):
        return
    verbs = OP.findall(short)
    if len(verbs) != 1:
        return
    opening = bool(re.fullmatch(ON, verbs[0]))
    closing = bool(re.fullmatch(OFF, verbs[0]))
    modes = {value for name, value in MODES.items() if name in short}
    if closing and not modes:
        action = 0
    elif not closing and len(modes) == 1:
        action = modes.pop()
    elif opening and not modes:
        action = 3 if ctx.get("mode") == 3 else 1
    else:
        return
    key = (device["device_id"], "dial" if hardware else "phone")
    # Never overwrite a newer question while the model was in flight.
    conn.execute("INSERT OR IGNORE INTO light_context(device_id,source,mask,pending,expires) VALUES(?,?,?,?,?)",
                 (*key, ALL, action, int(time.time()) + 45))


def resolve(conn, device, text: str, ctx: dict, *, hardware: bool) -> tuple[str, list[VoiceAction]] | None:
    default = 3 if ctx.get("mode") == 3 else 1
    cmd = parse(text, default=default)
    source = "dial" if hardware else "phone"
    key = (device["device_id"], source) if conn is not None else None
    short = normalize(text)

    def remember(mask, pending=None):
        _store(conn, key, mask, pending)

    row = conn.execute(
        "SELECT mask,pending,expires FROM light_context WHERE device_id=? AND source=?", key
    ).fetchone() if key else None

    def clear():
        if key:
            conn.execute("DELETE FROM light_context WHERE device_id=? AND source=?", key)

    if row and row["expires"] <= int(time.time()):
        clear()
        row = None
    pending = row["pending"] if row else None

    if pending is not None and (short in CANCEL or re.fullmatch(r"(?:先)?(?:别|不要|不用|不)(?:打开|关闭|开|关|改|动|换|切换)(?:了)?", short)):
        clear()
        return "好的，不改灯光。", []
    if cmd and cmd.kind == "previous":
        if row and pending is None and row["mask"]:
            cmd = Intent("set", row["mask"], cmd.value)
        else:
            remember(ALL, cmd.value)
            return _target_question(cmd.value), []
    if cmd and cmd.kind == "mode" and pending is not None:
        if pending == WAIT_ACTION:
            cmd = Intent("set", row["mask"], cmd.value)
        else:
            # A bare mode refines an unanswered target question. It must
            # never spill over to unrelated lights already on.
            allowed = row["mask"] or SIDES
            remember(allowed, cmd.value)
            if allowed == SIDES:
                return "左侧灯还是右侧灯？", []
            if allowed == FRONT:
                return "是前杠圆灯、内侧灯还是外侧灯？", []
            return _target_question(cmd.value), []
    if not cmd:
        verb = re.fullmatch(rf"(?:{ON}|{OFF})", short)
        target = _reply_target(short, pending is not None)
        if verb:
            action = 0 if re.fullmatch(OFF, short) else default
            if pending == WAIT_ACTION:
                cmd = Intent("set", row["mask"], action)
            else:
                remember(ALL, action)
                return ("要打开几号灯？" if action else "要关闭几号灯？"), []
        elif target:
            if pending in (None, WAIT_ACTION):
                remember(target, WAIT_ACTION)
                return "要打开还是关闭" + describe(target) + "？", []
            allowed = row["mask"] or SIDES
            if target & ~allowed:
                if allowed == FRONT:
                    return "请选择前杠一号、五号或六号灯。", []
                return "请选择右侧七号或左侧八号灯。", []
            cmd = Intent("set", target, pending)
        elif re.fullmatch(r"第?[0-9零一二三四五六七八九十百两]+(?:号|号灯|号射灯|组灯)?", short) and (
                pending is not None or "号" in short):
            return "只有一到八号灯，请再说一次编号。", []
        else:
            if row:
                clear()
            if re.search(r"灯|爆闪|微亮|日行|黄光|白光|娱乐模式|亮度|关掉它|打开它|[0-9零一二三四五六七八九十]号", short):
                if re.search(r"别|不要|不用|不想|不许|禁止|取消|勿|先不|不能|不需要|没让", short):
                    return "好的，灯光保持不变。", []
                if re.search(r"(?:[1-9][0-9]+|0|9|零|九|十|一百)号|十[一二三四五六七八九]号", short):
                    return "只有一到八号灯，请再说一次编号。", []
                # Ask for a corrected target without guessing an unknown name.
                match = re.fullmatch(
                    rf"(?:(?P<start>{ON}|{OFF})[^和及跟同时再并、，]+灯|[^和及跟同时再并、，]+灯(?P<end>{ON}|{OFF}))", short
                )
                if match and not BLOCK.search(short):
                    action = 0 if re.fullmatch(OFF, match["start"] or match["end"]) else default
                    remember(ALL, action)
                    return "没听清是哪组灯，请说位置或一到八号。", []
            return None
    if cmd.kind == "front":
        remember(FRONT, cmd.value)
        return "是前杠圆灯、内侧灯还是外侧灯？", []
    if cmd.kind == "clarify":
        remember(SIDES, cmd.value)
        return "左侧灯还是右侧灯？", []
    if key and cmd.kind != "set":
        conn.execute("DELETE FROM light_context WHERE device_id=? AND source=? AND pending IS NOT NULL", key)
    if cmd.kind == "query":
        lit = lit_mask(ctx)
        if lit is None:
            return "还没收到圆屏的灯光状态。", []
        if ctx.get("party") is True:
            return "当前为娱乐模式。", []
        if cmd.mask != 255:
            remember(cmd.mask)
        subset = lit & cmd.mask
        if not subset:
            return describe(cmd.mask) + "当前关闭。", []
        return describe(subset) + "当前已开启。", []
    if cmd.kind == "range":
        return "白光亮度可设为零到百分之百。", []
    if cmd.kind in ("delta", "level"):
        level = ctx.get("brightness")
        if type(level) not in (int, float) or not 0 <= level <= 100:
            return "暂时读不到亮度，请直接说要调到百分之几。", []
        if cmd.kind == "level":
            return f"当前白光亮度为 {int(level)}%。", []
        cmd = Intent("brightness", value=min(100, max(0, int(level) + cmd.value)))
    if cmd.kind == "brightness":
        if ctx.get("party") is True:
            return "请先退出娱乐模式再调亮度。", []
        return f"白光亮度已调至 {cmd.value}%。", [VoiceAction(type="brightness", duty=cmd.value)]
    if cmd.kind == "party":
        return ("已开启" if cmd.value else "已退出") + "娱乐模式。", [VoiceAction(type="party", on=bool(cmd.value))]
    if cmd.kind == "mode":
        lit = lit_mask(ctx)
        if not lit or ctx.get("party") is True:
            remember(ALL, cmd.value)
            return _target_question(cmd.value), []
        cmd = Intent("set", lit, cmd.value)
    remember(cmd.mask)
    name = describe(cmd.mask)
    if len(name) > 10:
        name = f"{cmd.mask.bit_count()}组灯"
    verb = "已设为" if ctx.get("test_board") is True else "已切换为"
    reply = f"{name}{verb}{MODE_NAMES[cmd.value]}。" if cmd.value else f"{name}已关闭。"
    if cmd.mask == 255 and cmd.value == 0:
        return reply, [VoiceAction(type="all_off")]
    return reply, [VoiceAction(type="group_set", groups=cmd.mask, act=cmd.value)]
