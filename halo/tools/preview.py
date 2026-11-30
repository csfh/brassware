#!/usr/bin/env python3
"""Renders a contact sheet of Halo's look from the real textures: preview.png next to this file.
Arcs approximate the game's Cooldown swipe (clockwise from 12 o'clock); the game's own rendering is the truth."""
import os, math
import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
MEDIA = os.path.join(HERE, "..", "Halo", "Media")
SC = 3                                   # screen pixels per UI unit in this sheet
INNER, GLOW = 44 * SC, 70 * SC
GAP = 1.5
EDGES = {"thin": (54, 58), "medium": (51, 58), "thick": (47, 58)}   # px radii of the ring textures (as Halo/Core.lua)
GCD = lambda t: round(2 * (INNER / 2 * EDGES[t][0] / 64 - GAP * SC) * 64 / 62)
OUTER = round(2 * (INNER / 2 * 58 / 64 + GAP * SC) * 128 / 115)
COLORS = dict(none=(.92,.92,.92), hostile=(1,.22,.18), neutral=(1,.84,.2), friendly=(.3,.95,.42), dead=(.5,.5,.5), object=(.35,.85,1))
CAST, CHANNEL, FAIL, RED = (1,.82,.3), (.4,.8,1), (1,.22,.18), (1,.1,.08)

def tex(name, size):
    return Image.open(os.path.join(MEDIA, name)).convert("RGBA").resize((size, size), Image.LANCZOS)

def tint(img, rgb, alpha=1.0):
    a = np.array(img, dtype=np.float32)
    a[..., :3] = a[..., :3] * np.array(rgb); a[..., 3] *= alpha
    return Image.fromarray(a.clip(0, 255).astype(np.uint8), "RGBA")

def arc(img, frac):
    """Keep the clockwise-from-12 `frac` of the image."""
    size = img.size[0]; c = (size - 1) / 2
    y, x = np.mgrid[0:size, 0:size]
    ang = (np.arctan2(x - c, -(y - c)) % (2 * math.pi)) / (2 * math.pi)
    a = np.array(img); a[..., 3] = (a[..., 3] * (ang <= frac)).astype(np.uint8)
    return Image.fromarray(a, "RGBA")

def bg(kind, w, h):
    yy, xx = np.mgrid[0:h, 0:w]
    if kind == "dark":    v = 28 + 14*np.sin(xx/37.0)*np.cos(yy/29.0)
    elif kind == "grass": v = 90 + 30*np.sin(xx/11.0)*np.cos(yy/13.0)
    else:                 v = 215 + 25*np.sin(xx/23.0)
    k = (0.8, 1.0, 0.7) if kind == "grass" else (1, 1, 1)
    return Image.fromarray(np.stack([v*k[0], v*k[1], v*k[2]], -1).clip(0, 255).astype(np.uint8), "RGB").convert("RGBA")

def put(layer, img, cx, cy):
    layer.alpha_composite(img, (cx - img.size[0]//2, cy - img.size[1]//2))

def halo(base, cx, cy, rgb, thickness="medium", dashed=False, scale=1.0, alpha=0.9, cast=None, gcd=None, glow=0.0, ripple=None):
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    if glow:
        put(layer, tint(tex("glow.tga", GLOW), RED, glow), cx, cy)
    if ripple:                                   # a ripple: 0..1 of its way out
        s = int(INNER * (1 + 0.5 * ripple)); put(layer, tint(tex("ring_thin.tga", s), rgb, 0.8 * (1 - ripple)), cx, cy)
    if cast:
        frac, ccol = cast
        t = tex("cast.tga", round(OUTER * scale))
        put(layer, tint(t, ccol, 0.18), cx, cy)
        put(layer, arc(tint(t, ccol), frac), cx, cy)
    s = int(INNER * scale)
    inner = Image.new("RGBA", base.size, (0, 0, 0, 0))
    put(inner, tex("shadow.tga", s), cx, cy)
    put(inner, tint(tex(f"{'dash' if dashed else 'ring'}_{thickness}.tga", s), rgb, alpha), cx, cy)
    if gcd is not None:
        put(inner, arc(tint(tex("gcd.tga", round(GCD(thickness) * scale)), (1, 1, 1), 0.8), gcd), cx, cy)
    layer.alpha_composite(inner)
    base.alpha_composite(layer)

font = ImageFont.load_default()
CW, CH = 230, 215
states = ["none", "hostile", "neutral", "friendly", "dead", "object"]
rows = [
    ("dark",   [(f"{s} on dark", dict(rgb=COLORS[s])) for s in states[:5]]),
    ("grass",  [(f"{s} on grass", dict(rgb=COLORS[s])) for s in states[1:6]]),
    ("bright", [(f"{s} on bright", dict(rgb=COLORS[s])) for s in ("none", "hostile", "friendly", "object", "dead")]),
    ("dark",   [("thin", dict(rgb=COLORS["none"], thickness="thin")), ("medium", dict(rgb=COLORS["none"])),
                ("thick", dict(rgb=COLORS["none"], thickness="thick")),
                ("dashes: out of range", dict(rgb=COLORS["hostile"], dashed=True)),
                ("dashes, thick", dict(rgb=COLORS["hostile"], dashed=True, thickness="thick"))]),
    ("grass",  [("GCD arc 35%", dict(rgb=COLORS["hostile"], gcd=0.35)), ("GCD arc 80%", dict(rgb=COLORS["friendly"], gcd=0.8)),
                ("cast 60% + GCD", dict(rgb=COLORS["hostile"], cast=(0.6, CAST), gcd=0.4)),
                ("channel draining", dict(rgb=COLORS["none"], cast=(0.3, CHANNEL))),
                ("interrupted flash", dict(rgb=COLORS["none"], cast=(1.0, FAIL)))]),
    ("dark",   [("low health: weak", dict(rgb=COLORS["none"], glow=0.4)), ("low health: strong", dict(rgb=COLORS["none"], glow=1.0)),
                ("ripple, still pointer", dict(rgb=COLORS["friendly"], ripple=0.45)),
                ("combat pulse high", dict(rgb=COLORS["hostile"], scale=1.1)),
                ("everything at once", dict(rgb=COLORS["hostile"], dashed=True, scale=1.08, cast=(0.55, CAST), gcd=0.5, glow=0.8))]),
]
sheet = Image.new("RGBA", (CW * 5, CH * len(rows)), (0, 0, 0, 255))
d = ImageDraw.Draw(sheet)
for r, (bgk, cells) in enumerate(rows):
    for c, (label, kw) in enumerate(cells):
        cell = bg(bgk, CW, CH)
        halo(cell, CW//2, CH//2, **kw)
        sheet.paste(cell, (c * CW, r * CH))
        d.text((c * CW + 6, r * CH + 5), label, fill=(0, 0, 0, 255) if bgk == "bright" else (255, 255, 255, 255), font=font)
sheet.convert("RGB").save(os.path.join(HERE, "preview.png"))
print("wrote preview.png")
