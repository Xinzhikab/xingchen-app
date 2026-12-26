#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBSPEC="$ROOT_DIR/client/pubspec.yaml"
cd "$ROOT_DIR"
branch=$(git branch --show-current)
[[ -n "$branch" && "$branch" != main && "$branch" != release/* ]] || { echo "请在任务分支打包" >&2; exit 1; }
[[ -z $(git status --porcelain) ]] || { echo '请先提交工作区变更' >&2; exit 1; }
[[ $(gh repo view --json nameWithOwner --jq .nameWithOwner) == Xinzhikab/xingchen-app ]]

if command -v flutter >/dev/null 2>&1; then
  FLUTTER_BIN="$(command -v flutter)"
elif [[ -x "${FLUTTER_BIN:-}" ]]; then
  :
elif [[ -x "$HOME/flutter/bin/flutter" ]]; then
  FLUTTER_BIN="$HOME/flutter/bin/flutter"
else
  echo "找不到 Flutter，请设置 FLUTTER_BIN 或将 flutter 加入 PATH" >&2
  exit 1
fi

version_line="$(grep -E '^version: [0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$' "$PUBSPEC" || true)"
if [[ -z "$version_line" ]]; then
  echo "无法从 client/pubspec.yaml 读取版本号" >&2
  exit 1
fi

current="${version_line#version: }"
build_name="${current%%+*}"
build_number="${current##*+}"
IFS=. read -r major minor patch <<< "$build_name"

next_patch=$((patch + 1))
next_number=$((build_number + 1))
next_version="$major.$minor.$next_patch+$next_number"

sed -i -E "s/^version: [0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$/version: $next_version/" "$PUBSPEC"
echo "版本号: $current -> $next_version"

cd "$ROOT_DIR/client"
"$FLUTTER_BIN" pub get
"$FLUTTER_BIN" analyze --no-pub
"$FLUTTER_BIN" test --no-pub
git commit -m "build: prepare client $next_version" -- pubspec.yaml
commit=$(git rev-parse HEAD)
"$FLUTTER_BIN" build apk --release --no-pub
[[ $(git rev-parse HEAD) == "$commit" && -z $(git status --porcelain) ]]
git push origin "$commit:refs/heads/$branch"
"$ROOT_DIR/scripts/upload_client_apk.sh"
if [[ "${SPLIT_PER_ABI:-0}" != 1 ]]; then
  echo "通用包: $PWD/build/app/outputs/flutter-apk/app-release.apk"
  exit 0
fi
"$FLUTTER_BIN" build apk --release --split-per-abi --no-pub

echo "发布包:"
find build/app/outputs/flutter-apk -maxdepth 1 -type f -name '*-release.apk' -printf '  %p (%s bytes)\n' | sort
