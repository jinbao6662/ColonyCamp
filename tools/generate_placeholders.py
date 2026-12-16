#!/usr/bin/env python3
"""Create neutral, original five-element placeholder markers (not species art)."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / 'game/art/placeholders'
PALETTES = {
    'metal': ('#d9af49', '#ffe5a3'), 'wood': ('#67a86a', '#d7f1b4'),
    'water': ('#4f99c7', '#c2eeff'), 'fire': ('#d66a4c', '#ffd2a2'),
    'earth': ('#a37d54', '#f5d7a6'), 'neutral': ('#8b829c', '#e4d8f4'),
}


def make_marker(name: str) -> Image.Image:
    # Draw at 3x resolution; downsample for smooth transparent edges.
    base, light = PALETTES[name]
    img = Image.new('RGBA', (384, 384))
    d = ImageDraw.Draw(img)
    def poly(points, fill):
        d.polygon([(int(x * 3), int(y * 3)) for x, y in points], fill=fill)
    def ellipse(box, fill):
        d.ellipse(tuple(int(x * 3) for x in box), fill=fill)
    poly([(64, 3), (111, 25), (123, 70), (102, 111), (64, 125), (26, 111), (5, 70), (17, 25)], '#243037')
    poly([(64, 10), (106, 30), (116, 69), (96, 105), (64, 117), (32, 105), (12, 69), (22, 30)], base)
    poly([(64, 10), (106, 30), (116, 69), (64, 89), (12, 69), (22, 30)], light)
    # Central dark medallion, light elemental pictogram, bottom small placeholder stripe.
    ellipse((31, 24, 97, 92), '#243037')
    if name == 'metal':
        poly([(64, 31), (85, 56), (64, 84), (43, 56)], light)
        poly([(64, 31), (85, 56), (64, 56)], base)
    elif name == 'wood':
        poly([(84, 36), (82, 60), (67, 77), (46, 77), (45, 60), (58, 44)], light)
        poly([(42, 83), (74, 50), (68, 64), (48, 84)], base)
    elif name == 'water':
        poly([(64, 32), (83, 58), (84, 69), (75, 80), (53, 80), (44, 69), (45, 58)], light)
        ellipse((51, 56, 60, 68), base)
    elif name == 'fire':
        poly([(66, 30), (76, 52), (86, 46), (88, 67), (79, 80), (64, 86), (48, 80), (40, 66), (48, 50), (54, 60)], light)
        poly([(65, 56), (75, 72), (64, 81), (55, 72)], base)
    elif name == 'earth':
        poly([(41, 78), (55, 44), (65, 59), (74, 37), (89, 78)], light)
    else:
        poly([(64, 34), (88, 58), (64, 82), (40, 58)], light)
        ellipse((58, 52, 70, 64), base)
    poly([(51, 101), (77, 101), (74, 108), (54, 108)], '#243037')
    return img.resize((128, 128), Image.Resampling.LANCZOS)


def main():
    DEST.mkdir(parents=True, exist_ok=True)
    for name in PALETTES:
        make_marker(name).save(DEST / f'{name}.png', optimize=True)
    print(f'Generated {len(PALETTES)} placeholder PNGs in {DEST}')

if __name__ == '__main__':
    main()
