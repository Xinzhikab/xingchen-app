"""Check the workflow and run its checksum update against a local gh stub."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import yaml


WORKFLOW = Path(__file__).resolve().parents[1] / '.github/workflows/ios-release.yml'
DOC = yaml.safe_load(WORKFLOW.read_text())
TRIGGERS = DOC.get('on', DOC.get(True))
JOBS = DOC['jobs']
PACKAGE = JOBS['package']
UPDATE = PACKAGE['steps'][-1]
MARKER = '<!-- ios-ipa-row -->'


class IosReleaseTest(unittest.TestCase):
    def test_scripts_and_concurrency(self):
        self.assertEqual(TRIGGERS['push'], {'tags': ['client-release-*']})
        self.assertIn('workflow_dispatch', TRIGGERS)
        self.assertNotIn('working-directory', JOBS['resolve']['defaults']['run'])
        self.assertEqual(PACKAGE['defaults']['run']['working-directory'], 'client')
        self.assertEqual(PACKAGE['needs'], 'resolve')
        self.assertIn('needs.resolve.outputs.tag', PACKAGE['concurrency']['group'])
        self.assertIs(PACKAGE['concurrency']['cancel-in-progress'], False)
        self.assertNotIn('continue-on-error', UPDATE)
        for job in JOBS.values():
            for step in job['steps']:
                if 'run' in step:
                    subprocess.run(['bash', '-n'], input=step['run'], text=True, check=True)
        source = UPDATE['run'].split("<<'PY'\n", 1)[1].split('\nPY\n', 1)[0]
        compile(source, str(WORKFLOW), 'exec')
        tag_build = next(s for s in PACKAGE['steps'] if s.get('name') == 'Build unsigned iOS app (release tag)')
        self.assertEqual(tag_build.get('if'), "github.event_name == 'push' && github.ref_type == 'tag'")
        self.assertEqual(tag_build['env']['DANDANAPI_APPID'], '${{ secrets.DANDANAPI_APPID }}')
        self.assertEqual(tag_build['env']['DANDANAPI_KEY'], '${{ secrets.DANDANAPI_KEY }}')
        self.assertIn('set +x', tag_build['run'])
        self.assertIn('--dart-define=DANDANAPI_APPID=', tag_build['run'])
        self.assertIn('--dart-define=DANDANAPI_KEY=', tag_build['run'])
        manual_build = next(s for s in PACKAGE['steps'] if s.get('name') == 'Build unsigned iOS app (manual dispatch)')
        self.assertEqual(manual_build.get('if'), "github.event_name != 'push' || github.ref_type != 'tag'")
        self.assertNotIn('env', manual_build)

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.ipa = self.root / 'fixture.ipa'
        self.ipa.write_bytes(b'fixture')
        self.sha = hashlib.sha256(self.ipa.read_bytes()).hexdigest()
        (self.root / 'fixture.ipa.sha256').write_text(self.sha + '  fixture.ipa\n')
        self.notes = self.root / 'edited'
        self.release = {'body': f'before\r\n{MARKER}\r\nafter', 'assets': [
            {'name': self.ipa.name, 'digest': 'sha256:' + self.sha}]}
        stub = self.root / 'gh'
        stub.write_text('''#!/bin/bash
set -eu
if [[ "$1" == api && "$2" == repos/test/app/releases/tags/target ]]; then
  if [[ -f read ]]; then cat second.json; else touch read; cat first.json; fi
elif [[ "$1 $2 $3 $4" == 'release edit target --notes-file' ]]; then
  cp "$5" edited
else
  exit 2
fi
''')
        stub.chmod(0o700)

    def update(self, second=None):
        (self.root / 'first.json').write_text(json.dumps(self.release))
        (self.root / 'second.json').write_text(json.dumps(second or self.release))
        return subprocess.run(['bash', '-c', UPDATE['run']], cwd=self.root,
                              env={'PATH': str(self.root) + ':' + os.environ['PATH'],
                                   'GH_REPO': 'test/app', 'RELEASE_TAG': 'target', 'IPA': self.ipa.name},
                              capture_output=True, text=True)

    def test_all_triggers_resolve_the_same_tag(self):
        script = JOBS['resolve']['steps'][-1]['run']
        tag = 'client-release-20261231-v1.1.35'
        output = self.root / 'output'
        for event, ref, value in [('workflow_dispatch', 'branch', tag),
                                  ('push', 'tag', ''),
                                  ('workflow_dispatch', 'branch', '')]:
            with self.subTest(event=event, ref=ref, value=value):
                output.write_text('')
                subprocess.run(['bash', '-c', script], cwd=self.root, check=True, env={
                    'PATH': os.environ['PATH'], 'INPUT_TAG': value,
                    'GITHUB_EVENT_NAME': event, 'GITHUB_REF_TYPE': ref, 'GITHUB_REF_NAME': tag,
                    'GITHUB_OUTPUT': str(output)})
                expected = '' if event == 'workflow_dispatch' and not value else f'tag={tag}\n'
                self.assertEqual(output.read_text(), expected)
        bad = subprocess.run(['bash', '-c', script], cwd=self.root, env={
            'PATH': os.environ['PATH'], 'INPUT_TAG': '',
            'GITHUB_EVENT_NAME': 'push', 'GITHUB_REF_TYPE': 'branch', 'GITHUB_REF_NAME': 'feature/source-picker',
            'GITHUB_OUTPUT': str(output)}, capture_output=True, text=True)
        self.assertNotEqual(bad.returncode, 0)

    def test_matching_asset_preserves_other_lines(self):
        result = self.update()
        self.assertEqual(result.returncode, 0, result.stderr)
        row = f'| iOS 无签 IPA | `fixture.ipa` | 0.00 MiB | `{self.sha}` {MARKER} |'
        self.assertEqual(self.notes.read_bytes(), self.release['body'].replace(MARKER, row).encode())

    def test_wrong_asset_fails_before_edit(self):
        self.release['assets'][0]['digest'] = 'sha256:' + '0' * 64
        self.assertNotEqual(self.update().returncode, 0)
        self.assertFalse(self.notes.exists())

    def test_asset_replaced_during_update(self):
        self.assertNotEqual(self.update({**self.release, 'assets': []}).returncode, 0)
        self.assertFalse(self.notes.exists())

    def test_concurrent_notes_change_fails_before_edit(self):
        self.assertNotEqual(self.update({**self.release, 'body': 'new'}).returncode, 0)
        self.assertFalse(self.notes.exists())


if __name__ == '__main__':
    unittest.main()
