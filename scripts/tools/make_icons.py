#!/usr/bin/env python3
"""Builds every addon's icon texture, `<addon>/src/Media/<Addon>.tga`, from its painted source,
`<addon>/src/Art/Icon.png` (run from anywhere: python3 brassware/scripts/tools/make_icons.py [addon ...]; the repositories sit side by side).

The sources are painted subjects on a very dark purple background. Drawn as they are, inside the round mask the
interface puts on an icon, they showed a ring of that purple (a magenta bleed). So the background is cut out:

  1. a pixel is background when it is dark and purple (or one of the brighter magenta smudges of the ground shadow;
     no subject colour is either), and the background is what that reaches from the image border, plus any large
     enclosed hole in the subject (the gap between the rungs of Tally's frame);
  2. the matte is eroded a little, so no edge pixel is a blend with the background or the painted glow, and softened;
  3. the colours of the solid part are carried outwards across the soft edge;
  4. the result is cropped to a square in which the subject fits the round mask, and scaled to SIZE (premultiplied, so
     an edge does not pick up a halo) and written as an uncompressed, top-left, 32-bit TGA.

Needs Pillow and NumPy. Each addon's source stays as it is; the texture is rebuilt from it.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SIZE = 256            # the texture's side in pixels (a power of two, as the client wants)
FIT = 0.97            # the subject must lie within this fraction of the mask's radius
ERODE, BLUR = 17, 3.0
DARK = 72             # the background and its ground shadow are never brighter than this in any channel
SMUDGE = 130          # brighter smudges of the shadow: red about equal to blue, green low
ADDONS = ["almanac", "atelier", "automaton", "brassware", "garrison", "halo", "swatch", "tally", "tether", "toaster"]
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))


def background_mask(rgb):
    r, g, b = (rgb[..., i].astype(int) for i in range(3))
    purple = (b >= r - 4) & ((b - g) >= 5)
    dark = purple & (rgb.max(axis=2) <= DARK)
    smudge = (np.abs(r - b) <= 14) & ((r - g) >= 15) & ((b - g) >= 15) & (rgb.max(axis=2) <= SMUDGE)
    return dark | smudge


def flood_from_border(mask):
    """The pixels of `mask` connected to the image border."""
    h, w = mask.shape
    img = Image.fromarray((mask * 255).astype(np.uint8)).copy()  # (copy: fromarray's buffer cannot be filled)
    for x in range(0, w, 8):
        for y in (0, h - 1):
            if img.getpixel((x, y)) == 255:
                ImageDraw.floodfill(img, (x, y), 128)
    for y in range(0, h, 8):
        for x in (0, w - 1):
            if img.getpixel((x, y)) == 255:
                ImageDraw.floodfill(img, (x, y), 128)
    return np.asarray(img) == 128


def opened(mask, size):
    """`mask` without the specks smaller than `size` pixels."""
    img = Image.fromarray((mask * 255).astype(np.uint8)).copy()
    return np.asarray(img.filter(ImageFilter.MinFilter(size)).filter(ImageFilter.MaxFilter(size))) > 127


def carry_outwards(rgb, solid):
    """The colours of the solid region continued outwards, so an edge pixel is never a blend with the background."""
    have = solid.astype(np.float32)
    out = rgb.astype(np.float32) * have[..., None]
    for radius in (3, 6, 12, 24):
        weight = np.asarray(Image.fromarray((have * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(radius)),
                            np.float32) / 255
        channels = [np.asarray(Image.fromarray(np.clip(out[..., i], 0, 255).astype(np.uint8))
                               .filter(ImageFilter.GaussianBlur(radius)), np.float32) for i in range(3)]
        fill = np.stack(channels, -1) / np.maximum(weight[..., None], 1e-3)
        gap = (have < 0.5) & (weight > 0.02)
        out[gap] = fill[gap]
        have = np.where(gap, 1.0, have)
    return np.where(solid[..., None], rgb.astype(np.float32), out).astype(np.uint8)


def cutout(path):
    """The painted source as RGBA, with the background cut away."""
    rgb = np.asarray(Image.open(path).convert("RGB"))
    background = background_mask(rgb)
    outside = flood_from_border(background)
    keep = ~(outside | opened(background & ~outside, 11))
    keep = opened(keep, 5)  # specks of "subject" left in the background
    matte = Image.fromarray((keep * 255).astype(np.uint8)).copy().filter(ImageFilter.MinFilter(ERODE))
    solid = np.asarray(matte) > 127
    alpha = np.asarray(matte.filter(ImageFilter.GaussianBlur(BLUR)))
    return Image.fromarray(np.dstack([carry_outwards(rgb, solid), alpha]), "RGBA")


def fit_to_circle(image):
    """Crops to the smallest square, round about the subject's middle, whose inscribed circle holds all of it."""
    alpha = np.asarray(image)[..., 3]
    ys, xs = np.nonzero(alpha > 127)
    cx, cy = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    radius = np.sqrt((xs - cx) ** 2 + (ys - cy) ** 2).max() / FIT
    box = (cx - radius, cy - radius, cx + radius, cy + radius)
    return image.crop(tuple(int(round(v)) for v in box))


def build(addon):
    name = addon.capitalize()
    source = os.path.join(ROOT, addon, "src", "Art", "Icon.png")
    target = os.path.join(ROOT, addon, "src", "Media", name + ".tga")
    image = fit_to_circle(cutout(source)).convert("RGBa").resize((SIZE, SIZE), Image.LANCZOS).convert("RGBA")
    image.save(target, orientation=1)  # uncompressed, top-left origin
    return target


if __name__ == "__main__":
    for addon in sys.argv[1:] or ADDONS:
        print("wrote", os.path.relpath(build(addon), ROOT))
