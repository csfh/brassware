#!/usr/bin/env python3
"""Draws Halo's textures into ../Halo/Media (32-bit TGA, power-of-two, white so the game can tint them).

  ring_<thin|medium|thick>.tga   inner ring, 128px: the pointer ring itself
  dash_<thin|medium|thick>.tga   the same ring broken into dashes: the target is out of range
  shadow.tga   soft dark halo under the ring so it reads on bright ground
  glow.tga     soft wide ring, tinted red in the game: low health
  gcd.tga      thin ring inside the pointer ring: swipe mask of the global cooldown Cooldown, 128px
  cast.tga     outer ring, 256px: the cast track, and the swipe mask of the cast Cooldown

The radii drawn here (THICKNESS, gcd, cast) are repeated in Halo/Core.lua (RING_EDGES, GCD_EDGES, CAST_EDGES): the
rings are sized from them so they sit a fixed gap apart. Change one, change the other.

Edges are anti-aliased from the distance to the circle, so no supersampling is needed.
Run:  python3 make_rings.py
"""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Halo", "Media")


def dist(size):
    c = (size - 1) / 2
    y, x = np.mgrid[0:size, 0:size]
    return np.hypot(x - c, y - c)


def band(d, r_in, r_out):
    """Coverage of the ring between r_in and r_out, one pixel of anti-aliasing on each edge."""
    return np.clip(r_out - d + 0.5, 0, 1) * np.clip(d - r_in + 0.5, 0, 1)


def save(name, rgb, alpha):
    h, w = alpha.shape
    img = np.zeros((h, w, 4), np.uint8)
    img[..., :3] = rgb
    img[..., 3] = np.round(np.clip(alpha, 0, 1) * 255)
    Image.fromarray(img, "RGBA").save(os.path.join(OUT, name), compression=None)


def dashes(d, r_in, r_out, count=14, on=0.58):
    """The ring broken into `count` dashes; `on` is the lit share of each period."""
    c = (d.shape[0] - 1) / 2
    y, x = np.mgrid[0:d.shape[0], 0:d.shape[1]]
    phase = (np.arctan2(y - c, x - c) / (2 * np.pi) * count) % 1.0
    period = 2 * np.pi * (r_in + r_out) / 2 / count
    along = np.clip(period * on / 2 - np.abs(phase - 0.5) * period + 0.5, 0, 1)
    return band(d, r_in, r_out) * along


os.makedirs(OUT, exist_ok=True)

d = dist(128)
THICKNESS = {"thin": (54, 58), "medium": (51, 58), "thick": (47, 58)}
for name, (r_in, r_out) in THICKNESS.items():
    save(f"ring_{name}.tga", 255, band(d, r_in, r_out))
    save(f"dash_{name}.tga", 255, dashes(d, r_in, r_out))

shadow = 0.65 * np.exp(-(((d - 54.5) / 6.5) ** 2)) * np.clip((63 - d) / 4, 0, 1)
save("shadow.tga", 0, shadow)
save("glow.tga", 255, 0.9 * np.exp(-(((d - 42) / 7) ** 2)) * np.clip((63 - d) / 6, 0, 1))
save("gcd.tga", 255, band(d, 57, 62))

d = dist(256)
save("cast.tga", 255, band(d, 115, 126))
print("wrote", ", ".join(sorted(f for f in os.listdir(OUT) if f.endswith(".tga"))))
