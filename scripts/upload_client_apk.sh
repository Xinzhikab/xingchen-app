#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
repo=Xinzhikab/xingchen-app
commit=$(git rev-parse HEAD)
version=$(awk '/^version: /{print $2}' client/pubspec.yaml)
[[ $version =~ ^[0-9]+[.][0-9]+[.][0-9]+[+][0-9]+$ ]]
name=${version%+*}
code=${version#*+}
tag="client-release-$(git show -s --format=%cs HEAD | tr -d '-')-v$name"
asset="xingchen-v$name-release.apk"
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android-sdk}}
bin=$(find "$sdk/build-tools" -name aapt -type f | sort -V | tail -1)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp client/build/app/outputs/flutter-apk/app-release.apk "$tmp/$asset"
"$bin" dump badging "$tmp/$asset" > "$tmp/manifest"
grep -Fq "package: name='top.syncwe.xingchen' versionCode='$code' versionName='$name'" "$tmp/manifest"
grep -Fq "application-label:'星辰'" "$tmp/manifest"
grep -Fq "uses-permission: name='android.permission.INTERNET'" "$tmp/manifest"
"${bin%/*}/apksigner" verify --print-certs "$tmp/$asset" > "$tmp/cert"
grep -Fxq 'Signer #1 certificate SHA-256 digest: dcb917a3655e903cd679a3d7d6dc0adc61100a4c10b6a285d07b98725e34ad51' "$tmp/cert"
digest=$(sha256sum "$tmp/$asset" | cut -d ' ' -f1)
echo "$version SHA-256 $digest"
if ! gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
  latest=$(gh release view -R "$repo" --json tagName --jq .tagName)
  previous=${latest##*-v}
  [[ $previous != "$name" && $(printf '%s\n' "$previous" "$name" | sort -V | tail -1) == "$name" ]] || { echo '请升级版本号' >&2; exit 1; }
  gh release create "$tag" "$tmp/$asset" -R "$repo" --target "$commit" --latest \
    --title "星辰客户端 v$name" --notes "星辰客户端 $version

构建提交 $commit

SHA-256 $digest"
fi
# A retry must never overwrite another build with the same version.
[[ $(gh api "repos/$repo/commits/$tag" --jq .sha) == "$commit" ]] || { echo '标签已指向另一提交，请升级版本号' >&2; exit 1; }
gh release download "$tag" -R "$repo" -p "$asset" -D "$tmp/download"
cmp "$tmp/$asset" "$tmp/download/$asset"
echo "下载校验通过 https://github.com/$repo/releases/download/$tag/$asset"
