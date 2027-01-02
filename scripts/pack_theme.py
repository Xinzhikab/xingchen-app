#!/usr/bin/env python3
"""校验主题，生成可复现的 ZIP、独立封面和静态商店条目。"""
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
from urllib.parse import quote
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image

THEMES = Path(__file__).resolve().parents[1] / 'themes'
MIB = 1024 * 1024
FORMATS = {'.png': 'PNG', '.webp': 'WEBP', '.jpg': 'JPEG', '.jpeg': 'JPEG', '.svg': 'SVG', '.gif': 'GIF'}
COLORS = set('''seed primary secondary surface card onSurface onSurfaceMuted divider
navTextActive navTextInactive navIndicator homeTabActive homeTabInactive homeTabIndicator
profileCardText profileCardMuted chipBg chipText searchBg sheetBg'''.split())
BORDERS = {'cardBorderColor', 'scrimColor', 'navBorderColor', 'profileCardBorderColor'}
NUMBERS = set('''cardOpacity cardRadius cardBorderWidth scrimOpacity navBgOpacity navRadius
profileCardRadius'''.split())
HOME_TILES = ('members', 'album', 'live', 'calendar')
HOME_TILE_ICONS = {f'home_tile_{tile}_icon' for tile in HOME_TILES}
SLOTS = set('''nav_bg nav_indicator nav_room_on nav_room_off nav_library_on nav_library_off
nav_source_on nav_source_off nav_mine_on nav_mine_off home_bg home_header_bg home_tab_bg
room_card_bg profile_card_bg avatar_frame other_bg library_bg source_bg mine_bg settings_bg player_bg
home_tile_bg player_loading chat_bg empty_state splash_bg'''.split()) | HOME_TILE_ICONS | {f'home_tile_{tile}_bg' for tile in HOME_TILES}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_path(name):
    require(isinstance(name, str) and len(name) <= 240 and '..' not in name and
            all(re.fullmatch(r'[a-zA-Z0-9_-][a-zA-Z0-9_.-]*', part) and not part.endswith('.')
                for part in name.split('/')), f'路径不安全 {name}')


def check_static(name, data, fmt, allow_animated=False):
    # Walk chunk boundaries, including single-frame animation containers.
    if fmt not in ('PNG', 'WEBP'):
        return
    png = fmt == 'PNG'
    pos = 8 if png else 12
    if not png:
        require(int.from_bytes(data[4:8], 'little') + 8 == len(data), f'WebP 长度错误 {name}')
    while pos + 8 <= len(data):
        if png:
            size = int.from_bytes(data[pos:pos+4], 'big')
            tag = data[pos+4:pos+8]
            pos += 12 + size
            animated = tag == b'acTL'
        else:
            tag = data[pos:pos+4]
            size = int.from_bytes(data[pos+4:pos+8], 'little')
            pos += 8
            animated = tag in (b'ANIM', b'ANMF')
            if tag == b'VP8X':
                require(size == 10 and pos == 20 and pos + size <= len(data), f'WebP 头错误 {name}')
                animated = data[pos] & 2
            pos += size + (size & 1)
        require(allow_animated or not animated, f'只允许静态位图 {name}')
    require(pos == len(data), f'图片块长度错误 {name}')


def check_image(name, data, allow_animated=False):
    fmt = FORMATS.get(Path(name).suffix.lower())
    require(fmt, f'不支持的图片格式 {name}')
    if fmt == 'SVG':
        text = data.decode('utf-8')
        require(not re.search(r'<!DOCTYPE|<!ENTITY', text, re.I), f'SVG 包含外部声明 {name}')
        root = ET.fromstring(text)
        require(root.tag in ('svg', '{http://www.w3.org/2000/svg}svg'), f'SVG 无效 {name}')
        for node in root.iter():
            require(node.tag.split('}')[-1] not in ('script', 'foreignObject'), f'SVG 含脚本 {name}')
            for key, value in node.attrib.items():
                if key.split('}')[-1] == 'href':
                    require(value.startswith('#'), f'SVG 不允许外链 {name}')
        return
    require(fmt != 'GIF' or allow_animated, f'GIF 仅允许 player_loading {name}')
    check_static(name, data, fmt, allow_animated)
    with Image.open(io.BytesIO(data)) as image:
        require(image.format == fmt, f'后缀与实际图片格式不符 {name}')
        width, height = image.size
        require(0 < width <= 4096 and 0 < height <= 4096 and width * height <= 16_777_216,
                f'位图尺寸超限，宽高各不超过 4096，总像素不超过 16,777,216 {name}')
        frames = getattr(image, 'n_frames', 1)
        require(frames <= (300 if allow_animated else 1), f'帧数超限或只允许静态位图 {name}')
        image.verify()
    with Image.open(io.BytesIO(data)) as image:
        for frame in range(getattr(image, 'n_frames', 1)):
            image.seek(frame)
            width, height = image.size
            require(0 < width <= 4096 and 0 < height <= 4096 and width * height <= 16_777_216,
                    f'位图尺寸超限 {name}')
            image.load()


def validate(manifest, files):
    require(isinstance(manifest, dict) and type(manifest.get('schemaVersion')) is int and
            manifest['schemaVersion'] == 1, '需要 schemaVersion 1')
    for key in ('id', 'name', 'author', 'version', 'mode'):
        require(isinstance(manifest.get(key), str) and manifest[key].strip(), f'缺少有效字段 {key}')
    require(re.fullmatch('[a-z0-9_-]{2,48}', manifest['id']), '主题 id 无效')
    require(isinstance(manifest.get('description', ''), str), 'description 应为文本')
    require(manifest['mode'] in ('adaptive', 'light', 'dark'), 'mode 无效')

    def asset(path, allow_animated=False):
        check_path(path)
        require(path in files and Path(path).suffix.lower() in FORMATS, f'引用图片不存在 {path}')
        require(allow_animated or Path(path).suffix.lower() != '.gif', f'GIF 仅允许 player_loading {path}')

    if 'preview' in manifest:
        asset(manifest['preview'])
    for section in ('colors', 'surfaces', 'assets'):
        config = manifest.get(section, {})
        require(isinstance(config, dict), f'{section} 应为对象')
        for layer in (config, config.get('light', {}), config.get('dark', {})):
            require(isinstance(layer, dict), f'{section} 的明暗配置应为对象')
            for key, value in layer.items():
                if layer is config and key in ('light', 'dark'):
                    continue
                if section == 'assets':
                    require(key in SLOTS, f'未知槽位 {key}')
                    asset(value, allow_animated=key == 'player_loading')
                    if key in HOME_TILE_ICONS:
                        require(Path(value).suffix.lower() in ('.png', '.webp', '.svg'),
                                f'首页卡片图标仅支持 PNG、WebP 或 SVG {key}')
                elif section == 'colors' or key in BORDERS:
                    require(key in (COLORS if section == 'colors' else BORDERS) and
                            isinstance(value, str) and re.fullmatch('#[a-fA-F0-9]{6}([a-fA-F0-9]{2})?', value),
                            f'颜色字段或色值错误 {key}')
                elif key in ('homeBgFit', 'otherBgFit'):
                    require(value in ('contain', 'cover', 'repeat'), f'{key} 无效')
                else:
                    require(key in NUMBERS and type(value) in (int, float) and math.isfinite(value),
                            f'表面参数错误 {key}')


def collect(source):
    require(source.is_dir() and not source.is_symlink(), '请输入主题目录，不支持符号链接')
    files = {}
    total = 0
    seen = set()
    for child in sorted(source.rglob('*')):
        name = child.relative_to(source).as_posix()
        require(not child.is_symlink(), f'禁止符号链接 {name}')
        check_path(name)
        require(name.lower() not in seen, f'文件名大小写冲突 {name}')
        seen.add(name.lower())
        if child.is_dir() or name == 'README.md':
            continue
        require(child.is_file(), f'特殊文件 {name}')
        size = child.stat().st_size
        total += size
        is_json = child.suffix.lower() == '.json'
        require(len(files) < 200 and total <= 60 * MIB and size <= (1 if is_json else 12)*MIB,
                f'文件数量或体积超限 {name}')
        data = child.read_bytes()
        if is_json:
            json.loads(data.decode('utf-8'), parse_constant=lambda x: require(False, f'非法数值 {x}'))
        files[name] = data
    require('theme.json' in files, '缺少根目录 theme.json')
    manifest = json.loads(files['theme.json'])
    validate(manifest, files)
    loading, other = set(), set()
    assets = manifest.get('assets', {})
    for layer in (assets, assets.get('light', {}), assets.get('dark', {})):
        for key, path in layer.items():
            if key in ('light', 'dark'):
                continue
            target = loading if key == 'player_loading' else other
            target.add(path)
            if layer is assets:
                parent, sep, base = path.rpartition('/')
                for mode in ('light', 'dark'):
                    target.add(f'{parent}{sep}{mode}/{base}')
                    target.add(f'{mode}/{path}')
    if 'preview' in manifest:
        other.add(manifest['preview'])
    for name, data in files.items():
        if Path(name).suffix.lower() != '.json':
            check_image(name, data, allow_animated=name in loading - other)
    return manifest, files


def write_output(path, data, overwrite):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(data)
            f.close()
            if overwrite:
                tmp.replace(path)
            else:
                os.link(tmp, path)  # Never overwrite a file created after preflight.
        finally:
            tmp.unlink(missing_ok=True)


def package(args):
    manifest, files = collect(args.source)
    out = io.BytesIO()
    with zipfile.ZipFile(out, 'w') as archive:
        for name, data in files.items():
            info = zipfile.ZipInfo(name)  # 固定时间戳，相同输入生成相同摘要
            info.external_attr = 0o100644 << 16
            archive.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
    data = out.getvalue()
    digest = hashlib.sha256(data).hexdigest()
    index = args.index.absolute()
    path = (args.output or index.parent/'packages'/f"{manifest['id']}-{digest[:12]}.zip").absolute()
    require(path.suffix.lower() == '.zip' and path != index, '输出路径应为独立的 .zip 文件')

    def url(file):
        return quote(Path(os.path.relpath(file, index.parent)).as_posix())

    entry = {k: manifest[k] for k in ('id', 'name', 'author', 'version', 'mode')}
    entry.update(description=manifest.get('description', ''), url=url(path), size=len(data), sha256=digest)
    preview = manifest.get('preview')
    outputs = [(path, data, args.force)]
    if preview:
        suffix = Path(preview).suffix.lower()
        short = hashlib.sha256(files[preview]).hexdigest()[:8]
        cover = path.with_name(f'{path.stem}-preview-{short}{suffix}')
        entry['preview'] = url(cover)
        outputs.append((cover, files[preview], args.force))
    require(all(file.resolve() != index.resolve() for file, _, _ in outputs), '清单与产物路径冲突')
    if args.update_index:
        doc = json.loads(index.read_text(encoding='utf-8')) if index.exists() else {'schemaVersion': 1, 'themes': []}
        require(isinstance(doc, dict) and doc.get('schemaVersion') == 1 and
                isinstance(doc.get('themes'), list) and all(isinstance(i, dict) and 'id' in i for i in doc['themes']),
                '商店清单无效')
        rows = {i['id']: i for i in doc['themes']}
        rows[entry['id']] = entry
        doc['themes'] = list(rows.values())
        outputs.append((index, (json.dumps(doc, ensure_ascii=False, indent=2)+'\n').encode(), True))
    pending = []
    for file, content, overwrite in outputs:
        require(not file.resolve().is_relative_to(args.source.resolve()), '请将产物放在主题源目录之外')
        require(not file.is_symlink() and (not file.exists() or file.is_file()), f'输出路径无效 {file}')
        require(all(not parent.exists() or parent.is_dir() for parent in file.parents), f'输出目录无效 {file}')
        if file.exists():
            if file.stat().st_size == len(content) and file.read_bytes() == content:
                continue
            require(overwrite, f'文件已存在且内容不同，确认覆盖请使用 --force {file}')
        pending.append((file, content, overwrite))
    for output in pending:
        write_output(*output)
    return entry


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='含 theme.json 的目录')
    parser.add_argument('-o', '--output', type=Path, help='输出 ZIP 文件，默认在清单同级 packages/ 下')
    parser.add_argument('--index', type=Path, default=THEMES/'index.json', help='商店清单路径')
    parser.add_argument('--update-index', action='store_true', help='按主题 id 更新商店清单')
    parser.add_argument('--force', action='store_true', help='允许覆盖内容不同的 ZIP 和导出封面')
    try:
        print(json.dumps(package(parser.parse_args()), indent=2, ensure_ascii=False))
    except (OSError, ValueError, TypeError, SyntaxError, OverflowError, Image.DecompressionBombError) as error:
        sys.exit(f'打包失败，{error}')


if __name__ == '__main__':
    main()
