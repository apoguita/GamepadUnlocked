#!/usr/bin/env python3
"""Draws Gamepad Unlocked's textures into GamepadUnlocked/Art as 32-bit TGA files.

    python3 tools/make_art.py

Needs Pillow and numpy. Everything is drawn at several times its final size and scaled down,
which is what gives the edges their smoothing. Sizes are powers of two because that is what the
game client is happiest with.
"""
import colorsys
import io
import math
import os
import shutil
import struct
import subprocess

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

SS = 6  # every shape is drawn this many times larger, then scaled down
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "GamepadUnlocked", "Art")
DRAWN = os.path.join(ROOT, "tools", "art")  # pictures drawn by hand, as SVG

FONT_CANDIDATES = [
    os.path.expanduser("~/.local/share/fonts/Inter/Inter-Bold.ttf"),
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
    "C:/Windows/Fonts/segoeuib.ttf",
]

# Palette
BRONZE_LIGHT = (226, 200, 138)  # the addon-list icon's frame
BRONZE_DARK = (84, 62, 32)
RIM_TOP = (58, 60, 68)          # a button's rim is nearly black; its upper edge catches a little light
RIM_BOTTOM = (10, 10, 13)
GOLD = (255, 214, 96)           # the ring around the action in progress
INK = (6, 6, 8)
SLOT_TOP = (22, 26, 36)
SLOT_BOTTOM = (9, 11, 16)
DISC = (17, 19, 26)
WHITE = (255, 255, 255)

FACE_COLORS = {
    "A": (124, 204, 84), "B": (236, 82, 70), "X": (84, 156, 246), "Y": (246, 200, 62),
    "Cross": (108, 160, 246), "Circle": (240, 92, 88), "Square": (232, 132, 196), "Triangle": (96, 208, 160),
}


def font(size):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    raise FileNotFoundError("No bold font found; add one to FONT_CANDIDATES in tools/make_art.py")


# ---------------------------------------------------------------------------
# Drawing helpers. Coordinates are in final pixels; the helpers scale them up.
# ---------------------------------------------------------------------------
def blank(w, h):
    return Image.new("RGBA", (w * SS, h * SS), (0, 0, 0, 0))


def mask(w, h):
    return Image.new("L", (w * SS, h * SS), 0)


def s(*values):
    return [v * SS for v in values]


def shape_mask(w, h, shape, inset, radius=0):
    """Filled rounded square or circle, `inset` pixels inside the w x h box."""
    m = mask(w, h)
    d = ImageDraw.Draw(m)
    box = s(inset, inset, w - inset, h - inset)
    if shape == "round":
        d.ellipse(box, fill=255)
    else:
        d.rounded_rectangle(box, radius=radius * SS, fill=255)
    return m


def vgradient(w, h, top, bottom, y0=0.0, y1=1.0):
    """Vertical gradient image, `top` at fraction y0 of the height and `bottom` at y1."""
    t = np.clip((np.linspace(0, 1, h * SS) - y0) / max(y1 - y0, 1e-6), 0, 1)[:, None, None]
    row = np.array(top, dtype=np.float32) * (1 - t) + np.array(bottom, dtype=np.float32) * t
    return Image.fromarray(np.broadcast_to(row, (h * SS, w * SS, 3)).astype(np.uint8), "RGB")


def layer(fill, alpha_mask, opacity=1.0):
    """RGBA layer: `fill` (a colour or an RGB image) shown through `alpha_mask`."""
    if isinstance(fill, tuple):
        fill = Image.new("RGB", alpha_mask.size, fill)
    out = fill.convert("RGBA")
    if opacity != 1.0:
        alpha_mask = alpha_mask.point(lambda v: int(v * opacity))
    out.putalpha(alpha_mask)
    return out


def over(*layers):
    out = layers[0]
    for top in layers[1:]:
        out = Image.alpha_composite(out, top)
    return out


def blur(img, radius):
    return img.filter(ImageFilter.GaussianBlur(radius * SS))


def subtract(a, b):
    return ImageChops.subtract(a, b)


def finish(img, w, h):
    """Scales a drawing down to its final size and gives transparent pixels the colour of their
    neighbours, so the game's texture filtering does not pull a dark fringe in from them."""
    img = img.resize((w, h), Image.LANCZOS)
    rgba = np.asarray(img).astype(np.float32)
    alpha = rgba[..., 3:4] / 255.0
    premultiplied = Image.fromarray((rgba[..., :3] * alpha).astype(np.uint8), "RGB")
    coverage = Image.fromarray((alpha[..., 0] * 255).astype(np.uint8), "L")
    spread_rgb = np.asarray(premultiplied.filter(ImageFilter.GaussianBlur(2))).astype(np.float32)
    spread_a = np.asarray(coverage.filter(ImageFilter.GaussianBlur(2))).astype(np.float32)[..., None] / 255.0
    bled = np.where(spread_a > 0.002, spread_rgb / np.maximum(spread_a, 0.002), 0)
    rgb = np.where(alpha > 0, rgba[..., :3], np.clip(bled, 0, 255))
    return Image.fromarray(np.concatenate([rgb, rgba[..., 3:4]], axis=-1).astype(np.uint8), "RGBA")


def save_tga(img, name):
    """Uncompressed 32-bit TGA, rows stored bottom-up: the plainest form of the format."""
    w, h = img.size
    rgba = np.asarray(img.convert("RGBA"))
    bgra = rgba[::-1, :, [2, 1, 0, 3]]
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8)
    with open(os.path.join(OUT, name + ".tga"), "wb") as f:
        f.write(header)
        f.write(bgra.tobytes())


def centered_text(d, cx, cy, text, size, fill):
    f = font(size * SS)
    box = d.textbbox((0, 0), text, font=f)
    d.text((cx * SS - (box[0] + box[2]) / 2, cy * SS - (box[1] + box[3]) / 2), text, font=f, fill=fill)


def poly(d, points, fill):
    d.polygon([(x * SS, y * SS) for x, y in points], fill=fill)


def line(d, points, width, fill):
    d.line([(x * SS, y * SS) for x, y in points], fill=fill, width=int(width * SS), joint="curve")
    r = width * SS / 2
    for x, y in (points[0], points[-1]):  # round caps
        d.ellipse([x * SS - r, y * SS - r, x * SS + r, y * SS + r], fill=fill)


# ---------------------------------------------------------------------------
# Button frames: 128 x 128, drawn for a button that is 36 units across in game
# ---------------------------------------------------------------------------
B = 128
RING_OUT = 3      # the rim's outer edge, inside the texture
RING_W = 5.5      # rim thickness, about a pixel and a half on screen; the icon starts 7.1 px in, just under its inner edge
R_OUT, R_IN = 21, 16  # corner radii of the square rim


def ring_masks(shape):
    outer = shape_mask(B, B, shape, RING_OUT, R_OUT)
    inner = shape_mask(B, B, shape, RING_OUT + RING_W, R_IN)
    return outer, inner, subtract(outer, inner)


def rim(shape, top, bottom, glint=0.2):
    """A button's rim: shaded from top to bottom, a dark line on both edges, a little light on its upper edge."""
    outer, inner, ring = ring_masks(shape)
    body = layer(vgradient(B, B, top, bottom, 0.05, 0.95), ring)
    within = subtract(shape_mask(B, B, shape, RING_OUT + 1.2, R_OUT - 1.2),
                      shape_mask(B, B, shape, RING_OUT + RING_W - 1.2, R_IN + 1.2))
    body = over(body, layer(INK, subtract(ring, within), 0.8))
    upper = vgradient(B, B, (255, 255, 255), (0, 0, 0), 0.0, 0.42).convert("L")
    return over(body, layer(WHITE, ImageChops.multiply(within, upper), glint))


def round_mask():
    """A white disc filling the texture. Buttons.lua lays it over the icon area of a round button,
    where it clips the icon to a circle and gives the cooldown sweep its shape."""
    disc = shape_mask(B, B, "round", 0.5)
    return layer(WHITE, disc)


def square_mask():
    """The same for a square button: a white rounded square. Its corners follow the rim's, so
    neither the icon nor the cooldown sweep shows past the rim's rounded corners. The icon area
    starts 7.1 px inside the 128 px button, where a corner concentric with the rim has a radius
    of 16.9 px; stretched over this texture that is 19 px."""
    return layer(WHITE, shape_mask(B, B, "square", 0.5, 19))


def button_art(shape):
    """The five layers of a button frame, by the last part of their file name."""
    outer, inner, ring = ring_masks(shape)

    # Base: the dark well an icon sits in, visible when the slot is empty.
    well = shape_mask(B, B, shape, RING_OUT + 2, R_OUT - 2)
    base = layer(vgradient(B, B, SLOT_TOP, SLOT_BOTTOM), well)
    shade = blur(subtract(well, shape_mask(B, B, shape, RING_OUT + RING_W + 6, R_IN - 4)), 3)
    base = over(base, layer((0, 0, 0), ImageChops.multiply(shade, well), 0.6))

    border = rim(shape, RIM_TOP, RIM_BOTTOM)

    # Pushed: laid over a held button. The inside darkens from the top, with a shadow line under
    # the rim, as if the button had sunk into its frame.
    dip = ImageChops.multiply(vgradient(B, B, (255, 255, 255), (70, 70, 70)).convert("L"), inner)
    sunk = subtract(inner, shape_mask(B, B, shape, RING_OUT + RING_W + 2.4, R_IN - 2.4))
    pressed = over(layer((0, 0, 0), dip, 0.5), layer((0, 0, 0), sunk, 0.45))

    # Highlight: drawn additively on mouse-over; tinted green, it also marks an equipped item.
    glow = over(layer((255, 244, 214), ring, 0.5), layer((255, 250, 235), inner, 0.12))

    # Checked: a gold rim with a soft halo, for the action in progress.
    halo = blur(ring, 2.2)
    checked = over(layer(GOLD, halo, 0.45), rim(shape, (255, 244, 190), (196, 138, 34), 0.45))
    return {"Base": base, "Border": border, "Pushed": pressed, "Highlight": glow, "Checked": checked}


# ---------------------------------------------------------------------------
# The glow of a proc: 128 x 128, with the button itself taking up the middle 88 pixels, so the
# glow has room to spill past the rim. Drawn additively in game.
# ---------------------------------------------------------------------------
PROC_BOX = 88


def proc(shape):
    scale = PROC_BOX / B
    edge = (B - PROC_BOX) / 2 + RING_OUT * scale  # where the rim's outer edge falls in this picture
    line = subtract(shape_mask(B, B, shape, edge - 1.2, (R_OUT + 1.6) * scale),
                    shape_mask(B, B, shape, edge + 2.4, (R_OUT - 3.2) * scale))
    band = subtract(shape_mask(B, B, shape, edge - 4.5, (R_OUT + 6) * scale),
                    shape_mask(B, B, shape, edge + 7.5, (R_OUT - 9) * scale))
    # A wide soft halo, a narrower bright one, and a hot line where the rim is.
    return over(layer(GOLD, blur(band, 5.5), 0.85),
                layer((255, 232, 150), blur(line, 2.2), 0.95),
                layer((255, 250, 226), blur(line, 0.7), 1.0))


# ---------------------------------------------------------------------------
# Glyphs: 64 x 64 discs naming a controller button
# ---------------------------------------------------------------------------
G = 64


def disc():
    body = layer(vgradient(G, G, (32, 36, 48), DISC), shape_mask(G, G, "round", 3), 0.94)
    edge = subtract(shape_mask(G, G, "round", 3), shape_mask(G, G, "round", 5.2))
    return over(body, layer((208, 212, 224), edge, 0.6))


def glyph_letter(letter):
    img = disc()
    centered_text(ImageDraw.Draw(img), G / 2, G / 2 + 0.5, letter, 34, FACE_COLORS[letter] + (255,))
    return img


def glyph_shape(name):
    img = disc()
    d = ImageDraw.Draw(img)
    c, r, w = G / 2, 13, 5
    color = FACE_COLORS[name] + (255,)
    if name == "Cross":
        line(d, [(c - r, c - r), (c + r, c + r)], w, color)
        line(d, [(c - r, c + r), (c + r, c - r)], w, color)
    elif name == "Circle":
        d.ellipse(s(c - r - 2, c - r - 2, c + r + 2, c + r + 2), outline=color, width=int(w * SS))
    elif name == "Square":
        d.rounded_rectangle(s(c - r, c - r, c + r, c + r), radius=2 * SS, outline=color, width=int(w * SS))
    elif name == "Triangle":
        top, left, right = (c, c - r - 3), (c - r - 2, c + r - 1), (c + r + 2, c + r - 1)
        line(d, [top, right, left, top], w, color)
    return img


def glyph_dpad(direction):
    img = disc()
    d = ImageDraw.Draw(img)
    c = G / 2
    # An arrowhead pointing up, turned to the direction asked for.
    points = [(0, -15), (14, 9), (0, 3), (-14, 9)]
    turns = {"Up": 0, "Right": 1, "Down": 2, "Left": 3}[direction]
    for _ in range(turns):
        points = [(-y, x) for x, y in points]
    poly(d, [(c + x, c + y) for x, y in points], (240, 242, 248, 255))
    return img


# ---------------------------------------------------------------------------
# The pager: a plate with the page number on it and an arrow at each end
# ---------------------------------------------------------------------------
# It is drawn like the page indicator of the game's own action bar: a small dark plate in a
# bronze rim, gold arrowheads, a gold number. The plate is 128 x 32 and shown 64 x 16
# (Layout.PAGER_SIZE), so nothing in it is finer than the rim.
PLATE_W, PLATE_H = 128, 32
GOLD_LIGHT, GOLD_DEEP = (255, 236, 156), (200, 134, 38)


def capsule(inset):
    m = mask(PLATE_W, PLATE_H)
    ImageDraw.Draw(m).rounded_rectangle(s(inset, inset, PLATE_W - inset, PLATE_H - inset),
                                        radius=(PLATE_H / 2 - inset) * SS, fill=255)
    return m


def page_plate():
    w, h = PLATE_W, PLATE_H
    # An ink line, the bronze rim (lighter above than below, with a bright line inside its outer
    # edge, as the emblem's ring has), and a dark field that is a little lighter towards the top.
    img = over(layer(INK, capsule(0.6)), layer(vgradient(w, h, BRONZE_LIGHT, BRONZE_DARK, 0.08, 0.92), capsule(1.7)))
    ImageDraw.Draw(img).rounded_rectangle(s(2.7, 2.7, w - 2.7, h - 2.7), radius=(h / 2 - 2.7) * SS,
                                          outline=(252, 236, 190, 150), width=max(1, round(0.7 * SS)))
    field_mask = capsule(5.4)
    img = over(img, layer(INK, capsule(4.6)), layer(vgradient(w, h, (34, 38, 52), (9, 10, 15)), field_mask))
    # The rim's shadow on the field, and the two faint lines that set the number off from the arrows.
    shadow = blur(subtract(capsule(5.4), capsule(8.6)), 0.9)
    img = over(img, layer((0, 0, 0), ImageChops.multiply(shadow, field_mask), 0.55))
    d = ImageDraw.Draw(img)
    for x in (w / 2 - 22, w / 2 + 22):
        d.line(s(x, 8.5, x, h - 8.5), fill=(150, 118, 66, 150), width=max(1, round(0.9 * SS)))
    return img


def page_arrow(direction, pushed):
    """A gold arrowhead for one end of the plate, on nothing: the plate is behind it. Held, it is
    darker and sits a little lower."""
    c = G / 2
    points = [(0, -19), (22, 15), (-22, 15)]
    if direction == "Down":
        points = [(x, -y) for x, y in points]
    drop = 2.5 if pushed else 0
    points = [(c + x, c + y + drop) for x, y in points]
    shape = mask(G, G)
    d = ImageDraw.Draw(shape)
    d.polygon([(x * SS, y * SS) for x, y in points], fill=255)
    line(d, points + points[:1], 7, 255)  # rounds the corners
    light, deep = (GOLD_LIGHT, GOLD_DEEP) if not pushed else (mix(GOLD_LIGHT, INK, 0.38), mix(GOLD_DEEP, INK, 0.38))
    body = layer(vgradient(G, G, light, deep, 0.18, 0.82), shape)
    # An ink line round it, a soft shadow below, and a glint along the upper left edge.
    edge = layer(INK, subtract(grow(shape, 2.6), shape), 0.95)
    shadow = ImageChops.offset(layer(INK, blur(shape, 1.6), 0.55), 0, int(2.2 * SS))
    glint_mask = ImageChops.multiply(shape, ImageChops.offset(ImageChops.invert(shape), int(2.4 * SS), int(2.4 * SS)))
    glint = layer(WHITE, blur(glint_mask, 0.5), 0.0 if pushed else 0.5)
    return over(blank(G, G), shadow, edge, body, glint)


# ---------------------------------------------------------------------------
# Trigger badges: 64 x 32 pills
# ---------------------------------------------------------------------------
def badge(text):
    w, h = 64, 32
    m = mask(w, h)
    ImageDraw.Draw(m).rounded_rectangle(s(2, 3, w - 2, h - 3), radius=9 * SS, fill=255)
    inner = mask(w, h)
    ImageDraw.Draw(inner).rounded_rectangle(s(3.6, 4.6, w - 3.6, h - 4.6), radius=7.4 * SS, fill=255)
    img = over(layer(vgradient(w, h, RIM_TOP, RIM_BOTTOM), m), layer(vgradient(w, h, (50, 54, 66), (26, 28, 36)), inner))
    centered_text(ImageDraw.Draw(img), w / 2, h / 2 + 0.5, text, 17, (244, 240, 228, 255))
    return img


# ---------------------------------------------------------------------------
# Role icons: 64 x 64, used like a spell icon for buttons that run a command
# ---------------------------------------------------------------------------
# Each is a small copy of the addon's emblem (ring_logo, further down): the same bronze compass
# ring, drawn in ink, around a glazed disc in the button's own colour, with a white symbol where
# the emblem has its four buttons. The four the bar starts with take the colours of those four
# buttons, so X, Y, B and A on the bar are the emblem's blue, yellow, red and green.
RING_OUTER = 31.0   # the ring's outer edge, in pixels from the middle of the 64 px tile
RING_INNER = 25.0
SYMBOL_SIZE = 0.76  # the symbols are drawn across the whole tile and set into the disc at this size


def mix(a, b, t):
    return tuple(int(round(x + (y - x) * t)) for x, y in zip(a, b))


def field(fn):
    """A mask computed from fn(x, y), with x and y in final pixels over the tile."""
    n = G * SS
    y, x = (np.mgrid[0:n, 0:n].astype(np.float32) + 0.5) / SS
    return Image.fromarray((np.clip(fn(x, y), 0, 1) * 255).astype(np.uint8), "L")


def tones(colour):
    """The light and the deep tone a glazed disc of this colour runs between. Yellows and oranges
    deepen towards amber: darkened as they are they would turn olive."""
    hue, saturation, value = colorsys.rgb_to_hsv(*(v / 255 for v in colour))
    warm = -0.05 if 0.08 < hue < 0.25 else 0
    light = colorsys.hsv_to_rgb(hue, saturation * 0.8, min(1, value * 1.12 + 0.08))
    deep = colorsys.hsv_to_rgb((hue + warm) % 1, min(1, saturation * 1.2), value * 0.4)
    return tuple(int(v * 255) for v in light), tuple(int(v * 255) for v in deep)


def round_spot(radius, cx=G / 2, cy=G / 2):
    m = mask(G, G)
    ImageDraw.Draw(m).ellipse(s(cx - radius, cy - radius, cx + radius, cy + radius), fill=255)
    return m


def medallion(colour):
    c = G / 2
    # What shows in the corners of a square button: the dark of an empty slot.
    img = vgradient(G, G, SLOT_TOP, SLOT_BOTTOM).convert("RGBA")
    img = over(img, layer(INK, round_spot(RING_OUTER + 0.6)))

    # The ring: bronze, lighter above than below, a bright line inside its outer edge, a dark one
    # along its inner edge, and the graduations of a compass card.
    band = subtract(round_spot(RING_OUTER), round_spot(RING_INNER))
    img = over(img, layer(vgradient(G, G, BRONZE_LIGHT, BRONZE_DARK, 0.02, 0.98), band))
    d = ImageDraw.Draw(img)
    for radius, ink, width in ((RING_OUTER - 0.9, (252, 236, 190, 165), 0.55), (RING_INNER + 0.7, (40, 28, 12, 180), 0.6)):
        d.ellipse(s(c - radius, c - radius, c + radius, c + radius), outline=ink, width=max(1, round(width * SS)))
    for tick in range(32):
        angle = math.radians(tick * 11.25)
        if tick % 8 == 0:
            continue  # a stud sits here
        r0, r1 = (RING_INNER + 1.5, RING_OUTER - 1.5) if tick % 4 == 0 else (RING_INNER + 2.1, RING_OUTER - 2.1)
        d.line(s(c + math.cos(angle) * r0, c + math.sin(angle) * r0, c + math.cos(angle) * r1, c + math.sin(angle) * r1),
               fill=(52, 36, 16, 215), width=max(1, round(0.62 * SS)))
    # A faceted stud at each quarter, lit from the upper left like the emblem's.
    middle, half = (RING_OUTER + RING_INNER) / 2, 2.7
    for step in range(4):
        angle = math.radians(step * 90 - 90)
        sx, sy = c + math.cos(angle) * middle, c + math.sin(angle) * middle
        poly(d, [(sx, sy - half - 0.6), (sx + half + 0.6, sy), (sx, sy + half + 0.6), (sx - half - 0.6, sy)], INK + (255,))
        top, right, bottom, left = (sx, sy - half), (sx + half, sy), (sx, sy + half), (sx - half, sy)
        poly(d, [top, (sx, sy), left], (240, 214, 152, 255))
        poly(d, [top, right, (sx, sy)], (196, 160, 96, 255))
        poly(d, [left, (sx, sy), bottom], (150, 112, 60, 255))
        poly(d, [(sx, sy), right, bottom], (92, 66, 34, 255))

    # The disc: light in its upper middle and deep at the rim, under the ring's shadow, with the
    # shine of a glazed surface on its upper left.
    img = over(img, layer(INK, round_spot(RING_INNER + 0.3)))
    inside = round_spot(RING_INNER - 0.45)
    light, deep = tones(colour)
    fall = field(lambda x, y: (np.hypot(x - c, y - (c - 5)) / (RING_INNER * 1.12)) ** 1.25)
    glaze = Image.composite(Image.new("RGB", fall.size, deep), Image.new("RGB", fall.size, light), fall)
    img = over(img, layer(glaze, inside))
    shadow = blur(subtract(round_spot(RING_INNER), round_spot(RING_INNER - 3.4)), 1.25)
    img = over(img, layer((0, 0, 0), ImageChops.multiply(shadow, inside), 0.6))
    shine = blur(round_spot(RING_INNER * 0.5, c - RING_INNER * 0.2, c - RING_INNER * 0.38), 2.6)
    return over(img, layer(WHITE, ImageChops.multiply(shine, inside), 0.2))


def grow(alpha, pixels):
    """The mask made `pixels` wider all round, with smooth corners."""
    return blur(alpha, pixels * 0.7).point(lambda v: min(255, int(v * 4.5)))


def svg_art(name):
    """A picture from tools/art, drawn by hand on the 64 x 64 grid of the symbols, at the size the
    drawings here are made. Needs something that reads SVG: the cairosvg module, or Inkscape."""
    path, n = os.path.join(DRAWN, name + ".svg"), G * SS
    try:
        import cairosvg
    except ImportError:
        inkscape = shutil.which("inkscape")
        if not inkscape:
            raise SystemExit("%s is an SVG: install cairosvg (pip install cairosvg) or Inkscape to draw it" % path)
        png = subprocess.run([inkscape, path, "--export-type=png", "--export-filename=-", "-w", str(n), "-h", str(n)],
                             check=True, capture_output=True).stdout
    else:
        png = cairosvg.svg2png(url=path, output_width=n, output_height=n)
    return Image.open(io.BytesIO(png)).convert("RGBA")


def role(colour, draw, size=SYMBOL_SIZE):
    """`draw` is a function that draws the symbol, or the name of a picture in tools/art."""
    if isinstance(draw, str):
        art = svg_art(draw)
    else:
        art = blank(G, G)
        draw(ImageDraw.Draw(art))
    # Set into the disc: smaller, about the middle of the tile.
    n = G * SS
    small = art.resize((round(n * size),) * 2, Image.LANCZOS)
    art = blank(G, G)
    art.alpha_composite(small, ((n - small.width) // 2,) * 2)
    alpha = art.getchannel("A")
    # An ink line round the symbol and its shadow on the disc, as the emblem's letters have. A
    # part drawn see-through keeps a line as faint as it is.
    nearby = alpha.filter(ImageFilter.MaxFilter(int(1.4 * SS) * 2 + 1))
    edge = layer(mix(colour, INK, 0.86), ImageChops.multiply(subtract(grow(alpha, 1.05), alpha), nearby), 0.9)
    shadow = ImageChops.offset(layer(mix(colour, INK, 0.9), blur(alpha, 1.0), 0.7), 0, int(1.5 * SS))
    return over(medallion(colour), shadow, edge, art)


W = (250, 250, 252, 255)


def faint(alpha):
    return (250, 250, 252, alpha)


def turned(points, degrees, cx=32, cy=32):
    a = math.radians(degrees)
    return [(cx + (x - cx) * math.cos(a) - (y - cy) * math.sin(a), cy + (x - cx) * math.sin(a) + (y - cy) * math.cos(a))
            for x, y in points]


def spark(d, cx, cy, r, fill):
    """A four-pointed glint."""
    k = r * 0.2
    poly(d, [(cx, cy - r), (cx + k, cy - k), (cx + r, cy), (cx + k, cy + k), (cx, cy + r), (cx - k, cy + k), (cx - r, cy), (cx - k, cy - k)], fill)


def draw_jump(d):
    # Leaving the ground: two chevrons going up, and the shadow left behind on it.
    line(d, [(17.5, 26.5), (32, 12), (46.5, 26.5)], 6.6, W)
    line(d, [(21, 38.5), (32, 27.5), (43, 38.5)], 5.2, faint(205))
    d.ellipse(s(20.5, 46, 43.5, 53), fill=faint(105))


def draw_interact(d):
    # An open hand reaching for something: palm, four spread fingers and a thumb, and the glint
    # of what it is about to pick up.
    points = lambda base, length, angle: [base, (base[0] + length * math.sin(math.radians(angle)),
                                                 base[1] - length * math.cos(math.radians(angle)))]
    d.rounded_rectangle(s(20.5, 31, 41.5, 51.5), radius=8.5 * SS, fill=W)
    for base, length, angle in (((23.6, 35), 15, -11), ((29, 34), 19, -4), ((34.4, 34), 18, 3), ((39, 35.5), 14, 11)):
        line(d, points(base, length, angle), 4.8, W)
    line(d, points((22.5, 45.5), 11, -68), 5, W)
    spark(d, 49, 17, 7, faint(240))
    spark(d, 53.5, 29, 3.6, faint(200))


def draw_cancel(d):
    # A heavy cross with cut ends, the way a mark is struck through.
    for degrees in (45, -45):
        poly(d, turned([(10.5, 28.2), (53.5, 28.2), (53.5, 35.8), (10.5, 35.8)], degrees), W)


def draw_target(d):
    d.ellipse(s(17, 17, 47, 47), outline=W, width=int(4.5 * SS))
    for a, b in (((32, 10), (32, 22)), ((32, 42), (32, 54)), ((10, 32), (22, 32)), ((42, 32), (54, 32))):
        line(d, [a, b], 4.5, W)
    d.ellipse(s(29, 29, 35, 35), fill=W)


def draw_friend(d):
    d.ellipse(s(17, 17, 47, 47), outline=W, width=int(4.5 * SS))
    line(d, [(32, 24), (32, 40)], 5.5, W)
    line(d, [(24, 32), (40, 32)], 5.5, W)


def draw_attack(d):
    line(d, [(18, 46), (44, 20)], 6, W)            # blade
    poly(d, [(41, 17), (49, 15), (47, 23)], W)     # point
    line(d, [(19, 35), (29, 45)], 5, W)            # guard
    d.ellipse(s(12, 46, 20, 54), fill=W)           # pommel


def draw_run(d):
    line(d, [(17, 20), (29, 32), (17, 44)], 6, W)
    line(d, [(33, 20), (45, 32), (33, 44)], 6, W)


def draw_map(d):
    poly(d, [(13, 20), (25, 15), (25, 46), (13, 51)], W)
    poly(d, [(28, 16), (37, 20), (37, 51), (28, 47)], (250, 250, 252, 215))
    poly(d, [(40, 20), (51, 15), (51, 46), (40, 51)], W)


def draw_bags(d):
    d.rounded_rectangle(s(16, 25, 48, 51), radius=7 * SS, fill=W)
    d.arc(s(24, 12, 40, 32), 180, 360, fill=W, width=int(4.5 * SS))
    d.rounded_rectangle(s(27, 31, 37, 39), radius=2 * SS, fill=(120, 84, 48, 255))


def draw_generic(d):
    d.rounded_rectangle(s(17, 17, 47, 47), radius=8 * SS, outline=W, width=int(4.5 * SS))
    d.ellipse(s(28, 28, 36, 36), fill=W)


# Stepping through the party, which the game lists from the top down: next is down, previous is
# up, and the first and the last are the top and the bottom, marked by a bar.
def draw_party_next(d):
    # A party member and an arrow down: the next one down the party frames.
    person(d, 24, 37, W)
    line(d, [(46, 14), (46, 46)], 5, W)
    line(d, [(38, 38), (46, 47), (54, 38)], 5, W)


def draw_party_prev(d):
    # A party member and an arrow up: the one above in the party frames.
    person(d, 24, 37, W)
    line(d, [(46, 18), (46, 50)], 5, W)
    line(d, [(38, 26), (46, 17), (54, 26)], 5, W)


def draw_party_first(d):
    line(d, [(18, 15), (46, 15)], 5.6, W)
    line(d, [(18, 46), (32, 31), (46, 46)], 6.2, W)


def draw_party_last(d):
    line(d, [(18, 49), (46, 49)], 5.6, W)
    line(d, [(18, 18), (32, 33), (46, 18)], 6.2, W)


PIPS = {
    1: [(32, 32)],
    2: [(23, 32), (41, 32)],
    3: [(32, 22), (22, 40), (42, 40)],
    4: [(23, 23), (41, 23), (23, 41), (41, 41)],
}


def draw_pips(count):
    """A party member by number: that many dots."""
    def draw(d):
        for x, y in PIPS[count]:
            d.ellipse(s(x - 6, y - 6, x + 6, y + 6), fill=W)
    return draw


def draw_page_next(d):
    line(d, [(18, 30), (32, 17), (46, 30)], 5.6, W)
    line(d, [(18, 46), (32, 33), (46, 46)], 5.6, faint(205))


def draw_page_prev(d):
    line(d, [(18, 18), (32, 31), (46, 18)], 5.6, faint(205))
    line(d, [(18, 34), (32, 47), (46, 34)], 5.6, W)


# The two jobs for the chat. A speech bubble is a rounded box with a tail at its bottom left.
def bubble(d, box, tail, fill):
    d.rounded_rectangle(s(*box), radius=7 * SS, fill=fill)
    poly(d, tail, fill)


def draw_chat(d):
    # The chat keyboard: a speech bubble holding the three dots of someone typing.
    bubble(d, (12, 15, 52, 42), [(19, 40), (19, 53), (32, 41)], W)
    for x in (22.5, 32, 41.5):
        d.ellipse(s(x - 3.4, 25.1, x + 3.4, 31.9), fill=(34, 86, 132, 255))


def draw_phrases(d):
    # The quick phrases: two bubbles, one behind the other, the front one with its lines written.
    bubble(d, (22, 11, 54, 32), [(44, 30), (49, 40), (38, 31)], faint(170))
    bubble(d, (10, 24, 44, 47), [(16, 45), (16, 56), (27, 46)], W)
    line(d, [(17.5, 32), (36.5, 32)], 3.4, (132, 78, 30, 255))
    line(d, [(17.5, 39), (30, 39)], 3.4, (132, 78, 30, 255))


# The jobs for grouping up. A person is a head and shoulders.
def person(d, cx, cy, fill, scale=1.0):
    r = 7.2 * scale
    d.ellipse(s(cx - r, cy - 13 * scale - r, cx + r, cy - 13 * scale + r), fill=fill)
    d.pieslice(s(cx - 13 * scale, cy - 4 * scale, cx + 13 * scale, cy + 22 * scale), 180, 360, fill=fill)


def draw_invite(d):
    # A person and a plus: one more for the group.
    person(d, 25, 36, W)
    line(d, [(46, 20), (46, 36)], 5, W)
    line(d, [(38, 28), (54, 28)], 5, W)


def draw_request(d):
    # A person and an arrow going in to them: asking to join theirs.
    person(d, 41, 36, W)
    line(d, [(9, 30), (24, 30)], 5, W)
    line(d, [(18, 23), (25, 30), (18, 37)], 5, W)


def draw_invite_or_request(d):
    # Whichever applies: the plus above, the arrow below.
    person(d, 24, 37, W)
    line(d, [(46, 13), (46, 27)], 4.4, W)
    line(d, [(39, 20), (53, 20)], 4.4, W)
    line(d, [(54, 43), (40, 43)], 4.4, faint(215))
    line(d, [(46, 37), (39.5, 43), (46, 49)], 4.4, faint(215))


def draw_leave(d):
    # A doorway and an arrow going out of it.
    line(d, [(31, 14), (15, 14), (15, 50), (31, 50)], 5, W)
    line(d, [(27, 32), (50, 32)], 5.4, W)
    line(d, [(42, 23), (51, 32), (42, 41)], 5.4, W)


def draw_accept(d):
    # A person and a tick: yes to them.
    person(d, 24, 37, W)
    line(d, [(37, 27), (43.5, 34), (55, 18)], 5, W)


def draw_need(d):
    # A die showing five: rolling because you need it.
    d.rounded_rectangle(s(13, 13, 51, 51), radius=8 * SS, fill=W)
    for x, y in ((22, 22), (42, 22), (32, 32), (22, 42), (42, 42)):
        d.ellipse(s(x - 3.6, y - 3.6, x + 3.6, y + 3.6), fill=(150, 46, 40, 255))


def draw_greed(d):
    # A coin: rolling for what it is worth.
    d.ellipse(s(12, 12, 52, 52), fill=W)
    d.ellipse(s(18.5, 18.5, 45.5, 45.5), outline=(150, 108, 24, 255), width=int(3.4 * SS))
    line(d, [(32, 25.5), (32, 38.5)], 4.2, (150, 108, 24, 255))


def draw_pass(d):
    # A ring struck through: not for me.
    d.ellipse(s(13, 13, 51, 51), outline=W, width=int(5.4 * SS))
    line(d, [(19.5, 44.5), (44.5, 19.5)], 5.4, W)


def draw_menu(d):
    # A menu: three entries, each with its mark.
    for y in (20, 32, 44):
        d.ellipse(s(13, y - 3.4, 19.8, y + 3.4), fill=W)
        line(d, [(27, y), (50, y)], 4.8, W)


def draw_wheel(d):
    # The action wheel: eight slots round a ring, the one at the top picked, and the stick's
    # pointer from the middle towards it.
    for i in range(8):
        a = math.radians(i * 45)
        x, y = 32 + 20 * math.sin(a), 32 - 20 * math.cos(a)
        r = 6.2 if i == 0 else 4.2
        d.ellipse(s(x - r, y - r, x + r, y + r), fill=W if i == 0 else faint(190))
    d.ellipse(s(27.5, 27.5, 36.5, 36.5), fill=W)
    poly(d, [(32, 17.5), (36, 26), (28, 26)], W)


# name -> (the disc's colour, what is drawn on it, and for some the size it is set at). The first
# four are the buttons the bar starts with, in the colours the emblem gives X, Y, B and A. The
# mouse button does not show a pointer: it wears the mascot, which is the addon's calling card.
ROLES = {
    "Interact": (FACE_COLORS["X"], draw_interact),
    "Cursor": (FACE_COLORS["Y"], "chihuahua-beetle", 0.8),  # the mouse button wears the mascot
    "Cancel": (FACE_COLORS["B"], draw_cancel),
    "Jump": (FACE_COLORS["A"], draw_jump),
    "TargetEnemy": ((226, 110, 62), draw_target),
    "TargetFriend": ((70, 190, 150), draw_friend),
    "Attack": ((232, 150, 56), draw_attack),
    "Run": ((150, 118, 226), draw_run),
    "Map": ((206, 176, 112), draw_map),
    "Bags": ((178, 124, 76), draw_bags),
    "Generic": ((132, 138, 152), draw_generic),
    # The jobs that step through the party, the party members by number and the page turns: a
    # symbol and a colour each, so that a row of them on the bar can be told apart.
    "PartyNext": ((70, 190, 110), draw_party_next),
    "PartyPrev": ((64, 164, 222), draw_party_prev),
    "PartyFirst": ((236, 186, 62), draw_party_first),
    "PartyLast": ((204, 104, 196), draw_party_last),
    "Party1": ((92, 150, 240), draw_pips(1)),
    "Party2": ((104, 196, 96), draw_pips(2)),
    "Party3": ((238, 176, 60), draw_pips(3)),
    "Party4": ((230, 106, 88), draw_pips(4)),
    "PageNext": ((136, 112, 232), draw_page_next),
    "PagePrev": ((186, 112, 214), draw_page_prev),
    "PageHold2": ((74, 132, 232), draw_pips(2)),
    "PageHold3": ((176, 96, 224), draw_pips(3)),
    "Chat": ((84, 168, 228), draw_chat),
    "Phrases": ((228, 152, 80), draw_phrases),
    "Invite": ((92, 190, 104), draw_invite),
    "Request": ((86, 156, 226), draw_request),
    "InviteOrRequest": ((70, 186, 178), draw_invite_or_request),
    "Leave": ((222, 96, 84), draw_leave),
    "Menu": ((156, 132, 214), draw_menu),
    "Accept": ((120, 200, 84), draw_accept),
    "Need": ((214, 78, 66), draw_need),
    "Greed": ((226, 176, 56), draw_greed),
    "Pass": ((128, 136, 150), draw_pass),
    "Wheel": ((214, 120, 72), draw_wheel),
    # The rest of the jobs in the menus have no symbol of their own: the plain one, in a colour
    # of their own.
    "Release": ((96, 200, 204), draw_generic),
    "Assist": ((222, 132, 84), draw_generic),
    "Ping": ((244, 214, 92), draw_generic),
    "Character": ((112, 164, 232), draw_generic),
    "Spellbook": ((164, 116, 228), draw_generic),
    "Talents": ((120, 204, 132), draw_generic),
    "Quests": ((232, 196, 108), draw_generic),
    "Social": ((232, 128, 176), draw_generic),
    "Dismount": ((176, 136, 92), draw_generic),
    "Sit": ((88, 184, 168), draw_generic),
}


# ---------------------------------------------------------------------------
# Shade behind the held set, and the addon icon
# ---------------------------------------------------------------------------
def set_shade():
    """A soft patch drawn behind the held set: black and almost transparent, meant to go unnoticed."""
    w, h = 256, 128
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    dist = np.sqrt(((x - w / 2 + 0.5) / (w / 2)) ** 2 + ((y - h / 2 + 0.5) / (h / 2)) ** 2)
    rgba = np.zeros((h, w, 4), dtype=np.float32)
    rgba[..., 3] = np.clip(1 - dist, 0, 1) ** 1.5 * 0.22 * 255
    return Image.fromarray(rgba.astype(np.uint8), "RGBA")


def ring_logo(size, ss=3):
    """The addon's emblem, size x size: a bronze compass ring with a stud at each quarter, a
    sea-blue disc inside it, and the four face buttons of a controller in the middle."""
    n = size * ss
    c = n / 2
    ink = INK + (255,)
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def disc_mask(radius, cx=c, cy=c):
        m = Image.new("L", (n, n), 0)
        ImageDraw.Draw(m).ellipse([cx - radius, cy - radius, cx + radius, cy + radius], fill=255)
        return m

    def shaded(top, bottom, y0, y1):
        """A top-to-bottom gradient between two heights, as a full-size picture."""
        rows = np.clip((np.arange(n, dtype=np.float32) - y0) / max(1.0, y1 - y0), 0, 1)[:, None]
        rgb = np.asarray(top, np.float32) * (1 - rows) + np.asarray(bottom, np.float32) * rows
        return Image.fromarray(np.broadcast_to(rgb[:, None, :], (n, n, 3)).astype(np.uint8), "RGB")

    # Studs first, so the ring overlaps their inner halves: a faceted diamond at each quarter
    # and a smaller one between.
    for step in range(8):
        angle = math.radians(step * 45 - 90)
        major = step % 2 == 0
        reach, half = (0.418 if major else 0.392) * n, (0.082 if major else 0.040) * n
        sx, sy = c + math.cos(angle) * reach, c + math.sin(angle) * reach
        corners = [(sx, sy - half), (sx + half, sy), (sx, sy + half), (sx - half, sy)]
        d.polygon(corners, fill=ink)
        inset = half * 0.86
        top, right, bottom, left = (sx, sy - inset), (sx + inset, sy), (sx, sy + inset), (sx - inset, sy)
        d.polygon([top, (sx, sy), left], fill=(240, 214, 152, 255))     # lit from the upper left
        d.polygon([top, right, (sx, sy)], fill=(196, 160, 96, 255))
        d.polygon([left, (sx, sy), bottom], fill=(150, 112, 60, 255))
        d.polygon([(sx, sy), right, bottom], fill=(92, 66, 34, 255))

    # The ring.
    outer, inner = 0.392 * n, 0.305 * n
    band = subtract(disc_mask(outer), disc_mask(inner))
    img.paste(ink, mask=disc_mask(outer + 0.008 * n))
    img.paste(shaded(BRONZE_LIGHT, BRONZE_DARK, c - outer, c + outer), mask=band)
    d = ImageDraw.Draw(img)
    for radius, colour, width in ((outer - 0.016 * n, (252, 236, 190, 150), 0.006), (inner + 0.012 * n, (40, 28, 12, 170), 0.006)):
        d.ellipse([c - radius, c - radius, c + radius, c + radius], outline=colour, width=max(1, round(width * n)))
    for tick in range(48):  # the graduations of a compass card
        angle = math.radians(tick * 7.5)
        r0, r1 = (0.326 if tick % 4 == 0 else 0.336) * n, (0.370 if tick % 4 == 0 else 0.360) * n
        d.line([(c + math.cos(angle) * r0, c + math.sin(angle) * r0), (c + math.cos(angle) * r1, c + math.sin(angle) * r1)],
               fill=(52, 36, 16, 210), width=max(1, round(0.006 * n)))

    # The disc: light in its upper middle, deep at the rim, with the ring's shadow on its edge.
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    fall = np.clip(np.hypot(xx - c, yy - (c - 0.07 * n)) / (inner * 1.15), 0, 1)[..., None] ** 1.2
    sea = np.array((96, 208, 228), np.float32) * (1 - fall) + np.array((5, 58, 88), np.float32) * fall
    img.paste(ink, mask=disc_mask(inner + 0.004 * n))
    img.paste(Image.fromarray(sea.astype(np.uint8), "RGB"), mask=disc_mask(inner - 0.006 * n))
    rim = blur_px(subtract(disc_mask(inner), disc_mask(inner - 0.045 * n)), 0.016 * n)
    img.alpha_composite(layer((0, 0, 0), ImageChops.multiply(rim, disc_mask(inner - 0.006 * n)), 0.55))

    # The four face buttons, in their colours, as they sit on a controller.
    reach, radius = 0.128 * n, 0.080 * n
    letters = ImageDraw.Draw(img)
    for name, (dx, dy) in (("Y", (0, -1)), ("X", (-1, 0)), ("B", (1, 0)), ("A", (0, 1))):
        bx, by = c + dx * reach, c + dy * reach
        shadow = blur_px(disc_mask(radius * 1.10, bx, by + 0.016 * n), 0.014 * n)
        img.alpha_composite(layer((0, 0, 0), shadow, 0.6))
        img.paste(ink, mask=disc_mask(radius + 0.011 * n, bx, by))
        colour = np.asarray(FACE_COLORS[name], np.float32)
        img.paste(shaded(np.clip(colour * 1.22 + 14, 0, 255), colour * 0.70, by - radius, by + radius), mask=disc_mask(radius, bx, by))
        gloss = blur_px(disc_mask(radius * 0.50, bx - radius * 0.18, by - radius * 0.34), 0.012 * n)
        img.alpha_composite(layer((255, 255, 255), ImageChops.multiply(gloss, disc_mask(radius, bx, by)), 0.30))
        letters = ImageDraw.Draw(img)
        f = font(max(6, int(radius * 1.25)))
        box = letters.textbbox((0, 0), name, font=f)
        at = (bx - (box[0] + box[2]) / 2, by - (box[1] + box[3]) / 2)
        letters.text((at[0], at[1] + 0.004 * n), name, font=f, fill=(10, 14, 20, 150))
        letters.text(at, name, font=f, fill=(255, 255, 255, 255))
    return img.resize((size, size), Image.LANCZOS)


def blur_px(img, radius):
    return img.filter(ImageFilter.GaussianBlur(radius))


def logo():
    """The addon's icon in the game: its own logo (make_logo.py), the same as on the store page."""
    import make_logo
    return make_logo.logo(G * SS)


def drawings(supersample=None):
    """Every drawn texture: file name -> (drawing at SS times its final size, final width, final
    height). tools/make_listing.py asks for a larger `supersample` and scales the drawings down
    less, for its large pictures."""
    global SS
    shipped = SS
    SS = supersample or shipped
    try:
        return _drawings()
    finally:
        SS = shipped


def _drawings():
    out = {}
    for shape, prefix in (("square", "Square"), ("round", "Round")):
        for part, img in button_art(shape).items():
            out[prefix + "-" + part] = (img, B, B)
    out["Round-Mask"] = (round_mask(), B, B)
    out["Square-Mask"] = (square_mask(), B, B)
    out["Round-Proc"] = (proc("round"), B, B)
    out["Square-Proc"] = (proc("square"), B, B)
    for letter in "ABXY":
        out["Glyph-" + letter] = (glyph_letter(letter), G, G)
    for name in ("Cross", "Circle", "Square", "Triangle"):
        out["Glyph-" + name] = (glyph_shape(name), G, G)
    for direction in ("Up", "Down", "Left", "Right"):
        out["Glyph-Dpad" + direction] = (glyph_dpad(direction), G, G)
    for name, direction in (("Next", "Up"), ("Prev", "Down")):
        out["Page-" + name] = (page_arrow(direction, False), G, G)
        out["Page-" + name + "-Pushed"] = (page_arrow(direction, True), G, G)
    out["Page-Plate"] = (page_plate(), PLATE_W, PLATE_H)
    for text in ("LT", "RT", "L2", "R2", "ZL", "ZR"):
        out["Badge-" + text] = (badge(text), 64, 32)
    for name, entry in ROLES.items():
        out["Role-" + name] = (role(*entry), G, G)
    out["Logo"] = (logo(), G, G)
    out["Controller"] = (controller(), PAD_TEX_W, PAD_TEX_H)
    return out


# ---------------------------------------------------------------------------
# The controller drawn behind the settings window's buttons (ConsolePad.lua): its outline only,
# from tools/art/controller-shape.png (white on black, symmetric). Shown at PAD_W x PAD_H in the
# window, the shape centred in it at PAD_SCALE window units to a pixel of the shape; ConsolePad
# puts each button's square on the shape with the same numbers. Stored at 1024 x 512.
# ---------------------------------------------------------------------------
PAD_W, PAD_H, PAD_SCALE = 704, 352, 1.04
PAD_TEX_W, PAD_TEX_H = 1024, 512


def controller():
    k = PAD_TEX_W / PAD_W
    W, H = PAD_TEX_W, PAD_TEX_H
    shape = Image.open(os.path.join(DRAWN, "controller-shape.png")).convert("L")
    w, h = round(shape.width * PAD_SCALE * k * SS), round(shape.height * PAD_SCALE * k * SS)
    body = mask(W, H)
    body.paste(shape.resize((w, h), Image.BICUBIC), ((W * SS - w) // 2, (H * SS - h) // 2))
    body = blur(body, 2).point(lambda v: 255 if v > 127 else 0)
    body = blur(body, 0.5)
    inner = blur(body.filter(ImageFilter.MinFilter(int(3 * k * SS) | 1)), 0.5)
    ring = subtract(body, inner)
    return over(
        blank(W, H),
        layer(vgradient(W, H, (36, 38, 46), (16, 17, 22)), body, 0.9),
        layer((150, 140, 118), ring, 0.8),
    )


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, (img, w, h) in drawings().items():
        save_tga(finish(img, w, h), name)
    save_tga(set_shade(), "Set-Shade")  # computed at its final size, so there is nothing to scale
    print("wrote %d textures to %s" % (len([f for f in os.listdir(OUT) if f.endswith(".tga")]), OUT))


if __name__ == "__main__":
    main()
