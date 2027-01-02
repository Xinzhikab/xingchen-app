import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]


class ThemePackagingTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.src = shutil.copytree(ROOT / 'themes/TEMPLATE', self.root / 'tide')
        self.index = self.root / 'index.json'
        self.index.write_text(json.dumps({'schemaVersion': 1, 'themes': [], '_comment': 'fixture'}))
        self.manifest = self.src / 'theme.json'

    def pack(self, *flags, valid=True):
        process = subprocess.run([sys.executable, '-B', ROOT / 'scripts/pack_theme.py', self.src,
                                  '--index', self.index, *flags], capture_output=True, text=True)
        if valid:
            self.assertEqual(process.returncode, 0, process.stderr)
            return json.loads(process.stdout)
        self.assertNotEqual(process.returncode, 0)
        self.assertIn('打包失败', process.stderr)
        self.assertFalse((self.root / 'packages').exists())
        return process.stderr

    def test_bitmap_limits(self):
        for ext in ('png', 'jpg', 'webp'):
            path = self.src / f'wide.{ext}'
            with self.subTest(ext=ext):
                Image.new('RGB', (4097, 2)).save(path)
                self.assertIn('位图尺寸超限', self.pack(valid=False))
                path.unlink()
        for ext in ('png', 'webp'):
            path = self.src / f'animated.{ext}'
            with self.subTest(ext=ext):
                Image.new('RGB', (2, 2)).save(path, save_all=True,
                    append_images=[Image.new('RGB', (2, 2), 'white')])
                self.assertIn('只允许静态位图', self.pack(valid=False))
                path.unlink()

    def test_new_slots_and_animations(self):
        original = json.loads(self.manifest.read_text())
        slots = ('player_loading', 'chat_bg', 'empty_state', 'splash_bg')
        self.assertTrue(set(slots) <= original['assets'].keys())
        for ext in ('gif', 'webp', 'png'):
            path = self.src / f'loading.{ext}'
            Image.new('RGBA', (4, 4), 'red').save(path, save_all=True,
                append_images=[Image.new('RGBA', (4, 4), 'blue')], duration=100, loop=0)
            for layer in (None, 'light', 'dark'):
                with self.subTest(ext=ext, layer=layer):
                    manifest = json.loads(json.dumps(original))
                    assets = manifest['assets'] if layer is None else manifest['assets'][layer]
                    assets['player_loading'] = path.name
                    self.manifest.write_text(json.dumps(manifest))
                    self.pack('-o', self.root / 'valid.zip', '--force')
                    for slot in slots[1:]:
                        assets[slot] = path.name
                        self.manifest.write_text(json.dumps(manifest))
                        self.pack(valid=False)
                        del assets[slot]
            path.unlink()

    def test_animated_preview_unreferenced_and_implicit_variants(self):
        original = json.loads(self.manifest.read_text())
        path = self.src / 'assets/light/spinner.png'
        Image.new('RGBA', (2, 2), 'red').save(path, save_all=True,
            append_images=[Image.new('RGBA', (2, 2), 'blue')])
        self.pack(valid=False)  # Unreferenced animations never receive permission.
        Image.new('RGBA', (2, 2), 'red').save(self.src / 'assets/spinner.png')
        original['assets']['player_loading'] = 'assets/spinner.png'
        self.manifest.write_text(json.dumps(original))
        self.pack('-o', self.root / 'valid.zip')
        original['assets']['chat_bg'] = 'assets/spinner.png'
        self.manifest.write_text(json.dumps(original))
        self.pack(valid=False)
        original['assets'].pop('chat_bg')
        original['preview'] = 'assets/light/spinner.png'
        self.manifest.write_text(json.dumps(original))
        self.pack(valid=False)

    def test_animation_limits_and_corruption(self):
        original = json.loads(self.manifest.read_text())
        original['assets']['player_loading'] = 'loading.gif'
        self.manifest.write_text(json.dumps(original))
        path = self.src / 'loading.gif'
        Image.new('RGB', (4097, 1)).save(path)
        self.assertIn('位图尺寸超限', self.pack(valid=False))
        frames = [Image.new('RGB', (1, 1), (i % 256, i // 256, 0)) for i in range(301)]
        frames[0].save(path, save_all=True, append_images=frames[1:])
        self.pack(valid=False)
        path.write_bytes(b'GIF89a broken')
        self.pack(valid=False)

    def test_preflight_all_outputs(self):
        archive = self.root / 'design.zip'
        drawing = self.root / 'design.png'
        drawing.write_bytes(b'original')
        preview = (self.src / 'preview.png').read_bytes()
        short = hashlib.sha256(preview).hexdigest()[:8]
        cover = self.root / f'design-preview-{short}.png'
        index = self.index.read_bytes()
        flags = ('-o', archive, '--update-index')
        cover.write_bytes(b'art')
        self.assertIn('--force', self.pack(*flags, valid=False))
        self.assertFalse(archive.exists())
        self.assertEqual(cover.read_bytes(), b'art')
        archive.write_bytes(b'saved')
        cover.unlink()
        self.assertIn('--force', self.pack(*flags, valid=False))
        self.assertEqual(archive.read_bytes(), b'saved')
        self.assertFalse(cover.exists())
        self.assertEqual(self.index.read_bytes(), index)
        cover.write_bytes(b'art')
        item = self.pack(*flags, '--force')
        self.assertEqual(item['preview'], cover.name)
        self.assertEqual(cover.read_bytes(), preview)
        self.assertEqual(archive.stat().st_size, item['size'])
        self.assertEqual(self.pack(*flags), item)
        self.assertEqual(drawing.read_bytes(), b'original')

    def test_package(self):
        item = self.pack()
        data = (self.root / item['url']).read_bytes()
        self.assertEqual(item['size'], len(data))
        self.assertEqual(item['sha256'], hashlib.sha256(data).hexdigest())
        self.assertEqual((self.root / item['preview']).read_bytes(), (self.src / 'preview.png').read_bytes())
        with ZipFile(self.root / item['url']) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(archive.read('theme.json'), self.manifest.read_bytes())
            self.assertNotIn('README.md', archive.namelist())
            self.assertIn('assets/dark/wave.png', archive.namelist())

    def test_home_tiles_package_and_variants(self):
        manifest = json.loads(self.manifest.read_text())
        assets = manifest['assets']
        tiles = ('members', 'album', 'live', 'calendar')
        slots = {'home_tile_bg'} | {f'home_tile_{tile}_{kind}' for tile in tiles
                                   for kind in ('bg', 'icon')}
        self.assertEqual({k for k in assets if k.startswith('home_tile_')}, slots)
        self.assertEqual(len(assets.keys() - {'light', 'dark'}), 35)
        Image.new('RGBA', (96, 72)).save(self.src / 'icon.webp')
        for tile in tiles:
            assets['light'][f'home_tile_{tile}_icon'] = 'assets/tile.png'
            assets['dark'][f'home_tile_{tile}_icon'] = 'icon.webp'
        self.manifest.write_text(json.dumps(manifest))
        item = self.pack()
        with ZipFile(self.root / item['url']) as archive:
            packed = json.loads(archive.read('theme.json'))['assets']
            self.assertEqual(packed, assets)
            for layer in (packed, packed['light'], packed['dark']):
                for slot in slots.intersection(layer):
                    path = layer[slot]
                    self.assertEqual(archive.read(path), (self.src / path).read_bytes())

    def test_home_tile_validation(self):
        manifest = json.loads(self.manifest.read_text())
        Image.new('RGB', (64, 64)).save(self.src / 'photo.jpg')
        for slot in manifest['assets']:
            if not slot.startswith('home_tile_'):
                continue
            with self.subTest(slot=slot):
                icon = slot.endswith('_icon')
                manifest['assets']['dark'] = {slot: 'photo.jpg' if icon else 'absent.png'}
                self.manifest.write_text(json.dumps(manifest))
                self.assertIn('图标仅支持' if icon else '引用图片不存在', self.pack(valid=False))
        for slot in ('home_tile_bg', 'home_tile_album_icon'):
            with self.subTest(slot=slot):
                Image.new('RGB', (1, 4097)).save(self.src / 'tall.png')
                manifest['assets']['dark'] = {slot: 'tall.png'}
                self.manifest.write_text(json.dumps(manifest))
                self.assertIn('位图尺寸超限', self.pack(valid=False))

    def test_player_bg_and_dark_override(self):
        manifest = json.loads(self.manifest.read_text())
        assets = manifest['assets']
        self.assertIn('player_bg', assets)
        assets['dark']['player_bg'] = 'assets/dark/wave.png'
        self.manifest.write_text(json.dumps(manifest))
        item = self.pack()
        with ZipFile(self.root / item['url']) as archive:
            packed = json.loads(archive.read('theme.json'))['assets']
            for layer in (packed, packed['dark']):
                self.assertIn(layer['player_bg'], archive.namelist())
            self.assertEqual(packed, assets)

    def test_player_bg_requires_existing_asset(self):
        manifest = json.loads(self.manifest.read_text())
        manifest['assets']['player_bg'] = 'assets/missing.png'
        self.manifest.write_text(json.dumps(manifest))
        self.pack(valid=False)

    def test_bad_json(self):
        self.manifest.write_text('{')
        self.pack(valid=False)

    def test_traversal(self):
        obj = json.loads(self.manifest.read_text())
        obj['assets']['dark']['home_bg'] = '../preview.png'
        shutil.copy(self.src / 'preview.png', self.root / 'preview.png')
        self.manifest.write_text(json.dumps(obj))
        self.pack(valid=False)

    def test_link(self):
        (self.src / 'linked.png').symlink_to(self.src / 'preview.png')
        self.pack(valid=False)

    def test_damaged_png(self):
        (self.src / 'preview.png').write_bytes(b'fake')
        self.pack(valid=False)

    def test_missing_and_invalid_fields(self):
        obj = json.loads(self.manifest.read_text())
        for field, value in [('id', 'X'), ('name', ''), ('mode', 'auto'), ('preview', 'missing.png'),
                             ('colors', {'seed': '#zzzzzz'}), ('surfaces', {'homeBgFit': 'stretch'})]:
            with self.subTest(field=field):
                self.manifest.write_text(json.dumps({**obj, field: value}))
                self.pack(valid=False)

    def test_idempotent_update(self):
        original = json.loads(self.index.read_text())
        item = self.pack('--update-index')
        before = self.index.read_bytes()
        self.assertEqual(self.pack('--update-index'), item)
        self.assertEqual(self.index.read_bytes(), before)
        obj = json.loads(self.manifest.read_text())
        obj['version'] = '1.0.1'
        self.manifest.write_text(json.dumps(obj))
        latest = self.pack('--update-index')
        doc = json.loads(self.index.read_text())
        self.assertNotEqual(item['sha256'], latest['sha256'])
        self.assertEqual([i for i in doc['themes'] if i['id'] == item['id']], [latest])
        self.assertEqual(doc['_comment'], original['_comment'])


if __name__ == '__main__':
    unittest.main()
