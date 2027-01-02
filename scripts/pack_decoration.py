#!/usr/bin/env python3
"""校验单个装扮源目录，计算 SHA-256，并把素材与条目写入 decorations/index.json。

源目录结构（参见 decorations/TEMPLATE）：
    decoration.json   元数据与样式表
    preview.png       商店预览图（必需）
    asset.png         装扮素材（可选；缺省时客户端用样式表矢量渲染）
"""
import argparse
import hashlib
import io
import json
import math
import os
from pathlib import Path
import re
import sys
import tempfile

from PIL import Image

DECORATIONS = Path(__file__).resolve().parents[1] / 'decorations'
MAX_IMAGE_BYTES = 120 * 1024
MAX_DIMENSION = 2048
CATEGORIES = {'avatarFrame': 'frame', 'profileCard': 'card', 'chatBubble': 'bubble'}
CATEGORY_ORDER = {name: i for i, name in enumerate(CATEGORIES)}
RARITIES = ('classic', 'featured', 'limited')
COLOR_KEYS = {'borderColor', 'glowColor', 'textColor', 'accentColor'}
NUMBER_RANGES = {
    'gradientAngle': (0, 360),
    'borderWidth': (0, 8),
    'radius': (0, 64),
    'glowBlur': (0, 40),
}
STYLE_KEYS = COLOR_KEYS | set(NUMBER_RANGES) | {'gradient', 'motif', 'dark'}
MIN_CONTRAST = 4.5
LIGHT_BACKDROP = (255, 255, 255)
DARK_BACKDROP = (20, 18, 26)


def require(condition, message):
    if not condition:
        raise ValueError(message)


# ------------------------------------------------------------------ 校验
def parse_color(value, where):
    require(isinstance(value, str) and re.fullmatch(r'#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})', value),
            f'颜色应为 #RRGGBB 或 #AARRGGBB：{where}')
    h = value[1:]
    if len(h) == 6:
        h = 'ff' + h
    a, r, g, b = (int(h[i:i + 2], 16) for i in range(0, 8, 2))
    return r, g, b, a / 255


def blend(color, backdrop):
    r, g, b, a = color
    return tuple(c * a + bg * (1 - a) for c, bg in zip((r, g, b), backdrop))


def luminance(rgb):
    def channel(v):
        v /= 255
        return v / 12.92 if v <= .03928 else ((v + .055) / 1.055) ** 2.4
    r, g, b = (channel(v) for v in rgb)
    return .2126 * r + .7152 * g + .0722 * b


def contrast(a, b):
    la, lb = luminance(a), luminance(b)
    hi, lo = max(la, lb), min(la, lb)
    return (hi + .05) / (lo + .05)


def check_style_layer(layer, where, allow_dark):
    require(isinstance(layer, dict), f'style 应为对象：{where}')
    for key, value in layer.items():
        require(key in STYLE_KEYS, f'未知样式字段 {key}（{where}）')
        if key == 'dark':
            require(allow_dark and isinstance(value, dict), f'dark 只能出现在顶层且为对象（{where}）')
            check_style_layer(value, f'{where}.dark', False)
        elif key == 'motif':
            require(isinstance(value, str) and re.fullmatch(r'[a-z]{2,24}', value), f'motif 无效（{where}）')
        elif key == 'gradient':
            require(isinstance(value, list) and 1 <= len(value) <= 5, f'gradient 需要 1–5 个颜色（{where}）')
            for c in value:
                parse_color(c, f'{where}.gradient')
        elif key in COLOR_KEYS:
            parse_color(value, f'{where}.{key}')
        else:
            lo, hi = NUMBER_RANGES[key]
            require(type(value) in (int, float) and math.isfinite(value) and lo <= value <= hi,
                    f'{key} 需在 {lo}–{hi} 之间（{where}）')


def merged(style, dark):
    result = {k: v for k, v in style.items() if k != 'dark'}
    if dark:
        result.update(style.get('dark', {}))
    return result


def check_readable(category, style):
    """卡面与气泡的文字对渐变各色标，在浅/深两种底色上都需达到 4.5:1。"""
    if category == 'avatarFrame':
        return
    for dark, backdrop in ((False, LIGHT_BACKDROP), (True, DARK_BACKDROP)):
        layer = merged(style, dark)
        require('textColor' in layer and 'gradient' in layer, '气泡与卡面必须提供 textColor 与 gradient')
        text = parse_color(layer['textColor'], 'textColor')
        for stop in layer['gradient']:
            bg = blend(parse_color(stop, 'gradient'), backdrop)
            fg = blend(text, bg)
            ratio = contrast(fg, bg)
            require(ratio >= MIN_CONTRAST,
                    f'文字对比度不足 {ratio:.2f}:1（{"深色" if dark else "浅色"}，渐变 {stop}），需 ≥ {MIN_CONTRAST}:1')


def check_png(name, data, max_bytes=MAX_IMAGE_BYTES):
    require(data[:8] == b'\x89PNG\r\n\x1a\n', f'只支持 PNG：{name}')
    require(len(data) <= max_bytes, f'{name} 体积 {len(data)} 字节，超过 {max_bytes} 字节上限')
    require(b'acTL' not in data[:4096], f'不允许 APNG 动图：{name}')
    with Image.open(io.BytesIO(data)) as image:
        require(image.format == 'PNG', f'图片格式不符：{name}')
        require(getattr(image, 'n_frames', 1) == 1, f'只允许静态图：{name}')
        width, height = image.size
        require(0 < width <= MAX_DIMENSION and 0 < height <= MAX_DIMENSION, f'{name} 尺寸超限（≤{MAX_DIMENSION}px）')
        image.verify()
    with Image.open(io.BytesIO(data)) as image:
        image.load()
        return image.copy()


def check_asset(category, image):
    width, height = image.size
    if category == 'avatarFrame':
        require(width == height and 256 <= width <= 512, f'头像框素材需为 256–512 的正方形，当前 {width}×{height}')
        rgba_image = image.convert('RGBA')
        alpha = rgba_image.getchannel('A')
        c = width // 2
        for point in ((c, c), (c, c // 2), (c // 2, c), (c * 3 // 2, c), (c, c * 3 // 2)):
            require(alpha.getpixel(point) == 0, '头像框中心区域必须完全透明，以免遮挡头像')
        for point in ((0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)):
            require(alpha.getpixel(point) == 0, '头像框四角必须透明')
        require(alpha.getbbox() is not None, '头像框不能为空白')
    elif category == 'profileCard':
        require(480 <= width <= 1440 and 2.5 <= width / height <= 4.5,
                f'卡面素材需为宽 480–1440、宽高比 2.5–4.5 的宽幅图，当前 {width}×{height}')
    else:
        require(max(width, height) <= 512, f'气泡素材最长边不超过 512，当前 {width}×{height}')


def check_preview(image):
    width, height = image.size
    require(96 <= width <= 1024 and 32 <= height <= 1024, f'预览图尺寸需在 96–1024 之间，当前 {width}×{height}')


def validate(meta, source):
    require(isinstance(meta, dict) and type(meta.get('schemaVersion')) is int and meta['schemaVersion'] == 1,
            '需要 schemaVersion 1')
    category = meta.get('category')
    require(category in CATEGORIES, f'category 必须是 {"/".join(CATEGORIES)} 之一')
    item_id = meta.get('id')
    require(isinstance(item_id, str) and re.fullmatch(r'(frame|card|bubble):[a-z0-9_-]{2,48}', item_id),
            'id 格式应为 frame:/card:/bubble: 前缀加 2–48 位小写字母、数字、下划线或连字符')
    require(item_id.split(':')[0] == CATEGORIES[category], f'id 前缀必须与 category 匹配（{CATEGORIES[category]}:）')
    for key in ('name', 'author'):
        require(isinstance(meta.get(key), str) and meta[key].strip() and len(meta[key]) <= 24, f'缺少有效字段 {key}（≤24 字）')
    require(isinstance(meta.get('description', ''), str) and len(meta.get('description', '')) <= 120,
            'description 应为不超过 120 字的文本')
    require(type(meta.get('price')) is int and 0 <= meta['price'] <= 100000, 'price 需为 ≥ 0 的整数')
    require(meta.get('rarity') in RARITIES, f'rarity 必须是 {"/".join(RARITIES)} 之一')
    style = meta.get('style')
    check_style_layer(style, 'style', True)
    check_readable(category, style)
    if category == 'avatarFrame':
        require('gradient' in style, '头像框样式必须提供 gradient 作为矢量兜底环色')
    for key in ('asset', 'preview'):
        if key in meta:
            name = meta[key]
            require(isinstance(name, str) and re.fullmatch(r'[a-zA-Z0-9_-][a-zA-Z0-9_.-]*\.png', name),
                    f'{key} 必须是源目录下的 .png 文件名')
            require(not (source / name).is_symlink(), f'禁止符号链接：{name}')
            require((source / name).is_file(), f'{key} 文件不存在：{name}')
    require('preview' in meta, '缺少 preview 预览图')
    return category


# ------------------------------------------------------------------ 输出
def write_output(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(data)
            f.close()
            tmp.chmod(0o644)
            tmp.replace(path)
        finally:
            tmp.unlink(missing_ok=True)


def sort_key(entry):
    return CATEGORY_ORDER.get(entry['category'], 99), entry['price'], entry['id']


def package(args):
    source = args.source.resolve()
    require(source.is_dir() and not source.is_symlink(), '请输入装扮源目录，不支持符号链接')
    manifest = source / 'decoration.json'
    require(manifest.is_file(), '缺少 decoration.json')
    meta = json.loads(manifest.read_text(encoding='utf-8'),
                      parse_constant=lambda x: require(False, f'非法数值 {x}'))
    category = validate(meta, source)

    slug = meta['id'].replace(':', '_')
    outputs = []  # (path, bytes)
    entry = {
        'id': meta['id'], 'category': category, 'name': meta['name'].strip(), 'author': meta['author'].strip(),
        'description': meta.get('description', ''), 'price': meta['price'], 'rarity': meta['rarity'],
    }

    preview_data = (source / meta['preview']).read_bytes()
    check_preview(check_png('preview', preview_data))
    preview_path = args.root / 'previews' / f'{slug}-{hashlib.sha256(preview_data).hexdigest()[:8]}.png'
    entry['preview'] = preview_path.relative_to(args.root).as_posix()
    outputs.append((preview_path, preview_data))

    if 'asset' in meta:
        asset_data = (source / meta['asset']).read_bytes()
        check_asset(category, check_png('asset', asset_data))
        digest = hashlib.sha256(asset_data).hexdigest()
        asset_path = args.root / 'assets' / f'{slug}-{digest[:8]}.png'
        entry.update(asset=asset_path.relative_to(args.root).as_posix(), sha256=digest, size=len(asset_data))
        outputs.append((asset_path, asset_data))
    entry['style'] = meta['style']

    index = (args.index or args.root / 'index.json').resolve()
    stale = []
    if args.update_index:
        doc = json.loads(index.read_text(encoding='utf-8')) if index.exists() else {'schemaVersion': 1, 'items': []}
        require(isinstance(doc, dict) and doc.get('schemaVersion') == 1 and isinstance(doc.get('items'), list) and
                all(isinstance(i, dict) and 'id' in i and 'category' in i and 'price' in i for i in doc['items']),
                '商店清单无效')
        rows = {i['id']: i for i in doc['items']}
        old = rows.get(entry['id'])
        if old:
            for key in ('asset', 'preview'):
                if old.get(key) and old.get(key) != entry.get(key):
                    stale.append(args.root / old[key])
        rows[entry['id']] = entry
        doc['items'] = sorted(rows.values(), key=sort_key)
        outputs.append((index, (json.dumps(doc, ensure_ascii=False, indent=2) + '\n').encode()))

    for path, content in outputs:
        require(not path.is_symlink() and (not path.exists() or path.is_file()), f'输出路径无效 {path}')
        if path.exists() and path.read_bytes() == content:
            continue
        write_output(path, content)
    for path in stale:
        resolved = path.resolve()
        if resolved.is_relative_to(args.root.resolve()) and resolved.is_file() and resolved != index:
            resolved.unlink()
    return entry


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('source', type=Path, help='含 decoration.json 的装扮源目录')
    parser.add_argument('--root', type=Path, default=DECORATIONS, help='装扮商店根目录（默认 decorations/）')
    parser.add_argument('--index', type=Path, help='商店清单路径（默认 <root>/index.json）')
    parser.add_argument('--update-index', action='store_true', help='按 id 写入或覆盖商店清单，并清理该 id 的旧素材')
    args = parser.parse_args(argv)
    args.root = args.root.absolute()
    return args


def main():
    try:
        print(json.dumps(package(parse_args()), indent=2, ensure_ascii=False))
    except (OSError, ValueError, TypeError, KeyError, SyntaxError, OverflowError, Image.DecompressionBombError) as error:
        sys.exit(f'打包失败，{error}')


if __name__ == '__main__':
    main()
