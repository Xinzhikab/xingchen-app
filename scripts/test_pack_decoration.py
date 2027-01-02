import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from PIL import Image

from scripts import pack_decoration


ROOT = Path(__file__).resolve().parents[1]
SHOP = ROOT / 'decorations'


class DecorationPackagingTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / 'shop'
        self.src = shutil.copytree(SHOP / 'TEMPLATE', Path(tmp.name) / 'source')
        self.manifest = self.src / 'decoration.json'
        self.meta = json.loads(self.manifest.read_text())
        self.index = self.root / 'index.json'

    def pack(self, valid=True, update=True):
        self.manifest.write_text(json.dumps(self.meta))
        args = [sys.executable, '-B', ROOT / 'scripts/pack_decoration.py', self.src, '--root', self.root]
        if update:
            args.append('--update-index')
        result = subprocess.run(args, capture_output=True, text=True)
        if valid:
            self.assertEqual(result.returncode, 0, result.stderr)
            return json.loads(result.stdout)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('打包失败', result.stderr)
        self.assertFalse(self.root.exists())
        return result.stderr

    def test_template_and_idempotent_update(self):
        entry = self.pack(update=False)
        self.assertFalse(self.index.exists())
        data = (self.src / 'asset.png').read_bytes()
        self.assertEqual((self.root / entry['asset']).read_bytes(), data)
        self.assertEqual(entry['size'], len(data))
        self.assertEqual(entry['sha256'], hashlib.sha256(data).hexdigest())
        self.assertEqual(self.pack(), entry)
        before = self.index.read_bytes()
        self.assertEqual(self.pack(), entry)
        self.assertEqual(self.index.read_bytes(), before)
        self.assertEqual(json.loads(before), {'schemaVersion': 1, 'items': [entry]})

    def test_style_only_replaces_old_images(self):
        old = self.pack()
        del self.meta['asset']
        Image.new('RGB', (128, 96), 'white').save(self.src / 'preview.png')
        new = self.pack()
        for key in ('asset', 'size', 'sha256'):
            self.assertNotIn(key, new)
        self.assertTrue((self.root / new['preview']).is_file())
        for key in ('asset', 'preview'):
            self.assertFalse((self.root / old[key]).exists())
        self.assertEqual(json.loads(self.index.read_text())['items'], [new])

    def test_invalid_metadata(self):
        original = self.meta.copy()
        for field, value in [('category', 'chatBubble'), ('id', 'frame:A'), ('price', -1),
                             ('price', True), ('rarity', 'unknown'), ('preview', '../asset.png'),
                             ('asset', 'missing.png'), ('style', {'gradient': ['#xxx']}),
                             ('style', {'gradient': ['#000000'], 'radius': 100})]:
            with self.subTest(field=field, value=value):
                self.meta = {**original, field: value}
                self.pack(valid=False)

    def test_invalid_png_and_frame(self):
        asset = self.src / 'asset.png'
        asset.write_bytes(b'broken')
        self.assertIn('PNG', self.pack(valid=False))
        Image.new('RGB', (256, 256)).save(asset)
        self.assertIn('透明', self.pack(valid=False))
        Image.new('RGBA', (256, 256)).save(asset)
        self.assertIn('空白', self.pack(valid=False))
        Image.new('RGBA', (513, 513)).save(asset)
        self.assertIn('正方形', self.pack(valid=False))

    def test_dark_contrast(self):
        del self.meta['asset']
        self.meta.update(id='bubble:test', category='chatBubble', style={
            'gradient': ['#ffffff'], 'textColor': '#000000', 'dark': {'gradient': ['#000000']},
        })
        self.assertIn('深色', self.pack(valid=False))
        self.meta['style']['dark']['textColor'] = '#ffffff'
        self.assertEqual(self.pack()['style'], self.meta['style'])

    def test_starter_catalog(self):
        items = json.loads((SHOP / 'index.json').read_text())['items']
        expected = {
            'frame:starlight_ring': 0, 'frame:sakura_petal': 30,
            'frame:aurora_prism': 60, 'frame:golden_film': 120,
            'card:mist_velvet': 0, 'card:sakura_pearl': 40,
            'card:midnight_cinema': 80, 'card:aurora_sky': 120,
            'bubble:cloud_soft': 0, 'bubble:sakura_whisper': 30,
            'bubble:starlight_glass': 60, 'bubble:aurora_ribbon': 100,
        }
        self.assertEqual(len(items), len(expected))
        self.assertEqual({i['id']: i['price'] for i in items}, expected)
        for row in items:
            with self.subTest(item=row['id']):
                self.assertIs(type(row['price']), int)
                self.assertEqual(pack_decoration.CATEGORIES[row['category']], row['id'].split(':')[0])
                pack_decoration.check_readable(row['category'], row['style'])
                preview = (SHOP / row['preview']).read_bytes()
                pack_decoration.check_preview(pack_decoration.check_png('preview', preview))
                if 'asset' in row:
                    data = (SHOP / row['asset']).read_bytes()
                    self.assertEqual(row['size'], len(data))
                    self.assertEqual(row['sha256'], hashlib.sha256(data).hexdigest())
                    pack_decoration.check_asset(row['category'], pack_decoration.check_png('asset', data))


if __name__ == '__main__':
    unittest.main()
