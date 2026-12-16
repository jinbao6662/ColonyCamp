#!/usr/bin/env python3
"""xlsx → data/species.json + data/species_manifest.json

用法：
    python game/tools/pipeline/export_data.py            # 导出
    python game/tools/pipeline/export_data.py --check     # 只校验，不写文件
    python game/tools/pipeline/export_data.py --quiet     # 少打印

退出码：0 成功（可能有警告），1 有致命错误（游戏会退回旧数据）。
"""
from __future__ import annotations

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import common as C


def export(check_only: bool = False, verbose: bool = True) -> int:
    report = C.Report()
    print(f"读取：{C.XLSX_PATH}")
    try:
        raw_rows, unknown_cols = C.read_sheet(C.XLSX_PATH, report)
    except Exception as e:
        print(f"❌ 读表失败：{e}")
        return 1

    print(f"  找到 {len(raw_rows)} 行数据")
    if unknown_cols:
        print(f"  ℹ️  未识别的列（会原样保留到 extra，不影响使用）：{', '.join(unknown_cols)}")

    records = C.build_records(raw_rows, report)
    print(f"  有效物种 {len(records)} 条")

    packs = C.scan_art(records)
    with_portrait = sum(1 for p in packs.values() if p.get("portrait"))
    with_world = sum(1 for p in packs.values() if p.get("world"))
    print(f"  素材：立绘 {with_portrait} / 世界贴图 {with_world}")

    report.print(verbose=verbose)

    # 警告里最要紧的一类：表里有、但一张图都没有的物种（游戏里会画成色块）
    missing_art = [r["key"] for r in records if not C.has_any_art(packs.get(r["key"], {}))]
    if missing_art:
        print(f"  ⚠️  这些物种还没有任何贴图（游戏里会画占位色块）：{', '.join(missing_art[:12])}"
              + (" …" if len(missing_art) > 12 else ""))

    if check_only:
        print("（--check：未写入文件）")
        return 1 if report.errors else 0

    if not records:
        print("❌ 一条有效数据都没有，拒绝覆盖现有数据文件。请检查表格。")
        return 1

    payload = {
        "schema": C.SCHEMA_VERSION,
        "source": "物种导入表.xlsx",
        "generated": C.now_iso(),
        "count": len(records),
        "species": records,
    }
    C.write_json(C.SPECIES_JSON, payload)

    manifest = {
        "schema": C.SCHEMA_VERSION,
        "generated": payload["generated"],
        "source_mtime": int(os.path.getmtime(C.XLSX_PATH)),
        "count": len(records),
        "packs": packs,
        "report": report.to_dict(),
    }
    C.write_json(C.MANIFEST_JSON, manifest)

    print(f"✅ 写入 {C.SPECIES_JSON}")
    print(f"✅ 写入 {C.MANIFEST_JSON}")
    return 1 if report.errors else 0


def main() -> int:
    ap = argparse.ArgumentParser(description="把 物种导入表.xlsx 导出成游戏用的 json")
    ap.add_argument("--check", action="store_true", help="只校验不写文件")
    ap.add_argument("--quiet", action="store_true", help="只打印摘要")
    a = ap.parse_args()
    return export(check_only=a.check, verbose=not a.quiet)


if __name__ == "__main__":
    raise SystemExit(main())
