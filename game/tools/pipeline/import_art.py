#!/usr/bin/env python3
"""立绘 → 游戏素材。

## 为什么要重写

旧版把世界精灵压到 **44 像素高**再放大到 59px 显示，而且 project.godot 里
`default_texture_filter=0`（最近邻）。44px 的图放大 1.35 倍 = 每个像素变成
1.35 个屏幕像素，边缘参差、细节糊成一团 —— 这就是「金龙圣帝龟在游戏里很模糊」。

新版的做法是**反着来**：
  1. 世界精灵保留 **高分辨率**（默认 192px 高，可用 --world-h 调），不做 20 色量化；
  2. 游戏里把它**缩小**到显示尺寸，并给这个 Sprite2D 单独开
     `TEXTURE_FILTER_LINEAR_WITH_MIPMAPS`（其它像素素材仍然是最近邻，不受影响）；
  3. 缩小前先做**预乘 alpha**，否则透明区域的黑色会渗进边缘，出现一圈脏边。

这样显示尺寸完全不变（还是 59px 高），但像素是从 192px 缩下来的，细节保留得多得多，
而且以后加 4K 大图也不会糊 —— 分辨率越高只会越清晰。

## 用法

    # 单张
    python game/tools/pipeline/import_art.py --src 原图.png --key 0003

    # 批量：把原图丢进 game/art/species/_src/<key>.png，然后
    python game/tools/pipeline/import_art.py --all
"""
from __future__ import annotations

import argparse
import os
import sys
from collections import deque

from PIL import Image, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common as C

try:
    import numpy as np
except Exception:  # pragma: no cover
    np = None


# 世界贴图的目标高度（贴图像素，不是游戏里显示的高度）。
# 60px 左右的显示尺寸配 128px 贴图 = 2 倍余量，放大到 4K 也不糊；
# 再大就会和像素风地图脱节。要调就改这一处。
WORLD_H = 128


# ---------------------------------------------------------------- 去背景

def _corner_color(im: Image.Image) -> tuple[int, int, int, int]:
    """取四个角的中位色，用来判断背景色。"""
    w, h = im.size
    pts = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]
    rs, gs, bs, as_ = [], [], [], []
    for x, y in pts:
        r, g, b, a = im.getpixel((x, y))
        rs.append(r); gs.append(g); bs.append(b); as_.append(a)
    rs.sort(); gs.sort(); bs.sort(); as_.sort()
    m = len(rs) // 2
    return rs[m], gs[m], bs[m], as_[m]


def strip_background(im: Image.Image, tol: int = 60, drop_shadow: bool = True) -> Image.Image:
    """从四条边洪水填充，删掉与边缘连通的背景。

    只删「连通的」背景，所以龙身上的黑描边、深色鳞片不会被误伤
    （它们不和外框相连）。判定用「和角落背景色的距离」，比旧版的
    「三通道之和 < 46」更通用 —— 白底、蓝底、灰底都能处理。

    `drop_shadow=True` 时额外删掉**中性灰的投影**。多数立绘带一圈灰色外发光/
    投影（白底图尤其常见），它和背景色差得很远（白 255 → 灰 120），
    单靠容差抠不干净，成品会留一圈脏灰边。游戏里本来就会在脚下画椭圆影子，
    所以这种烘焙进去的投影纯属多余，直接一起抠掉。
    """
    im = im.convert("RGBA")
    w, h = im.size
    br, bg_, bb, ba = _corner_color(im)
    px = im.load()

    # 已经全透明的话就不用抠了
    if ba == 0:
        return im

    seen = bytearray(w * h)
    q = deque()

    def is_bg(x: int, y: int) -> bool:
        r, g, b, a = px[x, y]
        if a == 0:
            return True
        # 与角落背景色的欧氏距离（归一化到 0..255 的三维空间）
        dr = r - br
        dg = g - bg_
        db = b - bb
        if (dr * dr + dg * dg + db * db) <= tol * tol:
            return True
        if drop_shadow:
            # 中性灰 + 比中灰亮 → 当成投影/外发光删掉。
            # 精灵自身的黑描边（maxc 很低）不会被这条吃掉。
            mx = max(r, g, b)
            mn = min(r, g, b)
            if mx - mn <= 20 and mx >= 110:
                return True
        return False

    for x in range(w):
        for y in (0, h - 1):
            i = y * w + x
            if not seen[i] and is_bg(x, y):
                seen[i] = 1
                q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            i = y * w + x
            if not seen[i] and is_bg(x, y):
                seen[i] = 1
                q.append((x, y))

    while q:
        x, y = q.popleft()
        px[x, y] = (0, 0, 0, 0)
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < w and 0 <= ny < h:
                i = ny * w + nx
                if not seen[i] and is_bg(nx, ny):
                    seen[i] = 1
                    q.append((nx, ny))
    return im


def trim(im: Image.Image, pad: int = 3) -> Image.Image:
    bbox = im.getbbox()
    if not bbox:
        return im
    x0, y0, x1, y1 = bbox
    return im.crop((max(0, x0 - pad), max(0, y0 - pad),
                    min(im.width, x1 + pad), min(im.height, y1 + pad)))


# ---------------------------------------------------------------- 缩放

def resize_premultiplied(im: Image.Image, size: tuple[int, int]) -> Image.Image:
    """预乘 alpha 后缩放，再还原。

    直接用 LANCZOS 缩 RGBA 会有一个经典问题：透明像素的 RGB 是 (0,0,0)，
    参与加权后把边缘拉黑，成品带一圈脏边（浅色精灵上特别明显）。
    预乘之后透明像素对颜色的贡献是 0，边缘就干净了。
    """
    w, h = size
    if np is None:
        # 没有 numpy 就退回普通缩放（质量略差但不报错）
        return im.resize((w, h), Image.LANCZOS)

    a = np.asarray(im, dtype=np.float32) / 255.0
    rgb, alpha = a[..., :3], a[..., 3:4]
    pre = np.concatenate([rgb * alpha, alpha], axis=2)
    small = np.asarray(
        Image.fromarray((pre * 255.0 + 0.5).clip(0, 255).astype(np.uint8))
        .resize((w, h), Image.LANCZOS),
        dtype=np.float32) / 255.0
    srgb, sa = small[..., :3], small[..., 3:4]
    out = np.concatenate([np.divide(srgb, np.maximum(sa, 1e-6)), sa], axis=2)
    return Image.fromarray((out * 255.0 + 0.5).clip(0, 255).astype(np.uint8))


def make_portrait(im: Image.Image, max_side: int = 512) -> Image.Image:
    out = im.copy()
    out.thumbnail((max_side, max_side), Image.LANCZOS)
    return out


def make_world_sprite(im: Image.Image, world_h: int = WORLD_H,
                      sharpen: bool = True, quantize: int = 0) -> Image.Image:
    """立绘 → 世界内用的精灵。

    world_h 是**贴图**高度，不是显示高度 —— 游戏里会把它缩到显示尺寸。
    给得越大越清晰，但**不能无限大**：地图瓦片是像素风，精灵贴图太精细会
    显得像贴纸贴错了地方。128 对 60px 显示有 2 倍余量，且和像素地图气质一致。
    要改就在 WORLD_H 一处改。
    """
    src = im
    scale = world_h / float(src.height)
    w = max(1, int(round(src.width * scale)))
    out = resize_premultiplied(src, (w, world_h))

    if quantize and quantize > 1:
        # 想要复古像素风才开；默认关掉，因为限色会把渐变压成色块，反而更糊
        alpha = out.getchannel("A")
        q = out.convert("RGB").quantize(colors=quantize, method=Image.MEDIANCUT, dither=Image.NONE)
        out = q.convert("RGBA")
        out.putalpha(alpha.point(lambda v: 255 if v >= 110 else 0))

    if sharpen:
        # 轻微锐化，抵消缩放带来的软化。半径小一点，别出白边。
        out = out.filter(ImageFilter.UnsharpMask(radius=1.2, percent=55, threshold=2))
    return out


# ---------------------------------------------------------------- 主流程

def find_source(key: str) -> str | None:
    """找一个物种的原图：新约定 _src/<key>.png，兼容旧的 _src_<key>.png。"""
    for cand in (
        os.path.join(C.ART_SPECIES, "_src", f"{key}.png"),
        os.path.join(C.ART_SPECIES, f"_src_{key}.png"),
    ):
        if os.path.exists(cand):
            return cand
    return None


def process(src_path: str, key: str, world_h: int = WORLD_H, tol: int = 60,
            no_bg: bool = False, quantize: int = 0, verbose: bool = True,
            drop_shadow: bool = True) -> dict:
    im = Image.open(src_path).convert("RGBA")
    if not no_bg:
        im = strip_background(im, tol, drop_shadow)
    im = trim(im)

    os.makedirs(C.ART_SPECIES, exist_ok=True)

    portrait = make_portrait(im, 512)
    p_path = os.path.join(C.ART_SPECIES, f"{key}.png")
    portrait.save(p_path, optimize=True)

    world = make_world_sprite(im, world_h, quantize=quantize)
    w_path = os.path.join(C.ART_SPECIES, f"{key}_world.png")
    world.save(w_path, optimize=True)

    if verbose:
        print(f"  {key}: 立绘 {portrait.width}x{portrait.height}  →  {p_path}")
        print(f"  {key}: 贴图 {world.width}x{world.height}  →  {w_path}")
    return {"key": key, "portrait": portrait.size, "world": world.size}


def main() -> int:
    ap = argparse.ArgumentParser(description="立绘 → 游戏素材（高分辨率版）")
    ap.add_argument("--src", help="原图路径")
    ap.add_argument("--key", help="物种编号，如 0003")
    ap.add_argument("--all", action="store_true", help="批量处理 art/species/_src/ 下的所有图")
    ap.add_argument("--world-h", type=int, default=WORLD_H,
                    help=f"世界贴图高度（默认 {WORLD_H}，越大越清晰但会和像素地图不搭）")
    ap.add_argument("--tol", type=int, default=60, help="背景色容差（0~441，越大删得越狠）")
    ap.add_argument("--no-bg", action="store_true", help="原图已经是透明底，跳过抠图")
    ap.add_argument("--keep-shadow", action="store_true", help="保留原图烘焙的灰色投影（默认会抠掉）")
    ap.add_argument("--quantize", type=int, default=0, help="限色数量，0=不限色（默认）")
    a = ap.parse_args()

    if a.all:
        src_dir = os.path.join(C.ART_SPECIES, "_src")
        keys: list[tuple[str, str]] = []
        if os.path.isdir(src_dir):
            for fn in sorted(os.listdir(src_dir)):
                if fn.lower().endswith(".png"):
                    keys.append((fn[:-4], os.path.join(src_dir, fn)))
        if not keys:
            print(f"❌ 没找到原图。请把图放到：{src_dir}\\<编号>.png")
            return 1
        print(f"批量处理 {len(keys)} 张：")
        for k, p in keys:
            process(p, k, a.world_h, a.tol, a.no_bg, a.quantize,
                    drop_shadow=not a.keep_shadow)
        print(f"✅ 完成。记得跑一次 export_data.py 刷新资源清单。")
        return 0

    if not a.src or not a.key:
        ap.print_help()
        return 1
    if not os.path.exists(a.src):
        print(f"❌ 找不到原图：{a.src}")
        return 1
    process(a.src, a.key, a.world_h, a.tol, a.no_bg, a.quantize,
            drop_shadow=not a.keep_shadow)
    print("✅ 完成。记得跑一次 export_data.py 刷新资源清单。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
