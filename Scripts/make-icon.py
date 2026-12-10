#!/usr/bin/env python3
"""Turns `icon.png` into `Resources/AppIcon.icns`.

The source art is a rounded badge drawn on an opaque white background. Used
as-is it would show up in the Dock as a white square with a picture in it, so
this script does three things:

  1. crops away the flat background, leaving just the badge,
  2. replaces the background with transparency, using a squircle mask of the
     same shape macOS uses for app icons,
  3. insets the badge inside a larger transparent canvas, in the proportion
     Apple uses (824 of 1024), so the icon lines up with every other icon in
     the Dock instead of looking oversized.

Run it again after replacing icon.png:

    python3 Scripts/make-icon.py

Needs Pillow (`pip3 install pillow`) and `iconutil`, which ships with macOS.
"""

from __future__ import annotations

import math
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

try:
    from PIL import Image, ImageDraw
except ImportError:  # pragma: no cover - a tooling problem, not a code path
    sys.exit("error: Pillow is required. Install it with: pip3 install pillow")

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "icon.png"
OUTPUT = ROOT / "Resources" / "AppIcon.icns"

# Apple's icon grid: the art occupies 824 of a 1024 canvas, the rest is the
# breathing room the Dock and Finder expect to be part of the image.
CANVAS = 1024
ART = 824

# Supersampling factor for the mask. The squircle is drawn large and scaled
# down, which is what gives the edge clean antialiasing.
SUPERSAMPLE = 4

# Superellipse exponent. 4 is a plain rounded square, 8 is nearly a square;
# 5 lands on Apple's continuous-corner shape closely enough that the mask
# follows the source art's own corners.
SQUIRCLE_EXPONENT = 5.0

# How much of the badge's own edge to trim. The mask and the drawn art agree
# to within a pixel or two, and trimming that margin guarantees no pale fringe
# of the old background survives in the corners.
EDGE_TRIM = 0.012

# Icon sizes `iconutil` expects, as (pixel size, file name).
ICONSET = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]


def content_bounds(image: Image.Image) -> tuple[int, int, int, int]:
    """Bounding box of the artwork, excluding its background *and* its shadow.

    Cropping to "everything that is not the background colour" is not enough:
    the source art sits on a white sheet with a soft grey drop shadow, and a
    box drawn around the shadow leaves a pale ring around the finished icon.

    The rule used instead is colour. The sheet is white and the shadow is
    neutral grey, while the artwork is tinted, so any pixel with some
    saturation is content and anything neutral is backdrop. If that finds
    almost nothing — art that really is black and white — this falls back to
    "differs from the corner pixel", which at least crops something sensible.
    """
    rgb = image.convert("RGB")
    saturation = Image.new("L", rgb.size)
    saturation.putdata([max(r, g, b) - min(r, g, b) for r, g, b in rgb.getdata()])
    box = saturation.point(lambda value: 255 if value > 8 else 0).getbbox()

    smallest = 0.4 * min(rgb.size)
    if box is not None and (box[2] - box[0]) >= smallest and (box[3] - box[1]) >= smallest:
        return box

    background = rgb.getpixel((0, 0))
    difference = Image.new("L", rgb.size)
    difference.putdata(
        [
            max(abs(r - background[0]), abs(g - background[1]), abs(b - background[2]))
            for r, g, b in rgb.getdata()
        ]
    )
    box = difference.point(lambda value: 255 if value > 12 else 0).getbbox()
    if box is None:
        sys.exit("error: icon.png looks like a single flat colour")
    return box


def square(box: tuple[int, int, int, int]) -> tuple[int, int, int, int]:
    """Shrinks a box to a centred square.

    Shrinking, not growing: a grown box pulls in backdrop on two sides, and
    backdrop is the thing this whole script exists to remove. Giving up a few
    pixels of the artwork's edge costs nothing — the squircle mask rounds that
    edge away regardless.
    """
    left, top, right, bottom = box
    width, height = right - left, bottom - top
    side = min(width, height)
    cx, cy = left + width / 2, top + height / 2
    return (round(cx - side / 2), round(cy - side / 2),
            round(cx - side / 2) + side, round(cy - side / 2) + side)


def squircle_mask(size: int) -> Image.Image:
    """A filled squircle, antialiased, as an alpha mask."""
    big = size * SUPERSAMPLE
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)

    # |x|^n + |y|^n = 1, traced as a polygon. 1440 points is far more than the
    # supersampled edge can resolve, so the curve is smooth at every icon size.
    radius = big / 2 * (1 - EDGE_TRIM)
    centre = big / 2
    points = []
    steps = 1440
    for index in range(steps):
        theta = 2 * math.pi * index / steps
        ct, st = math.cos(theta), math.sin(theta)
        # Parametric superellipse: keeps the sign, takes the magnitude to 2/n.
        x = (abs(ct) ** (2.0 / SQUIRCLE_EXPONENT)) * (1 if ct >= 0 else -1)
        y = (abs(st) ** (2.0 / SQUIRCLE_EXPONENT)) * (1 if st >= 0 else -1)
        points.append((centre + x * radius, centre + y * radius))
    draw.polygon(points, fill=255)

    return mask.resize((size, size), Image.LANCZOS)


def build_master() -> Image.Image:
    source = Image.open(SOURCE).convert("RGBA")
    box = square(content_bounds(source))
    badge = source.crop(box).resize((ART, ART), Image.LANCZOS)
    badge.putalpha(squircle_mask(ART))

    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    offset = (CANVAS - ART) // 2
    canvas.paste(badge, (offset, offset), badge)
    return canvas


def main() -> None:
    if not SOURCE.exists():
        sys.exit(f"error: {SOURCE} not found")
    if shutil.which("iconutil") is None:
        sys.exit("error: iconutil not found (macOS only)")

    master = build_master()

    with tempfile.TemporaryDirectory() as temporary:
        iconset = Path(temporary) / "AppIcon.iconset"
        iconset.mkdir()
        for size, name in ICONSET:
            master.resize((size, size), Image.LANCZOS).save(iconset / name)

        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["iconutil", "--convert", "icns", str(iconset), "--output", str(OUTPUT)],
            check=True,
        )

    # Kept next to the .icns for a quick look at what was generated.
    preview = OUTPUT.with_name("AppIcon-1024.png")
    master.save(preview)

    print(f"==> {OUTPUT.relative_to(ROOT)}")
    print(f"==> {preview.relative_to(ROOT)}  (preview)")


if __name__ == "__main__":
    main()
