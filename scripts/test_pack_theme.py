import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


class ThemePackagingTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.src = shutil.copytree(ROOT / 'themes/TEMPLATE', self.root / 'tide')
        self.index = self.root / 'index.json'
        shutil.copy(ROOT / 'themes/index.json', self.index)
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
