#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
repo="Xinzhikab/xingchen-app"
rc_label="${RC_LABEL:-}"
allow_unsigned=0
arm64=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rc)
      rc_label="${2:?--rc 需要指定标签，例如 rc.16}"
      shift 2
      ;;
    --arm64) arm64=1; shift ;;
    --allow-unsigned)
      allow_unsigned=1
      shift
      ;;
    -h|--help)
      cat <<'EOF'
用法: scripts/upload_client_apk.sh [--rc <rc.N>] [--allow-unsigned]
  无参数: 正式版校验（强验正式签名）并发布为 GitHub Latest
  --rc <rc.N>: 预发布校验并上传为 GitHub Pre-release（不覆盖 Latest）
EOF
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 1
      ;;
  esac
done

commit="$(git rev-parse HEAD)"
short_commit="$(git rev-parse --short HEAD)"
version="$(awk '/^version: /{print $2}' client/pubspec.yaml)"
[[ $version =~ ^[0-9]+[.][0-9]+[.][0-9]+[+][0-9]+$ ]]
base_name="${version%+*}"
code="${version#*+}"

if [[ -n "$rc_label" ]]; then
  [[ $rc_label =~ ^rc\.[0-9]+$ ]] || { echo "RC 标签格式需为 rc.<数字>，实际: $rc_label" >&2; exit 1; }
  name="${base_name}-${rc_label}"
  asset="xingchen-v${name}.apk"
  release_type="prerelease"
else
  if (( allow_unsigned == 1 )); then
    echo "正式版不允许 --allow-unsigned" >&2
    exit 1
  fi
  name="$base_name"
  asset="xingchen-v${name}-release.apk"
  release_type="latest"
fi

tag="client-release-$(git show -s --format=%cs HEAD | tr -d '-')-v${name}"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android-sdk}}"
bin="$(find "$sdk/build-tools" -name aapt -type f | sort -V | tail -1)"
[[ -n "$bin" ]] || { echo "找不到 Android build-tools 中的 aapt" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

apk_src="client/build/app/outputs/flutter-apk/app-release.apk"
if (( arm64 )); then
  [[ -n "$rc_label" ]]
  apk_src=client/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
  asset="xingchen-v$name-arm64-v8a.apk"
fi
[[ -f "$apk_src" ]] || { echo "找不到构建产物: $apk_src" >&2; exit 1; }
cp "$apk_src" "$tmp/$asset"

"$bin" dump badging "$tmp/$asset" > "$tmp/manifest"
grep -Fq "package: name='top.syncwe.xingchen' versionCode='$code' versionName='$name'" "$tmp/manifest"
grep -Fq "application-label:'星辰'" "$tmp/manifest"
grep -Fq "uses-permission: name='android.permission.INTERNET'" "$tmp/manifest"
if (( arm64 )); then
  grep -Eq "^native-code: 'arm64-v8a'[[:space:]]*$" "$tmp/manifest"
else
grep -Fq "arm64-v8a" "$tmp/manifest"
grep -Fq "armeabi-v7a" "$tmp/manifest"
grep -Fq "x86_64" "$tmp/manifest"

fi
sign_status="正式签名已校验"
expected_cert='Signer #1 certificate SHA-256 digest: dcb917a3655e903cd679a3d7d6dc0adc61100a4c10b6a285d07b98725e34ad51'
if "${bin%/*}/apksigner" verify --print-certs "$tmp/$asset" > "$tmp/cert" 2>/dev/null && grep -Fxq "$expected_cert" "$tmp/cert"; then
  :
elif (( allow_unsigned == 1 )); then
  sign_status="未通过正式证书校验（RC 已显式允许）"
else
  echo "APK 签名校验失败，请检查正式 keystore 配置" >&2
  exit 1
fi

digest="$(sha256sum "$tmp/$asset" | cut -d ' ' -f1)"
echo "v${name} (+${code}) SHA-256 ${digest}"

if (( arm64 )); then
  [[ $(gh api "repos/$repo/commits/$tag" --jq .sha) == "$commit" ]]
  gh release upload "$tag" "$tmp/$asset" -R "$repo"
  gh release download "$tag" -R "$repo" -p "$asset" -D "$tmp/download"
  cmp "$tmp/$asset" "$tmp/download/$asset"
  echo "ARM64 校验通过 https://github.com/$repo/releases/download/$tag/$asset"
  exit 0
fi

if ! gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
  if [[ "$release_type" == "latest" ]]; then
    latest="$(gh release view -R "$repo" --json tagName --jq .tagName)"
    previous="${latest##*-v}"
    [[ $previous != "$name" && $(printf '%s\n' "$previous" "$name" | sort -V | tail -1) == "$name" ]] || { echo '请升级版本号' >&2; exit 1; }
    gh release create "$tag" "$tmp/$asset" -R "$repo" --target "$commit" --latest \
      --title "星辰客户端 v$name" --notes "星辰客户端 $version

构建提交 $commit

SHA-256 $digest"
  else
    gh release create "$tag" "$tmp/$asset" -R "$repo" --target "$commit" --prerelease \
      --title "星辰客户端 v$name" --notes "星辰客户端 v$name (+$code) 预发布

构建提交 $commit
签名状态 $sign_status
SHA-256 $digest"
  fi
fi

# 防止重试覆盖同一版本对应的不同提交
[[ $(gh api "repos/$repo/commits/$tag" --jq .sha) == "$commit" ]] || { echo '标签已指向另一提交，请升级版本号' >&2; exit 1; }
gh release download "$tag" -R "$repo" -p "$asset" -D "$tmp/download"
cmp "$tmp/$asset" "$tmp/download/$asset"

release_url="https://github.com/$repo/releases/tag/$tag"
download_url="https://github.com/$repo/releases/download/$tag/$asset"
echo "下载校验通过 $download_url"
cat <<EOF

--- 标准交接证据（可直接粘贴至 docs/handoff/current.md）---
- **版本**：\`v${name}\`（\`versionCode ${code}\`，提交 \`${short_commit}\`）
- **产物校验**：\`top.syncwe.xingchen\` / \`INTERNET\` / 三 ABI / ${sign_status} / 回下载 \`cmp\` 一致
- **SHA-256**：\`${digest}\`
- **下载地址**：[v${name}](${release_url})
-----------------------------------------------------------
EOF
