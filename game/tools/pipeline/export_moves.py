#!/usr/bin/env python3
"""外部数据参考/{moves_base,moves_realtime}.json → game/data/moves.json

为什么要合并：`manifest.json` 明说两份表「勿混用」，但两份单独都不够用 ——
base 有 `power`/`class` 没有时间轴，realtime 有 `cd`/`range` 没有数值。
实时战两样都要，所以在这里按 `id` 拼成一条，**各自只取自己擅长的字段**。

同时把官方的 18 属性压到我们的五行（金木水火土）：
营地题材只有五行克制，18 属性那套克制表既没人手做、也没有对应 UI。

用法：
    python game/tools/pipeline/export_moves.py
    python game/tools/pipeline/export_moves.py --check
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime

# Windows 控制台默认 GBK，直接 print 中文/emoji 会 UnicodeEncodeError。
# 统一改成 UTF-8，失败就算了（重定向到文件时不需要）。
try:
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
except Exception:
    pass

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
SRC = os.path.join(ROOT, "外部数据参考")
OUT = os.path.abspath(os.path.join(HERE, "..", "..", "data", "moves.json"))

# 官方 18 属性 → 我们的五行。
#
# 归属原则：按「这招打出去是什么感觉」分，不按官方克制表分。
#   - 一般/钢/飞行/格斗 → 金：物理、锐器、硬碰硬
#   - 草/虫/毒         → 木：生长、寄生、腐蚀
#   - 水/冰            → 水：流体、低温
#   - 火/电/龙         → 火：高温、爆发、稀有能量
#   - 地面/岩石/恶/幽灵/超能力/妖精 → 土：大地、阴暗、精神、异常
#
# 这张表必须覆盖 moves_base.json 里出现的全部 18 种 type，
# 少一个就会在下面 raise，避免静默丢招式。
TYPE_TO_ELEMENT = {
    "一般": "金", "钢": "金", "飞行": "金", "格斗": "金",
    "草": "木", "虫": "木", "毒": "木",
    "水": "水", "冰": "水",
    "火": "火", "电": "火", "龙": "火",
    "地面": "土", "岩石": "土", "恶": "土", "幽灵": "土", "超能力": "土", "妖精": "土",
}

SCHEMA_VERSION = 1


def load(name: str):
    path = os.path.join(SRC, name)
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def build() -> dict:
    base = {m["id"]: m for m in load("moves_base.json")}
    real = {m["id"]: m for m in load("moves_realtime.json")}

    unknown_types = sorted({m.get("type") for m in base.values() if m.get("type") not in TYPE_TO_ELEMENT})
    if unknown_types:
        raise SystemExit(f"❌ 有未映射的属性：{unknown_types}（请在 TYPE_TO_ELEMENT 里补上）")

    # 只要同 id 两边都在的。少一边的招式在实时战里没法用（缺时间轴或缺伤害），
    # 直接丢掉比在战斗里读到 null 好。
    both = sorted(set(base) & set(real))
    only_base = sorted(set(base) - set(real))
    only_real = sorted(set(real) - set(base))

    moves = []
    skipped_utility = 0
    for mid in both:
        b, r = base[mid], real[mid]
        power = b.get("power")
        if power is None:
            # 变化招式（power 为 null）在实时战里没有意义：
            # 我们不做异常状态/增益链，放进来只会变成「打出去什么也没发生」。
            skipped_utility += 1
            continue
        moves.append({
            "id": mid,
            "name": b.get("name") or mid,
            "element": TYPE_TO_ELEMENT[b["type"]],
            "type": b["type"],          # 保留官方属性，图鉴/调试要看
            "class": b.get("class") or "物理",
            "power": int(power),
            "cd": round(float(r.get("cd", 2.0)), 2),
            "range": round(float(r.get("range", 1.5)), 2),
        })

    moves.sort(key=lambda m: (m["element"], m["power"], m["id"]))
    return {
        "schema": SCHEMA_VERSION,
        "source": "外部数据参考/moves_base.json + moves_realtime.json",
        "generated": datetime.now().isoformat(timespec="seconds"),
        "count": len(moves),
        "skipped_utility": skipped_utility,
        "only_base": len(only_base),
        "only_realtime": len(only_real),
        "moves": moves,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="合并两张招式表并压成五行")
    ap.add_argument("--check", action="store_true", help="只校验不写文件")
    a = ap.parse_args()

    payload = build()
    by_el: dict[str, int] = {}
    for m in payload["moves"]:
        by_el[m["element"]] = by_el.get(m["element"], 0) + 1

    print(f"招式 {payload['count']} 条（丢掉变化招式 {payload['skipped_utility']} 条）")
    print(f"  五行分布：{by_el}")
    print(f"  只在一张表里出现的：base {payload['only_base']} / realtime {payload['only_realtime']}")

    if a.check:
        print("（--check：未写入文件）")
        return 0

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
    print(f"✅ 写入 {OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
