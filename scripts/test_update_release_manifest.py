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
        for key in ("UPDATE_MIRRORS_JSON", "RC_LABEL", "RELEASE_NOTES_FILE"):
            self.env.pop(key, None)

    def command(self, *args):
        return subprocess.run(args, cwd=self.root, env=self.env, capture_output=True, text=True)

    def generate(self, body="星辰客户端 1.1.21+137\n- 更新说明"):
        return self.command(
            self.scripts / "update_release_manifest.sh",
            "1.1.21+137", TAG, self.apk, body,
        )

    def stub(self, path, script):
        path.write_text("#!/usr/bin/env bash\nset -euo pipefail\n" + script)
        path.chmod(0o755)

    def assert_notes(self, body, expected):
        result = self.generate(body)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.manifest.read_text())["notes"], expected)

    def test_markdown_keeps_only_readable_change_items(self):
        self.assert_notes("""> **星辰客户端 v1.1.21** · 构建号 **137** · 正式版
摘要不属于更新条目
## ✨ 新功能
- **房间**支持邀请好友 <!-- 发布备注 -->
<!--
- 未发布的功能
-->
> 使用说明
## 🐛 问题修复
* 修复 `Media3` 播放问题
## ⚡ 优化与改进
1. 优化[海报缓存](https://example.org/cache)
## 📝 更新内容
- 改进登录提示
---
| 平台 | 文件名 | 大小 | SHA-256 |
| --- | --- | ---: | --- |
| iOS 无签 IPA | 待上传 | — | — <!-- ios-ipa-row --> |
- [Full Changelog](https://github.com/example/repo/compare/a...b)
## 📦 安装包与校验
- 请自行签名
| Android ARM64 | app.apk | 54 MiB | `abcd` |
## 📋 构建信息
- 构建提交 `1234567`
- 不能出现在弹窗的构建说明
<!--
Build-Number: 137
-->
""", ["房间支持邀请好友", "修复 Media3 播放问题", "优化海报缓存", "改进登录提示"])

    def test_experience_section_in_release_notes(self):
        self.assert_notes("## 📝 更新内容\n### ✨ 体验优化\n- 统一成员列表\n## 安装包\n- 附件", ["统一成员列表"])

    def test_legacy_text_and_plain_heading(self):
        self.assert_notes("星辰客户端 1.1.21+137\n修复闪退\n- 优化播放\nBuild-Number: 137\n"
                          "SHA-256 abcdef\nFull Changelog: https://example.org\nhttps://example.org",
                          ["修复闪退", "优化播放"])
        self.assert_notes("## 更新内容\n- 允许切换清晰度\n## 下载\n- 下载地址", ["允许切换清晰度"])

    def test_legacy_metadata_only_falls_back_to_version(self):
        self.assert_notes("星辰客户端 1.1.21+137\n\n构建提交 abcdef\n\nSHA-256 " + "a" * 64,
                          ["星辰客户端 v1.1.21 正式版"])

    def test_empty_changes_use_version_or_existing_same_build_notes(self):
        self.assert_notes("## 📝 更新内容\n---\n## 📦 安装包与校验\n- 附件", ["星辰客户端 v1.1.21 正式版"])
        self.assert_notes("- 支持投屏", ["支持投屏"])
        self.assert_notes("", ["支持投屏"])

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

    def prepare_upload(self):
        apk = self.root / "client/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
        apk.parent.mkdir(parents=True)
        shutil.copyfile(self.apk, apk)
        (self.root / "client/pubspec.yaml").write_text("version: 1.1.21+137\n")
        sdk = self.root / "sdk"
        build_tools = sdk / "build-tools/36"
        build_tools.mkdir(parents=True)
        self.env["ANDROID_HOME"] = str(sdk)
        self.stub(self.bin / "git", """
case "$*" in
  "rev-parse HEAD"|"rev-parse --short HEAD") echo fixture ;;
  "show -s --format=%cs HEAD") echo 2026-12-29 ;;
  "rev-parse --verify --quiet refs/tags/client-release-20261229-v1.1.20^{commit}") exit 0 ;;
  "log --no-merges --format=%s refs/tags/client-release-20261229-v1.1.20..fixture --")
    cat <<'SUBJECTS'
build: prepare client 1.1.21+137
build(client): prepare v1.1.20-rc.2 (+136)
Merge branch 'feature/source-picker'
docs: record v1.1.20
feat(room): 支持邀请
fix(player): 修复黑屏
perf: 优化加载
优化加载
更新提示文案
SUBJECTS
    ;;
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
    if [[ "$3" == "{TAG}" ]]; then
      test -f release.md
    elif [[ "$*" == *"--json tagName --jq .tagName" ]]; then
      echo client-release-20261229-v1.1.20
    else
      jq -n --rawfile body release.md '{{tagName:"{TAG}",isDraft:false,isPrerelease:false,body:$body}}'
    fi ;;
  "release create")
    [[ "$3" == "{TAG}" && "$*" == *" --latest "* && ! -f release.md ]]
    while [[ "$1" != --notes-file ]]; do shift; done
    cp "$2" release.md ;;
  "api repos/Xinzhikab/xingchen-app/commits/{TAG}") echo fixture ;;
  "release download")
    mkdir -p -- "${{!#}}"
    cp {APK} "${{!#}}/{APK}" ;;
  *) exit 99 ;;
esac
""")

    def test_upload_auto_groups_commits_and_round_trips_manifest(self):
        self.prepare_upload()
        result = self.command(self.scripts / "upload_client_apk.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        body = (self.root / "release.md").read_text()
        self.assertTrue(body.startswith("> **星辰客户端 v1.1.21** · 构建号 **137** · **正式版**"))
        for heading in ("✨ 新功能", "🐛 问题修复", "⚡ 优化与改进", "📝 更新内容", "📦 安装包与校验", "📋 构建信息"):
            self.assertIn(f"## {heading}", body)
        self.assertIn(f"Android ARM64（正式签名已校验） | `{APK}` | 0.00 MiB | `{hashlib.sha256(b'fixture').hexdigest()}`", body)
        self.assertEqual(body.count("<!-- ios-ipa-row -->"), 1)
        self.assertIn("\nBuild-Number: 137\n", body)
        self.assertIn(f"https://github.com/Xinzhikab/xingchen-app/compare/client-release-20261229-v1.1.20...{TAG}", body)
        self.assertEqual(json.loads(self.manifest.read_text())["notes"],
                         ["支持邀请", "修复黑屏", "优化加载", "更新提示文案"])

    def test_upload_explicit_file_overrides_environment(self):
        self.prepare_upload()
        self.env["RELEASE_NOTES_FILE"] = "默认.md"
        (self.root / "默认.md").write_text("- 默认说明")
        (self.root / "更新 内容.md").write_text("## ✨ 新功能\n- **手动说明**")
        for args, expected in (([], "默认说明"), (["--notes-file", "更新 内容.md"], "手动说明")):
            result = self.command(self.scripts / "upload_client_apk.sh", *args)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(self.manifest.read_text())["notes"], [expected])
            (self.root / "release.md").unlink()

    def test_already_published_release_survives_manifest_failure(self):
        original = self.manifest.read_bytes()
        self.prepare_upload()
        (self.root / "release.md").write_text("星辰客户端 1.1.21+137")
        self.env["UPDATE_MIRRORS_JSON"] = '["https://untrusted.test/app.apk"]'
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
