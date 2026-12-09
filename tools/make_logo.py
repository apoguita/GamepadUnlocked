"""Gamepad Unlocked's logo: the controller's outline (tools/art/controller-shape.png) with its D-pad
and face buttons, an open padlock in the middle, on a dark rounded tile with a gold edge.

    python tools/make_logo.py [size] [out]     (default: 400, curseforge/logo.png)

Drawn four times as large and scaled down, so the edges are smooth."""
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHAPE = os.path.join(ROOT, "tools", "art", "controller-shape.png")

GOLD = (226, 176, 74)
GOLD_DARK = (150, 104, 34)
BODY_TOP = (236, 240, 248)
BODY_BOTTOM = (168, 180, 202)
TILE_TOP = (38, 58, 98)
TILE_BOTTOM = (12, 18, 36)
FACE = {"Y": (242, 196, 48), "B": (226, 72, 62), "A": (86, 190, 84), "X": (64, 132, 230)}


def gradient(size, top, bottom):
    w, h = size
    column = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / max(h - 1, 1)
        column.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return column.resize((w, h))


def logo(size=400):
    S = size * 4
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # The tile: dark blue, lighter at the top, with a gold edge
    radius = int(S * 0.2)
    margin = int(S * 0.02)
    tile_mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(tile_mask).rounded_rectangle((margin, margin, S - margin, S - margin), radius, fill=255)
    img.paste(gradient((S, S), TILE_TOP, TILE_BOTTOM), (0, 0), tile_mask)
    edge = Image.new("L", (S, S), 0)
    ImageDraw.Draw(edge).rounded_rectangle((margin, margin, S - margin, S - margin), radius, outline=255, width=int(S * 0.016))
    img.paste(Image.new("RGB", (S, S), GOLD), (0, 0), edge)

    # The controller, as wide as most of the tile, a little below the middle
    shape = Image.open(SHAPE).convert("L")
    width = int(S * 0.82)
    scale = width / shape.width
    height = int(shape.height * scale)
    shape = shape.resize((width, height), Image.Resampling.LANCZOS)
    left, top = (S - width) // 2, int(S * 0.56 - height / 2)

    def at(x, y):
        """A point of the outline's own picture, on the logo."""
        return left + x * scale, top + y * scale

    # Its shadow, then its body
    shadow = Image.new("L", (S, S), 0)
    shadow.paste(shape, (left, top + int(S * 0.02)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(S * 0.02)).point([int(v * 0.6) for v in range(256)])
    img.paste(Image.new("RGB", (S, S), (0, 0, 0)), (0, 0), shadow)
    # A thin darker rim: the outline a little wider, under the body
    pad = int(S * 0.008)
    rim = Image.new("L", (width + 2 * pad, height + 2 * pad), 0)
    rim.paste(shape, (pad, pad))
    rim = rim.filter(ImageFilter.GaussianBlur(pad)).point([0 if v < 20 else min(255, v * 3) for v in range(256)])
    img.paste(Image.new("RGB", rim.size, (84, 96, 122)), (left - pad, top - pad), rim)
    body = gradient((width, height), BODY_TOP, BODY_BOTTOM)
    img.paste(body, (left, top), shape.filter(ImageFilter.GaussianBlur(1.5)))

    d = ImageDraw.Draw(img)

    # The D-pad: a dark cross
    cx, cy = at(98, 103)
    arm, thick = 34 * scale, 13 * scale
    dark = (44, 52, 70)
    d.rounded_rectangle((cx - arm, cy - thick, cx + arm, cy + thick), int(thick * 0.5), fill=dark)
    d.rounded_rectangle((cx - thick, cy - arm, cx + thick, cy + arm), int(thick * 0.5), fill=dark)

    # The face buttons: four coloured dots, Y on top, B right, A below, X left
    fx, fy = at(396, 103)
    step, r = 27 * scale, 13.5 * scale
    for name, (dx, dy) in {"Y": (0, -1), "B": (1, 0), "A": (0, 1), "X": (-1, 0)}.items():
        x, y = fx + dx * step, fy + dy * step
        d.ellipse((x - r - 4, y - r - 4, x + r + 4, y + r + 4), fill=(60, 66, 84))
        d.ellipse((x - r, y - r, x + r, y + r), fill=FACE[name])
        hl = r * 0.45
        d.ellipse((x - hl - r * 0.25, y - hl - r * 0.35, x + hl - r * 0.25, y + hl - r * 0.35),
                  fill=tuple(min(255, c + 60) for c in FACE[name]))

    # The sticks: two dark rings
    for sx, sy in ((170, 178), (324, 178)):
        x, y = at(sx, sy)
        r = 24 * scale
        d.ellipse((x - r, y - r, x + r, y + r), fill=(70, 78, 98))
        d.ellipse((x - r * 0.66, y - r * 0.66, x + r * 0.66, y + r * 0.66), fill=(40, 46, 62))

    # The padlock, open: its body between the sticks and the buttons, its shackle lifted and
    # swung to the right
    lx, ly = at(247, 98)
    bw, bh = S * 0.15, S * 0.12
    body_box = (lx - bw / 2, ly - bh / 2 + S * 0.03, lx + bw / 2, ly + bh / 2 + S * 0.03)
    outline = int(S * 0.012)
    shackle_w = bw * 0.62
    sx0 = lx - shackle_w / 2 + bw * 0.22
    sy_top = body_box[1] - bh * 1.05
    arc_box = (sx0, sy_top, sx0 + shackle_w, sy_top + shackle_w)
    leg = int(S * 0.026)
    # dark outline first, then gold
    for colour, extra in ((TILE_BOTTOM, outline), (GOLD, 0)):
        w = leg + extra * 2
        d.arc((arc_box[0] - extra, arc_box[1] - extra, arc_box[2] + extra, arc_box[3] + extra), 180, 360, fill=colour, width=w)
        mid = arc_box[1] + shackle_w / 2
        # right leg reaches the body; the left one stops short: it is open
        d.line((arc_box[2] - leg / 2, mid - 2, arc_box[2] - leg / 2, body_box[1] + 4), fill=colour, width=w)
        d.line((arc_box[0] + leg / 2, mid - 2, arc_box[0] + leg / 2, mid + bh * 0.18), fill=colour, width=w)
    d.rounded_rectangle((body_box[0] - outline, body_box[1] - outline, body_box[2] + outline, body_box[3] + outline),
                        int(S * 0.03), fill=TILE_BOTTOM)
    lock_body = gradient((int(bw), int(bh)), (246, 204, 104), GOLD_DARK)
    lock_mask = Image.new("L", (int(bw), int(bh)), 0)
    ImageDraw.Draw(lock_mask).rounded_rectangle((0, 0, int(bw) - 1, int(bh) - 1), int(S * 0.025), fill=255)
    img.paste(lock_body, (int(body_box[0]), int(body_box[1])), lock_mask)
    # the keyhole
    kx, ky = lx, (body_box[1] + body_box[3]) / 2 - bh * 0.08
    kr = bh * 0.14
    d.ellipse((kx - kr, ky - kr, kx + kr, ky + kr), fill=(70, 46, 12))
    d.polygon(((kx - kr * 0.55, ky), (kx + kr * 0.55, ky), (kx + kr * 0.3, ky + kr * 2.3), (kx - kr * 0.3, ky + kr * 2.3)), fill=(70, 46, 12))

    # Nothing outside the tile
    alpha = ImageChops.multiply(img.getchannel("A"), tile_mask)
    img.putalpha(alpha)
    return img.resize((size, size), Image.Resampling.LANCZOS)


if __name__ == "__main__":
    size = int(sys.argv[1]) if len(sys.argv) > 1 else 400
    out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "curseforge", "logo-new.png")
    logo(size).save(out)
    print(out)
