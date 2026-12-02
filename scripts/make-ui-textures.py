#!/usr/bin/env python3
"""Generates Trunkfall's UI texture set (warm cheese-and-wood cartoon style).

    python3 scripts/make-ui-textures.py               # writes assets/ui/*.png + slices.json
                                                      # + src/client/UI/SkinSlices.luau
    python3 scripts/make-ui-textures.py --preview DIR # also renders sheet.png and the
                                                      # shop / lobby mocks into DIR

Needs Pillow and numpy (`pip install pillow numpy`). Deterministic and headless:
every random number comes from a fixed seed, every shape is drawn at 4x and
box-downsampled (crisp anti-aliased edges). One light direction for the whole
set: from the top-left.

Every 9-slice texture records in slices.json (and SkinSlices.luau, which the
client reads through UI/Skin):
    size   [w, h]            texture size in px
    center [x0, y0, x1, y1]  SliceCenter rect (Roblox Rect.new(x0, y0, x1, y1))
    pad    [l, t, r, b]      transparent margin around the visible frame (drop
                             shadow / glow); the skin draws the image this much
                             bigger than its GuiObject so the frame edge matches
    scale  number            preferred SliceScale (design px per texture px)
    inset  [l, t, r, b]      (bars only) where the fill sits inside the frame
Upload: the files are listed in assets/models/manifest.json (type Image) and the
"Upload assets" workflow writes their ids into src/shared/Config/AssetIds.luau.
"""

import json
import math
import os
import sys

try:
    import numpy as np
    from PIL import Image, ImageDraw, ImageFont
except ImportError:  # pragma: no cover
    sys.exit("make-ui-textures.py needs Pillow and numpy: pip install pillow numpy")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "assets", "ui")
SLICES_JSON = os.path.join(OUT_DIR, "slices.json")
SLICES_LUAU = os.path.join(ROOT, "src", "client", "UI", "SkinSlices.luau")
MANIFEST = os.path.join(ROOT, "assets", "models", "manifest.json")

SS = 4  # supersampling factor
LIGHT = (-0.55, -0.83)  # direction towards the light (image coords, y down): top-left

F32 = np.float32

# ---------------------------------------------------------------- palette

INK = (54, 32, 16)
OUTLINE = (58, 34, 17)
SHADOW = (30, 16, 6)
WHITE = (255, 255, 255)
CREAM = (255, 244, 214)
GOLD_HI = (255, 240, 170)
GOLD = (255, 204, 51)
GOLD_DEEP = (196, 128, 22)
PINK = (242, 167, 181)


def rgb(c):
    return np.array(c[:3], F32) / 255.0


def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def lighten(c, t):
    return lerp(c, WHITE, t)


def darken(c, t):
    return lerp(c, (0, 0, 0), t)


# ---------------------------------------------------------------- canvas


class Canvas:
    """RGBA float canvas at SS x the final size (straight alpha)."""

    def __init__(self, w, h):
        self.w, self.h = w, h
        self.W, self.H = w * SS, h * SS
        self.rgb = np.zeros((self.H, self.W, 3), F32)
        self.a = np.zeros((self.H, self.W), F32)
        ys, xs = np.mgrid[0 : self.H, 0 : self.W].astype(F32)
        # pixel centres in FINAL px units
        self.X = (xs + 0.5) / SS
        self.Y = (ys + 0.5) / SS

    # colour: an (r, g, b) tuple 0..255 or an HxWx3 float array 0..1
    def paint(self, color, mask, opacity=1.0):
        a = np.clip(mask * opacity, 0, 1).astype(F32)
        c = rgb(color) if isinstance(color, tuple) else color
        out_a = a + self.a * (1 - a)
        safe = np.where(out_a > 1e-6, out_a, 1)[..., None]
        self.rgb = (c * a[..., None] + self.rgb * (self.a * (1 - a))[..., None]) / safe
        self.a = out_a

    # paints only where the canvas is already opaque (keeps alpha)
    def tint(self, color, mask, opacity=1.0):
        a = np.clip(mask * opacity, 0, 1)[..., None]
        c = rgb(color) if isinstance(color, tuple) else color
        self.rgb = self.rgb * (1 - a) + c * a

    def erase(self, mask):
        self.a = self.a * (1 - np.clip(mask, 0, 1))

    def image(self):
        pre = np.concatenate([self.rgb * self.a[..., None], self.a[..., None]], axis=2)
        pre = pre.reshape(self.h, SS, self.w, SS, 4).mean(axis=(1, 3))
        a = pre[..., 3:4]
        col = np.where(a > 1e-6, pre[..., :3] / np.maximum(a, 1e-6), 0)
        out = np.concatenate([col, a], axis=2)
        out = np.clip(np.round(out * 255), 0, 255).astype(np.uint8)
        # fully transparent pixels: zero colour (smaller, deterministic PNGs)
        out[out[..., 3] == 0] = 0
        return Image.fromarray(out, "RGBA")


# ---------------------------------------------------------------- masks


def _draw(c):
    img = Image.new("L", (c.W, c.H), 0)
    return img, ImageDraw.Draw(img)


def _np(img):
    return np.asarray(img, dtype=F32) / 255.0


def _s(v):
    return [x * SS for x in v]


def m_rrect(c, x0, y0, x1, y1, r):
    img, d = _draw(c)
    d.rounded_rectangle(_s([x0, y0, x1, y1]), radius=r * SS, fill=255)
    return _np(img)


def m_rrect_top(c, x0, y0, x1, y1, r):
    """Rounded top corners only."""
    img, d = _draw(c)
    d.rounded_rectangle(_s([x0, y0, x1, y1]), radius=r * SS, fill=255, corners=(True, True, False, False))
    return _np(img)


def m_ellipse(c, cx, cy, rx, ry=None):
    ry = rx if ry is None else ry
    img, d = _draw(c)
    d.ellipse(_s([cx - rx, cy - ry, cx + rx, cy + ry]), fill=255)
    return _np(img)


def m_poly(c, pts):
    img, d = _draw(c)
    d.polygon([(x * SS, y * SS) for x, y in pts], fill=255)
    return _np(img)


def m_line(c, pts, width, caps=True):
    img, d = _draw(c)
    d.line([(x * SS, y * SS) for x, y in pts], fill=255, width=int(width * SS), joint="curve")
    if caps:
        r = width * SS / 2
        for x, y in (pts[0], pts[-1]):
            d.ellipse([x * SS - r, y * SS - r, x * SS + r, y * SS + r], fill=255)
    return _np(img)


def m_arc(c, cx, cy, r, a0, a1, width):
    img, d = _draw(c)
    d.arc(_s([cx - r, cy - r, cx + r, cy + r]), a0, a1, fill=255, width=int(width * SS))
    return _np(img)


def m_rot_rect(c, cx, cy, w, h, deg, r=0):
    """Rotated rectangle (r > 0 rounds it with a blur threshold)."""
    a = math.radians(deg)
    ca, sa = math.cos(a), math.sin(a)
    pts = []
    for px, py in ((-w / 2, -h / 2), (w / 2, -h / 2), (w / 2, h / 2), (-w / 2, h / 2)):
        pts.append((cx + px * ca - py * sa, cy + px * sa + py * ca))
    m = m_poly(c, pts)
    return roundify(m, r) if r else m


def union(*ms):
    out = ms[0]
    for m in ms[1:]:
        out = np.maximum(out, m)
    return out


def sub(a, b):
    return np.clip(a - b, 0, 1)


def inter(a, b):
    return a * b


# ---------------------------------------------------------------- filters


def _box1(a, r, axis):
    if r <= 0:
        return a
    a = np.moveaxis(a, axis, 0)
    n = a.shape[0]
    p = np.pad(a, [(r, r)] + [(0, 0)] * (a.ndim - 1))
    cs = np.cumsum(p, axis=0, dtype=np.float64)
    cs = np.concatenate([np.zeros((1,) + cs.shape[1:]), cs], axis=0)
    out = (cs[2 * r + 1 : 2 * r + 1 + n] - cs[:n]) / (2 * r + 1)
    return np.moveaxis(out.astype(F32), 0, axis)


def blur(m, sigma):
    """Gaussian-ish blur (3 box passes); sigma in FINAL px."""
    r = max(0, int(round(sigma * SS)))
    for _ in range(3):
        m = _box1(_box1(m, r, 0), r, 1)
    return m


def shift(m, dx, dy):
    """Shift by final px (zero fill)."""
    sx, sy = int(round(dx * SS)), int(round(dy * SS))
    out = np.zeros_like(m)
    H, W = m.shape[:2]
    ys0, ys1 = max(0, sy), min(H, H + sy)
    xs0, xs1 = max(0, sx), min(W, W + sx)
    out[ys0:ys1, xs0:xs1] = m[ys0 - sy : ys1 - sy, xs0 - sx : xs1 - sx]
    return out


def dilate(m, r):
    """Dilate by r final px (alternating square / cross steps ~ a disk)."""
    steps = int(round(r * SS))
    out = m
    for i in range(steps):
        p = np.pad(out, 1)
        if i % 2 == 0:
            out = np.maximum.reduce(
                [p[1:-1, 1:-1], p[:-2, 1:-1], p[2:, 1:-1], p[1:-1, :-2], p[1:-1, 2:]]
            )
        else:
            out = np.maximum.reduce(
                [p[1:-1, 1:-1], p[:-2, :-2], p[:-2, 2:], p[2:, :-2], p[2:, 2:], p[:-2, 1:-1], p[2:, 1:-1], p[1:-1, :-2], p[1:-1, 2:]]
            )
    return out


def erode(m, r):
    return 1 - dilate(1 - m, r)


def roundify(m, r):
    """Rounds sharp corners: blur, then re-threshold with a soft edge."""
    b = blur(m, r * 0.5)
    return np.clip((b - 0.5) * 6 + 0.5, 0, 1)


def emboss(c, mask, width, hi=0.45, lo=0.35, clip=None, light=LIGHT):
    """Pillow bevel lit from the light direction, painted inside `mask`."""
    b = blur(mask, width)
    gy, gx = np.gradient(b)
    s = -(gx * light[0] + gy * light[1]) * (width * SS * 2.5)
    region = mask if clip is None else clip
    c.tint(WHITE, np.clip(s, 0, 1) * region, hi)
    c.tint(SHADOW, np.clip(-s, 0, 1) * region, lo)


def inner_shadow(c, mask, width, dx=0, dy=0, color=SHADOW, opacity=0.5):
    inv = shift(blur(1 - mask, width), dx, dy)
    c.tint(color, inv * mask, opacity)


def drop_shadow(c, mask, dx, dy, sigma, opacity=0.5, color=SHADOW):
    c.paint(color, blur(shift(mask, dx, dy), sigma), opacity)


def glow(c, mask, sigma, color, opacity):
    c.paint(color, np.clip(blur(mask, sigma) * 1.6, 0, 1), opacity)


# ---------------------------------------------------------------- fills


def vgrad(c, stops, y0=None, y1=None):
    """Vertical gradient: stops = [(t, color), ...] between y0 and y1 (final px)."""
    y0 = 0 if y0 is None else y0
    y1 = c.h if y1 is None else y1
    t = np.clip((c.Y - y0) / max(1e-6, y1 - y0), 0, 1)
    ts = [s[0] for s in stops]
    out = np.zeros((c.H, c.W, 3), F32)
    for ch in range(3):
        out[..., ch] = np.interp(t, ts, [s[1][ch] / 255.0 for s in stops])
    return out


def radial(c, cx, cy, r, stops):
    t = np.clip(np.hypot(c.X - cx, c.Y - cy) / r, 0, 1)
    ts = [s[0] for s in stops]
    out = np.zeros((c.H, c.W, 3), F32)
    for ch in range(3):
        out[..., ch] = np.interp(t, ts, [s[1][ch] / 255.0 for s in stops])
    return out


def value_noise(c, cell_x, cell_y, seed, wrap_x=False):
    """Smooth noise 0..1, cells of cell_x x cell_y final px (bicubic).
    wrap_x: seamless left-right (the canvas width must be a multiple of cell_x)."""
    rng = np.random.default_rng(seed)
    gw = max(2, int(math.ceil(c.w / cell_x)))
    gh = max(2, int(math.ceil(c.h / cell_y)))
    grid = rng.random((gh + 4, gw + 4)).astype(F32)
    lead = 0
    if wrap_x:
        core = grid[:, :gw]
        grid = np.concatenate([core[:, -2:], core, core[:, :4]], axis=1)
        lead = 2
    img = Image.fromarray((grid * 255).astype(np.uint8), "L")
    big = img.resize((grid.shape[1] * cell_x * SS, grid.shape[0] * cell_y * SS), Image.BICUBIC)
    arr = np.asarray(big, dtype=F32) / 255.0
    x0 = lead * cell_x * SS
    return arr[: c.H, x0 : x0 + c.W]


def wood(c, direction, seed, light=(196, 136, 78), dark=(132, 82, 42), freq=0.55):
    """Wood grain RGB array; direction 'h' (grain along x) or 'v'."""
    if direction == "h":
        n1 = value_noise(c, 48, 10, seed)
        n2 = value_noise(c, 160, 3, seed + 1)
        u, v = c.X, c.Y
    else:
        n1 = value_noise(c, 10, 48, seed)
        n2 = value_noise(c, 3, 160, seed + 1)
        u, v = c.Y, c.X
    t = v * freq + n1 * 7.0 + np.sin(u * 0.045 + n1 * 3) * 1.4
    g = 0.5 + 0.5 * np.sin(t)
    g = g ** 2.2
    streak = (n2 - 0.5) * 0.55
    k = np.clip(g * 0.75 + 0.15 + streak, 0, 1)[..., None]
    return rgb(dark) * (1 - k) + rgb(light) * k


# ---------------------------------------------------------------- registry

TEXTURES = {}  # name -> {"img": Image, "slice": {...} or None, "group": str}


def save(name, canvas, group, slice_info=None):
    TEXTURES[name] = {"img": canvas.image(), "slice": slice_info, "group": group}


def slice_rec(size, center, pad, scale, **extra):
    d = {"size": list(size), "center": list(center), "pad": list(pad), "scale": scale}
    d.update(extra)
    return d


# ---------------------------------------------------------------- shared pieces


def rivet(c, x, y, r):
    m = m_ellipse(c, x, y, r)
    drop_shadow(c, m, 0.8, 1.5, 1.2, 0.55)
    c.paint(OUTLINE, m_ellipse(c, x, y, r + 1.2))
    c.paint(radial(c, x - r * 0.35, y - r * 0.4, r * 1.6, [(0, (255, 246, 200)), (0.45, (232, 178, 70)), (1, (130, 80, 22))]), m)
    c.paint(WHITE, m_ellipse(c, x - r * 0.35, y - r * 0.4, r * 0.32, r * 0.22), 0.85)


def gem(c, x, y, r, color, sides=8, rot=22.5):
    pts = [(x + r * math.cos(math.radians(rot + i * 360 / sides)), y + r * math.sin(math.radians(rot + i * 360 / sides))) for i in range(sides)]
    m = m_poly(c, pts)
    drop_shadow(c, m, 0.8, 1.6, 1.4, 0.6)
    c.paint(OUTLINE, dilate(m, 1.2))
    # gold setting
    c.paint(radial(c, x - r * 0.3, y - r * 0.3, r * 1.5, [(0, GOLD_HI), (0.6, GOLD), (1, GOLD_DEEP)]), m)
    inner = [(x + r * 0.68 * math.cos(math.radians(rot + i * 360 / sides)), y + r * 0.68 * math.sin(math.radians(rot + i * 360 / sides))) for i in range(sides)]
    mi = m_poly(c, inner)
    c.paint(radial(c, x - r * 0.25, y - r * 0.3, r * 1.1, [(0, lighten(color, 0.6)), (0.5, color), (1, darken(color, 0.45))]), mi)
    # facets: light upper-left wedges, dark lower-right
    for i in range(sides):
        a0 = rot + i * 360 / sides
        a1 = rot + (i + 1) * 360 / sides
        mid = math.radians((a0 + a1) / 2)
        p = [(x, y), inner[i], inner[(i + 1) % sides]]
        lit = -(math.cos(mid) * LIGHT[0] + math.sin(mid) * LIGHT[1])
        fm = m_poly(c, p)
        if lit < 0:
            c.tint(WHITE, fm * mi, min(0.4, -lit * 0.4))
        else:
            c.tint(SHADOW, fm * mi, min(0.35, lit * 0.35))
    c.paint(WHITE, m_ellipse(c, x - r * 0.25, y - r * 0.32, r * 0.2, r * 0.13), 0.9)


def sparkle(c, x, y, r, opacity=1.0):
    pts = []
    for i in range(8):
        a = math.radians(i * 45 - 90)
        rr = r if i % 2 == 0 else r * 0.22
        pts.append((x + rr * math.cos(a), y + rr * math.sin(a)))
    m = m_poly(c, pts)
    glow(c, m, r * 0.35, (255, 250, 210), 0.6 * opacity)
    c.paint(WHITE, m, opacity)


# ---------------------------------------------------------------- panels


def make_panel(name, dark):
    W = H = 512
    c = Canvas(W, H)
    x0, y0, x1, y1 = 14, 12, W - 14, H - 24
    R = 44
    F = 46  # frame width (incl. outline)
    outer = m_rrect(c, x0, y0, x1, y1, R)
    drop_shadow(c, outer, 0, 9, 9, 0.55)
    c.paint(OUTLINE, outer)
    frame_m = m_rrect(c, x0 + 4, y0 + 4, x1 - 4, y1 - 4, R - 4)
    if dark:
        wl, wd = (124, 80, 48), (70, 42, 24)
    else:
        wl, wd = (204, 144, 84), (138, 86, 44)
    wh = wood(c, "h", 11 if not dark else 21, wl, wd)
    wv = wood(c, "v", 12 if not dark else 22, wl, wd)
    dx = np.minimum(c.X - x0, x1 - c.X)
    dy = np.minimum(c.Y - y0, y1 - c.Y)
    horiz = (dy < dx)[..., None]
    c.paint(np.where(horiz, wh, wv), frame_m)
    # mitre seams
    seam = np.clip(1.2 - np.abs(dx - dy) * SS / 2.2, 0, 1) * (np.minimum(dx, dy) < F) * frame_m
    c.tint(SHADOW, seam, 0.45)
    emboss(c, frame_m, 5, 0.5, 0.45)
    # top sheen on the wood
    c.tint(WHITE, frame_m * np.clip(1 - (c.Y - y0) / 40, 0, 1), 0.12)
    # carved groove halfway into the frame
    g = 20
    ring_o = m_rrect(c, x0 + g, y0 + g, x1 - g, y1 - g, R - g + 4)
    ring_i = m_rrect(c, x0 + g + 3, y0 + g + 3, x1 - g - 3, y1 - g - 3, R - g + 1)
    groove = sub(ring_o, ring_i)
    c.tint(lighten(wl, 0.35), shift(groove, 1.2, 1.2) * frame_m, 0.55)
    c.tint(darken(wd, 0.45), groove, 0.85)
    # inner parchment / leather
    ix0, iy0, ix1, iy1 = x0 + F, y0 + F, x1 - F, y1 - F
    inner = m_rrect(c, ix0, iy0, ix1, iy1, 16)
    c.paint(OUTLINE, m_rrect(c, ix0 - 3, iy0 - 3, ix1 + 3, iy1 + 3, 19))
    # brass bead between wood and parchment
    bead = sub(m_rrect(c, ix0 - 2, iy0 - 2, ix1 + 2, iy1 + 2, 18), inner)
    c.paint(vgrad(c, [(0, GOLD_HI), (0.5, GOLD), (1, GOLD_DEEP)], iy0, iy1), bead)
    if dark:
        base = vgrad(c, [(0, (74, 50, 32)), (1, (46, 30, 18))], iy0, iy1)
        n = value_noise(c, 22, 22, 31)[..., None]
        base = base * (0.9 + 0.2 * n)
    else:
        base = vgrad(c, [(0, (255, 248, 224)), (0.6, (253, 238, 202)), (1, (244, 222, 178))], iy0, iy1)
        n = value_noise(c, 26, 26, 41)[..., None]
        n2 = value_noise(c, 6, 6, 42)[..., None]
        base = base * (0.95 + 0.07 * n + 0.03 * n2)
    c.paint(np.clip(base, 0, 1), inner)
    inner_shadow(c, inner, 7, 0, 3, SHADOW if dark else (120, 70, 30), 0.65 if dark else 0.42)
    # rivets in the corners of the frame
    rr = 8.5
    for (px, py) in ((x0 + F / 2 + 4, y0 + F / 2 + 4), (x1 - F / 2 - 4, y0 + F / 2 + 4), (x0 + F / 2 + 4, y1 - F / 2 - 4), (x1 - F / 2 - 4, y1 - F / 2 - 4)):
        rivet(c, px, py, rr)
    pad = (x0, y0, W - x1, H - y1)
    center = (x0 + R + 26, y0 + R + 26, x1 - R - 26, y1 - R - 26)
    save(name, c, "panels", slice_rec((W, H), center, pad, 0.42))


# ---------------------------------------------------------------- buttons

BUTTON_COLORS = {
    # face top, face bottom, lip, outline
    "primary": ((255, 226, 110), (246, 168, 28), (178, 104, 12), (96, 52, 10)),
    "secondary": ((255, 250, 232), (236, 216, 172), (176, 146, 98), (92, 62, 34)),
    "danger": ((255, 128, 110), (214, 52, 42), (140, 26, 22), (86, 18, 14)),
    "robux": ((150, 232, 120), (52, 168, 70), (26, 108, 44), (18, 66, 28)),
    "tint": ((255, 255, 255), (214, 214, 214), (150, 150, 150), (70, 70, 70)),
}


def button_body(c, box, R, cols, state, glow_color=None):
    x0, y0, x1, y1 = box
    top, bot, lipc, line = cols
    lip = 9 if state != "pressed" else 4
    press = 0 if state != "pressed" else 4
    if state == "hover":
        top, bot = lighten(top, 0.18), lighten(bot, 0.12)
    elif state == "pressed":
        top, bot = darken(top, 0.06), darken(bot, 0.1)
    outer = m_rrect(c, x0, y0 + press, x1, y1, R)
    if state == "pressed":
        drop_shadow(c, outer, 0, 2, 2.5, 0.45)
    else:
        drop_shadow(c, outer, 0, 6, 5, 0.5)
    if state == "hover":
        glow(c, outer, 5, glow_color or (255, 236, 150), 0.55)
    c.paint(line, outer)
    body = m_rrect(c, x0 + 4, y0 + 4 + press, x1 - 4, y1 - 4, R - 4)
    c.paint(lipc, body)
    face = m_rrect(c, x0 + 4, y0 + 4 + press, x1 - 4, y1 - 4 - lip, R - 4)
    fy0, fy1 = y0 + 4 + press, y1 - 4 - lip
    c.paint(vgrad(c, [(0, top), (0.55, lerp(top, bot, 0.55)), (1, bot)], fy0, fy1), face)
    # lip shading: darker toward the bottom
    lipm = sub(body, face)
    c.tint(darken(lipc, 0.3), lipm * np.clip((c.Y - (fy1 - 2)) / (lip + 4), 0, 1), 0.6)
    emboss(c, face, 3.2, 0.35, 0.28)
    # inner glossy highlight on the upper half
    hl = m_rrect(c, x0 + 14, fy0 + 5, x1 - 14, fy0 + (fy1 - fy0) * 0.48, (R - 12))
    c.tint(WHITE, hl * np.clip(1 - (c.Y - fy0 - 5) / ((fy1 - fy0) * 0.48), 0, 1) ** 0.8, 0.55 if state != "pressed" else 0.3)
    # crisp top rim light
    rim = sub(face, shift(face, 0, 2.2))
    c.tint(WHITE, rim, 0.6)
    if state == "pressed":
        inner_shadow(c, face, 4, 0, 2.5, SHADOW, 0.35)
    return face


def make_buttons():
    W, H = 256, 128
    box = (10, 8, 246, 112)
    R = 30
    for variant, cols in BUTTON_COLORS.items():
        for state in ("normal", "hover", "pressed"):
            c = Canvas(W, H)
            gc = {"primary": (255, 236, 150), "secondary": (255, 250, 220), "danger": (255, 170, 150), "robux": (190, 255, 170), "tint": (255, 255, 255)}[variant]
            button_body(c, box, R, cols, state, gc)
            name = f"ui_btn_{variant}" + ("" if state == "normal" else f"_{state}")
            pad = (box[0], box[1], W - box[2], H - box[3])
            center = (box[0] + R + 6, box[1] + R + 4, box[2] - R - 6, box[3] - R - 12)
            save(name, c, "buttons", slice_rec((W, H), center, pad, 0.42))


def make_tabs():
    W, H = 256, 128
    for active in (True, False):
        c = Canvas(W, H)
        y0 = 8 if active else 18
        x0, x1, y1 = 10, 246, 128
        R = 26
        outer = m_rrect_top(c, x0, y0, x1, y1 + 20, R)
        outer = outer * (c.Y < y1)
        drop_shadow(c, outer, 0, -1, 4, 0.35)
        c.paint(OUTLINE, outer)
        face = m_rrect_top(c, x0 + 4, y0 + 4, x1 - 4, y1 + 20, R - 4) * (c.Y < y1)
        if active:
            c.paint(vgrad(c, [(0, (255, 232, 130)), (0.6, (255, 200, 50)), (1, (240, 160, 26))], y0, y1), face)
            emboss(c, face, 3, 0.4, 0.2)
            hl = m_rrect(c, x0 + 14, y0 + 8, x1 - 14, y0 + 40, 18)
            c.tint(WHITE, hl * np.clip(1 - (c.Y - y0 - 8) / 32, 0, 1), 0.5)
            rim = sub(face, shift(face, 0, 2.2))
            c.tint(WHITE, rim, 0.65)
            # a little cheese hole pair
            for hx, hy, hr in ((206, y0 + 30, 7), (222, y0 + 50, 4)):
                hm = m_ellipse(c, hx, hy, hr, hr * 0.8)
                c.tint((214, 140, 24), hm, 0.8)
                inner_shadow(c, hm, 1.6, 0, 1.5, (150, 90, 10), 0.6)
        else:
            c.paint(vgrad(c, [(0, (236, 214, 170)), (1, (196, 166, 118))], y0, y1), face)
            emboss(c, face, 3, 0.3, 0.2)
            rim = sub(face, shift(face, 0, 2))
            c.tint(WHITE, rim, 0.4)
            # shaded bottom: tucked behind the content
            c.tint(SHADOW, face * np.clip((c.Y - (y1 - 30)) / 30, 0, 1), 0.25)
        name = "ui_tab_active" if active else "ui_tab_inactive"
        pad = (x0, y0, W - x1, 0)
        center = (x0 + R + 6, y0 + R + 6, x1 - R - 6, H - 8)
        save(name, c, "tabs", slice_rec((W, H), center, pad, 0.42))


# ---------------------------------------------------------------- cards

RARITY = {
    "common": ((236, 236, 230), (176, 176, 170), (104, 104, 100)),
    "rare": ((178, 222, 255), (78, 168, 255), (28, 84, 176)),
    "epic": ((226, 190, 255), (179, 107, 255), (92, 40, 164)),
    "legendary": ((255, 240, 160), (255, 170, 46), (172, 92, 10)),
}


def make_cards():
    W = H = 256
    x0, y0, x1, y1 = 10, 8, 246, 244
    R = 28
    # base: tintable rounded body (ImageColor3 = the card colour)
    c = Canvas(W, H)
    outer = m_rrect(c, x0, y0, x1, y1, R)
    drop_shadow(c, outer, 0, 5, 4, 0.45)
    c.paint(vgrad(c, [(0, (255, 255, 255)), (1, (226, 226, 226))], y0, y1), outer)
    n = value_noise(c, 10, 10, 77)
    c.tint((200, 200, 200), outer * n, 0.12)
    inner_shadow(c, outer, 6, 0, 2, (90, 90, 90), 0.35)
    pad = (x0, y0, W - x1, H - y1)
    center = (x0 + R + 22, y0 + R + 22, x1 - R - 22, y1 - R - 22)
    save("ui_card_base", c, "cards", slice_rec((W, H), center, pad, 0.4))
    for rar, (hi, mid, lo) in RARITY.items():
        c = Canvas(W, H)
        outer = m_rrect(c, x0, y0, x1, y1, R)
        t = 13
        inner = m_rrect(c, x0 + t, y0 + t, x1 - t, y1 - t, R - t + 4)
        ring = sub(outer, inner)
        # rarity glow inward
        glow_in = np.clip(blur(1 - inner, 12) * 1.4, 0, 1) * inner
        c.paint(mid, glow_in, 0.55)
        c.paint(OUTLINE, ring)
        c.paint(OUTLINE, sub(m_rrect(c, x0 + t - 2, y0 + t - 2, x1 - t + 2, y1 - t + 2, R - t + 6), inner))
        metal = sub(m_rrect(c, x0 + 3, y0 + 3, x1 - 3, y1 - 3, R - 3), m_rrect(c, x0 + t - 1, y0 + t - 1, x1 - t + 1, y1 - t + 1, R - t + 5))
        diag = np.clip(((c.X - x0) + (c.Y - y0)) / ((x1 - x0) + (y1 - y0)), 0, 1)
        col = np.zeros((c.H, c.W, 3), F32)
        for ch in range(3):
            col[..., ch] = np.interp(diag, [0, 0.45, 1], [hi[ch] / 255, mid[ch] / 255, lo[ch] / 255])
        c.paint(col, metal)
        emboss(c, metal, 2.5, 0.55, 0.4)
        # fine inner groove
        gr = sub(m_rrect(c, x0 + 7, y0 + 7, x1 - 7, y1 - 7, R - 7), m_rrect(c, x0 + 8.5, y0 + 8.5, x1 - 8.5, y1 - 8.5, R - 8.5))
        c.tint(darken(lo, 0.3), gr, 0.6)
        c.tint(WHITE, shift(gr, 1, 1) * metal, 0.35)
        if rar == "rare":
            for (px, py) in ((x0 + 20, y0 + 20), (x1 - 20, y0 + 20), (x0 + 20, y1 - 20), (x1 - 20, y1 - 20)):
                rivet(c, px, py, 6)
        elif rar == "epic":
            for (px, py) in ((x0 + 20, y0 + 20), (x1 - 20, y0 + 20), (x0 + 20, y1 - 20), (x1 - 20, y1 - 20)):
                gem(c, px, py, 9, (190, 120, 255), sides=4, rot=0)
        elif rar == "legendary":
            for (px, py) in ((x0 + 21, y0 + 21), (x1 - 21, y0 + 21), (x0 + 21, y1 - 21), (x1 - 21, y1 - 21)):
                gem(c, px, py, 14, (255, 60, 84), sides=8)
            # crest at the top centre (stays put: the slice centre stretches around it? no:
            # the top edge stretches, so keep the crest off the frame) -> sparkles in corners
            sparkle(c, x0 + 40, y0 + 8, 7, 0.9)
            sparkle(c, x1 - 8, y0 + 40, 6, 0.8)
        pad = (x0, y0, W - x1, H - y1)
        center = (x0 + R + 22, y0 + R + 22, x1 - R - 22, y1 - R - 22)
        save(f"ui_card_{rar}", c, "cards", slice_rec((W, H), center, pad, 0.4))


# ---------------------------------------------------------------- tags, ribbon, bar, misc


def make_price_tag():
    W, H = 256, 128
    c = Canvas(W, H)
    pts = [(44, 24), (240, 24), (240, 100), (44, 100), (12, 62)]
    body = roundify(m_poly(c, pts), 8)
    drop_shadow(c, body, 0, 5, 4, 0.5)
    c.paint(OUTLINE, dilate(body, 4))
    c.paint(vgrad(c, [(0, (255, 232, 130)), (0.6, (255, 200, 52)), (1, (232, 150, 24))], 24, 100), body)
    emboss(c, body, 3, 0.45, 0.3)
    # stitched inner line
    inner = roundify(m_poly(c, [(50, 32), (232, 32), (232, 92), (50, 92), (22, 62)]), 6)
    edge = sub(inner, erode(inner, 1.4))
    c.tint((176, 104, 12), edge, 0.7)
    hl = m_rrect(c, 50, 30, 232, 54, 10)
    c.tint(WHITE, hl * np.clip(1 - (c.Y - 30) / 24, 0, 1), 0.45)
    # hole + eyelet
    eye = m_ellipse(c, 36, 62, 9)
    c.paint(vgrad(c, [(0, (255, 248, 210)), (1, (170, 120, 40))], 53, 71), eye)
    c.paint(OUTLINE, m_ellipse(c, 36, 62, 5.5))
    c.erase(m_ellipse(c, 36, 62, 4.2))
    pad = (12, 24, W - 240 - 4, H - 100 - 4)
    center = (64, 46, 214, 80)
    save("ui_price_tag", c, "tags", slice_rec((W, H), center, (8, 20, 12, 22), 0.45))


def make_badge():
    W, H = 128, 64
    c = Canvas(W, H)
    x0, y0, x1, y1 = 6, 6, 122, 54
    R = 24
    outer = m_rrect(c, x0, y0, x1, y1, R)
    drop_shadow(c, outer, 0, 3, 2.5, 0.45)
    c.paint((70, 70, 70), outer)
    face = m_rrect(c, x0 + 3, y0 + 3, x1 - 3, y1 - 3, R - 3)
    c.paint(vgrad(c, [(0, (255, 255, 255)), (1, (200, 200, 200))], y0, y1), face)
    emboss(c, face, 2.5, 0.4, 0.25)
    hl = m_rrect(c, x0 + 9, y0 + 6, x1 - 9, y0 + 22, 8)
    c.tint(WHITE, hl * np.clip(1 - (c.Y - y0 - 6) / 16, 0, 1), 0.6)
    save("ui_badge", c, "tags", slice_rec((W, H), (x0 + R + 4, y0 + 16, x1 - R - 4, y1 - 16), (x0, y0, W - x1, H - y1), 0.4))


def make_ribbon():
    W, H = 512, 128
    c = Canvas(W, H)
    red_hi, red, red_lo = (255, 120, 96), (214, 64, 52), (138, 30, 26)
    # tails (behind)
    for side in (-1, 1):
        if side < 0:
            tail = [(10, 46), (96, 46), (96, 112), (10, 112), (34, 79)]
            fold = [(70, 96), (96, 96), (96, 112)]
        else:
            tail = [(416, 46), (502, 46), (478, 79), (502, 112), (416, 112)]
            fold = [(416, 96), (442, 96), (416, 112)]
        tm = m_poly(c, tail)
        drop_shadow(c, tm, 0, 4, 3, 0.45)
        c.paint(OUTLINE, dilate(tm, 3.5))
        c.paint(vgrad(c, [(0, darken(red, 0.12)), (1, red_lo)], 46, 112), tm)
        emboss(c, tm, 2.5, 0.3, 0.3)
        fm = m_poly(c, fold)
        c.paint(OUTLINE, dilate(fm, 2))
        c.paint(darken(red_lo, 0.35), fm)
    band = m_rrect(c, 60, 18, 452, 98, 10)
    drop_shadow(c, band, 0, 5, 4, 0.5)
    c.paint(OUTLINE, dilate(band, 4))
    c.paint(vgrad(c, [(0, red_hi), (0.45, red), (1, darken(red, 0.25))], 18, 98), band)
    emboss(c, band, 3.5, 0.4, 0.35)
    # gold trims
    for ty in (26, 88):
        tm = m_rrect(c, 66, ty - 2.2, 446, ty + 2.2, 2)
        c.paint(vgrad(c, [(0, GOLD_HI), (1, GOLD_DEEP)], ty - 2.2, ty + 2.2), tm)
        c.tint(SHADOW, shift(tm, 0, 1.5) * sub(band, tm), 0.25)
    hl = m_rrect(c, 70, 30, 442, 52, 8)
    c.tint(WHITE, hl * np.clip(1 - (c.Y - 30) / 22, 0, 1), 0.3)
    # soft vertical curl shading near the ends
    curl = np.clip(1 - (np.minimum(c.X - 60, 452 - c.X)) / 26, 0, 1) * band
    c.tint(SHADOW, curl, 0.3)
    center = (124, 34, 388, 82)
    save("ui_ribbon", c, "ribbon", slice_rec((W, H), center, (10, 14, 10, 12), 0.45))


def make_bar():
    W, H = 256, 64
    c = Canvas(W, H)
    x0, y0, x1, y1 = 6, 6, 250, 54
    R = 24
    outer = m_rrect(c, x0, y0, x1, y1, R)
    drop_shadow(c, outer, 0, 3, 2.5, 0.45)
    c.paint(OUTLINE, outer)
    rim = m_rrect(c, x0 + 3, y0 + 3, x1 - 3, y1 - 3, R - 3)
    c.paint(np.where((c.Y < 30)[..., None], wood(c, "h", 5), wood(c, "h", 6)), rim)
    emboss(c, rim, 2.5, 0.5, 0.4)
    groove = m_rrect(c, x0 + 8, y0 + 8, x1 - 8, y1 - 8, R - 8)
    c.paint(OUTLINE, dilate(groove, 1.2))
    c.paint(vgrad(c, [(0, (30, 18, 10)), (1, (62, 40, 24))], y0 + 8, y1 - 8), groove)
    inner_shadow(c, groove, 3, 0, 2, (0, 0, 0), 0.6)
    save("ui_bar_frame", c, "bars", slice_rec((W, H), (x0 + R + 6, 28, x1 - R - 6, 34), (x0, y0, W - x1, H - y1), 0.45, inset=[8, 8, 8, 8]))
    # fill: white glossy capsule (ImageColor3 = the bar colour)
    c = Canvas(W, H)
    x0, y0, x1, y1 = 4, 8, 252, 56
    R = 24
    body = m_rrect(c, x0, y0, x1, y1, R)
    c.paint(vgrad(c, [(0, (255, 255, 255)), (0.5, (236, 236, 236)), (1, (160, 160, 160))], y0, y1), body)
    emboss(c, body, 3, 0.35, 0.35)
    hl = m_rrect(c, x0 + 10, y0 + 4, x1 - 10, y0 + 18, 7)
    c.tint(WHITE, hl, 0.55)
    # diagonal stripes, subtle
    stripes = (np.sin((c.X + c.Y) * 0.22) > 0.55).astype(F32) * body
    c.tint(WHITE, blur(stripes, 0.4), 0.12)
    save("ui_bar_fill", c, "bars", slice_rec((W, H), (x0 + R + 4, 28, x1 - R - 4, 36), (x0, y0, W - x1, H - y1), 0.45))


def make_close():
    W = H = 128
    for state in ("normal", "hover", "pressed"):
        c = Canvas(W, H)
        cx, cy, r = 64, 60, 50
        press = 4 if state == "pressed" else 0
        outer = m_ellipse(c, cx, cy + press / 2, r, r - press / 2)
        drop_shadow(c, outer, 0, 2 if press else 6, 3 if press else 5, 0.5)
        if state == "hover":
            glow(c, outer, 5, (255, 170, 150), 0.6)
        c.paint(OUTLINE, outer)
        lip = m_ellipse(c, cx, cy + press / 2, r - 4, r - 4 - press / 2)
        c.paint((140, 26, 22), lip)
        face = m_ellipse(c, cx, cy - 3 + press, r - 4, r - 8)
        top, bot = (255, 128, 110), (210, 50, 40)
        if state == "hover":
            top, bot = lighten(top, 0.15), lighten(bot, 0.12)
        if state == "pressed":
            top, bot = darken(top, 0.06), darken(bot, 0.1)
        c.paint(vgrad(c, [(0, top), (1, bot)], cy - r, cy + r), face)
        emboss(c, face, 3.5, 0.4, 0.3)
        hl = m_ellipse(c, cx - 4, cy - 26 + press, 30, 14)
        c.tint(WHITE, hl * np.clip(1 - (c.Y - (cy - 40 + press)) / 28, 0, 1), 0.55)
        x = union(m_rot_rect(c, cx, cy - 2 + press, 56, 15, 45, 3), m_rot_rect(c, cx, cy - 2 + press, 56, 15, -45, 3))
        drop_shadow(c, x, 0, 2, 1.2, 0.4)
        c.paint(OUTLINE, dilate(x, 3))
        c.paint(vgrad(c, [(0, WHITE), (1, (255, 226, 214))], cy - 30, cy + 30), x)
        emboss(c, x, 2, 0.3, 0.25)
        save("ui_close" + ("" if state == "normal" else f"_{state}"), c, "misc", None)


def make_dot():
    W = H = 64
    c = Canvas(W, H)
    m = m_ellipse(c, 32, 30, 22)
    glow(c, m, 4, (255, 120, 80), 0.5)
    drop_shadow(c, m, 0, 3, 2, 0.5)
    c.paint(OUTLINE, m)
    c.paint(WHITE, m_ellipse(c, 32, 30, 20))
    core = m_ellipse(c, 32, 30, 15.5)
    c.paint(radial(c, 27, 24, 24, [(0, (255, 170, 130)), (0.55, (236, 64, 48)), (1, (150, 24, 18))]), core)
    c.paint(WHITE, m_ellipse(c, 27, 23, 6, 4), 0.85)
    save("ui_dot", c, "misc", None)


def make_pattern():
    W = H = 256
    c = Canvas(W, H)
    rng = np.random.default_rng(1234)
    holes = []
    tries = 0
    while len(holes) < 13 and tries < 2000:
        tries += 1
        r = float(rng.uniform(9, 24))
        x, y = float(rng.uniform(0, W)), float(rng.uniform(0, H))
        ok = True
        for (hx, hy, hr) in holes:
            ddx = min(abs(x - hx), W - abs(x - hx))
            ddy = min(abs(y - hy), H - abs(y - hy))
            if math.hypot(ddx, ddy) < r + hr + 14:
                ok = False
                break
        if ok:
            holes.append((x, y, r))
    m_all = np.zeros((c.H, c.W), F32)
    for (x, y, r) in holes:
        for ox in (-W, 0, W):
            for oy in (-H, 0, H):
                m_all = np.maximum(m_all, m_ellipse(c, x + ox, y + oy, r, r * 0.86))
    # a hole: darker cheese with shading (top inside dark, bottom rim light)
    c.paint((214, 150, 44), m_all, 0.9)
    inv = 1 - m_all
    top_shadow = np.clip(shift(blur(inv, 3), 0, 3) * m_all, 0, 1)
    c.tint((150, 92, 20), top_shadow, 0.8)
    lip = sub(dilate(m_all, 1.6), m_all)
    c.paint((255, 236, 170), shift(lip, 0.6, 1.2) * (1 - m_all), 0.65)
    save("ui_pattern_cheese", c, "patterns", None)


def make_wood_strip():
    W, H = 512, 64
    c = Canvas(W, H)
    full = np.ones((c.H, c.W), F32)
    n1 = value_noise(c, 64, 10, 91, wrap_x=True)
    n2 = value_noise(c, 128, 3, 92, wrap_x=True)
    period = 2 * math.pi / W
    t = c.Y * 0.55 + n1 * 7 + np.sin(c.X * period * 3 + n1 * 3) * 1.4
    g = (0.5 + 0.5 * np.sin(t)) ** 2.2
    k = np.clip(g * 0.75 + 0.15 + (n2 - 0.5) * 0.55, 0, 1)[..., None]
    col = rgb((132, 82, 42)) * (1 - k) + rgb((204, 144, 84)) * k
    c.paint(col, full)
    c.tint(WHITE, np.clip(1 - c.Y / 6, 0, 1), 0.35)
    c.tint(SHADOW, np.clip((c.Y - (H - 8)) / 8, 0, 1), 0.55)
    c.tint(OUTLINE, (c.Y < 1.5).astype(F32), 0.9)
    c.tint(OUTLINE, (c.Y > H - 1.5).astype(F32), 0.9)
    save("ui_wood_strip", c, "patterns", None)


# ---------------------------------------------------------------- icons


def icon_canvas():
    return Canvas(128, 128)


def outlined(c, mask, width=4.0, shadow=True):
    if shadow:
        drop_shadow(c, dilate(mask, width), 0, 3, 2.5, 0.45)
    c.paint(OUTLINE, dilate(mask, width))


def part(c, mask, top, bottom, y0, y1, bevel=3.0, hi=0.45, lo=0.3):
    c.paint(vgrad(c, [(0, top), (1, bottom)], y0, y1), mask)
    if bevel:
        emboss(c, mask, bevel, hi, lo)


def spec(c, x, y, rx, ry, op=0.8):
    c.paint(WHITE, m_ellipse(c, x, y, rx, ry), op)


def cheese_wedge(c, gold=False):
    # a classic wedge: the sharp tip on the left, the rind at the back right
    top_pts = [(8, 76), (86, 26), (120, 46)]
    front_pts = [(8, 76), (120, 46), (120, 92), (8, 106)]
    top = m_poly(c, top_pts)
    side = m_poly(c, front_pts)
    allm = roundify(union(top, side), 1.5)
    outlined(c, allm)
    if gold:
        tcol, scol, fcol = ((255, 246, 170), (255, 214, 70)), ((255, 196, 40), (214, 132, 10)), ((240, 170, 30), (196, 112, 8))
    else:
        tcol, scol, fcol = ((255, 236, 140), (255, 210, 80)), ((252, 190, 50), (226, 146, 24)), ((236, 160, 40), (206, 124, 20))
    part(c, top, tcol[0], tcol[1], 26, 76, 2.5, 0.4, 0.15)
    part(c, side, scol[0], scol[1], 46, 106, 2.5, 0.25, 0.25)
    # shade the front darker toward the tip (it turns away from the light)
    c.tint(fcol[1], side * np.clip((60 - c.X) / 52, 0, 1), 0.35)
    # rind on the far edge
    rind = inter(m_poly(c, [(110, 40), (124, 40), (124, 96), (110, 96)]), side)
    c.tint((226, 116, 30) if not gold else (230, 140, 10), rind, 0.75)
    # edges between faces
    for m in (top, side):
        e = sub(dilate(m, 0.7), m) * allm
        c.tint(OUTLINE, e, 0.35)
    # holes
    for (hx, hy, rx, ry, face) in ((70, 76, 9, 8, side), (96, 68, 6, 5.5, side), (88, 90, 7, 6, side), (34, 90, 6, 5.5, side), (72, 46, 8, 3.6, top), (94, 42, 5, 2.4, top)):
        hm = inter(m_ellipse(c, hx, hy, rx, ry), face)
        c.tint((196, 116, 14) if not gold else (204, 120, 0), hm, 0.9)
        inner_shadow(c, hm, 1.8, 0, 1.6, (120, 64, 0), 0.7)
        rim = sub(shift(hm, 0.8, 1.2), hm) * face
        c.tint(WHITE, rim, 0.45)
    c.tint(WHITE, sub(top, shift(top, 0, 1.6)), 0.5)
    if gold:
        sparkle(c, 30, 40, 13)
        sparkle(c, 104, 20, 9)
        sparkle(c, 112, 100, 7, 0.9)


def icon_cheese():
    c = icon_canvas()
    cheese_wedge(c)
    return c


def icon_golden_cheese():
    c = icon_canvas()
    glow(c, m_ellipse(c, 64, 70, 46, 36), 10, (255, 220, 90), 0.55)
    cheese_wedge(c, gold=True)
    return c


def icon_coin():
    c = icon_canvas()
    m = m_ellipse(c, 64, 62, 52)
    outlined(c, m, 3.5)
    edge = m_ellipse(c, 64, 66, 50, 48)
    c.paint((176, 104, 12), m)
    face = m_ellipse(c, 64, 60, 49, 47)
    part(c, face, (255, 240, 150), (232, 156, 20), 12, 108, 4, 0.5, 0.3)
    ring = sub(m_ellipse(c, 64, 60, 39), m_ellipse(c, 64, 60, 35))
    c.tint((176, 104, 12), ring, 0.75)
    c.tint(WHITE, shift(ring, 1, 1.2) * (1 - ring), 0.4)
    # emerald hexagon gem in the middle (generic premium coin, not any brand mark)
    gem(c, 64, 60, 24, (60, 200, 100), sides=6, rot=30)
    spec(c, 40, 30, 12, 6, 0.6)
    return c


def icon_boost():
    c = icon_canvas()
    pts = [(74, 4), (24, 72), (58, 72), (44, 124), (104, 48), (70, 48), (90, 4)]
    m = roundify(m_poly(c, pts), 2.5)
    glow(c, m, 9, (255, 214, 60), 0.65)
    outlined(c, m, 4)
    part(c, m, (255, 248, 170), (255, 136, 20), 4, 124, 3.5, 0.5, 0.3)
    c.tint(WHITE, inter(m_poly(c, [(74, 8), (34, 68), (48, 68), (82, 10)]), m), 0.35)
    return c


def icon_pass():
    c = icon_canvas()
    body = m_rrect(c, 8, 30, 120, 100, 10)
    for nx in (8, 120):
        body = sub(body, m_ellipse(c, nx, 65, 10))
    stub = inter(body, (c.X > 88).astype(F32))
    main = sub(body, stub)
    c2 = body
    outlined(c, c2, 3.5)
    part(c, main, (255, 236, 140), (240, 170, 34), 30, 100, 3, 0.45, 0.3)
    part(c, stub, (255, 140, 110), (206, 56, 44), 30, 100, 3, 0.4, 0.3)
    perf = np.zeros_like(body)
    for py in range(36, 98, 8):
        perf = np.maximum(perf, m_ellipse(c, 88, py, 1.8))
    c.tint(OUTLINE, perf * body, 0.8)
    st = star_mask(c, 48, 66, 22, 9.5)
    c.paint(OUTLINE, dilate(st, 2.2))
    part(c, st, (255, 255, 230), (255, 196, 60), 44, 88, 1.8, 0.4, 0.3)
    hl = m_rrect(c, 14, 34, 84, 50, 6)
    c.tint(WHITE, hl * main, 0.35)
    return c


def star_mask(c, cx, cy, ro, ri, rot=-90):
    pts = []
    for i in range(10):
        a = math.radians(rot + i * 36)
        r = ro if i % 2 == 0 else ri
        pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return m_poly(c, pts)


def icon_star():
    c = icon_canvas()
    m = roundify(star_mask(c, 64, 68, 58, 25), 3)
    glow(c, m, 7, (255, 220, 100), 0.35)
    outlined(c, m, 4)
    part(c, m, (255, 248, 170), (238, 150, 14), 10, 124, 4, 0.5, 0.35)
    # facet split: right halves of each point darker
    for i in range(5):
        a = math.radians(-90 + i * 72)
        tip = (64 + 58 * math.cos(a), 68 + 58 * math.sin(a))
        a2 = math.radians(-90 + i * 72 + 36)
        valley = (64 + 25 * math.cos(a2), 68 + 25 * math.sin(a2))
        fm = m_poly(c, [(64, 68), tip, valley])
        c.tint(SHADOW, fm * m, 0.16)
    spec(c, 48, 46, 9, 5, 0.7)
    return c


def icon_lock():
    c = icon_canvas()
    shackle = union(m_arc(c, 64, 46, 30, 180, 360, 13), m_rrect(c, 34, 44, 47, 66, 2), m_rrect(c, 81, 44, 94, 66, 2))
    body = m_rrect(c, 20, 58, 108, 120, 14)
    outlined(c, union(shackle, body), 4)
    part(c, shackle, (240, 244, 250), (130, 140, 156), 14, 66, 3, 0.55, 0.35)
    part(c, body, (255, 232, 120), (214, 136, 16), 58, 120, 4, 0.5, 0.35)
    kh = union(m_ellipse(c, 64, 82, 9), m_poly(c, [(58, 84), (70, 84), (74, 106), (54, 106)]))
    c.paint(OUTLINE, kh)
    c.tint(WHITE, sub(shift(kh, 0, 1.5), kh) * body, 0.4)
    hl = m_rrect(c, 28, 63, 100, 78, 8)
    c.tint(WHITE, hl * body, 0.35)
    return c


def icon_check():
    c = icon_canvas()
    m = roundify(m_poly(c, [(8, 70), (32, 46), (52, 66), (96, 14), (122, 38), (52, 112)]), 4)
    outlined(c, m, 4.5)
    part(c, m, (176, 246, 130), (44, 150, 56), 14, 112, 4, 0.5, 0.35)
    spec(c, 100, 26, 8, 4, 0.6)
    return c


def icon_gift():
    c = icon_canvas()
    box = m_rrect(c, 18, 60, 110, 120, 6)
    lid = m_rrect(c, 10, 42, 118, 64, 6)
    bowl = m_ellipse(c, 44, 30, 20, 13)
    bowr = m_ellipse(c, 84, 30, 20, 13)
    knot = m_ellipse(c, 64, 38, 10, 9)
    allm = union(box, lid, bowl, bowr, knot)
    outlined(c, allm, 4)
    part(c, bowl, (255, 240, 150), (220, 150, 20), 17, 43, 2.5)
    part(c, bowr, (255, 240, 150), (220, 150, 20), 17, 43, 2.5)
    for (bx, by) in ((44, 31), (84, 31)):
        c.tint((150, 90, 10), m_ellipse(c, bx, by, 9, 5) * union(bowl, bowr), 0.55)
    part(c, box, (238, 84, 66), (170, 34, 30), 60, 120, 3)
    part(c, lid, (255, 120, 100), (206, 56, 44), 42, 64, 3)
    band = inter(m_rrect(c, 55, 40, 73, 122, 2), union(box, lid))
    part(c, band, (255, 240, 150), (214, 140, 16), 40, 122, 2, 0.4, 0.25)
    c.tint(SHADOW, inter(sub(box, shift(lid, 0, 4)), (c.Y < 70).astype(F32)) * box, 0.25)
    part(c, knot, (255, 236, 140), (214, 140, 16), 29, 47, 2)
    c.paint(OUTLINE, sub(dilate(knot, 1.2), knot) * union(bowl, bowr, lid), 0.9)
    return c


def icon_trophy():
    c = icon_canvas()
    cup = roundify(m_poly(c, [(26, 14), (102, 14), (98, 52), (82, 72), (46, 72), (30, 52)]), 4)
    hl_ = m_arc(c, 28, 38, 17, 90, 270, 8)
    hr_ = m_arc(c, 100, 38, 17, 270, 90, 8)
    stem = m_rrect(c, 56, 68, 72, 92, 3)
    base1 = m_rrect(c, 38, 88, 90, 102, 4)
    base2 = m_rrect(c, 28, 100, 100, 118, 5)
    allm = union(cup, hl_, hr_, stem, base1, base2)
    outlined(c, allm, 4)
    gold = ((255, 242, 160), (220, 140, 14))
    for m, y0, y1 in ((hl_, 20, 56), (hr_, 20, 56), (stem, 68, 92), (base1, 88, 102)):
        part(c, m, gold[0], gold[1], y0, y1, 2.5)
    part(c, base2, (150, 96, 56), (96, 58, 30), 100, 118, 2.5)
    part(c, cup, gold[0], gold[1], 14, 72, 4, 0.5, 0.35)
    rim = m_ellipse(c, 64, 16, 37, 5)
    c.tint((176, 104, 12), inter(rim, cup), 0.6)
    st = star_mask(c, 64, 40, 14, 6)
    c.paint((176, 104, 12), dilate(st, 1.2), 0.8)
    c.paint((255, 252, 220), st)
    spec(c, 42, 30, 6, 10, 0.55)
    return c


def icon_scroll():
    c = icon_canvas()
    sheet = m_rrect(c, 26, 20, 102, 108, 3)
    top = m_rrect(c, 14, 10, 114, 32, 11)
    bot = m_rrect(c, 14, 96, 114, 118, 11)
    allm = union(sheet, top, bot)
    outlined(c, allm, 4)
    part(c, sheet, (255, 246, 220), (232, 206, 156), 20, 108, 2.5, 0.3, 0.2)
    for m, y0, y1 in ((top, 10, 32), (bot, 96, 118)):
        part(c, m, (250, 230, 180), (196, 156, 96), y0, y1, 3, 0.5, 0.35)
        ends = union(m_ellipse(c, 16, (y0 + y1) / 2, 6, 9), m_ellipse(c, 112, (y0 + y1) / 2, 6, 9))
        c.tint((170, 120, 60), inter(ends, m), 0.6)
    for i, ly in enumerate((44, 56, 68, 80)):
        w = 56 if i < 3 else 36
        c.paint((150, 104, 60), m_rrect(c, 36, ly - 1.6, 36 + w, ly + 1.6, 1.6), 0.8)
    seal = m_ellipse(c, 86, 84, 12)
    c.paint(OUTLINE, dilate(seal, 1.5))
    part(c, seal, (240, 90, 76), (160, 30, 26), 72, 96, 2.5)
    c.tint((120, 20, 18), m_ellipse(c, 86, 84, 6) - m_ellipse(c, 86, 84, 4), 0.6)
    return c


def icon_book():
    c = icon_canvas()
    pages = m_rrect(c, 28, 20, 112, 116, 6)
    cover = m_rrect(c, 16, 12, 104, 110, 8)
    allm = union(pages, cover)
    outlined(c, allm, 4)
    part(c, pages, (255, 250, 236), (220, 206, 176), 20, 116, 1.5, 0.2, 0.2)
    for py in range(28, 112, 6):
        c.tint((190, 170, 140), inter(m_rrect(c, 100, py, 112, py + 1, 0), pages), 0.6)
    part(c, cover, (90, 150, 220), (40, 80, 160), 12, 110, 3.5, 0.45, 0.35)
    spine = inter(m_rrect(c, 16, 12, 32, 110, 0), cover)
    c.tint((24, 50, 110), spine, 0.55)
    c.tint(WHITE, sub(spine, shift(spine, -1.5, 0)) * cover, 0.3)
    # gold corner caps
    for (cx_, cy_) in ((104, 12), (104, 110)):
        cap = inter(m_poly(c, [(cx_ - 14, cy_), (cx_, cy_), (cx_, cy_ + (14 if cy_ < 60 else -14))]), cover)
        c.tint(GOLD, cap, 0.95)
    # emblem: a gold medallion with a mouse silhouette (Mousepedia)
    med = m_ellipse(c, 64, 60, 22)
    c.paint(OUTLINE, dilate(med, 2))
    part(c, med, (255, 240, 150), (210, 136, 14), 38, 82, 2.5)
    mouse = union(m_ellipse(c, 64, 64, 11, 10), m_ellipse(c, 53, 52, 6.5), m_ellipse(c, 75, 52, 6.5))
    c.paint((120, 72, 30), mouse, 0.9)
    return c


def elephant_head(c, cx=64, cy=62, s=1.0, grey=((196, 204, 214), (128, 138, 152))):
    def S(v):
        return v * s

    earl = m_ellipse(c, cx - S(38), cy - S(2), S(28), S(34))
    earr = m_ellipse(c, cx + S(38), cy - S(2), S(28), S(34))
    head = m_ellipse(c, cx, cy - S(6), S(32), S(34))
    trunk = m_line(c, [(cx, cy + S(10)), (cx - S(2), cy + S(30)), (cx + S(6), cy + S(46)), (cx + S(18), cy + S(50))], S(17))
    allm = union(earl, earr, head, trunk)
    outlined(c, allm, 4 * s)
    for ear, sx in ((earl, -1), (earr, 1)):
        part(c, ear, grey[0], grey[1], cy - S(36), cy + S(32), 3)
        inner = inter(m_ellipse(c, cx + sx * S(40), cy, S(17), S(23)), ear)
        c.tint(PINK, inner, 0.85)
        inner_shadow(c, inner, 2.5, 0, 2, (160, 80, 100), 0.4)
    part(c, trunk, grey[0], grey[1], cy, cy + S(58), 3)
    for k in range(3):
        wy = cy + S(24 + k * 7)
        c.tint(grey[1], inter(m_rrect(c, cx - S(9), wy, cx + S(7), wy + S(1.6), S(1)), trunk), 0.7)
    part(c, head, grey[0], grey[1], cy - S(40), cy + S(28), 4, 0.5, 0.3)
    c.paint(OUTLINE, sub(dilate(head, 1.2 * s), head) * trunk, 0.0)
    # tusks
    for sx in (-1, 1):
        t = m_poly(c, [(cx + sx * S(12), cy + S(14)), (cx + sx * S(20), cy + S(16)), (cx + sx * S(24), cy + S(30))])
        t = roundify(t, 1.5)
        c.paint(OUTLINE, dilate(t, 1.6 * s))
        c.paint((255, 250, 236), t)
    # eyes + cheeks
    for sx in (-1, 1):
        e = m_ellipse(c, cx + sx * S(13), cy - S(10), S(5.5), S(7.5))
        c.paint(OUTLINE, e)
        spec(c, cx + sx * S(13) - S(1.8), cy - S(13), S(2), S(2.4), 1.0)
        c.paint(PINK, m_ellipse(c, cx + sx * S(21), cy + S(4), S(6), S(3.5)), 0.6)
    spec(c, cx - S(12), cy - S(30), S(9), S(4), 0.35)


def icon_elephant():
    c = icon_canvas()
    elephant_head(c, 64, 60, 0.95)
    return c


def icon_mouse():
    c = icon_canvas()
    brown = ((176, 136, 100), (120, 84, 54))
    earl = m_ellipse(c, 32, 34, 25)
    earr = m_ellipse(c, 96, 34, 25)
    head = m_ellipse(c, 64, 74, 40, 38)
    allm = union(earl, earr, head)
    outlined(c, allm, 4)
    for ear, ex in ((earl, 32), (earr, 96)):
        part(c, ear, brown[0], brown[1], 9, 59, 3)
        inner = inter(m_ellipse(c, ex, 36, 15), ear)
        c.tint(PINK, inner, 0.9)
        inner_shadow(c, inner, 2.5, 0, 2, (160, 80, 100), 0.4)
    part(c, head, brown[0], brown[1], 36, 112, 4, 0.5, 0.3)
    snout = m_ellipse(c, 64, 92, 22, 15)
    c.tint((226, 200, 170), snout, 0.9)
    emboss(c, snout, 2, 0.3, 0.15)
    nose = m_ellipse(c, 64, 84, 7.5, 6)
    c.paint(OUTLINE, dilate(nose, 1.2))
    c.paint((240, 130, 150), nose)
    spec(c, 62, 82, 2.5, 1.6, 0.9)
    tooth = m_rrect(c, 60, 98, 68, 106, 1.5)
    c.paint(OUTLINE, dilate(tooth, 1.2))
    c.paint(WHITE, tooth)
    for sx in (-1, 1):
        e = m_ellipse(c, 64 + sx * 15, 68, 5.5, 7.5)
        c.paint(OUTLINE, e)
        spec(c, 64 + sx * 15 - 1.8, 65, 2, 2.4, 1.0)
        for wy, dy2 in ((88, -4), (94, 2)):
            c.paint(OUTLINE, m_line(c, [(64 + sx * 26, wy), (64 + sx * 46, wy + dy2)], 1.6), 0.8)
    spec(c, 50, 48, 10, 5, 0.3)
    return c


def shield_mask(c):
    pts = [(14, 10), (114, 10), (114, 58)]
    for i in range(1, 12):
        t = i / 12
        pts.append((114 - 50 * t, 58 + 62 * math.sin(t * math.pi / 2)))
    pts.append((64, 122))
    for i in range(11, 0, -1):
        t = i / 12
        pts.append((14 + 50 * t, 58 + 62 * math.sin(t * math.pi / 2)))
    pts.append((14, 58))
    return roundify(m_poly(c, pts), 4)


def emblem(color, draw_symbol):
    c = icon_canvas()
    sh = shield_mask(c)
    outlined(c, sh, 3.5)
    c.paint(vgrad(c, [(0, GOLD_HI), (0.5, GOLD), (1, GOLD_DEEP)], 10, 122), sh)
    emboss(c, sh, 2.5, 0.5, 0.35)
    inner = erode(sh, 7)
    c.paint(OUTLINE, sub(dilate(inner, 1.4), inner) * sh, 0.9)
    part(c, inner, lighten(color, 0.3), darken(color, 0.3), 16, 116, 3.5, 0.35, 0.3)
    # diagonal sheen
    sheen = inter(m_poly(c, [(20, 16), (60, 16), (20, 64)]), inner)
    c.tint(WHITE, sheen, 0.18)
    sym = draw_symbol(c)
    if sym is not None:
        drop_shadow(c, dilate(sym, 3), 0, 2.5, 2, 0.4)
        c.paint(OUTLINE, dilate(sym, 3))
        part(c, sym, (255, 255, 246), (232, 216, 186), 24, 104, 2.5, 0.4, 0.3)
    return c


FIST_FINGERS = [(36, 50), (52, 48), (68, 48), (84, 50)]


def sym_fist(c):
    fingers = [m_rrect(c, x - 2, y - 14, x + 14, y + 12, 7) for x, y in FIST_FINGERS]
    palm = m_rrect(c, 34, 46, 98, 88, 12)
    cuff = m_rrect(c, 42, 86, 92, 104, 5)
    return union(palm, cuff, *fingers)


def fist_details(c):
    for x, y in FIST_FINGERS[1:]:
        c.paint(OUTLINE, m_rrect(c, x - 3, y - 10, x - 1, y + 10, 1), 0.85)
    thumb = m_rrect(c, 30, 60, 74, 78, 9)
    c.paint(OUTLINE, dilate(thumb, 2.4))
    part(c, thumb, (255, 255, 246), (232, 216, 186), 60, 78, 2, 0.4, 0.3)
    c.paint(OUTLINE, m_rrect(c, 44, 86, 92, 88.5, 1), 0.85)


def sym_drop(c):
    return union(m_ellipse(c, 64, 74, 24), m_poly(c, [(64, 22), (85, 64), (43, 64)]))


def sym_bow(c):
    bow = m_arc(c, 76, 62, 38, 120, 240, 8)
    string = m_line(c, [(57, 29), (57, 95)], 2.5, caps=False)
    arrow = m_line(c, [(36, 62), (92, 62)], 5)
    head = m_poly(c, [(90, 52), (106, 62), (90, 72)])
    fl = m_poly(c, [(34, 62), (28, 54), (40, 54), (46, 62), (40, 70), (28, 70)])
    return union(bow, string, arrow, head, fl)


def sym_rapier(c):
    blade = m_rot_rect(c, 70, 54, 9, 76, 45, 0)
    tip = m_poly(c, [(92, 26), (100, 22), (96, 32)])
    guard = m_arc(c, 46, 78, 14, 200, 380, 6)
    cross = m_rot_rect(c, 48, 76, 34, 7, -45, 2)
    grip = m_rot_rect(c, 38, 88, 8, 22, 45, 2)
    pommel = m_ellipse(c, 31, 95, 6)
    return union(blade, tip, guard, cross, grip, pommel)


def sym_chef(c):
    puff = union(m_ellipse(c, 44, 50, 16), m_ellipse(c, 64, 40, 19), m_ellipse(c, 84, 50, 16), m_rrect(c, 40, 50, 88, 76, 4))
    band = m_rrect(c, 42, 74, 86, 92, 4)
    return union(puff, band)


WING_FEATHERS = [(62, 34, 64, 15, -28), (66, 50, 62, 14, -12), (66, 66, 56, 13, 4), (62, 80, 46, 12, 20), (56, 92, 34, 11, 36)]


def _feathers(c):
    return [m_rot_rect(c, cx, cy, w, h, rot, 6) for cx, cy, w, h, rot in WING_FEATHERS]


def sym_wing(c):
    arm = m_rot_rect(c, 52, 40, 60, 20, -30, 9)
    return union(arm, *_feathers(c))


def wing_details(c):
    fs = _feathers(c)
    for i in range(len(fs) - 1, -1, -1):
        f = fs[i]
        above = union(*fs[:i]) if i > 0 else np.zeros_like(f)
        edge = sub(dilate(f, 1.6), f) * (1 - above)
        c.paint(OUTLINE, edge * dilate(union(*fs), 2), 0.8)


def sym_flask(c):
    bulb = m_ellipse(c, 64, 76, 26)
    neck = m_rrect(c, 55, 30, 73, 60, 3)
    cork = m_rrect(c, 52, 22, 76, 34, 4)
    return union(bulb, neck, cork)


def flask_details(c):
    liquid = inter(m_ellipse(c, 64, 76, 21), (c.Y > 70).astype(F32))
    c.paint((120, 230, 140), liquid, 0.9)
    emboss(c, liquid, 2, 0.4, 0.2)
    for (bx, by, br) in ((56, 86, 3.5), (70, 80, 2.5), (64, 92, 2)):
        c.paint(WHITE, m_ellipse(c, bx, by, br), 0.8)
    c.tint((160, 110, 60), m_rrect(c, 52, 22, 76, 34, 4), 0.85)


# iteration 6-7 classes (team Client): Tinkerphant, Ele Vation, Elephaid, Trunkillery
def sym_wrench(c):
    shaft = m_rot_rect(c, 60, 68, 14, 66, 45, 6)
    head = sub(m_ellipse(c, 86, 40, 20), union(m_rot_rect(c, 94, 32, 14, 28, 45, 2), m_ellipse(c, 86, 40, 6)))
    end = m_ellipse(c, 36, 92, 11)
    return union(shaft, head, end)


def sym_scope(c):
    ring = m_arc(c, 64, 62, 30, 0, 360, 8)
    v = m_rrect(c, 60, 20, 68, 104, 3)
    h = m_rrect(c, 22, 58, 106, 66, 3)
    dot = m_ellipse(c, 64, 62, 6)
    return union(ring, sub(union(v, h), m_ellipse(c, 64, 62, 14)), dot)


def sym_medcross(c):
    v = m_rrect(c, 50, 24, 78, 100, 7)
    h = m_rrect(c, 26, 48, 102, 76, 7)
    return union(v, h)


def medcross_details(c):
    heart = union(m_ellipse(c, 58, 58, 7), m_ellipse(c, 70, 58, 7), m_poly(c, [(51, 61), (77, 61), (64, 76)]))
    c.paint((255, 255, 246), heart, 0.95)


def sym_shell(c):
    body = m_rrect(c, 46, 46, 82, 96, 5)
    tip = m_ellipse(c, 64, 48, 18, 26)
    tip = inter(tip, (c.Y < 50).astype(F32))
    band = m_rrect(c, 42, 84, 86, 94, 3)
    base = m_rrect(c, 40, 96, 88, 106, 4)
    return union(body, tip, band, base)


def shell_details(c):
    c.paint(OUTLINE, m_rrect(c, 46, 62, 82, 65, 1), 0.8)
    c.tint((200, 160, 70), m_rrect(c, 42, 84, 86, 94, 3), 0.85)


# iteration 9 (team Client): Ele-Phantom, a hooded phantom with a ragged hem
def sym_phantom(c):
    head = m_ellipse(c, 64, 52, 30, 30)
    body = m_rrect(c, 34, 52, 94, 96, 4)
    hem = m_poly(c, [(34, 94), (94, 94), (94, 108), (84, 98), (74, 108), (64, 98), (54, 108), (44, 98), (34, 108)])
    eyes = union(m_ellipse(c, 53, 54, 6, 8), m_ellipse(c, 75, 54, 6, 8))
    return sub(union(head, body, hem), eyes)


def phantom_details(c):
    c.paint((190, 230, 255), union(m_ellipse(c, 53, 56, 3, 4), m_ellipse(c, 75, 56, 3, 4)), 0.9)


# (iteration 10, team Mesh) Embertusk: a flame rising out of a curved tusk
def sym_embertusk(c):
    flame = union(
        m_ellipse(c, 64, 74, 22),
        m_poly(c, [(64, 16), (86, 66), (42, 66)]),
        m_poly(c, [(44, 66), (30, 38), (54, 56)]),
        m_poly(c, [(84, 66), (98, 36), (74, 56)]),
    )
    tusk = m_line(c, [(32, 92), (48, 104), (74, 104), (98, 84)], 10)
    return union(flame, tusk)


def embertusk_details(c):
    core = union(m_ellipse(c, 64, 80, 11), m_poly(c, [(64, 46), (74, 78), (54, 78)]))
    c.paint((255, 170, 70), core, 0.9)
    c.paint((255, 226, 150), m_ellipse(c, 64, 84, 6), 0.95)
    c.paint(OUTLINE, m_line(c, [(32, 92), (48, 104), (74, 104), (98, 84)], 2.2), 0.35)


CLASS_EMBLEMS = {
    "elephante": ((214, 70, 58), sym_fist, fist_details),
    "ele_fonte": ((56, 136, 230), sym_drop, None),
    "ellie_fawn": ((76, 170, 80), sym_bow, None),
    "le_fante": ((150, 88, 214), sym_rapier, None),
    "filet": ((240, 140, 46), sym_chef, None),
    "jumbo": ((84, 176, 232), sym_wing, wing_details),
    "fizzante": ((36, 166, 156), sym_flask, flask_details),
    "tinkerphant": ((200, 140, 50), sym_wrench, None),
    "ele_vation": ((86, 104, 140), sym_scope, None),
    "elephaid": ((228, 92, 128), sym_medcross, medcross_details),
    "trunkillery": ((112, 124, 70), sym_shell, shell_details),
    "ele_phantom": ((92, 74, 140), sym_phantom, phantom_details),  # iteration 9
    "embertusk": ((214, 84, 36), sym_embertusk, embertusk_details),  # (iteration 10, team Mesh)
}


def make_icons():
    simple = {
        "cheese": icon_cheese,
        "golden_cheese": icon_golden_cheese,
        "coin": icon_coin,
        "boost": icon_boost,
        "pass": icon_pass,
        "star": icon_star,
        "lock": icon_lock,
        "check": icon_check,
        "gift": icon_gift,
        "trophy": icon_trophy,
        "scroll": icon_scroll,
        "book": icon_book,
        "elephant": icon_elephant,
        "mouse": icon_mouse,
    }
    for name, fn in simple.items():
        save(f"ui_icon_{name}", fn(), "icons", None)
    for cid, (color, sym, extra) in CLASS_EMBLEMS.items():
        c = emblem(color, sym)
        if extra:
            extra(c)
        save(f"ui_class_{cid}", c, "emblems", None)


# ---------------------------------------------------------------- outputs



# ================================================================ set 2 ("ui2_")
# Iteration 4: a flatter, cleaner, modern set. Rounded shapes with a crisp
# ink outline, a soft (not heavy) shadow, flat two-tone fills (face + a short
# darker lip), one thin top highlight, and one accent palette. No wood, no
# rivets, no textures-in-textures. UI/Skin switches to this set (with the same
# Theme calls) once ui2_panel is uploaded; until then the ui_ set (or the flat
# look) stays exactly as it is.

U2_INK = (52, 34, 20)  # outline
U2_INK_SOFT = (120, 96, 72)
U2_O = 5  # outline width (texture px; ~2 design px after SliceScale)
U2_ACCENT = {
    # face, lip, hover-glow
    "primary": ((255, 190, 46), (222, 136, 10)),
    "secondary": ((255, 247, 230), (226, 208, 172)),
    "danger": ((242, 86, 74), (184, 46, 40)),
    "robux": ((62, 196, 108), (32, 146, 74)),
    "tint": ((255, 255, 255), (196, 196, 196)),
}


def m_squircle(c, x0, y0, x1, y1, n=4.2):
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    a, b = (x1 - x0) / 2, (y1 - y0) / 2
    v = np.abs((c.X - cx) / a) ** n + np.abs((c.Y - cy) / b) ** n
    return (v <= 1).astype(F32)


def u2_shape(c, shape, x0, y0, x1, y1, r):
    if shape == "sq":
        return m_squircle(c, x0, y0, x1, y1)
    return m_rrect(c, x0, y0, x1, y1, min(r, (y1 - y0) / 2, (x1 - x0) / 2))


def u2_soft_shadow(c, mask, dy=6, sigma=7, opacity=0.22):
    drop_shadow(c, mask, 0, dy, sigma, opacity, (40, 24, 12))


def u2_button(c, box, R, face, lip, state, shape="pill"):
    x0, y0, x1, y1 = box
    O = U2_O
    liph = 7 if state != "pressed" else 2
    press = 5 if state == "pressed" else 0
    if state == "hover":
        face = lighten(face, 0.14)
        lip = lighten(lip, 0.06)
    elif state == "pressed":
        face = darken(face, 0.07)
    outer = u2_shape(c, shape, x0, y0 + press, x1, y1, R)
    u2_soft_shadow(c, outer, 2 if press else 5, 3 if press else 6, 0.22 if press else 0.26)
    if state == "hover":
        glow(c, outer, 4, lighten(face, 0.3), 0.45)
    c.paint(U2_INK, outer)
    body = u2_shape(c, shape, x0 + O, y0 + O + press, x1 - O, y1 - O, R - O)
    c.paint(lip, body)
    fy0, fy1 = y0 + O + press, y1 - O - liph
    fm = u2_shape(c, shape, x0 + O, fy0, x1 - O, fy1, R - O)
    c.paint(vgrad(c, [(0, lighten(face, 0.08)), (1, face)], fy0, fy1), fm)
    # one crisp highlight line under the top edge
    rim = sub(fm, shift(fm, 0, 2.5)) * (c.Y < (fy0 + fy1) / 2)
    c.tint(WHITE, rim, 0.55 if state != "pressed" else 0.3)
    # thin dark seam between face and lip
    seam = sub(shift(fm, 0, 1.5), fm) * body
    c.tint(darken(lip, 0.25), seam, 0.6)


def make_u2_buttons():
    for variant, (face, lip) in U2_ACCENT.items():
        for state in ("normal", "hover", "pressed"):
            suffix = "" if state == "normal" else f"_{state}"
            # soft pill (wide buttons)
            W, H = 256, 128
            box = (10, 10, 246, 112)
            R = 44
            c = Canvas(W, H)
            u2_button(c, box, R, face, lip, state, "pill")
            pad = (box[0], box[1], W - box[2], H - box[3])
            center = (box[0] + R + 4, box[1] + 44, box[2] - R - 4, box[3] - 46)
            save(f"ui2_btn_{variant}{suffix}", c, "ui2_buttons", slice_rec((W, H), center, pad, 0.44))
            # squircle (square icon buttons)
            W, H = 128, 128
            box = (10, 8, 118, 116)
            c = Canvas(W, H)
            u2_button(c, box, 0, face, lip, state, "sq")
            pad = (box[0], box[1], W - box[2], H - box[3])
            center = (box[0] + 40, box[1] + 40, box[2] - 40, box[3] - 42)
            save(f"ui2_btn_{variant}_sq{suffix}", c, "ui2_squircles", slice_rec((W, H), center, pad, 0.44))


def make_u2_panels():
    for dark in (False, True):
        W = H = 256
        c = Canvas(W, H)
        x0, y0, x1, y1 = 14, 12, W - 14, H - 20
        R = 36
        outer = m_rrect(c, x0, y0, x1, y1, R)
        u2_soft_shadow(c, outer, 7, 9, 0.3)
        c.paint((18, 11, 6) if dark else U2_INK, outer)
        face = m_rrect(c, x0 + U2_O, y0 + U2_O, x1 - U2_O, y1 - U2_O, R - U2_O)
        if dark:
            c.paint(vgrad(c, [(0, (58, 44, 34)), (1, (40, 30, 23))], y0, y1), face)
            hair = (255, 210, 120)
        else:
            c.paint(vgrad(c, [(0, (255, 251, 242)), (1, (250, 238, 214))], y0, y1), face)
            hair = (240, 214, 160)
        # refined inner hairline (one thin ring, no carving)
        k = U2_O + 5
        ring = sub(m_rrect(c, x0 + k, y0 + k, x1 - k, y1 - k, R - k), m_rrect(c, x0 + k + 2, y0 + k + 2, x1 - k - 2, y1 - k - 2, R - k - 2))
        c.tint(hair, ring, 0.35 if dark else 0.9)
        rim = sub(face, shift(face, 0, 2.5))
        c.tint(WHITE, rim, 0.18 if dark else 0.8)
        pad = (x0, y0, W - x1, H - y1)
        center = (x0 + R + 8, y0 + R + 8, x1 - R - 8, y1 - R - 8)
        save("ui2_panel_dark" if dark else "ui2_panel", c, "ui2_panels", slice_rec((W, H), center, pad, 0.5))


def make_u2_tabs():
    W, H = 256, 128
    box = (10, 14, 246, 110)
    R = 40
    for active in (True, False):
        c = Canvas(W, H)
        if active:
            u2_button(c, box, R, U2_ACCENT["primary"][0], U2_ACCENT["primary"][1], "normal")
        else:
            x0, y0, x1, y1 = box
            outer = m_rrect(c, x0, y0 + 4, x1, y1, R)
            c.paint(lerp(U2_INK, (238, 224, 196), 0.55), outer)
            face = m_rrect(c, x0 + 3, y0 + 7, x1 - 3, y1 - 3, R - 3)
            c.paint(vgrad(c, [(0, (246, 234, 210)), (1, (236, 220, 190))], y0, y1), face)
            c.tint(WHITE, sub(face, shift(face, 0, 2)), 0.5)
        pad = (box[0], box[1], W - box[2], H - box[3])
        center = (box[0] + R + 4, box[1] + 40, box[2] - R - 4, box[3] - 42)
        save("ui2_tab_active" if active else "ui2_tab_inactive", c, "ui2_tabs", slice_rec((W, H), center, pad, 0.42))


U2_RARITY = {
    "common": ((206, 200, 190), (160, 152, 140)),
    "rare": ((96, 176, 255), (40, 112, 220)),
    "epic": ((190, 128, 255), (122, 64, 214)),
    "legendary": ((255, 200, 70), (240, 128, 30)),
}


def make_u2_cards():
    W = H = 256
    x0, y0, x1, y1 = 12, 10, 244, 240
    R = 30
    c = Canvas(W, H)
    outer = m_rrect(c, x0, y0, x1, y1, R)
    u2_soft_shadow(c, outer, 5, 6, 0.22)
    c.paint(U2_INK, outer)
    face = m_rrect(c, x0 + 4, y0 + 4, x1 - 4, y1 - 4, R - 4)
    c.paint(vgrad(c, [(0, (255, 255, 255)), (1, (238, 238, 238))], y0, y1), face)
    c.tint(WHITE, sub(face, shift(face, 0, 2.5)), 0.9)
    pad = (x0, y0, W - x1, H - y1)
    center = (x0 + R + 10, y0 + R + 10, x1 - R - 10, y1 - R - 10)
    save("ui2_card_base", c, "ui2_cards", slice_rec((W, H), center, pad, 0.42))
    for rar, (hi, lo) in U2_RARITY.items():
        c = Canvas(W, H)
        inner = m_rrect(c, x0 + 4, y0 + 4, x1 - 4, y1 - 4, R - 4)
        t = 7
        ring = sub(inner, m_rrect(c, x0 + 4 + t, y0 + 4 + t, x1 - 4 - t, y1 - 4 - t, R - 4 - t))
        c.paint(vgrad(c, [(0, hi), (1, lo)], y0, y1), ring)
        c.tint(WHITE, sub(ring, shift(ring, 0, 1.6)) * (c.Y < (y0 + y1) / 2), 0.45)
        # soft rarity wash at the top of the card
        wash = m_rrect(c, x0 + 4 + t, y0 + 4 + t, x1 - 4 - t, y1 - 4 - t, R - 4 - t)
        c.paint(hi, wash * np.clip(1 - (c.Y - (y0 + t)) / 46, 0, 1), 0.22)
        if rar == "legendary":
            sparkle(c, x1 - 26, y0 + 26, 9, 0.95)
        elif rar == "epic":
            sparkle(c, x1 - 26, y0 + 26, 6, 0.8)
        save(f"ui2_card_{rar}", c, "ui2_cards", slice_rec((W, H), center, pad, 0.42))


def make_u2_misc():
    # badge pill (tinted)
    W, H = 128, 64
    c = Canvas(W, H)
    box = (6, 6, 122, 54)
    outer = m_rrect(c, *box, 24)
    u2_soft_shadow(c, outer, 2, 2, 0.2)
    c.paint((60, 60, 60), outer)
    face = m_rrect(c, box[0] + 3, box[1] + 3, box[2] - 3, box[3] - 3, 21)
    c.paint(vgrad(c, [(0, WHITE), (1, (226, 226, 226))], box[1], box[3]), face)
    c.tint(WHITE, sub(face, shift(face, 0, 2)), 0.8)
    save("ui2_badge", c, "ui2_misc", slice_rec((W, H), (34, 22, 94, 38), (6, 6, 6, 10), 0.4))
    # price tag: a cheddar pill with a coin socket on the left
    W, H = 256, 128
    c = Canvas(W, H)
    box = (10, 22, 246, 102)
    outer = m_rrect(c, *box, 40)
    u2_soft_shadow(c, outer, 4, 5, 0.24)
    c.paint(U2_INK, outer)
    face = m_rrect(c, box[0] + U2_O, box[1] + U2_O, box[2] - U2_O, box[3] - U2_O, 35)
    c.paint(vgrad(c, [(0, (255, 226, 130)), (1, (255, 190, 46))], box[1], box[3]), face)
    c.tint(WHITE, sub(face, shift(face, 0, 2.5)), 0.6)
    sock = m_ellipse(c, 50, 62, 24)
    c.paint((255, 246, 222), sock)
    c.paint(U2_INK, sub(m_ellipse(c, 50, 62, 26), sock), 0.6)
    save("ui2_price_tag", c, "ui2_misc", slice_rec((W, H), (92, 50, 196, 74), (10, 22, 10, 26), 0.42))
    # header banner (replaces the ribbon): an ink pill with a cheddar underline
    W, H = 512, 128
    c = Canvas(W, H)
    box = (14, 16, 498, 104)
    outer = m_rrect(c, *box, 30)
    u2_soft_shadow(c, outer, 6, 7, 0.28)
    c.paint((24, 15, 8), outer)
    face = m_rrect(c, box[0] + 4, box[1] + 4, box[2] - 4, box[3] - 4, 26)
    c.paint((255, 190, 46), face)
    top = m_rrect(c, box[0] + 4, box[1] + 4, box[2] - 4, box[3] - 11, 26)
    c.paint(vgrad(c, [(0, (82, 58, 40)), (1, (58, 40, 26))], box[1], box[3]), top)
    c.tint(WHITE, sub(top, shift(top, 0, 2.5)), 0.22)
    save("ui2_ribbon", c, "ui2_misc", slice_rec((W, H), (60, 52, 452, 68), (14, 16, 14, 24), 0.45))
    # progress bar: track + tintable fill
    W, H = 256, 64
    c = Canvas(W, H)
    box = (6, 6, 250, 54)
    outer = m_rrect(c, *box, 24)
    u2_soft_shadow(c, outer, 2, 2.5, 0.2)
    c.paint(U2_INK, outer)
    tr = m_rrect(c, box[0] + 4, box[1] + 4, box[2] - 4, box[3] - 4, 20)
    c.paint(vgrad(c, [(0, (40, 28, 18)), (1, (66, 48, 34))], box[1], box[3]), tr)
    inner_shadow(c, tr, 2.5, 0, 2, (0, 0, 0), 0.5)
    save("ui2_bar_frame", c, "ui2_misc", slice_rec((W, H), (36, 28, 220, 34), (6, 6, 6, 10), 0.45, inset=[6, 6, 6, 6]))
    c = Canvas(W, H)
    box = (4, 8, 252, 56)
    body = m_rrect(c, *box, 24)
    c.paint(vgrad(c, [(0, WHITE), (0.6, (236, 236, 236)), (1, (196, 196, 196))], box[1], box[3]), body)
    hl = m_rrect(c, box[0] + 12, box[1] + 5, box[2] - 12, box[1] + 13, 4)
    c.tint(WHITE, hl, 0.7)
    save("ui2_bar_fill", c, "ui2_misc", slice_rec((W, H), (32, 28, 224, 36), (4, 8, 4, 8), 0.45))
    # close: a red squircle with a white X
    for state in ("normal", "hover", "pressed"):
        W = H = 128
        c = Canvas(W, H)
        box = (12, 10, 116, 114)
        u2_button(c, box, 0, U2_ACCENT["danger"][0], U2_ACCENT["danger"][1], state, "sq")
        press = 5 if state == "pressed" else 0
        cy = (box[1] + box[3] - 7) / 2 + press / 2 + 1
        x = union(m_rot_rect(c, 64, cy, 50, 12, 45, 3), m_rot_rect(c, 64, cy, 50, 12, -45, 3))
        c.paint(darken(U2_ACCENT["danger"][1], 0.2), shift(x, 0, 2), 0.5)
        c.paint(WHITE, x)
        save("ui2_close" + ("" if state == "normal" else f"_{state}"), c, "ui2_misc", None)
    # notification dot
    W = H = 64
    c = Canvas(W, H)
    m = m_ellipse(c, 32, 30, 20)
    u2_soft_shadow(c, m, 2, 2, 0.3)
    c.paint(U2_INK, m)
    c.paint(WHITE, m_ellipse(c, 32, 30, 17))
    core = m_ellipse(c, 32, 30, 13)
    c.paint(vgrad(c, [(0, (255, 110, 96)), (1, (226, 52, 44))], 17, 43), core)
    c.tint(WHITE, sub(core, shift(core, 0, 1.8)), 0.6)
    save("ui2_dot", c, "ui2_misc", None)
    # dock: the lobby bottom bar (dark, clean, a gold hairline on top)
    W, H = 512, 128
    c = Canvas(W, H)
    box = (16, 14, 496, 106)
    R = 34
    outer = m_rrect(c, *box, R)
    u2_soft_shadow(c, outer, 8, 10, 0.35)
    c.paint((16, 10, 5), outer)
    face = m_rrect(c, box[0] + 4, box[1] + 4, box[2] - 4, box[3] - 4, R - 4)
    c.paint(vgrad(c, [(0, (64, 48, 36)), (1, (40, 29, 21))], box[1], box[3]), face)
    c.tint((255, 206, 110), sub(face, shift(face, 0, 2.5)), 0.6)
    c.tint((0, 0, 0), sub(face, shift(face, 0, -2.5)), 0.25)
    save("ui2_dock", c, "ui2_misc", slice_rec((W, H), (box[0] + R + 8, 50, box[2] - R - 8, 72), (16, 14, 16, 22), 0.5))
    # input field: normal and focused
    for focus in (False, True):
        W, H = 256, 128
        c = Canvas(W, H)
        box = (12, 14, 244, 110)
        R = 28
        outer = m_rrect(c, *box, R)
        if focus:
            glow(c, outer, 6, (255, 200, 70), 0.6)
        c.paint((255, 176, 30) if focus else U2_INK, outer)
        face = m_rrect(c, box[0] + 4, box[1] + 4, box[2] - 4, box[3] - 4, R - 4)
        c.paint((255, 253, 247), face)
        inner_shadow(c, face, 3, 0, 2.5, (90, 60, 30), 0.3)
        save("ui2_input_focus" if focus else "ui2_input", c, "ui2_misc", slice_rec((W, H), (box[0] + R + 6, 50, box[2] - R - 6, 74), (12, 14, 12, 18), 0.42))


def build_ui2():
    make_u2_panels()
    make_u2_buttons()
    make_u2_tabs()
    make_u2_cards()
    make_u2_misc()


def build_all():
    make_panel("ui_panel", dark=False)
    make_panel("ui_panel_dark", dark=True)
    make_buttons()
    make_tabs()
    make_cards()
    make_price_tag()
    make_badge()
    make_ribbon()
    make_bar()
    make_close()
    make_dot()
    make_pattern()
    make_wood_strip()
    make_icons()
    build_ui2()


def is_pow2(n):
    return n > 0 and (n & (n - 1)) == 0


def write_outputs():
    os.makedirs(OUT_DIR, exist_ok=True)
    keep = set()
    slices = {}
    for name, t in sorted(TEXTURES.items()):
        img = t["img"]
        w, h = img.size
        assert is_pow2(w) and is_pow2(h) and max(w, h) <= 1024, f"{name}: {w}x{h}"
        path = os.path.join(OUT_DIR, name + ".png")
        img.save(path, optimize=True)
        keep.add(name + ".png")
        if t["slice"]:
            slices[name] = t["slice"]
    for f in os.listdir(OUT_DIR):
        if f.endswith(".png") and f not in keep:
            os.remove(os.path.join(OUT_DIR, f))
    with open(SLICES_JSON, "w", encoding="utf-8") as fh:
        json.dump(slices, fh, indent=1, sort_keys=True)
        fh.write("\n")
    write_luau(slices)
    write_manifest()
    print(f"{len(TEXTURES)} textures -> {os.path.relpath(OUT_DIR, ROOT)} ({len(slices)} 9-slice)")


def _num(v):
    return str(int(v)) if float(v).is_integer() else repr(round(float(v), 4))


def write_luau(slices):
    lines = [
        "--!strict",
        "-- GENERATED by scripts/make-ui-textures.py from assets/ui/slices.json. Don't edit.",
        "-- 9-slice data of the UI textures (UI/Skin): size, SliceCenter rect, transparent",
        "-- pad around the visible frame, preferred SliceScale and (bars) the fill inset.",
        "",
        "export type Slice = {",
        "\tsize: { number },",
        "\tcenter: { number },",
        "\tpad: { number },",
        "\tscale: number,",
        "\tinset: { number }?,",
        "}",
        "",
        "local SLICES: { [string]: Slice } = {",
    ]
    for name in sorted(slices):
        s = slices[name]
        parts = [
            f"size = {{ {', '.join(_num(v) for v in s['size'])} }}",
            f"center = {{ {', '.join(_num(v) for v in s['center'])} }}",
            f"pad = {{ {', '.join(_num(v) for v in s['pad'])} }}",
            f"scale = {_num(s['scale'])}",
        ]
        if "inset" in s:
            parts.append(f"inset = {{ {', '.join(_num(v) for v in s['inset'])} }}")
        lines.append(f"\t{name} = {{")
        for p in parts:
            lines.append(f"\t\t{p},")
        lines.append("\t},")
    lines += ["}", "", "-- Every texture name the skin may use (9-slice or not).", "local NAMES: { string } = {"]
    for name in sorted(TEXTURES):
        lines.append(f'\t"{name}",')
    lines += ["}", "", "return { slices = SLICES, names = NAMES }", ""]
    with open(SLICES_LUAU, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))
    # keep the generated file stylua-clean (scripts/check.sh formats src/)
    try:
        import subprocess

        subprocess.run(["stylua", SLICES_LUAU], cwd=ROOT, check=False, capture_output=True)
    except OSError:
        pass


def write_manifest():
    """Adds / refreshes the ui_* Image entries in assets/models/manifest.json."""
    entries = []
    wrapped = False
    if os.path.exists(MANIFEST):
        data = json.load(open(MANIFEST, encoding="utf-8"))
        wrapped = isinstance(data, dict)
        entries = data.get("assets", []) if wrapped else data
    def entry(name):
        return {
            "name": name,
            "path": f"../ui/{name}.png",
            "type": "Image",
            "description": f"Trunkfall UI texture: {name}",
        }

    # keep the existing order (small diffs); drop stale ui textures, append new ones
    out, seen = [], set()
    for e in entries:
        n = str(e.get("name", ""))
        if n.startswith("ui_") or n.startswith("ui2_"):
            if n not in TEXTURES:
                continue
            out.append(entry(n))
            seen.add(n)
        else:
            out.append(e)
    for name in sorted(TEXTURES):
        if name not in seen:
            out.append(entry(name))
    data = {"assets": out} if wrapped else out
    with open(MANIFEST, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")


# ---------------------------------------------------------------- previews (not shipped)


def nine_slice(img, info, w, h, scale):
    """Renders a texture 9-sliced to the visible size w x h (like Roblox, incl. pad)."""
    tw, th = img.size
    x0, y0, x1, y1 = info["center"]
    pl, pt, pr, pb = info["pad"]
    W = int(round(w + (pl + pr) * scale))
    H = int(round(h + (pt + pb) * scale))
    L, T, Rr, B = x0 * scale, y0 * scale, (tw - x1) * scale, (th - y1) * scale
    k = min(1.0, W / max(1e-6, L + Rr), H / max(1e-6, T + B))
    L, T, Rr, B = L * k, T * k, Rr * k, B * k
    out = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    xs_src = [0, x0, x1, tw]
    ys_src = [0, y0, y1, th]
    xs_dst = [0, L, W - Rr, W]
    ys_dst = [0, T, H - B, H]
    for i in range(3):
        for j in range(3):
            sx0, sx1 = xs_src[i], xs_src[i + 1]
            sy0, sy1 = ys_src[j], ys_src[j + 1]
            dx0, dx1 = int(round(xs_dst[i])), int(round(xs_dst[i + 1]))
            dy0, dy1 = int(round(ys_dst[j])), int(round(ys_dst[j + 1]))
            if dx1 <= dx0 or dy1 <= dy0 or sx1 <= sx0 or sy1 <= sy0:
                continue
            piece = img.crop((sx0, sy0, sx1, sy1)).resize((dx1 - dx0, dy1 - dy0), Image.LANCZOS)
            out.alpha_composite(piece, (dx0, dy0))
    return out, (int(round(pl * scale * k)), int(round(pt * scale * k)))


def tinted(img, color):
    arr = np.asarray(img, dtype=F32)
    arr[..., :3] *= np.array(color, F32) / 255.0
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")


def _font(size, bold=True):
    for p in (
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    ):
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def checker(w, h, a=(236, 228, 214), b=(222, 212, 196), cell=12):
    img = Image.new("RGBA", (w, h), a + (255,))
    d = ImageDraw.Draw(img)
    for y in range(0, h, cell):
        for x in range(0, w, cell):
            if (x // cell + y // cell) % 2:
                d.rectangle([x, y, x + cell - 1, y + cell - 1], fill=b + (255,))
    return img


def render_sheet(path):
    names = sorted(TEXTURES)
    groups = ["panels", "buttons", "tabs", "cards", "tags", "ribbon", "bars", "misc", "patterns", "icons", "emblems"]
    pad = 18
    width = 1800
    font = _font(13, False)
    hfont = _font(22)
    rows = []  # (group, [(name, img)])
    for g in groups:
        items = [(n, TEXTURES[n]["img"]) for n in names if TEXTURES[n]["group"] == g]
        if items:
            rows.append((g, items))
    # layout pass
    placements = []
    y = 70
    for g, items in rows:
        placements.append(("h", g, 20, y))
        y += 34
        x = 20
        rowh = 0
        for n, img in items:
            w, h = img.size
            if g == "icons" or g == "emblems":
                w, h = 128, 128
            elif w > 512:
                w, h = 512, int(h * 512 / w)
            if x + w > width - 20:
                x = 20
                y += rowh + 26
                rowh = 0
            placements.append(("i", n, x, y, w, h))
            x += w + pad
            rowh = max(rowh, h)
        y += rowh + 40
    # 9-slice demos
    demo_y = y
    y += 420
    sheet = checker(width, y)
    d = ImageDraw.Draw(sheet)
    d.text((20, 18), "Trunkfall UI textures: scripts/make-ui-textures.py (checker = transparent)", font=hfont, fill=(60, 36, 18))
    for p in placements:
        if p[0] == "h":
            d.text((p[2], p[3]), p[1].upper(), font=hfont, fill=(110, 70, 40))
        else:
            _, n, x, yy, w, h = p
            img = TEXTURES[n]["img"]
            if img.size != (w, h):
                img = img.resize((w, h), Image.LANCZOS)
            sheet.alpha_composite(img, (x, yy))
            d.text((x, yy + h + 4), n, font=font, fill=(70, 46, 26))
    # demos: stretched panels, buttons with text, bar, ribbon
    d.text((20, demo_y), "9-SLICE DEMOS (rendered at the in-game slice scale)", font=hfont, fill=(110, 70, 40))
    yy = demo_y + 40
    pn, off = nine_slice(TEXTURES["ui_panel"]["img"], TEXTURES["ui_panel"]["slice"], 420, 240, 0.42)
    sheet.alpha_composite(pn, (20 - off[0], yy - off[1]))
    pn, off = nine_slice(TEXTURES["ui_panel_dark"]["img"], TEXTURES["ui_panel_dark"]["slice"], 300, 240, 0.42)
    sheet.alpha_composite(pn, (470 - off[0], yy - off[1]))
    bx = 800
    bfont = _font(20)
    for i, (v, label, col) in enumerate((("primary", "PLAY", (60, 36, 18)), ("secondary", "Details", (60, 36, 18)), ("danger", "Leave", (255, 255, 255)), ("robux", "R$ 99", (255, 255, 255)))):
        for j, st in enumerate(("", "_hover", "_pressed")):
            n = f"ui_btn_{v}{st}"
            b, off = nine_slice(TEXTURES[n]["img"], TEXTURES[n]["slice"], 150, 48, 0.42)
            px, py = bx + j * 170, yy + i * 62
            sheet.alpha_composite(b, (px - off[0], py - off[1]))
            draw_text_center(sheet, label, (px, py + (2 if st == "_pressed" else 0) - 3, px + 150, py + 48 - 6), bfont, col)
    tx = 1330
    for i, n in enumerate(("ui_tab_active", "ui_tab_inactive")):
        b, off = nine_slice(TEXTURES[n]["img"], TEXTURES[n]["slice"], 130, 40, 0.42)
        sheet.alpha_composite(b, (tx + i * 140 - off[0], yy - off[1]))
    for i, rar in enumerate(("common", "rare", "epic", "legendary")):
        base, off = nine_slice(tinted(TEXTURES["ui_card_base"]["img"], (255, 244, 214)), TEXTURES["ui_card_base"]["slice"], 100, 120, 0.4)
        px, py = tx + (i % 2) * 120 - 0, yy + 60 + (i // 2) * 0
        px = tx + i * 112
        py = yy + 60
        sheet.alpha_composite(base, (px - off[0], py - off[1]))
        fr, off = nine_slice(TEXTURES[f"ui_card_{rar}"]["img"], TEXTURES[f"ui_card_{rar}"]["slice"], 100, 120, 0.4)
        sheet.alpha_composite(fr, (px - off[0], py - off[1]))
    fr, off = nine_slice(TEXTURES["ui_bar_frame"]["img"], TEXTURES["ui_bar_frame"]["slice"], 300, 26, 0.45)
    sheet.alpha_composite(fr, (20 - off[0], yy + 270 - off[1]))
    fl, off = nine_slice(tinted(TEXTURES["ui_bar_fill"]["img"], (110, 210, 90)), TEXTURES["ui_bar_fill"]["slice"], 180, 26 - 7, 0.45)
    sheet.alpha_composite(fl, (24 - off[0], yy + 274 - off[1]))
    rb, off = nine_slice(TEXTURES["ui_ribbon"]["img"], TEXTURES["ui_ribbon"]["slice"], 300, 46, 0.45)
    sheet.alpha_composite(rb, (420 - off[0], yy + 262 - off[1]))
    draw_text_center(sheet, "TODAY'S PICKS", (420, yy + 262, 720, yy + 300), bfont, (255, 248, 230), stroke=(90, 30, 20))
    pt, off = nine_slice(TEXTURES["ui_price_tag"]["img"], TEXTURES["ui_price_tag"]["slice"], 120, 34, 0.45)
    sheet.alpha_composite(pt, (760 - off[0], yy + 268 - off[1]))
    draw_text_center(sheet, "1,200", (770, yy + 268, 880, yy + 302), _font(17), (60, 36, 18))
    sheet.convert("RGB").save(path)
    print("sheet ->", path)


def draw_text_center(img, text, box, font, color, stroke=None):
    d = ImageDraw.Draw(img)
    x0, y0, x1, y1 = box
    bb = d.textbbox((0, 0), text, font=font, stroke_width=2 if stroke else 0)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    x = x0 + (x1 - x0 - tw) / 2 - bb[0]
    y = y0 + (y1 - y0 - th) / 2 - bb[1]
    if stroke:
        d.text((x, y), text, font=font, fill=color, stroke_width=2, stroke_fill=stroke)
    else:
        d.text((x, y), text, font=font, fill=color)


# ---------------------------------------------------------------- mocks (not shipped)
# Shop and lobby composed from the textures at the real ShopUI / LobbyUI design
# sizes (PC, scale 1), the way UI/Skin draws them. DejaVu stands in for Fredoka.

INK_T = (48, 30, 18)
CREAM_T = (255, 244, 214)
BROWN_T = (110, 70, 40)


class Mock:
    def __init__(self, w, h):
        self.img = Image.new("RGBA", (w, h), (0, 0, 0, 255))
        self.d = ImageDraw.Draw(self.img)

    def tex(self, name):
        return TEXTURES[name]["img"]

    def slice(self, name, x, y, w, h, mul=1.0, tint=None, dense=True):
        info = TEXTURES[name]["slice"]
        img = self.tex(name)
        if tint:
            img = tinted(img, tint)
        size, c, p = info["size"], info["center"], info["pad"]
        s = info["scale"] * (0.85 if dense else 1) * mul
        bx = (c[0] - p[0]) + (size[0] - c[2] - p[2])
        by = (c[1] - p[1]) + (size[1] - c[3] - p[3])
        s = min(s, w * 0.9 / bx, h * 0.9 / by)
        out, off = nine_slice(img, info, w, h, s)
        self.img.alpha_composite(out, (int(x - off[0]), int(y - off[1])))
        return s

    def fit(self, name, x, y, size, grow=1.0):
        img = self.tex(name)
        sz = int(size * grow)
        im = img.resize((sz, sz), Image.LANCZOS)
        self.img.alpha_composite(im, (int(x + size / 2 - sz / 2), int(y + size / 2 - sz / 2)))

    def text(self, t, x, y, size, color, anchor="la", stroke=None, bold=True):
        f = _font(size, bold)
        if stroke:
            self.d.text((x, y), t, font=f, fill=color, anchor=anchor, stroke_width=max(1, size // 12), stroke_fill=stroke)
        else:
            self.d.text((x, y), t, font=f, fill=color, anchor=anchor)

    def button(self, x, y, w, h, base, label, icon=None, size=17, color=INK_T, state="", tint=None):
        name = base + state
        self.slice(name, x, y, w, h, tint=tint)
        light = (0.299 * color[0] + 0.587 * color[1] + 0.114 * color[2]) / 255 > 0.6
        stroke = (62, 38, 22) if light else None
        f = _font(size)
        tw = self.d.textlength(label, font=f)
        isz = int(size * 1.25) if icon else 0
        gap = 5 if icon else 0
        total = tw + isz + gap
        cx = x + w / 2 - total / 2
        cy = y + (h - 3) / 2 + (2 if state == "_pressed" else 0)
        if icon:
            self.fit(icon, cx, cy - isz / 2, isz)
        self.text(label, cx + isz + gap, cy, size, color, "lm", stroke)

    def dot(self, x, y, size=14, name="ui_dot"):
        self.fit(name, x - size / 2, y - size / 2, size, 1.7)


def _bg(m, w, h, top, bottom):
    arr = np.zeros((h, w, 4), np.uint8)
    for i in range(3):
        arr[..., i] = np.linspace(top[i], bottom[i], h)[:, None]
    arr[..., 3] = 255
    m.img = Image.fromarray(arr, "RGBA")
    m.d = ImageDraw.Draw(m.img)


def render_shop_mock(path):
    W, H = 1100, 660
    m = Mock(W, H)
    _bg(m, W, H, (92, 150, 120), (40, 70, 60))
    px, py, pw, ph = 50, 30, 1000, 600
    s = m.slice("ui_panel", px, py, pw, ph)
    # cheese pattern over the parchment
    tile = m.tex("ui_pattern_cheese").resize((110, 110), Image.LANCZOS)
    a = np.asarray(tile).copy()
    a[..., 3] = (a[..., 3] * 0.14).astype(np.uint8)
    tile = Image.fromarray(a, "RGBA")
    inset = int((PANEL_FRAME + 4) * s)
    for ty in range(py + inset, py + ph - inset, 110):
        for tx in range(px + inset, px + pw - inset, 110):
            cw = min(110, px + pw - inset - tx)
            ch = min(110, py + ph - inset - ty)
            m.img.alpha_composite(tile.crop((0, 0, cw, ch)), (tx, ty))
    # header: ribbon title, balances, daily, close
    m.slice("ui_ribbon", px + 16 - 14, py + 6 - 5, 120 + 28, 40 + 10, mul=1, dense=True)
    m.text("Shop", px + 16 + 60, py + 26, 26, CREAM_T, "mm", (62, 38, 22))
    bx = px + 160
    m.fit("ui_icon_cheese", bx, py + 12, 28)
    m.text("12.5K", bx + 32, py + 26, 18, BROWN_T, "lm")
    m.fit("ui_icon_golden_cheese", bx + 100, py + 12, 28)
    m.text("340", bx + 132, py + 26, 18, BROWN_T, "lm")
    m.button(px + pw - 70 - 230, py + 6, 230, 48, "ui_btn_robux", "Claim daily (day 3)", "ui_icon_gift", 16, (255, 255, 255))
    m.dot(px + pw - 70 - 2, py + 6 + 2)
    m.fit("ui_close", px + pw - 12 - 48, py + 6, 48, 1.25)
    # tabs
    tabs = ["Featured", "Cosmetics", "Passes", "Golden", "Boosts", "Herd Pass", "Cheese Shop"]
    ty = py + 60
    for i, t in enumerate(tabs):
        tx = px + 16 + i * 138
        m.slice("ui_tab_active" if i == 0 else "ui_tab_inactive", tx, ty, 132, 40)
        m.text(t, tx + 66, ty + 21, 15, INK_T, "mm")
    m.dot(px + 16 + 5 * 138 + 132, ty + 2, 12)
    # content
    cx, cy = px + 20, ty + 52
    m.fit("ui_icon_star", cx, cy, 24)
    m.text("Today's picks", cx + 30, cy + 12, 20, INK_T, "lm")
    m.text("The same for every player today.", cx, cy + 32, 13, BROWN_T, "lm", bold=False)
    cards = [
        ("Party Hat", "Hat · A paper cone, slightly crushed", (255, 120, 160), "common", ("ui_btn_primary", "1.2K", "ui_icon_cheese", INK_T, None)),
        ("Crumb Trail", "Trail · Leaves a sprinkle of crumbs", (255, 214, 92), "legendary", ("ui_btn_robux", "Equip", None, (255, 255, 255), None)),
        ("Mint Tint", "Tint · A cool minty hide", (140, 230, 190), "common", ("ui_btn_tint", "50", "ui_icon_golden_cheese", INK_T, (255, 140, 40))),
        ("Royal Cape", "Elephante skin · cosmetic only", (150, 88, 214), "common", ("ui_btn_tint", "120", "ui_icon_golden_cheese", INK_T, (255, 140, 40))),
    ]
    gy = cy + 48
    for i, (title, sub, sw, rar, (bb, bl, bi, bc, btint)) in enumerate(cards):
        gx = cx + i * 236
        highlight = rar == "legendary"
        base = (255, 236, 170) if highlight else CREAM_T
        m.slice("ui_card_base", gx, gy, 228, 144, tint=base)
        m.slice(f"ui_card_{rar}", gx, gy, 228, 144)
        m.d.ellipse([gx + 8, gy + 8, gx + 34, gy + 34], fill=sw + (255,), outline=(62, 38, 22), width=2)
        if highlight:
            m.fit("ui_icon_check", gx + 40, gy + 9, 22)
        m.text(title, gx + (64 if highlight else 42), gy + 21, 17, INK_T, "lm")
        m.text(sub, gx + 10, gy + 50, 12, BROWN_T, "lm", bold=False)
        if rar != "legendary" and i == 0:
            pass
        m.button(gx + 8, gy + 144 - 6 - 48, 212, 48, bb, bl, bi, 16, bc, tint=btint)
        if i == 1:
            m.slice("ui_badge", gx + 228 - 70, gy - 8, 64, 18, tint=(52, 132, 60))
            m.text("OWNED", gx + 228 - 38, gy + 1, 10, (255, 255, 255), "mm", (62, 38, 22))
    # packs row
    ry = gy + 160
    m.fit("ui_icon_gift", cx, ry, 24)
    m.text("Packs & bundles", cx + 30, ry + 12, 20, INK_T, "lm")
    m.text("Fixed contents. Nothing is random.", cx, ry + 32, 13, BROWN_T, "lm", bold=False)
    rowy = ry + 46
    m.slice("ui_card_base", cx, rowy, 950, 112, tint=CREAM_T)
    m.slice("ui_card_rare", cx, rowy, 950, 112)
    m.text("Starter Pack", cx + 12, rowy + 22, 18, INK_T, "lm")
    for k, b in enumerate(("2,000 cheese and 100 Golden Cheese", "The Party Hat and the Crumb Trail", "Once per account")):
        m.text("• " + b, cx + 12, rowy + 46 + k * 18, 13, BROWN_T, "lm", bold=False)
    m.button(cx + 950 - 160, rowy + 8, 150, 48, "ui_btn_robux", "99", "ui_icon_coin", 17, (255, 255, 255))
    m.button(cx + 950 - 160, rowy + 60, 150, 48, "ui_btn_secondary", "Details", None, 15)
    m.img.convert("RGB").save(path)
    print("mock ->", path)


def render_lobby_mock(path):
    W, H = 1600, 900
    m = Mock(W, H)
    _bg(m, W, H, (126, 196, 236), (88, 150, 96))
    # ground and a few cheese wedges for context
    m.d.ellipse([200, 560, 1400, 1100], fill=(250, 210, 90, 255))
    m.text("Next match in 0:24", W / 2, 40, 38, (255, 204, 51), "mm", (62, 38, 22))
    m.text("3 heroes ready · 2 bots will fill the squad", W / 2, 84, 20, CREAM_T, "mm", (62, 38, 22))
    # Squads panel (Theme.panel, skinned) with flat pads inside (they lay out rows)
    sx, sy = W - 14 - 300 * 0.9, 14
    s = m.slice("ui_panel", sx, sy, 270, 423)
    m.text("Squads (1 + 2 🤖)".replace(" 🤖", " bots"), sx + 22, sy + 30, 20, INK_T, "lm")
    for i, (nm, col) in enumerate((("Cheddar", (255, 204, 51)), ("Brie", (120, 200, 255)), ("Gouda", (255, 140, 80)))):
        yy = sy + 52 + i * 118
        m.d.rounded_rectangle([sx + 20, yy, sx + 250, yy + 110], 9, fill=(238, 222, 184, 255), outline=(110, 70, 40), width=2)
        m.d.rounded_rectangle([sx + 20, yy, sx + 250, yy + 24], 9, fill=col + (255,))
        m.text(nm + ("  ★ your squad" if i == 0 else ""), sx + 30, yy + 12, 15, INK_T, "lm")
        for k, who in enumerate(("You", "Bot Brie", "Bot Gouda") if i == 0 else ("Bot A", "Bot B", "—")):
            m.text(who, sx + 30, yy + 38 + k * 24, 14, INK_T, "lm")
    # left column: account strip + Pressure box (they lay out rows: flat look)
    m.d.rounded_rectangle([14, 14, 284, 104], 13, fill=(44, 28, 17, 230), outline=(255, 214, 92), width=2)
    m.fit("ui_icon_star", 26, 26, 30)
    m.text("Level 12", 64, 40, 18, CREAM_T, "lm")
    m.slice("ui_bar_frame", 26, 66, 246, 24)
    m.slice("ui_bar_fill", 26 + 3, 66 + 3, 150, 18, tint=(110, 190, 255))
    m.text("1,240 / 2,000 XP", 149, 78, 13, (255, 255, 255), "mm", (62, 38, 22))
    # bottom bar: wood strip with a cheese stroke
    bw, bh = int(1040 * 0.9), int(78 * 0.9)
    bx, by = (W - bw) // 2, H - 14 - bh
    wood_img = m.tex("ui_wood_strip").resize((bh * 8, bh), Image.LANCZOS)
    bar = Image.new("RGBA", (bw, bh))
    for x in range(0, bw, bh * 8):
        bar.alpha_composite(wood_img.crop((0, 0, min(bh * 8, bw - x), bh)), (x, 0))
    mask = Image.new("L", (bw, bh), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, bw - 1, bh - 1], 16, fill=255)
    m.img.paste(bar, (bx, by), mask)
    m.d.rounded_rectangle([bx, by, bx + bw, by + bh], 16, outline=(255, 204, 51), width=3)
    k = 0.9
    items = [
        (230, "ui_btn_secondary", "Elephante", None, INK_T, 0),
        (140, "ui_btn_robux", "Perks", None, (255, 255, 255), 0),
        (190, "ui_btn_secondary", "Bot fill: On", None, INK_T, 0),
        (130, "ui_btn_primary", "Shop", None, INK_T, 0),
        (48, "ui_btn_secondary", "", None, INK_T, 0),
        (100, None, "0", "ui_icon_cheese", CREAM_T, 0),
        (170, "ui_btn_robux", "READY!", None, (255, 255, 255), 6),
    ]
    total = sum(w for w, *_ in items) + 10 * (len(items) - 1)
    x = bx + (bw - total * k) / 2
    for w, base, label, icon, col, extra in items:
        ww, hh = w * k, (48 + extra) * k
        yy = by + (bh - hh) / 2
        if base:
            m.button(x, yy, ww, hh, base, label, icon, int((26 if extra else 18) * k), col)
            if label == "Shop":
                m.dot(x + ww - 2, yy + 2, 13)
            if label == "":
                m.text("♪", x + ww / 2, yy + hh / 2 - 2, 20, INK_T, "mm")
        else:
            m.fit(icon, x + 10, yy + hh / 2 - 13, 26)
            m.text(label, x + 42, yy + hh / 2, 20, CREAM_T, "lm", (62, 38, 22))
        x += (w + 10) * k
    m.img.convert("RGB").save(path)
    print("mock ->", path)


PANEL_FRAME = 50


def render_mocks(out):
    render_shop_mock(os.path.join(out, "mock_shop.png"))
    render_lobby_mock(os.path.join(out, "mock_lobby.png"))



def render_sheet2(path):
    groups = ["ui2_panels", "ui2_buttons", "ui2_squircles", "ui2_tabs", "ui2_cards", "ui2_misc"]
    width = 1800
    font = _font(13, False)
    hfont = _font(22)
    placements = []
    y = 70
    for g in groups:
        items = [(n, TEXTURES[n]["img"]) for n in sorted(TEXTURES) if TEXTURES[n]["group"] == g]
        if not items:
            continue
        placements.append(("h", g, 20, y))
        y += 34
        x, rowh = 20, 0
        for n, img in items:
            w, h = img.size
            if x + w > width - 20:
                x, y, rowh = 20, y + rowh + 26, 0
            placements.append(("i", n, x, y, w, h))
            x += w + 18
            rowh = max(rowh, h)
        y += rowh + 40
    demo_y = y
    sheet = Image.new("RGBA", (width, y + 420), (232, 236, 240, 255))
    sheet.alpha_composite(checker(width, y + 420, (244, 240, 232), (232, 226, 216)))
    d = ImageDraw.Draw(sheet)
    d.text((20, 18), "Trunkfall UI set 2 (ui2_): flatter, cleaner. scripts/make-ui-textures.py", font=hfont, fill=(52, 34, 20))
    for p_ in placements:
        if p_[0] == "h":
            d.text((p_[2], p_[3]), p_[1].upper(), font=hfont, fill=(110, 70, 40))
        else:
            _, n, x, yy, w, h = p_
            sheet.alpha_composite(TEXTURES[n]["img"], (x, yy))
            d.text((x, yy + h + 4), n, font=font, fill=(70, 46, 26))
    m = Mock(width, y + 420)
    m.img = sheet
    m.d = ImageDraw.Draw(sheet)
    yy = demo_y
    m.d.text((20, yy), "9-SLICE DEMOS (in-game slice scale, PC)", font=hfont, fill=(110, 70, 40))
    yy += 44
    m.slice("ui2_panel", 20, yy, 420, 250)
    m.slice("ui2_panel_dark", 470, yy, 300, 250)
    for i, (v, label, col) in enumerate((("primary", "PLAY", U2_INK), ("secondary", "Details", U2_INK), ("danger", "Leave", WHITE), ("robux", "99", WHITE))):
        for j, st in enumerate(("", "_hover", "_pressed")):
            m.button(800 + j * 170, yy + i * 60, 150, 46, f"ui2_btn_{v}", label, "ui_icon_coin" if v == "robux" else None, 18, col, st)
        m.slice(f"ui2_btn_{v}_sq", 1320, yy + i * 60, 46, 46)
    for i, n in enumerate(("ui2_tab_active", "ui2_tab_inactive")):
        m.slice(n, 1400 + i * 140, yy, 130, 38)
        m.text(("Featured", "Boosts")[i], 1400 + i * 140 + 65, yy + 18, 15, U2_INK, "mm")
    for i, rar in enumerate(("common", "rare", "epic", "legendary")):
        m.slice("ui2_card_base", 1400 + (i % 2) * 140, yy + 60 + (i // 2) * 100, 128, 88, tint=(255, 248, 232))
        m.slice(f"ui2_card_{rar}", 1400 + (i % 2) * 140, yy + 60 + (i // 2) * 100, 128, 88)
    m.slice("ui2_bar_frame", 20, yy + 270, 300, 24)
    m.slice("ui2_bar_fill", 23, yy + 273, 180, 18, tint=(110, 210, 90))
    m.slice("ui2_ribbon", 360, yy + 262, 240, 40)
    m.text("Today's picks", 480, yy + 280, 18, CREAM_T, "mm", (40, 24, 12))
    m.slice("ui2_input", 640, yy + 262, 220, 40)
    m.text("Search…", 660, yy + 281, 15, U2_INK_SOFT, "lm", bold=False)
    m.slice("ui2_input_focus", 880, yy + 262, 220, 40)
    m.slice("ui2_price_tag", 1120, yy + 264, 120, 36)
    m.fit("ui_icon_cheese", 1124, yy + 268, 26)
    m.text("1,200", 1190, yy + 281, 16, U2_INK, "mm")
    m.slice("ui2_dock", 20, yy + 312, 700, 44)
    sheet.convert("RGB").save(path)
    print("sheet2 ->", path)


def render_shop_mock2(path):
    W, H = 1100, 660
    m = Mock(W, H)
    _bg(m, W, H, (120, 170, 150), (60, 96, 84))
    px, py, pw, ph = 50, 30, 1000, 600
    m.slice("ui2_panel", px, py, pw, ph)
    m.slice("ui2_ribbon", px + 16 - 14, py + 6 - 5, 120 + 28, 40 + 10)
    m.text("Shop", px + 16 + 60, py + 25, 24, CREAM_T, "mm", (40, 24, 12))
    bx = px + 170
    m.slice("ui2_price_tag", bx, py + 10, 118, 34)
    m.fit("ui_icon_cheese", bx + 4, py + 14, 26)
    m.text("12.5K", bx + 72, py + 27, 16, U2_INK, "mm")
    m.slice("ui2_price_tag", bx + 130, py + 10, 108, 34)
    m.fit("ui_icon_golden_cheese", bx + 134, py + 14, 26)
    m.text("340", bx + 196, py + 27, 16, U2_INK, "mm")
    m.button(px + pw - 70 - 230, py + 8, 230, 46, "ui2_btn_robux", "Claim daily (day 3)", "ui_icon_gift", 16, (255, 255, 255))
    m.dot(px + pw - 70 - 2, py + 8 + 2, 14, "ui2_dot")
    m.fit("ui2_close", px + pw - 14 - 46, py + 8, 46, 1.2)
    tabs = ["Featured", "Cosmetics", "Passes", "Golden", "Boosts", "Herd Pass", "Cheese Shop"]
    ty = py + 64
    for i, t in enumerate(tabs):
        tx = px + 16 + i * 138
        m.slice("ui2_tab_active" if i == 0 else "ui2_tab_inactive", tx, ty, 132, 38)
        m.text(t, tx + 66, ty + 18, 15, U2_INK, "mm")
    m.dot(px + 16 + 5 * 138 + 130, ty + 4, 12, "ui2_dot")
    cx, cy = px + 22, ty + 54
    m.fit("ui_icon_star", cx, cy, 22)
    m.text("Today's picks", cx + 28, cy + 11, 20, U2_INK, "lm")
    m.text("The same for every player today.", cx, cy + 31, 13, U2_INK_SOFT, "lm", bold=False)
    cards = [
        ("Party Hat", "Hat · A paper cone, slightly crushed", (255, 120, 160), "common", ("ui2_btn_primary", "1.2K", "ui_icon_cheese", U2_INK, None)),
        ("Crumb Trail", "Trail · Leaves a sprinkle of crumbs", (255, 214, 92), "legendary", ("ui2_btn_robux", "Equip", None, (255, 255, 255), None)),
        ("Mint Tint", "Tint · A cool minty hide", (140, 230, 190), "rare", ("ui2_btn_tint", "50", "ui_icon_golden_cheese", U2_INK, (255, 160, 70))),
        ("Royal Cape", "Elephante skin · cosmetic only", (150, 88, 214), "epic", ("ui2_btn_tint", "120", "ui_icon_golden_cheese", U2_INK, (255, 160, 70))),
    ]
    gy = cy + 46
    for i, (title, sub_, sw, rar, (bb, bl, bi, bc, btint)) in enumerate(cards):
        gx = cx + i * 236
        base = (255, 244, 210) if rar == "legendary" else (255, 252, 244)
        m.slice("ui2_card_base", gx, gy, 228, 144, tint=base)
        m.slice(f"ui2_card_{rar}", gx, gy, 228, 144)
        m.d.ellipse([gx + 10, gy + 10, gx + 34, gy + 34], fill=sw + (255,), outline=U2_INK, width=2)
        m.text(title, gx + 42, gy + 22, 17, U2_INK, "lm")
        m.text(sub_, gx + 12, gy + 50, 12, U2_INK_SOFT, "lm", bold=False)
        m.button(gx + 10, gy + 144 - 8 - 46, 208, 46, bb, bl, bi, 16, bc, tint=btint)
        if i == 1:
            m.slice("ui2_badge", gx + 228 - 72, gy - 9, 64, 18, tint=(52, 150, 80))
            m.text("OWNED", gx + 228 - 40, gy, 10, (255, 255, 255), "mm", (30, 60, 30))
    ry = gy + 162
    m.fit("ui_icon_gift", cx, ry, 22)
    m.text("Packs & bundles", cx + 28, ry + 11, 20, U2_INK, "lm")
    m.text("Fixed contents. Nothing is random.", cx, ry + 31, 13, U2_INK_SOFT, "lm", bold=False)
    rowy = ry + 46
    m.slice("ui2_card_base", cx, rowy, 950, 112, tint=(255, 252, 244))
    m.slice("ui2_card_rare", cx, rowy, 950, 112)
    m.text("Starter Pack", cx + 14, rowy + 22, 18, U2_INK, "lm")
    for k, b in enumerate(("2,000 cheese and 100 Golden Cheese", "The Party Hat and the Crumb Trail", "Once per account")):
        m.text("• " + b, cx + 14, rowy + 46 + k * 18, 13, U2_INK_SOFT, "lm", bold=False)
    m.button(cx + 950 - 166, rowy + 10, 150, 44, "ui2_btn_robux", "99", "ui_icon_coin", 17, (255, 255, 255))
    m.button(cx + 950 - 166, rowy + 60, 150, 44, "ui2_btn_secondary", "Details", None, 15, U2_INK)
    # the lobby dock under the shop for a feel of the whole set
    m.img.convert("RGB").save(path)
    print("mock2 ->", path)


def render_dock_mock2(path):
    W, H = 1200, 140
    m = Mock(W, H)
    _bg(m, W, H, (250, 214, 110), (236, 190, 80))
    dx, dy, dw, dh = 40, 30, 1120, 78
    m.slice("ui2_dock", dx, dy, dw, dh)
    items = [(230, "ui2_btn_secondary", "Elephante", None, U2_INK), (140, "ui2_btn_robux", "Perks", None, (255, 255, 255)),
             (190, "ui2_btn_secondary", "Bot fill: On", None, U2_INK), (130, "ui2_btn_primary", "Shop", None, U2_INK),
             (48, "ui2_btn_secondary_sq", "", None, U2_INK), (100, None, "0", "ui_icon_cheese", CREAM_T), (170, "ui2_btn_robux", "READY!", None, (255, 255, 255))]
    total = sum(i[0] for i in items) + 10 * (len(items) - 1)
    x = dx + (dw - total) / 2
    for w, base, label, icon, col in items:
        h = 48 if label != "READY!" else 54
        yy = dy + (dh - h) / 2
        if base:
            m.button(x, yy, w, h, base, label, icon, 24 if label == "READY!" else 18, col)
            if label == "":
                m.text("♪", x + w / 2, yy + h / 2 - 2, 20, U2_INK, "mm")
            if label == "Shop":
                m.dot(x + w - 2, yy + 2, 13, "ui2_dot")
        else:
            m.fit(icon, x + 10, yy + h / 2 - 13, 26)
            m.text(label, x + 42, yy + h / 2, 20, CREAM_T, "lm", (30, 20, 10))
        x += w + 10
    m.img.convert("RGB").save(path)
    print("dock2 ->", path)


def main(argv):
    if "--only-ui2" in argv:  # quick preview of set 2 (writes nothing in the repo)
        make_icons()
        build_ui2()
    else:
        build_all()
        write_outputs()
    if "--preview" in argv:
        i = argv.index("--preview")
        out = argv[i + 1] if i + 1 < len(argv) else "."
        os.makedirs(out, exist_ok=True)
        if "--only-ui2" not in argv:
            render_sheet(os.path.join(out, "sheet.png"))
            render_mocks(out)
        render_sheet2(os.path.join(out, "sheet2.png"))
        render_shop_mock2(os.path.join(out, "mock_shop2.png"))
        render_dock_mock2(os.path.join(out, "mock_dock2.png"))


if __name__ == "__main__":
    main(sys.argv[1:])
