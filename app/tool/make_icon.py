"""Draws the app icon: gradient rounded square, white 译 and a small voice wave.
Writes assets/icon/icon.png (full) and icon_fg.png (Android adaptive foreground)."""
import os, sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

S = 1024
out = os.path.join(os.path.dirname(__file__), "..", "assets", "icon")
os.makedirs(out, exist_ok=True)
font_path = next(p for p in [r"C:\Windows\Fonts\msyhbd.ttc", r"C:\Windows\Fonts\msyh.ttc",
                             "/System/Library/Fonts/PingFang.ttc"] if os.path.exists(p))


def gradient(size):
    a, b = (0x4F, 0x7C, 0xFF), (0x22, 0xC3, 0xA6)
    g = Image.new("RGB", (size, size))
    px = g.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            px[x, y] = tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))
    return g


def glyph_layer(size, scale):
    """White 译 + wave bars, centred, `scale` = fraction of the canvas used."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    fs = int(size * 0.50 * scale)
    f = ImageFont.truetype(font_path, fs)
    bbox = d.textbbox((0, 0), "译", font=f)
    w, h = bbox[2] - bbox[0], bbox[3] - bbox[1]
    cx, cy = size / 2, size / 2 - size * 0.06 * scale
    d.text((cx - w / 2 - bbox[0], cy - h / 2 - bbox[1]), "译", font=f, fill=(255, 255, 255, 255))
    # voice wave under the glyph
    bars = [0.35, 0.7, 1.0, 0.55, 0.85, 0.45, 0.3]
    bw, gap = size * 0.028 * scale, size * 0.022 * scale
    total = len(bars) * bw + (len(bars) - 1) * gap
    x0, base = cx - total / 2, cy + h / 2 + size * 0.15 * scale
    for i, k in enumerate(bars):
        bh = size * 0.11 * scale * k
        x = x0 + i * (bw + gap)
        d.rounded_rectangle([x, base - bh / 2, x + bw, base + bh / 2], radius=bw / 2,
                            fill=(255, 255, 255, 235))
    return layer


# Full icon (iOS / macOS / Windows / legacy Android)
bg = gradient(S).convert("RGBA")
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=int(S * 0.225), fill=255)
shadow = glyph_layer(S, 1.0).split()[3].filter(ImageFilter.GaussianBlur(14))
tint = Image.new("RGBA", (S, S), (10, 30, 80, 0)); tint.putalpha(shadow.point(lambda v: int(v * 0.35)))
icon = Image.alpha_composite(bg, tint)
icon = Image.alpha_composite(icon, glyph_layer(S, 1.0))
full = Image.new("RGBA", (S, S), (0, 0, 0, 0)); full.paste(icon, (0, 0), mask)
full.save(os.path.join(out, "icon.png"))
# Square, no transparency (iOS App Store rejects alpha)
icon.convert("RGB").save(os.path.join(out, "icon_square.png"))
# Adaptive foreground: content inside the 66% safe zone
glyph_layer(S, 0.72).save(os.path.join(out, "icon_fg.png"))
print("icons written to", os.path.abspath(out))
