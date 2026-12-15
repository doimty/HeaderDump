#!/usr/bin/env python3
"""Generate HeaderDump's opaque gradient icons with a hand-drawn brace glyph.
Run with Pillow installed: python3 impl/app/icon/make_icon.py
The 1024px RGB master and every downsampled size are checked in; no font dependency.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter
import math

ROOT = Path(__file__).resolve().parents[1] / "Resources"
BRAND = (0x2C, 0x49, 0xAE)
END = (0x08, 0x7A, 0x8A)


def contrast(a, b):
    def lum(rgb):
        values = [v / 255 for v in rgb]
        linear = [v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4 for v in values]
        return sum(x * y for x, y in zip(linear, (.2126, .7152, .0722)))
    x, y = sorted((lum(a), lum(b)))
    return (y + .05) / (x + .05)


def bezier(p0, p1, p2, p3, steps=60):
    return [tuple((1-t)**3*p0[j] + 3*(1-t)**2*t*p1[j] + 3*(1-t)*t*t*p2[j] + t**3*p3[j] for j in (0, 1))
            for t in (i/steps for i in range(steps + 1))]


def make():
    scale = 2
    n = 1024 * scale
    image = Image.new("RGB", (n, n))
    pixels = image.load()
    for y in range(n):
        for x in range(n):
            t = min(1, max(0, (x / n * .45 + y / n * .55)))
            glow = max(0, 1 - math.hypot(x/n - .18, y/n - .12) * 1.6) * 13
            pixels[x, y] = tuple(round(a + (b-a)*t + glow) for a, b in zip(BRAND, END))
    glyph = Image.new("RGBA", (n, n))
    draw = ImageDraw.Draw(glyph)
    # Smooth, proportionally spaced braces, drawn as curves rather than font glyphs.
    segments = [((414, 280), (324, 280), (326, 339), (326, 394)),
                ((326, 394), (326, 465), (307, 493), (264, 512)),
                ((264, 512), (307, 531), (326, 559), (326, 630)),
                ((326, 630), (326, 685), (324, 744), (414, 744))]
    for flip in (False, True):
        points = []
        for segment in segments:
            points += bezier(*segment)
        points = [((1024-x if flip else x)*scale, y*scale) for x, y in points]
        draw.line(points, fill=(255, 255, 255, 255), width=51*scale, joint="curve")
        for x, y in (points[0], points[-1]):
            r = 25.5*scale
            draw.ellipse((x-r, y-r, x+r, y+r), fill="white")
    shadow = Image.new("RGBA", (n, n))
    shadow.alpha_composite(glyph.filter(ImageFilter.GaussianBlur(18*scale)), (0, 8*scale))
    image = Image.alpha_composite(image.convert("RGBA"), shadow)
    image = Image.alpha_composite(image, glyph).convert("RGB")
    ROOT.mkdir(parents=True, exist_ok=True)
    for name, size in [("AppIcon60x60@2x.png", 120), ("AppIcon60x60@3x.png", 180),
                       ("AppIcon1024.png", 1024), ("AppIcon76x76@2x.png", 152),
                       ("AppIcon83.5x83.5@2x.png", 167), ("AppIcon76x76.png", 76)]:
        image.resize((size, size), Image.Resampling.LANCZOS).save(ROOT / name, optimize=True)
    assert contrast(BRAND, (255, 255, 255)) >= 4.5
    assert contrast((0xB7, 0xC8, 0xFF), (0x15, 0x1F, 0x43)) >= 4.5
    print(f"Generated icons; brand / white contrast {contrast(BRAND, (255, 255, 255)):.2f}:1")


if __name__ == "__main__":
    make()
