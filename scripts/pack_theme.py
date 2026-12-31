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
FORMATS = {'.png': 'PNG', '.webp': 'WEBP', '.jpg': 'JPEG', '.jpeg': 'JPEG', '.svg': 'SVG'}
COLORS = set('''seed primary secondary surface card onSurface onSurfaceMuted divider
navTextActive navTextInactive navIndicator homeTabActive homeTabInactive homeTabIndicator
profileCardText profileCardMuted chipBg chipText searchBg sheetBg'''.split())
BORDERS = {'cardBorderColor', 'scrimColor', 'navBorderColor', 'profileCardBorderColor'}
NUMBERS = set('''cardOpacity cardRadius cardBorderWidth scrimOpacity navBgOpacity navRadius
profileCardRadius'''.split())
SLOTS = set('''nav_bg nav_indicator nav_room_on nav_room_off nav_library_on nav_library_off
nav_source_on nav_source_off nav_mine_on nav_mine_off home_bg home_header_bg home_tab_bg
room_card_bg profile_card_bg avatar_frame other_bg library_bg source_bg mine_bg settings_bg'''.split())


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_path(name):
    require(isinstance(name, str) and len(name) <= 240 and '..' not in name and
            all(re.fullmatch(r'[a-zA-Z0-9_-][a-zA-Z0-9_.-]*', part) and not part.endswith('.')
                for part in name.split('/')), f'路径不安全 {name}')


def check_image(name, data):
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
    with Image.open(io.BytesIO(data)) as image:
        require(image.format == fmt, f'后缀与实际图片格式不符 {name}')
        image.verify()
    with Image.open(io.BytesIO(data)) as image:
        image.load()


def validate(manifest, files):
    require(isinstance(manifest, dict) and type(manifest.get('schemaVersion')) is int and
            manifest['schemaVersion'] == 1, '需要 schemaVersion 1')
    for key in ('id', 'name', 'author', 'version', 'mode'):
        require(isinstance(manifest.get(key), str) and manifest[key].strip(), f'缺少有效字段 {key}')
    require(re.fullmatch('[a-z0-9_-]{2,48}', manifest['id']), '主题 id 无效')
    require(isinstance(manifest.get('description', ''), str), 'description 应为文本')
    require(manifest['mode'] in ('adaptive', 'light', 'dark'), 'mode 无效')

    def asset(path):
        check_path(path)
        require(path in files and Path(path).suffix.lower() in FORMATS, f'引用图片不存在 {path}')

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
                    asset(value)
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
        else:
            check_image(name, data)
        files[name] = data
    require('theme.json' in files, '缺少根目录 theme.json')
    manifest = json.loads(files['theme.json'])
    validate(manifest, files)
    return manifest, files


def replace(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(data)
            f.close()
            tmp.replace(path)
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
    require(not path.resolve().is_relative_to(args.source.resolve()), '请将产物放在主题源目录之外')

    def url(file):
        return quote(Path(os.path.relpath(file, index.parent)).as_posix())

    entry = {k: manifest[k] for k in ('id', 'name', 'author', 'version', 'mode')}
    entry.update(description=manifest.get('description', ''), url=url(path), size=len(data), sha256=digest)
    preview = manifest.get('preview')
    if preview:
        cover = path.with_suffix(Path(preview).suffix.lower())
        entry['preview'] = url(cover)
    if args.update_index:
        doc = json.loads(index.read_text(encoding='utf-8')) if index.exists() else {'schemaVersion': 1, 'themes': []}
        require(isinstance(doc, dict) and doc.get('schemaVersion') == 1 and
                isinstance(doc.get('themes'), list) and all(isinstance(i, dict) and 'id' in i for i in doc['themes']),
                '商店清单无效')
        rows = {i['id']: i for i in doc['themes']}
        rows[entry['id']] = entry
        doc['themes'] = list(rows.values())
    replace(path, data)
    if preview:
        replace(cover, files[preview])
    if args.update_index:
        replace(index, (json.dumps(doc, ensure_ascii=False, indent=2)+'\n').encode())
    return entry


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='含 theme.json 的目录')
    parser.add_argument('-o', '--output', type=Path, help='输出 ZIP 文件，默认在清单同级 packages/ 下')
    parser.add_argument('--index', type=Path, default=THEMES/'index.json', help='商店清单路径')
    parser.add_argument('--update-index', action='store_true', help='按主题 id 更新商店清单')
    try:
        print(json.dumps(package(parser.parse_args()), indent=2, ensure_ascii=False))
    except (OSError, ValueError, TypeError, SyntaxError, OverflowError, Image.DecompressionBombError) as error:
        sys.exit(f'打包失败，{error}')


if __name__ == '__main__':
    main()
