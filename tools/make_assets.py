#!/usr/bin/env python3
"""Generuje Assets.xcassets: ikonę aplikacji (1024×1024), logo ekranu startowego i kolory motywu."""
import json, math, os
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.join(os.path.dirname(__file__), "..", "App", "Resources", "Assets.xcassets")
NAVY, NAVY2, GOLD, GRAPHITE = (11, 27, 51), (20, 44, 82), (201, 162, 39), (43, 47, 54)

def write_json(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    json.dump(obj, open(path, "w"), indent=2)

def draw_mark(img, size, with_bg=True):
    d = ImageDraw.Draw(img)
    s = size
    if with_bg:  # gradient granatowy
        for y in range(s):
            t = y / s
            c = tuple(int(NAVY[i] * (1 - t) + NAVY2[i] * t) for i in range(3))
            d.line([(0, y), (s, y)], fill=c)
    # siatka terminalowa
    for i in range(1, 8):
        x = int(s * i / 8)
        d.line([(x, int(s * .18)), (x, int(s * .82))], fill=(255, 255, 255, 18) if not with_bg else (40, 62, 98), width=max(1, s // 512))
    # słupki rozkładu (styl wykresu analitycznego, nie automatu)
    bars = [0.30, 0.42, 0.36, 0.55, 0.48, 0.62, 0.50]
    bw = s * 0.064
    for i, h in enumerate(bars):
        x0 = s * 0.215 + i * bw * 1.38
        d.rounded_rectangle([x0, s * 0.76 - s * h * 0.70, x0 + bw, s * 0.76], radius=bw * 0.25, fill=(230, 236, 245) if i != 5 else GOLD)
    # krzywa i punkty
    pts = [(s * (0.20 + i * 0.086), s * (0.62 - 0.22 * math.sin(i / 6 * math.pi) - 0.05 * i / 7)) for i in range(8)]
    d.line(pts, fill=GOLD, width=max(3, s // 64), joint="curve")
    for p in pts[::2]:
        r = s * 0.022
        d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=GOLD)
    # pierścień
    m = s * 0.07
    d.ellipse([m, m, s - m, s - m], outline=GOLD, width=max(3, s // 80))

icon = Image.new("RGB", (1024, 1024))
draw_mark(icon, 1024)
icon_dir = os.path.join(ROOT, "AppIcon.appiconset")
os.makedirs(icon_dir, exist_ok=True)
icon.save(os.path.join(icon_dir, "AppIcon-1024.png"))
write_json(os.path.join(icon_dir, "Contents.json"), {
    "images": [{"filename": "AppIcon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
    "info": {"author": "xcode", "version": 1}})

logo = Image.new("RGBA", (600, 600), (0, 0, 0, 0))
draw_mark(logo, 600, with_bg=False)
logo_dir = os.path.join(ROOT, "LaunchLogo.imageset")
os.makedirs(logo_dir, exist_ok=True)
logo.save(os.path.join(logo_dir, "LaunchLogo.png"))
write_json(os.path.join(logo_dir, "Contents.json"), {
    "images": [{"filename": "LaunchLogo.png", "idiom": "universal", "scale": "1x"}], "info": {"author": "xcode", "version": 1}})

def color(name, light, dark):
    def comp(c):
        return {"color-space": "srgb", "components": {"red": f"{c[0]/255:.3f}", "green": f"{c[1]/255:.3f}", "blue": f"{c[2]/255:.3f}", "alpha": "1.000"}}
    write_json(os.path.join(ROOT, f"{name}.colorset", "Contents.json"), {
        "colors": [{"idiom": "universal", "color": comp(light)},
                   {"idiom": "universal", "appearances": [{"appearance": "luminosity", "value": "dark"}], "color": comp(dark)}],
        "info": {"author": "xcode", "version": 1}})

color("Navy", NAVY, (36, 64, 112))
color("Graphite", GRAPHITE, (120, 126, 136))
color("Gold", (176, 138, 20), GOLD)
color("CardBackground", (244, 246, 250), (24, 28, 36))
color("LaunchBackground", NAVY, NAVY)
color("AccentColor", (176, 138, 20), GOLD)
write_json(os.path.join(ROOT, "Contents.json"), {"info": {"author": "xcode", "version": 1}})
print("assets OK")
