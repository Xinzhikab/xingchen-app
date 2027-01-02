#!/usr/bin/env bash
set -euo pipefail
# Called after the official ARM64 release has passed signature and round-trip checks.
cd "$(dirname "${BASH_SOURCE[0]}")/.."
if [[ $# != 4 ]]; then
  echo "用法: $0 <version+build> <正式标签> <已校验的 ARM64 APK 路径> <GitHub 正式版说明>" >&2
  exit 2
fi
mkdir -p updates
staged="$(mktemp updates/.latest.json.XXXXXXXX)"
trap 'if [[ -e "$staged" ]]; then unlink "$staged"; fi' EXIT
python3 - "$@" > "$staged" <<'PY'
import hashlib
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit

full, tag, apk_path, body = sys.argv[1:]
core = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
match = re.fullmatch(rf"({core})\+([1-9][0-9]*)", full)
if not match:
    sys.exit("更新清单只接受正式版版本号与构建号")
version, build = match[1], int(match[2])
if not re.fullmatch(rf"client-release-[0-9]{{8}}-v{re.escape(version)}", tag):
    sys.exit("更新清单只接受匹配的正式版标签")
apk = Path(apk_path)
if apk.name != f"xingchen-v{version}-arm64-v8a.apk" or not apk.is_file():
    sys.exit("更新清单只接受当前版本的 ARM64 APK")
size = apk.stat().st_size
if not 0 < size <= 1024**3 or not 0 < build <= 2100000000:
    sys.exit("APK 大小或构建号超出更新范围")
with apk.open("rb") as file:
    digest = hashlib.sha256()
    for chunk in iter(lambda: file.read(1024 * 1024), b""):
        digest.update(chunk)

target = Path("updates/latest.json")
old = json.loads(target.read_text()) if target.exists() else None
old_key = (tuple(map(int, old["version"].split("."))), old["buildNumber"]) if old else None
key = (tuple(map(int, version.split("."))), build)
same = old_key == key and old is not None and old["tag"] == tag and old["sha256"] == digest.hexdigest()
if old and not same and (key <= old_key or build <= old["buildNumber"]):
    sys.exit("拒绝覆盖同一构建或回退更新清单")

raw_mirrors = os.getenv("UPDATE_MIRRORS_JSON")
mirrors = json.loads(raw_mirrors) if raw_mirrors is not None else old["mirrors"] if same else []
if not isinstance(mirrors, list) or len(mirrors) > 8:
    sys.exit("UPDATE_MIRRORS_JSON 须为至多 8 个 HTTPS 地址组成的 JSON 数组")
for url in mirrors:
    if not isinstance(url, str) or re.search(r"[\s\\]", url):
        sys.exit("镜像必须为受信域名的 HTTPS 地址")
    try:
        parts = urlsplit(url)
        host = parts.hostname or ""
        if (parts.scheme != "https" or not re.fullmatch(r"[a-z0-9]+(?:[.-][a-z0-9]+)*", host)
                or parts.port not in (None, 443) or parts.username is not None or "#" in url
                or not (host.endswith(".xzkb0703.xyz") or host in {
                    "github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com",
                    "ghfast.top", "gh-proxy.com",
                })):
            raise ValueError()
    except ValueError:
        sys.exit("镜像必须为受信域名的 HTTPS 地址")

def extract_notes(markdown):
    markdown = re.sub(r"<!--.*?(?:-->|\Z)", "", markdown, flags=re.S)
    heading = re.compile(r"^[ \t]*#{1,6}[ \t]+(.+)", re.M)
    # 旧说明没有分节。分节模板只读取更新部分，避免误收摘要、安装指引等。
    in_changes = not heading.search(markdown)
    items = []
    for raw in markdown.splitlines():
        line = raw.strip()
        section = heading.match(line)
        if section:
            title = re.sub(r"^[^\w]+", "", section[1]).rstrip(" #*：:")
            in_changes = title in {"新功能", "问题修复", "修复", "优化与改进", "体验优化", "优化", "改进", "更新内容", "更新日志"}
            continue
        if not in_changes or not line or line.startswith(">") or "|" in line:
            continue
        line = re.sub(r"^(?:[-*+•]|\d+[.)、])\s+", "", line)
        line = re.sub(r"!?\[([^\]]*)\]\([^)]+\)", r"\1", line)
        line = re.sub(r"<https?://[^>]+>|https?://\S+", "", line, flags=re.I)
        line = re.sub(r"\*\*|__|`", "", line).strip()
        line = re.sub(r"(?<!\w)\*([^*]+)\*(?!\w)", r"\1", line)
        if (not line or re.fullmatch(r"[-_*\s]+", line)
                or re.match(r"^(星辰客户端\s|构建提交|签名状态|Build-Number\s*:)", line, re.I)
                or re.search(r"Full\s+Changelog|SHA[- ]?256|[0-9a-f]{64}", line, re.I)):
            continue
        items.append(line[:4000])
        if len(items) == 40:
            break
    return items


notes = extract_notes(body)
if not notes and same:
    notes = extract_notes("\n".join(old["notes"]))
if not notes:
    notes = [f"星辰客户端 v{version} 正式版"]
manifest = {
    "version": version,
    "buildNumber": build,
    "tag": tag,
    "apkName": apk.name,
    "apkSize": size,
    "sha256": digest.hexdigest(),
    "downloadUrl": f"https://github.com/Xinzhikab/xingchen-app/releases/download/{tag}/{apk.name}",
    "mirrors": mirrors,
    "notes": notes,
}
json.dump(manifest, sys.stdout, ensure_ascii=False, indent=2, allow_nan=False)
sys.stdout.write("\n")
PY
python3 -m json.tool "$staged" >/dev/null
chmod 0644 "$staged"
mv -fT -- "$staged" updates/latest.json
