"""Offline regression tests for the Android update manifest and release handoff."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPTS = Path(__file__).resolve().parent
TAG = "client-release-20261229-v1.1.21"
APK = "xingchen-v1.1.21-arm64-v8a.apk"


class UpdateManifestTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.scripts = self.root / "scripts"
        self.scripts.mkdir()
        for script in ("update_release_manifest.sh", "upload_client_apk.sh"):
            shutil.copy2(SCRIPTS / script, self.scripts)
        self.updates = self.root / "updates"
        self.updates.mkdir()
        self.manifest = self.updates / "latest.json"
        # Keep the baseline older than the fixture even after the real release.
        previous_tag = "client-release-20261229-v1.1.20"
        previous_apk = "xingchen-v1.1.20-arm64-v8a.apk"
        self.manifest.write_text(json.dumps({
            "version": "1.1.20",
            "buildNumber": 136,
            "tag": previous_tag,
            "apkName": previous_apk,
            "apkSize": len(b"previous"),
            "sha256": hashlib.sha256(b"previous").hexdigest(),
            "downloadUrl": (
                "https://github.com/Xinzhikab/xingchen-app/releases/download/"
                f"{previous_tag}/{previous_apk}"
            ),
            "mirrors": [],
            "notes": ["上一版本"],
        }))
        self.apk = self.root / APK
        self.apk.write_bytes(b"fixture")
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.env = os.environ | {"PATH": f"{self.bin}:{os.environ['PATH']}"}
        for key in ("UPDATE_MIRRORS_JSON", "RC_LABEL"):
            self.env.pop(key, None)

    def command(self, *args):
        return subprocess.run(args, cwd=self.root, env=self.env, capture_output=True, text=True)

    def generate(self):
        return self.command(
            self.scripts / "update_release_manifest.sh",
            "1.1.21+137", TAG, self.apk,
            "星辰客户端 1.1.21+137\n- 更新说明",
        )

    def stub(self, path, script):
        path.write_text("#!/usr/bin/env bash\nset -euo pipefail\n" + script)
        path.chmod(0o755)

    def test_generates_valid_json_and_keeps_original_on_publish_failure(self):
        original = self.manifest.read_bytes()
        self.env["UPDATE_MIRRORS_JSON"] = '["https://r2.xzkb0703.xyz/app.apk"]'
        self.stub(self.bin / "mv", "exit 1\n")
        self.assertNotEqual(self.generate().returncode, 0)
        self.assertEqual(self.manifest.read_bytes(), original)
        self.assertEqual(list(self.updates.iterdir()), [self.manifest])

        (self.bin / "mv").unlink()
        result = self.generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(self.manifest.read_text())
        self.assertEqual(data["sha256"], hashlib.sha256(b"fixture").hexdigest())
        self.assertEqual(data["mirrors"], ["https://r2.xzkb0703.xyz/app.apk"])
        self.assertEqual(list(self.updates.iterdir()), [self.manifest])

    def test_rejects_untrusted_mirror_and_keeps_original(self):
        original = self.manifest.read_bytes()
        for host in ("untrusted.test", "r2.xzkb0703.xyz.untrusted.test", "r2.xzkb0703.xyz:8443"):
            self.env["UPDATE_MIRRORS_JSON"] = json.dumps([f"https://{host}/app.apk"])
            self.assertNotEqual(self.generate().returncode, 0)
            self.assertEqual(self.manifest.read_bytes(), original)
            self.assertEqual(list(self.updates.iterdir()), [self.manifest])

    def test_invalid_staged_json_is_never_published(self):
        original = self.manifest.read_bytes()
        python = shutil.which("python3")
        self.stub(self.bin / "python3", f"""
if [[ "$1" == "-" ]]; then
  echo '{{malformed'
else
  exec "{python}" "$@"
fi
""")
        self.assertNotEqual(self.generate().returncode, 0)
        self.assertEqual(self.manifest.read_bytes(), original)
        self.assertEqual(list(self.updates.iterdir()), [self.manifest])

    def test_already_published_release_survives_manifest_failure(self):
        original = self.manifest.read_bytes()
        apk = self.root / "client/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
        apk.parent.mkdir(parents=True)
        shutil.copyfile(self.apk, apk)
        (self.root / "client/pubspec.yaml").write_text("version: 1.1.21+137\n")
        sdk = self.root / "sdk"
        build_tools = sdk / "build-tools/36"
        build_tools.mkdir(parents=True)
        self.env["ANDROID_HOME"] = str(sdk)
        self.env["UPDATE_MIRRORS_JSON"] = '["https://untrusted.test/app.apk"]'
        self.stub(self.bin / "git", """
case "$*" in
  "rev-parse HEAD"|"rev-parse --short HEAD") echo fixture ;;
  "show -s --format=%cs HEAD") echo 2026-12-29 ;;
  *) exit 99 ;;
esac
""")
        self.stub(build_tools / "aapt", """
cat <<'BADGING'
package: name='top.syncwe.xingchen' versionCode='137' versionName='1.1.21'
application-label:'星辰'
uses-permission: name='android.permission.INTERNET'
native-code: 'arm64-v8a'
BADGING
""")
        self.stub(build_tools / "apksigner", """
echo 'Signer #1 certificate SHA-256 digest: dcb917a3655e903cd679a3d7d6dc0adc61100a4c10b6a285d07b98725e34ad51'
""")
        self.stub(self.bin / "gh", f"""
case "$1 $2" in
  "release view")
    if [[ "$3" == "-R" ]]; then
      echo '{{"tagName":"{TAG}","isDraft":false,"isPrerelease":false,"body":"星辰客户端 1.1.21+137"}}'
    fi ;;
  "api repos/Xinzhikab/xingchen-app/commits/{TAG}") echo fixture ;;
  "release download")
    mkdir -p -- "${{!#}}"
    cp {APK} "${{!#}}/{APK}" ;;
  *) exit 99 ;;
esac
""")
        result = self.command(self.scripts / "upload_client_apk.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("GitHub Release 与回下载校验已完成", result.stderr)
        self.assertIn("scripts/update_release_manifest.sh", result.stderr)
        self.assertIn("sha256sum --check --status", result.stderr)
        self.assertIn("与正式发版文档一起提交", result.stderr)
        self.assertIn("下载校验通过", result.stdout)
        self.assertEqual(self.manifest.read_bytes(), original)


if __name__ == "__main__":
    unittest.main()
