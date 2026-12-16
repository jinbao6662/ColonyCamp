#!/usr/bin/env python3
"""数据管线公共层。

设计要点（为什么这么写）：

1. **一个真相源**：`game/物种导入表.xlsx` 是唯一权威数据源。游戏读的是它导出的
   `game/data/species.json`，不读 CSV，也不读 xlsx 本身。这样：
   - 玩家/策划只改表，不碰代码；
   - 构建脚本可以在导出时做校验、补默认值、生成资源包清单；
   - 以后要加 100 个字段，只要表里加列，游戏侧不用改代码就能读到。

2. **宽容解析**：表是给人填的，人会填错。所以这里的策略是
   「能救就救，救不了就报警告并跳过这一行」，绝不让一行脏数据把整局游戏搞崩。
   每个问题都收集进 `Issue` 列表，最后由启动器/CLI 打印成人能看懂的清单。

3. **未知列不丢**：表里出现任何未声明的列，都会原样收进该行的 `extra` 字典。
   这是为「以后加属性、加新玩法」留的安全余量 —— 老版本游戏读到新表不会崩，
   新版本游戏读到老表也能跑，只是缺字段走默认值。

4. **字段级 schema**：`FIELDS` 描述了每一列的 类型/别名/默认值/取值范围。
   中文表头、英文 key、旧字段名都能认，靠的就是 `aliases`。
"""
from __future__ import annotations

import json
import os
import re
import sys
import unicodedata
from dataclasses import dataclass, field
from typing import Any, Iterable


# ---------------------------------------------------------------- 控制台编码
#
# 为什么需要这段：脚本里 print 了大量 emoji（✅ ❌ ⚠️ ℹ️）和中文。
# Windows 上 Python 3.13 默认用**系统 ANSI 代码页**（这台机器 936/GBK）编码 stdout，
# 而 GBK 里根本没有 \u2705，于是最后一行 print 直接抛：
#
#   UnicodeEncodeError: 'gbk' codec can't encode character '\u2705'
#
# 更坑的是它发生在**工作全部做完之后**，所以文件都写好了、退出码却是 1，
# 看起来像「导入失败」，其实只差最后一句提示没打出来。
# 启动器里还多一层：子进程按 GBK 吐字节，启动器按 UTF-8 解码，日志全是乱码。
#
# 所以这里做两件事，顺序不能反：
#   1. 把控制台代码页切到 65001（UTF-8），让字节和显示对得上；
#   2. 把 stdout/stderr 重新绑定成 UTF-8。
# 万一代码页切不动（老 conhost、权限受限），就退回「保持原编码 + errors=replace」，
# 让 emoji 变成 '?' 而不是让整个脚本崩掉。

def ensure_utf8_stdio() -> None:
    """把 stdout/stderr 调整到「打 emoji 不会炸」的状态。可重复调用。"""
    cp_ok = False
    if os.name == "nt":
        try:
            import ctypes
            k32 = ctypes.windll.kernel32                      # type: ignore[attr-defined]
            old_cp = k32.GetConsoleOutputCP()
            cp_ok = bool(k32.SetConsoleOutputCP(65001))
            k32.SetConsoleCP(65001)
            if cp_ok and old_cp and old_cp != 65001:
                _schedule_cp_restore(k32, old_cp)
        except Exception:                                     # noqa: BLE001
            cp_ok = False

    for stream in (sys.stdout, sys.stderr):
        if stream is None:                                    # pythonw.exe
            continue
        reconfigure = getattr(stream, "reconfigure", None)
        if reconfigure is None:                               # 被替换过的流
            continue
        try:
            if (not stream.isatty()) or cp_ok:
                # 重定向到管道/文件，或控制台已经是 UTF-8：统一用 UTF-8。
                reconfigure(encoding="utf-8", errors="replace")
            else:
                # 真控制台且代码页没切成功：别硬写 UTF-8，否则中文全成乱码。
                reconfigure(errors="replace")
        except Exception:                                     # noqa: BLE001
            pass


_CP_RESTORE_DONE = False


def _schedule_cp_restore(k32, old_cp: int) -> None:
    """进程退出时把控制台代码页改回去。

    为什么必须还原：cmd 窗口的代码页是**整个窗口共享**的。我们把它改成 65001 之后
    如果不管，用户关掉脚本再敲 `dir`，中文文件名就会变成乱码 —— 那是我们留下的坑。

    顺序很关键：atexit 在 sys.stdout 自动 flush **之前**执行，所以要先手动 flush
    把 UTF-8 字节吐出去，再切代码页；否则最后一行会按旧代码页解码成乱码。
    """
    global _CP_RESTORE_DONE
    if _CP_RESTORE_DONE:
        return
    _CP_RESTORE_DONE = True

    import atexit

    def _restore() -> None:
        for s in (sys.stdout, sys.stderr):
            try:
                if s is not None:
                    s.flush()
            except Exception:                                 # noqa: BLE001
                pass
        try:
            k32.SetConsoleOutputCP(old_cp)
            k32.SetConsoleCP(old_cp)
        except Exception:                                     # noqa: BLE001
            pass

    atexit.register(_restore)


# 模块级调用一次：本文件被 import 时就把编码修好，两个入口脚本都不用管。
ensure_utf8_stdio()


# ---------------------------------------------------------------- 路径

# tools/pipeline/common.py -> game/
GAME_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# ColonyCamp/
PROJECT_ROOT = os.path.dirname(GAME_ROOT)

XLSX_PATH = os.path.join(GAME_ROOT, "物种导入表.xlsx")
DATA_DIR = os.path.join(GAME_ROOT, "data")
SPECIES_JSON = os.path.join(DATA_DIR, "species.json")
MANIFEST_JSON = os.path.join(DATA_DIR, "species_manifest.json")
ART_SPECIES = os.path.join(GAME_ROOT, "art", "species")

# 导出格式版本。加字段不用动它；改变字段语义/结构才 +1，
# 游戏侧 Species 会按这个版本号决定要不要走兼容分支。
SCHEMA_VERSION = 2


# ---------------------------------------------------------------- 问题收集

@dataclass
class Issue:
    """一条校验问题。level: error（该行被丢弃）/ warn（已自动修正）/ info。"""
    level: str
    row: int
    key: str
    field: str
    message: str

    def __str__(self) -> str:
        loc = f"第{self.row}行" if self.row else "整表"
        who = f"[{self.key}]" if self.key else ""
        fld = f".{self.field}" if self.field else ""
        return f"{loc} {who}{fld}: {self.message}"


class Report:
    """校验报告。构建脚本把它打印出来，也写进 manifest 供游戏内查看。"""

    def __init__(self) -> None:
        self.issues: list[Issue] = []

    def add(self, level: str, row: int, key: str, field_name: str, message: str) -> None:
        self.issues.append(Issue(level, row, key, field_name, message))

    def error(self, row: int, key: str, field_name: str, message: str) -> None:
        self.add("error", row, key, field_name, message)

    def warn(self, row: int, key: str, field_name: str, message: str) -> None:
        self.add("warn", row, key, field_name, message)

    def info(self, row: int, key: str, field_name: str, message: str) -> None:
        self.add("info", row, key, field_name, message)

    @property
    def errors(self) -> list[Issue]:
        return [i for i in self.issues if i.level == "error"]

    @property
    def warns(self) -> list[Issue]:
        return [i for i in self.issues if i.level == "warn"]

    def merge(self, other: "Report") -> None:
        self.issues.extend(other.issues)

    def to_dict(self) -> dict:
        return {
            "errors": len(self.errors),
            "warns": len(self.warns),
            "items": [
                {"level": i.level, "row": i.row, "key": i.key,
                 "field": i.field, "message": i.message}
                for i in self.issues
            ],
        }

    def print(self, verbose: bool = True) -> None:
        if not self.issues:
            print("  校验：没有问题")
            return
        if self.errors:
            print(f"  ❌ {len(self.errors)} 个错误（这些行被跳过）：")
            for i in self.errors:
                print("     " + str(i))
        if self.warns:
            print(f"  ⚠️  {len(self.warns)} 个警告（已自动处理）：")
            if verbose:
                for i in self.warns:
                    print("     " + str(i))
            else:
                for i in self.warns[:5]:
                    print("     " + str(i))
                if len(self.warns) > 5:
                    print(f"     … 还有 {len(self.warns) - 5} 条")


# ---------------------------------------------------------------- schema

@dataclass
class Field:
    """一列的规格。

    name     导出的 json 字段名（也是游戏里读的 key）
    cn       中文表头（给人看的，写进说明页）
    kind     int / float / str / bool / enum / list / dict
    default  缺省值。None 表示必填
    choices  enum 的合法取值
    aliases  其它可识别的表头（旧名字、别名、英文）
    note     写进说明页的一句话
    """
    name: str
    cn: str
    kind: str = "str"
    default: Any = ""
    choices: Iterable[str] | None = None
    aliases: Iterable[str] = ()
    note: str = ""
    width: int = 12

    def __post_init__(self) -> None:
        self.choices = list(self.choices) if self.choices else None
        self.aliases = tuple(self.aliases)


# 元素（属性）。目前游戏只认这五种，但**导出时不做强校验**——
# 表里填了别的属性也照收，游戏侧会用一个中性配色兜底。
# 这样以后要加「光/暗/风/雷」不用改导出器。
ELEMENTS = ["金", "木", "水", "火", "土"]

# 战力换算锚点：金龙圣帝龟（六维全 255，合计 1530）战力 = 50000。
# 也就是「每点六维 ≈ 32.68 战力」。表里填了战力就以表为准，没填按这个推算，
# 这样以后新加的精灵即使不填战力，也有一条和世界观一致的成长曲线。
POWER_ANCHOR_TOTAL = 1530
POWER_ANCHOR_VALUE = 50000
POWER_PER_STAT_POINT = POWER_ANCHOR_VALUE / POWER_ANCHOR_TOTAL

FIELDS: list[Field] = [
    Field("key", "编号", "str", None,
          aliases=("id", "key", "物种id", "编号id"),
          note="唯一 id，同时是立绘文件名。例：0001", width=10),
    Field("dex", "图鉴号", "int", 0,
          aliases=("dex", "图鉴", "图鉴编号", "no"),
          note="数字，仅用于排序显示", width=9),
    Field("name", "名字", "str", "",
          aliases=("name", "名称", "名字"),
          note="游戏里显示的名字", width=16),
    Field("element", "属性", "str", "木",
          aliases=("element", "属性", "type", "系"),
          note="推荐 金/木/水/火/土，填别的也能用（走中性配色）", width=9),
    Field("stars", "星级", "int", 1,
          aliases=("stars", "星级", "稀有度", "rarity"),
          note="1~5，决定卡面配色", width=7),
    Field("battle_power", "战力", "int", 0,
          aliases=("battle_power", "战力", "战斗力", "power"),
          note="0 = 按六维自动推算；填了就用表里的值", width=9),
    Field("hp", "HP", "int", 50, aliases=("hp", "体力", "生命"), note="0~255", width=7),
    Field("atk", "攻击", "int", 50, aliases=("atk", "攻击", "物攻"), note="0~255", width=7),
    Field("def", "防御", "int", 50, aliases=("def", "防御", "物防"), note="0~255", width=7),
    Field("spa", "特攻", "int", 50, aliases=("spa", "特攻"), note="0~255", width=7),
    Field("spd", "特防", "int", 50, aliases=("spd", "特防"), note="0~255", width=7),
    Field("spe", "速度", "int", 50, aliases=("spe", "速度"), note="0~255，同时影响跑动速度", width=7),
    Field("size", "体型", "float", 1.0, aliases=("size", "体型", "身高"),
          note="身高（米），影响绘制大小", width=8),
    Field("size_mult", "体型倍率", "float", 1.0, aliases=("size_mult", "体型倍率"),
          note="0.5~2.0，在体型基础上再乘一次", width=10),
    Field("mass", "体重", "float", 10.0, aliases=("mass", "体重"),
          note="公斤，展示与搬运用", width=8),
    Field("ability", "特性", "str", "", aliases=("ability", "特性"),
          note="自由文本", width=14),
    Field("nature", "性格", "str", "勤奋", aliases=("nature", "性格"),
          note="自由文本", width=10),
    # ---- 以下是为「后面要加很多玩法」预留的字段，表里没有也能跑 ----
    Field("portrait", "立绘路径", "str", "",
          aliases=("portrait", "立绘", "立绘路径", "art", "图片"),
          note="留空则自动用 art/species/<编号>.png", width=34),
    Field("render", "渲染方式", "enum", "auto",
          choices=["auto", "world", "portrait"],
          aliases=("render", "渲染方式", "渲染"),
          note="auto=有世界贴图用世界贴图；world=强制世界贴图；portrait=立绘直接缩放", width=10),
    Field("diet", "食性", "str", "杂食", aliases=("diet", "食性"),
          note="杂食/草食/肉食/矿物，做饭与投喂时用", width=9),
    Field("work_skills", "生活技能", "list", [],
          aliases=("work_skills", "生活技能", "技能"),
          note="逗号分隔，例：砍树,搬运,烹饪", width=22),
    Field("traits", "特质", "list", [],
          aliases=("traits", "特质", "特性标签"),
          note="逗号分隔，例：早起精神,夜行", width=18),
    Field("iv_max", "个体上限", "int", 31, aliases=("iv_max", "个体上限"),
          note="个体值上限，默认 31", width=9),
    Field("catch_rate", "捕获率", "int", 45, aliases=("catch_rate", "捕获率"),
          note="0~255，越大越好抓", width=9),
    Field("egg_group", "蛋组", "list", [],
          aliases=("egg_group", "蛋组"),
          note="逗号分隔，例：怪兽,植物", width=14),
    Field("hatch_steps", "孵化步数", "int", 0, aliases=("hatch_steps", "孵化步数"),
          note="0 = 不可孵蛋", width=10),
    Field("evolves_to", "进化到", "list", [],
          aliases=("evolves_to", "进化到", "进化"),
          note="逗号分隔，例：0003,0005", width=14),
    Field("desc", "图鉴描述", "str", "",
          aliases=("desc", "图鉴描述", "描述", "说明"),
          note="一两句话，可以写逗号", width=60),
]

FIELD_BY_NAME: dict[str, Field] = {f.name: f for f in FIELDS}

# 表头 → 字段名 的查表。全部做归一化（去空格/括号/大小写/全角）后再比。
_ALIAS_INDEX: dict[str, str] = {}


def _norm(s: Any) -> str:
    """表头归一化：全角转半角、去空白与括号内容、转小写。"""
    if s is None:
        return ""
    t = unicodedata.normalize("NFKC", str(s)).strip().lower()
    t = re.sub(r"[（(].*?[)）]", "", t)   # 去掉「战力（待补充）」里的括号说明
    t = re.sub(r"[\s_\-·:：]+", "", t)
    return t


def _build_alias_index() -> None:
    _ALIAS_INDEX.clear()
    for f in FIELDS:
        for cand in (f.name, f.cn, *f.aliases):
            k = _norm(cand)
            if k:
                _ALIAS_INDEX.setdefault(k, f.name)


_build_alias_index()


def resolve_header(raw: Any) -> str | None:
    """把表里的任意表头文字映射到字段名；认不出返回 None（→ 进 extra）。"""
    return _ALIAS_INDEX.get(_norm(raw))


# ---------------------------------------------------------------- 类型转换

_TRUE = {"1", "true", "yes", "y", "是", "有", "对", "√", "✓", "on"}
_FALSE = {"0", "false", "no", "n", "否", "无", "不", "×", "off", ""}


def _to_int(v: Any) -> tuple[int, bool]:
    if v is None:
        return 0, False
    if isinstance(v, bool):
        return int(v), True
    if isinstance(v, (int, float)):
        return int(round(v)), True
    s = str(v).strip()
    if not s:
        return 0, False
    # 容忍「255」「255.0」「255 点」「约 30」
    m = re.search(r"-?\d+(?:\.\d+)?", s)
    if not m:
        return 0, False
    return int(round(float(m.group(0)))), True


def _to_float(v: Any) -> tuple[float, bool]:
    if v is None:
        return 0.0, False
    if isinstance(v, bool):
        return float(v), True
    if isinstance(v, (int, float)):
        return float(v), True
    s = str(v).strip()
    if not s:
        return 0.0, False
    m = re.search(r"-?\d+(?:\.\d+)?", s)
    if not m:
        return 0.0, False
    return float(m.group(0)), True


def _to_list(v: Any) -> list[str]:
    if v is None:
        return []
    if isinstance(v, (list, tuple)):
        return [str(x).strip() for x in v if str(x).strip()]
    s = str(v).strip()
    if not s:
        return []
    # 中文逗号、顿号、分号、斜杠都当分隔符
    parts = re.split(r"[,，、;；/|]+", s)
    return [p.strip() for p in parts if p.strip()]


def coerce(f: Field, raw: Any, report: Report, row: int, key: str) -> Any:
    """按 schema 转换一个单元格。返回 (值, 是否用了默认值) 里的值部分。"""
    if f.kind == "int":
        v, ok = _to_int(raw)
        if not ok:
            if f.default is None:
                report.error(row, key, f.name, "必填的整数缺失")
                return 0
            return f.default
        if v < 0 and f.name not in ("dex",):
            report.warn(row, key, f.name, f"负数 {v} 已按 0 处理")
            v = 0
        return v

    if f.kind == "float":
        v, ok = _to_float(raw)
        if not ok:
            if f.default is None:
                report.error(row, key, f.name, "必填的数字缺失")
                return 0.0
            return f.default
        if v < 0:
            report.warn(row, key, f.name, f"负数 {v} 已按 0 处理")
            v = 0.0
        return v

    if f.kind == "bool":
        s = str(raw).strip().lower() if raw is not None else ""
        if s in _TRUE:
            return True
        if s in _FALSE:
            return False
        report.warn(row, key, f.name, f"看不懂的布尔值 {raw!r}，按否处理")
        return False

    if f.kind == "enum":
        s = str(raw).strip() if raw is not None else ""
        if not s:
            return f.default
        low = s.lower()
        for c in (f.choices or []):
            if low == str(c).lower():
                return c
        report.warn(row, key, f.name, f"{s!r} 不在 {f.choices} 里，改用 {f.default!r}")
        return f.default

    if f.kind == "list":
        return _to_list(raw)

    # str
    if raw is None:
        return f.default if f.default is not None else ""
    s = str(raw).strip()
    if not s:
        return f.default if f.default is not None else ""
    if f.name == "key":
        # 编号统一成 4 位数字串（1 → 0001），避免 "1" 和 "0001" 变成两条
        s = s.strip()
        if s.isdigit():
            s = s.zfill(4)
        return s
    return s


# ---------------------------------------------------------------- 读表

def _cell_text(v: Any) -> str:
    """xlsx 单元格 → 干净字符串（去掉 Excel 给数字加的 .0）。"""
    if v is None:
        return ""
    if isinstance(v, float) and v == int(v):
        return str(int(v))
    return str(v).strip()


def read_sheet(xlsx_path: str = XLSX_PATH, report: Report | None = None) -> tuple[list[dict], list[str]]:
    """读 xlsx 的「物种表」，返回 (行列表, 认不出的表头列表)。

    表结构约定（和 make_species_sheet.py 生成的一致）：
      第 1 行 = 中文表头
      第 2 行 = 英文字段名（可选，用于对照；有就用它当主键更准）
      第 3 行起 = 数据

    但**不强制**：如果第 2 行看起来也是数据（比如有人删了对照行），也能认。
    """
    from openpyxl import load_workbook

    report = report or Report()
    if not os.path.exists(xlsx_path):
        raise FileNotFoundError(f"找不到数据表：{xlsx_path}")

    wb = load_workbook(xlsx_path, data_only=True)
    # 优先找叫「物种表」的 sheet，没有就用第一个
    ws = None
    for cand in ("物种表", "物种", "Species", "species"):
        if cand in wb.sheetnames:
            ws = wb[cand]
            break
    if ws is None:
        ws = wb.worksheets[0]

    rows = list(ws.iter_rows(values_only=True))
    if not rows:
        return [], []

    # --- 定位表头行 ---
    # 找第一行里能认出 >=2 个字段的当表头；优先看前 5 行。
    header_idx = 0
    best_hits = 0
    for i, r in enumerate(rows[:5]):
        hits = sum(1 for c in r if resolve_header(c))
        if hits > best_hits:
            best_hits = hits
            header_idx = i
    if best_hits < 2:
        raise ValueError(
            f"表头认不出来（前 5 行里最多只匹配到 {best_hits} 个字段）。"
            f"请确认第一行是中文表头，如「编号/图鉴号/名字/属性…」"
        )

    header_row = rows[header_idx]
    columns: list[tuple[int, str | None, str]] = []   # (列号, 字段名或None, 原始表头)
    unknown: list[str] = []
    for ci, raw in enumerate(header_row):
        name = resolve_header(raw)
        txt = _cell_text(raw)
        if name is None:
            if txt:
                unknown.append(txt)
            # 认不出的列也保留：按原始表头当 extra 的 key
            columns.append((ci, None, txt))
        else:
            columns.append((ci, name, txt))

    # 第二行如果是「英文字段名对照行」，用它修正列映射（比中文别名更权威）
    second = rows[header_idx + 1] if header_idx + 1 < len(rows) else None
    data_start = header_idx + 1
    if second is not None:
        hits = sum(1 for c in second if resolve_header(c))
        if hits >= max(2, len(columns) // 3):
            fixed: list[tuple[int, str | None, str]] = []
            for ci, name, txt in columns:
                v = second[ci] if ci < len(second) else None
                nm = resolve_header(v)
                fixed.append((ci, nm or name, txt))
            columns = fixed
            data_start = header_idx + 2

    out: list[dict] = []
    for ri in range(data_start, len(rows)):
        r = rows[ri]
        if r is None:
            continue
        raw: dict[str, Any] = {}
        extra: dict[str, Any] = {}
        for ci, name, txt in columns:
            v = r[ci] if ci < len(r) else None
            if name is None:
                if txt and _cell_text(v) != "":
                    extra[txt] = _cell_text(v)
                continue
            raw[name] = v
        # 整行空 → 跳过
        if all(_cell_text(v) == "" for v in raw.values()) and not extra:
            continue
        raw["__extra__"] = extra
        raw["__row__"] = ri + 1   # 1-based，方便对着 Excel 行号找
        out.append(raw)

    return out, unknown


# ---------------------------------------------------------------- 行 → 记录

def build_records(raw_rows: list[dict], report: Report | None = None) -> list[dict]:
    """把原始行转成规范记录：补默认值、校验、去重、收集 extra。"""
    report = report or Report()
    seen: dict[str, int] = {}
    records: list[dict] = []

    for raw in raw_rows:
        row = int(raw.get("__row__", 0))
        extra = raw.get("__extra__", {}) or {}
        rec: dict[str, Any] = {}

        for f in FIELDS:
            v = raw.get(f.name, None)
            rec[f.name] = coerce(f, v, report, row, _cell_text(raw.get("key")))

        key = rec.get("key", "")
        if not key:
            report.error(row, "", "key", "编号为空，整行跳过")
            continue

        # 重复编号：后一条覆盖前一条，但报警告（这是最常见的填表事故）
        if key in seen:
            report.warn(row, key, "key",
                        f"编号和第 {seen[key]} 行重复，后面的覆盖前面的")
        seen[key] = row

        # 名字空 → 用编号顶上，免得游戏里显示空白
        if not rec["name"]:
            rec["name"] = key
            report.warn(row, key, "name", "名字为空，暂时用编号显示")

        # 星级夹到 1..5（游戏里星级只用来上色，超范围不至于崩，但会很怪）
        if rec["stars"] < 1 or rec["stars"] > 5:
            report.warn(row, key, "stars", f"星级 {rec['stars']} 超出 1~5，已夹住")
            rec["stars"] = max(1, min(5, rec["stars"]))

        # 六维夹到 0..255
        for k in ("hp", "atk", "def", "spa", "spd", "spe"):
            if rec[k] > 255:
                report.warn(row, key, k, f"{rec[k]} 超过 255，已夹到 255")
                rec[k] = 255

        # 体型倍率夹到 0.5..1.5（和 Species.draw_height 的夹取范围一致）
        if rec["size_mult"] <= 0:
            rec["size_mult"] = 1.0
            report.warn(row, key, "size_mult", "体型倍率 <=0，已改成 1.0")
        if rec["size_mult"] > 2.0:
            report.warn(row, key, "size_mult", f"体型倍率 {rec['size_mult']} 超过 2.0，已夹住")
            rec["size_mult"] = 2.0
        if rec["size_mult"] < 0.5:
            report.warn(row, key, "size_mult", f"体型倍率 {rec['size_mult']} 小于 0.5，已夹住")
            rec["size_mult"] = 0.5

        # 属性：不在 ELEMENTS 里不报错，只提示一次（以后要加属性）
        if rec["element"] not in ELEMENTS:
            report.info(row, key, "element",
                        f"属性 {rec['element']!r} 不在预设 {ELEMENTS} 里，游戏会用中性配色")

        # 战力：表里没填（0）就按「金龙圣帝龟锚点」推算。
        # 锚点：六维合计 1530 ↔ 战力 50000，即 power = 合计 * 32.68。
        # 这样以后新增的精灵不填战力也有一个和世界观一致的值，
        # 而填了战力的（比如传说级手填 50000）以表为准。
        if int(rec.get("battle_power", 0)) <= 0:
            total = sum(int(rec[k]) for k in ("hp", "atk", "def", "spa", "spd", "spe"))
            rec["battle_power"] = int(round(total * POWER_PER_STAT_POINT))

        # 立绘路径留空 → 自动推导 art/species/<key>.png（存在才算）
        if not rec["portrait"]:
            guess = os.path.join(ART_SPECIES, f"{key}.png")
            if os.path.exists(guess):
                rec["portrait"] = f"res://art/species/{key}.png"

        if extra:
            rec["extra"] = extra

        records.append(rec)

    # 按图鉴号排序，图鉴号相同按 key
    records.sort(key=lambda r: (r.get("dex", 0), r.get("key", "")))
    return records


# ---------------------------------------------------------------- 资源包清单

def scan_art(records: list[dict]) -> dict:
    """扫描 art/ 下每个物种实际有哪些素材，生成清单。

    游戏侧据此决定用哪种渲染方式，**不需要**在启动时逐个 FileAccess 探测
    （探测在导出版里对 res:// 是可行的，但每只精灵探 4 个文件很浪费）。
    """
    packs: dict[str, dict] = {}
    for rec in records:
        key = rec["key"]
        info: dict[str, Any] = {"key": key}

        # 立绘：优先表里填的，其次 <key>.png
        portrait_rel = rec.get("portrait", "")
        if portrait_rel:
            ap = portrait_rel
            if ap.startswith("res://"):
                ap = os.path.join(GAME_ROOT, ap[len("res://"):].replace("/", os.sep))
            if os.path.exists(ap):
                from PIL import Image
                try:
                    with Image.open(ap) as im:
                        info["portrait"] = {
                            "path": portrait_rel,
                            "w": im.width, "h": im.height,
                            "bytes": os.path.getsize(ap),
                        }
                except Exception:
                    pass

        # 世界贴图：**跟着立绘文件名**（<立绘名>_world.png），不跟 key。
        # 一只精灵的编号和美术资源名可以不同（0001 的图叫 9001.png），
        # 从立绘路径推才找得到；找不到再退回 <key>_world.png。
        world_stems = []
        if portrait_rel:
            world_stems.append(os.path.splitext(os.path.basename(portrait_rel))[0])
        world_stems.append(key)
        wp = ""
        for stem in world_stems:
            cand = os.path.join(ART_SPECIES, f"{stem}_world.png")
            if os.path.exists(cand):
                wp = cand
                break
        if os.path.exists(wp):
            from PIL import Image
            try:
                with Image.open(wp) as im:
                    info["world"] = {"path": f"res://art/species/{os.path.basename(wp)}",
                                     "w": im.width, "h": im.height,
                                     "bytes": os.path.getsize(wp)}
            except Exception:
                pass

        packs[key] = info
    return packs


def write_json(path: str, data: Any) -> None:
    """原子写 json：先写 .tmp 再 os.replace，游戏不会读到半个文件。"""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, ensure_ascii=False, indent=1, sort_keys=False)
    os.replace(tmp, path)   # 原子替换，游戏不会读到半个文件


def has_any_art(pack: dict) -> bool:
    """这只精灵有没有任何能画出来的贴图。"""
    return bool(pack.get("world") or pack.get("portrait"))


def now_iso() -> str:
    import datetime
    return datetime.datetime.now().strftime("%Y-%m-%dT%H:%M:%S")
