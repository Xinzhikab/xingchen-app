#!/usr/bin/env python3
"""用 Pillow 生成星辰首发 12 套装扮素材，并通过 pack_decoration 写入 decorations/index.json。

用法（仓库根目录）：
    python3 -B decorations/tools/generate_starter.py            # 生成并更新 index.json
    python3 -B decorations/tools/generate_starter.py --template  # 同时刷新 TEMPLATE 示例
    python3 -B decorations/tools/generate_starter.py --dart      # 打印客户端内置常量

绘制风格：克制、柔光、透亮；全部使用固定随机种子，重复执行结果一致。
"""
import argparse
import json
import math
from pathlib import Path
import random
import sys
import tempfile

from PIL import Image, ImageChops, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(ROOT / 'scripts'))

from starter_catalog import AUTHOR, STARTER  # noqa: E402

SS = 4  # 头像框超采样倍数


# ------------------------------------------------------------------ 基础工具
def rgba(text):
    h = text.lstrip('#')
    if len(h) == 6:
        h = 'ff' + h
    a, r, g, b = (int(h[i:i + 2], 16) for i in range(0, 8, 2))
    return r, g, b, a


def lerp(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def ramp(colors, t):
    t = min(1.0, max(0.0, t))
    if len(colors) == 1:
        return colors[0]
    pos = t * (len(colors) - 1)
    i = min(int(pos), len(colors) - 2)
    return lerp(colors[i], colors[i + 1], pos - i)


def linear(width, height, colors, angle):
    """线性渐变，低分辨率计算后平滑放大，既快又无色带。"""
    colors = [rgba(c) if isinstance(c, str) else c for c in colors]
    sw, sh = max(2, width // 6), max(2, height // 6)
    small = Image.new('RGBA', (sw, sh))
    rad = math.radians(angle)
    dx, dy = math.cos(rad), math.sin(rad)
    span = abs(width * dx) + abs(height * dy) or 1
    px = small.load()
    for j in range(sh):
        for i in range(sw):
            x = (i + .5) / sw * width - width / 2
            y = (j + .5) / sh * height - height / 2
            px[i, j] = ramp(colors, (x * dx + y * dy) / span + .5)
    return small.resize((width, height), Image.BICUBIC)


def conic(size, colors, rotate=-90):
    colors = [rgba(c) if isinstance(c, str) else c for c in colors]
    n = 180
    small = Image.new('RGBA', (n, n))
    px = small.load()
    for j in range(n):
        for i in range(n):
            ang = math.degrees(math.atan2(j + .5 - n / 2, i + .5 - n / 2)) - rotate
            px[i, j] = ramp(colors, (ang % 360) / 360)
    return small.resize((size, size), Image.BICUBIC)


def tinted(mask, fill):
    """用 mask 裁切 fill，保持 RGB 不被透明黑污染。"""
    layer = fill.convert('RGBA')
    layer.putalpha(ImageChops.multiply(layer.getchannel('A'), mask))
    return layer


def solid(size, color):
    return Image.new('RGBA', size, color)


def over(base, layer):
    return Image.alpha_composite(base, layer)


def glow_of(mask, color, blur, strength=1.0):
    blurred = mask.filter(ImageFilter.GaussianBlur(blur))
    if strength != 1.0:
        blurred = blurred.point(lambda v: min(255, int(v * strength)))
    return tinted(blurred, solid(mask.size, color))


def ring_mask(size, r_in, r_out, k):
    c = size / 2
    m = Image.new('L', (size, size), 0)
    d = ImageDraw.Draw(m)
    d.ellipse([c - r_out * k, c - r_out * k, c + r_out * k, c + r_out * k], fill=255)
    d.ellipse([c - r_in * k, c - r_in * k, c + r_in * k, c + r_in * k], fill=0)
    return m


def polar(cx, cy, radius, deg):
    a = math.radians(deg)
    return cx + radius * math.cos(a), cy + radius * math.sin(a)


def sparkle_points(cx, cy, r, inner=.2, rot=0):
    pts = []
    for i in range(8):
        rad = r if i % 2 == 0 else r * inner
        a = math.radians(rot + i * 45)
        pts.append((cx + rad * math.cos(a), cy + rad * math.sin(a)))
    return pts


def draw_sparkle(mask, cx, cy, r, inner=.2, rot=0, fill=255):
    ImageDraw.Draw(mask).polygon(sparkle_points(cx, cy, r, inner, rot), fill=fill)


def petal_points(cx, cy, length, width, angle):
    """水滴形花瓣：根部在 (cx, cy)，沿 angle 方向展开，尖端带小缺口。"""
    pts = []
    steps = 20
    for i in range(steps + 1):
        u = i / steps
        half = width / 2 * math.sin(math.pi * u ** .72) * (1 - .12 * u)
        pts.append((u * length, half))
    for i in range(steps, -1, -1):
        u = i / steps
        half = width / 2 * math.sin(math.pi * u ** .72) * (1 - .12 * u)
        if i == steps:
            pts.append((length * 1.0 - length * .05, 0))  # 尖端缺口
        pts.append((u * length, -half))
    c, s = math.cos(math.radians(angle)), math.sin(math.radians(angle))
    return [(cx + x * c - y * s, cy + x * s + y * c) for x, y in pts]


def finish(image, size=None):
    return image.resize(size, Image.LANCZOS) if size else image


def erase_disc(image, radius_px):
    c = image.width / 2
    hole = Image.new('L', image.size, 255)
    ImageDraw.Draw(hole).ellipse([c - radius_px, c - radius_px, c + radius_px, c + radius_px], fill=0)
    alpha = ImageChops.multiply(image.getchannel('A'), hole)
    image.putalpha(alpha)
    return image


# ------------------------------------------------------------------ 头像框（360×360）
def frame_art(kind, style):
    k = SS
    size = 360 * k
    c = size / 2
    rnd = random.Random(kind)
    colors = [rgba(x) for x in style['gradient']]
    glow_color = rgba(style.get('glowColor', '#00000000'))
    out = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    glow_mask = Image.new('L', (size, size), 0)

    if kind == 'stars':
        ring = ring_mask(size, 153, 158.5, k)
        out = over(out, tinted(ring, conic(size, colors)))
        glow_mask = ImageChops.lighter(glow_mask, ring)
        spark = Image.new('L', (size, size), 0)
        for ang, rad, r in [(-48, 166, 17), (196, 164, 10), (104, 163, 8)]:
            x, y = polar(c, c, rad * k, ang)
            draw_sparkle(spark, x, y, r * k, .18)
        dots = ImageDraw.Draw(spark)
        for ang, rad, r in [(-24, 172, 2.4), (160, 171, 2), (60, 169, 2.2), (-100, 170, 1.8)]:
            x, y = polar(c, c, rad * k, ang)
            dots.ellipse([x - r * k, y - r * k, x + r * k, y + r * k], fill=255)
        glow_mask = ImageChops.lighter(glow_mask, spark)
        out = over(out, tinted(spark, solid((size, size), (255, 255, 255, 255))))
    elif kind == 'petals':
        ring = ring_mask(size, 153, 157.5, k)
        out = over(out, tinted(ring, conic(size, colors, rotate=-30)))
        glow_mask = ImageChops.lighter(glow_mask, ring)
        petals = Image.new('RGBA', (size, size), (0, 0, 0, 0))
        hl = Image.new('RGBA', (size, size), (0, 0, 0, 0))
        specs = []
        for i in range(10):  # 上半环花瓣
            ang = 196 + i * 14.5 + rnd.uniform(-3, 3)
            specs.append((ang, 160 + rnd.uniform(-2, 3), rnd.uniform(26, 34), rnd.uniform(13, 17)))
        for i in range(4):  # 右下点缀
            ang = 18 + i * 17 + rnd.uniform(-3, 3)
            specs.append((ang, 160 + rnd.uniform(-1, 3), rnd.uniform(20, 28), rnd.uniform(11, 14)))
        for ang, rad, length, width in specs:
            x, y = polar(c, c, rad * k, ang)
            tilt = ang + 90 + rnd.uniform(-35, 35)
            fill = lerp(colors[0], colors[2], rnd.random())
            ImageDraw.Draw(petals).polygon(petal_points(x, y, length * k, width * k, tilt), fill=fill[:3] + (235,))
            ImageDraw.Draw(hl).polygon(petal_points(x, y, length * k * .62, width * k * .36, tilt + rnd.uniform(-6, 6)),
                                       fill=(255, 255, 255, 120))
        for ang in (172, 340, 70):  # 外圈漂浮碎瓣
            x, y = polar(c, c, 176 * k, ang + rnd.uniform(-6, 6))
            ImageDraw.Draw(petals).polygon(petal_points(x, y, 12 * k, 6.5 * k, rnd.uniform(0, 360)),
                                           fill=colors[2][:3] + (160,))
        out = over(over(out, petals), hl)
        glow_mask = ImageChops.lighter(glow_mask, petals.getchannel('A'))
    elif kind == 'prism':
        ring = ring_mask(size, 152, 161, k)
        out = over(out, tinted(ring, conic(size, colors, rotate=-60)))
        outer = ring_mask(size, 166, 168, k)
        out = over(out, tinted(outer, conic(size, [(*col[:3], 120) for col in colors], rotate=40)))
        shine = ring_mask(size, 152, 153.4, k)
        out = over(out, tinted(shine, solid((size, size), (255, 255, 255, 110))))
        glow_mask = ImageChops.lighter(glow_mask, ring)
        spark = Image.new('RGBA', (size, size), (0, 0, 0, 0))
        d = ImageDraw.Draw(spark)
        for ang, r, tint in [(-42, 172, colors[0]), (150, 171, colors[3]), (248, 172, colors[1])]:
            x, y = polar(c, c, r * k, ang)
            rot = ang + 90
            w, h = 9 * k, 19 * k
            pts = [(0, -h), (w, 0), (0, h * .6), (-w, 0)]
            cs, sn = math.cos(math.radians(rot)), math.sin(math.radians(rot))
            d.polygon([(x + px * cs - py * sn, y + px * sn + py * cs) for px, py in pts],
                      fill=tint[:3] + (215,))
            d.polygon([(x + px * cs - py * sn, y + px * sn + py * cs)
                       for px, py in [(0, -h * .75), (w * .35, 0), (0, h * .15), (-w * .2, 0)]],
                      fill=(255, 255, 255, 190))
        out = over(out, spark)
        glow_mask = ImageChops.lighter(glow_mask, spark.getchannel('A'))
    elif kind == 'film':
        band = ring_mask(size, 161, 175.5, k)
        film = tinted(band, solid((size, size), (176, 122, 42, 105)))
        holes = Image.new('L', (size, size), 255)
        hd = ImageDraw.Draw(holes)
        for i in range(48):
            ang = i * 7.5
            x, y = polar(c, c, 168.3 * k, ang)
            rect = [(-2.7 * k, -4.2 * k), (2.7 * k, -4.2 * k), (2.7 * k, 4.2 * k), (-2.7 * k, 4.2 * k)]
            cs, sn = math.cos(math.radians(ang + 90)), math.sin(math.radians(ang + 90))
            hd.polygon([(x + px * cs - py * sn, y + px * sn + py * cs) for px, py in rect], fill=0)
        film.putalpha(ImageChops.multiply(film.getchannel('A'), holes))
        out = over(out, film)
        edge = ImageChops.lighter(ring_mask(size, 160.4, 161.9, k), ring_mask(size, 174.6, 176, k))
        out = over(out, tinted(edge, conic(size, colors, rotate=-120)))
        main = ring_mask(size, 151.5, 157.5, k)
        out = over(out, tinted(main, conic(size, colors, rotate=-120)))
        hi = ring_mask(size, 152.2, 153.4, k)
        out = over(out, tinted(hi, solid((size, size), (255, 250, 225, 120))))
        glow_mask = ImageChops.lighter(glow_mask, ring_mask(size, 151, 176, k))
    else:
        raise ValueError(kind)

    glow = glow_of(glow_mask, glow_color, style.get('glowBlur', 8) * k * .7, 1.0)
    result = over(glow, out)
    result = erase_disc(result, 149 * k)
    return result.resize((360, 360), Image.LANCZOS)


def avatar_placeholder(diameter):
    s = diameter * 2
    img = linear(s, s, ['#FFE7D6', '#FFC9DC', '#E1CFFF'], 60)
    d = ImageDraw.Draw(img)
    d.ellipse([s * .36, s * .22, s * .64, s * .5], fill=(255, 255, 255, 205))
    d.ellipse([s * .2, s * .56, s * .8, s * 1.1], fill=(255, 255, 255, 190))
    mask = Image.new('L', (s, s), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, s - 1, s - 1], fill=255)
    img.putalpha(mask)
    return img.resize((diameter, diameter), Image.LANCZOS)


def frame_preview(frame):
    size = 288
    scale = size / 360
    bg = linear(size, size, ['#F9F3FA', '#E9F0FB'], 50)
    corner = Image.new('L', (size, size), 0)
    ImageDraw.Draw(corner).rounded_rectangle([0, 0, size - 1, size - 1], 44, fill=255)
    bg.putalpha(corner)
    avatar = avatar_placeholder(round(300 * scale))
    off = (size - avatar.width) // 2
    bg.alpha_composite(avatar, (off, off))
    bg.alpha_composite(frame.resize((size, size), Image.LANCZOS))
    return bg


# ------------------------------------------------------------------ 个人卡面
def blurred_ellipses(size, specs, blur):
    """逐个椭圆在同色底上模糊，避免与透明黑混合出脏边。"""
    out = Image.new('RGBA', size, (0, 0, 0, 0))
    for box, color in specs:
        layer = Image.new('RGBA', size, color[:3] + (0,))
        ImageDraw.Draw(layer).ellipse(box, fill=color)
        out = over(out, layer.filter(ImageFilter.GaussianBlur(blur)))
    return out


def stars(size, rnd, count, color=(255, 255, 255), big=1.0, region=None):
    layer = Image.new('RGBA', size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    x0, y0, x1, y1 = region or (0, 0, size[0], size[1])
    for _ in range(count):
        x, y = rnd.uniform(x0, x1), rnd.uniform(y0, y1)
        r = rnd.choice([.8, .8, 1.1, 1.4, 1.9]) * big
        a = rnd.randint(110, 235)
        d.ellipse([x - r, y - r, x + r, y + r], fill=color + (a,))
    return layer


def card_art(kind, style, width=720, height=216):
    rnd = random.Random(kind)
    k = 2
    w, h = width * k, height * k
    base = linear(w, h, style['gradient'], style.get('gradientAngle', 20))
    if kind == 'velvet':
        base = over(base, blurred_ellipses((w, h), [
            ((-w * .1, -h * .8, w * .55, h * .9), (255, 255, 255, 120)),
            ((w * .45, h * .2, w * 1.1, h * 1.7), (206, 196, 236, 120)),
        ], 70 * k))
        sheen = Image.new('RGBA', (w, h), (255, 255, 255, 0))
        d = ImageDraw.Draw(sheen)
        d.polygon([(w * .52, 0), (w * .66, 0), (w * .46, h), (w * .32, h)], fill=(255, 255, 255, 54))
        d.polygon([(w * .7, 0), (w * .74, 0), (w * .54, h), (w * .5, h)], fill=(255, 255, 255, 40))
        base = over(base, sheen.filter(ImageFilter.GaussianBlur(10 * k)))
    elif kind == 'pearl':
        base = over(base, blurred_ellipses((w, h), [
            ((w * .38, -h * .5, w * .95, h * .9), (255, 244, 250, 170)),
            ((w * .62, h * .1, w * 1.2, h * 1.5), (224, 205, 255, 140)),
            ((w * .2, h * .55, w * .62, h * 1.5), (255, 218, 200, 120)),
            ((w * .78, -h * .6, w * 1.1, h * .5), (205, 236, 255, 130)),
        ], 55 * k))
        petals = Image.new('RGBA', (w, h), (255, 255, 255, 0))
        d = ImageDraw.Draw(petals)
        for i in range(11):
            x = rnd.uniform(w * .52, w * .97)
            y = rnd.uniform(h * .08, h * .92)
            length = rnd.uniform(14, 24) * k
            wd = length * .52
            d.polygon(petal_points(x, y, length, wd, rnd.uniform(0, 360)),
                      fill=(255, 255, 255, rnd.randint(110, 175)))
        base = over(base, petals.filter(ImageFilter.GaussianBlur(.6 * k)))
        spark = Image.new('L', (w, h), 0)
        for _ in range(7):
            draw_sparkle(spark, rnd.uniform(w * .55, w * .96), rnd.uniform(h * .1, h * .9),
                         rnd.uniform(5, 10) * k, .2, fill=rnd.randint(170, 240))
        base = over(base, tinted(spark, solid((w, h), (255, 255, 255, 255))))
    elif kind == 'cinema':
        base = over(base, blurred_ellipses((w, h), [
            ((w * .66, h * .1, w * 1.15, h * 1.7), (255, 196, 140, 78)),
            ((w * .05, -h * .6, w * .6, h * .5), (110, 120, 235, 90)),
        ], 60 * k))
        # 星轨：以画面外一点为圆心的同心弧
        trail = Image.new('RGBA', (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(trail)
        cx, cy = w * .86, -h * .6
        for i, r in enumerate(range(int(h * 1.0), int(h * 2.9), int(h * .26))):
            d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(200, 205, 255, 34 + (i % 3) * 14), width=k)
        base = over(base, trail)
        base = over(base, stars((w, h), rnd, 150, (255, 255, 255), k))
        base = over(base, stars((w, h), rnd, 26, (255, 233, 168), 1.6 * k))
        # 胶片齿孔：上下边缘淡淡一行
        film = Image.new('RGBA', (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(film)
        for x in range(0, w, 15 * k):
            d.rounded_rectangle([x + 4 * k, 6 * k, x + 9 * k, 10 * k], 1 * k, fill=(255, 233, 168, 42))
            d.rounded_rectangle([x + 4 * k, h - 10 * k, x + 9 * k, h - 6 * k], 1 * k, fill=(255, 233, 168, 42))
        base = over(base, film)
        spark = Image.new('L', (w, h), 0)
        for x, y, r in [(.88, .26, 10), (.74, .68, 6), (.93, .72, 5)]:
            draw_sparkle(spark, w * x, h * y, r * k, .16)
        base = over(base, glow_of(spark, (255, 233, 168, 255), 6 * k))
        base = over(base, tinted(spark, solid((w, h), (255, 244, 210, 255))))
    elif kind == 'aurora':
        base = over(base, stars((w, h), rnd, 70, (255, 255, 255), k * .9))
        curtains = [
            ('#8FFFD9', .50, .20, 0.9, 150), ('#59C9FF', .62, .24, 1.7, 110),
            ('#C792FF', .72, .20, 2.6, 95), ('#7CFFB8', .38, .16, 3.4, 90),
        ]
        for color, cy, amp, phase, alpha in curtains:
            col = rgba(color)
            layer = Image.new('RGBA', (w, h), col[:3] + (0,))
            d = ImageDraw.Draw(layer)
            top, bottom = [], []
            for i in range(0, w + 8 * k, 8 * k):
                t = i / w
                mid = h * (cy - .1 + amp * math.sin(t * 5.2 + phase) * .55 + .12 * math.sin(t * 11 + phase * 2))
                sp = h * (.22 + .1 * math.sin(t * 7 + phase))
                top.append((i, mid - sp))
                bottom.append((i, mid + sp * 1.25))
            d.polygon(top + bottom[::-1], fill=col[:3] + (alpha,))
            # 竖向渐隐：越靠近底部越透明
            fade = Image.new('L', (w, h), 0)
            fd = ImageDraw.Draw(fade)
            for y in range(h):
                fd.line([(0, y), (w, y)], fill=int(255 * max(0, 1 - abs(y - h * cy) / (h * .55))))
            layer.putalpha(ImageChops.multiply(layer.getchannel('A'), fade))
            base = over(base, layer.filter(ImageFilter.GaussianBlur(14 * k)))
        base = over(base, blurred_ellipses((w, h), [
            ((-w * .1, h * .78, w * 1.1, h * 1.6), (120, 190, 220, 80))], 36 * k))
        base = over(base, stars((w, h), rnd, 36, (255, 255, 255), k))
    else:
        raise ValueError(kind)
    return base.convert('RGB').resize((width, height), Image.LANCZOS)


# ------------------------------------------------------------------ 聊天气泡预览
def bubble_preview(style, dark=False):
    cfg = {**style, **(style.get('dark', {}) if dark else {})}
    w, h = 480, 176
    bg = linear(w, h, ['#1A1824', '#14121A'] if dark else ['#FBF7FC', '#EEF2FA'], 60)
    colors = cfg['gradient'] if len(cfg['gradient']) > 1 else cfg['gradient'] * 2
    text = rgba(cfg['textColor'])
    glow_c = rgba(cfg.get('glowColor', '#00000000'))
    border = rgba(cfg.get('borderColor', '#00000000'))

    def bubble(box, mine):
        x0, y0, x1, y1 = box
        s = 4
        bw, bh = (x1 - x0) * s, (y1 - y0) * s
        mask = Image.new('L', (bw, bh), 0)
        r = 18 * s
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, bw - 1, bh - 1], r, fill=255)
        small = Image.new('L', (bw, bh), 0)
        ImageDraw.Draw(small).rounded_rectangle([0, 0, bw - 1, bh - 1], 5 * s, fill=255)
        # 小尾角：发送者右下，对方左下
        box = (bw - r, bh - r, bw, bh) if mine else (0, bh - r, r, bh)
        mask.paste(small.crop(box), box)
        fill = linear(bw, bh, colors, cfg.get('gradientAngle', 45))
        layer = tinted(mask, fill)
        stroke = ImageChops.subtract(mask, mask.filter(ImageFilter.MinFilter(2 * s + 1)))
        layer = over(layer, tinted(stroke, solid((bw, bh), border)))
        layer = layer.resize((x1 - x0, y1 - y0), Image.LANCZOS)
        pad = 24
        glow_layer = Image.new('L', (x1 - x0 + 2 * pad, y1 - y0 + 2 * pad), 0)
        glow_layer.paste(mask.resize((x1 - x0, y1 - y0), Image.LANCZOS), (pad, pad))
        bg.alpha_composite(glow_of(glow_layer, glow_c, 8), (x0 - pad, y0 - pad))
        bg.alpha_composite(layer, (x0, y0))
        d = ImageDraw.Draw(bg)
        for i, frac in enumerate([.72, .5] if (y1 - y0) > 50 else [.62]):
            ly = y0 + 18 + i * 16
            d.rounded_rectangle([x0 + 18, ly, x0 + 18 + (x1 - x0 - 36) * frac, ly + 7], 3, fill=text[:3] + (230,))

    bubble((24, 16, 300, 80), False)
    bubble((180, 96, 456, 160), True)
    return bg.convert('RGB')


# ------------------------------------------------------------------ 打包入口
def build_source(entry, dst):
    style = entry['style']
    kind = style['motif']
    category = entry['category']
    meta = dict(
        schemaVersion=1, id=entry['id'], category=category, name=entry['name'],
        author=AUTHOR, description=entry['description'], price=entry['price'],
        rarity=entry['rarity'], style=style, preview='preview.png',
    )
    dst.mkdir(parents=True, exist_ok=True)
    if category == 'avatarFrame':
        frame = frame_art(kind, style)
        frame_preview(frame).save(dst / 'preview.png', optimize=True)
        if entry['asset']:
            frame.save(dst / 'asset.png', optimize=True)
            meta['asset'] = 'asset.png'
    elif category == 'profileCard':
        cover = card_art(kind, style)
        if entry['asset']:
            cover.save(dst / 'asset.png', optimize=True)
            meta['asset'] = 'asset.png'
        cover.resize((360, 108), Image.LANCZOS).save(dst / 'preview.png', optimize=True)
    else:
        bubble_preview(style, dark=False).save(dst / 'preview.png', optimize=True)
    (dst / 'decoration.json').write_text(json.dumps(meta, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return dst


def build_template(dst):
    """TEMPLATE：一个最小可打包的头像框示例（淡青细环），供创作者复制修改。"""
    style = dict(motif='stars', gradient=['#8EC5FF', '#B7E4D9', '#8EC5FF'],
                 glowColor='#668EC5FF', glowBlur=8, accentColor='#FFFFFF')
    frame = frame_art('stars', style)
    dst.mkdir(parents=True, exist_ok=True)
    frame_preview(frame).save(dst / 'preview.png', optimize=True)
    frame.save(dst / 'asset.png', optimize=True)
    meta = dict(
        _comment='复制本目录后修改 id、名称、作者、价格与样式；asset 可省略（纯样式装扮）。'
                 '详见 decorations/README.md。',
        schemaVersion=1, id='frame:template_example', category='avatarFrame', name='示例头像框',
        author='示例作者', description='替换为一句话介绍。', price=30, rarity='featured',
        style=style, asset='asset.png', preview='preview.png',
    )
    (dst / 'decoration.json').write_text(json.dumps(meta, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


def dart_literal():
    """打印 decoration_models.dart 中 kBuiltInStarterDecorations 的内容。"""
    def color(text):
        r, g, b, a = rgba(text)
        return f'Color(0x{a:02X}{r:02X}{g:02X}{b:02X})'

    def style(s, indent):
        pad = ' ' * indent
        parts = [f"motif: '{s['motif']}'"] if 'motif' in s else []
        if 'gradient' in s:
            parts.append('gradient: [' + ', '.join(color(c) for c in s['gradient']) + ']')
        for key in ('gradientAngle', 'borderWidth', 'radius', 'glowBlur'):
            if key in s:
                parts.append(f'{key}: {float(s[key])!r}')
        for key in ('borderColor', 'glowColor', 'textColor', 'accentColor'):
            if key in s:
                parts.append(f'{key}: {color(s[key])}')
        if 'dark' in s:
            parts.append('dark: ' + style(s['dark'], indent + 2))
        inner = (',\n' + pad + '  ').join(parts)
        return f'DecorationStyle(\n{pad}  {inner},\n{pad})'

    lines = ['const kBuiltInStarterDecorations = <DecorationItem>[']
    for e in STARTER:
        dc = {'avatarFrame': 'DecorationCategory.avatarFrame', 'profileCard': 'DecorationCategory.profileCard',
              'chatBubble': 'DecorationCategory.chatBubble'}[e['category']]
        lines.append('  DecorationItem(')
        lines.append(f"    id: '{e['id']}',")
        lines.append(f'    category: {dc},')
        lines.append(f"    name: '{e['name']}',")
        lines.append(f"    author: '{AUTHOR}',")
        lines.append(f"    description: '{e['description']}',")
        lines.append(f"    price: {e['price']},")
        lines.append(f"    rarity: DecorationRarity.{e['rarity']},")
        lines.append(f"    style: {style(e['style'], 4)},")
        lines.append('  ),')
    lines.append('];')
    return '\n'.join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--template', action='store_true', help='同时刷新 decorations/TEMPLATE 示例')
    parser.add_argument('--dart', action='store_true', help='仅打印客户端内置常量，不生成素材')
    parser.add_argument('--only', help='只生成指定 id')
    parser.add_argument('--keep', type=Path, help='把中间源目录保留到该路径（默认用临时目录）')
    args = parser.parse_args()
    if args.dart:
        print(dart_literal())
        return
    import pack_decoration  # noqa: E402
    if args.template:
        build_template(ROOT / 'decorations/TEMPLATE')
    with tempfile.TemporaryDirectory() as tmp:
        work = args.keep or Path(tmp)
        for entry in STARTER:
            if args.only and entry['id'] != args.only:
                continue
            src = build_source(entry, work / entry['id'].replace(':', '_'))
            item = pack_decoration.package(pack_decoration.parse_args([str(src), '--update-index']))
            print(item['id'], item['price'], item.get('size', '-'))


if __name__ == '__main__':
    main()
