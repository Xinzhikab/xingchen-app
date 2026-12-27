#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBSPEC="$ROOT_DIR/client/pubspec.yaml"
REPO="Xinzhikab/xingchen-app"

mode="release"
rc_explicit=""
skip_checks=0
allow_unsigned=0
dry_run=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rc)
      mode="rc"
      if [[ $# -ge 2 && "$2" =~ ^rc\.[0-9]+$ ]]; then
        rc_explicit="$2"
        shift 2
      else
        shift
      fi
      ;;
    --release)
      mode="release"
      shift
      ;;
    --skip-checks)
      skip_checks=1
      shift
      ;;
    --allow-unsigned)
      allow_unsigned=1
      shift
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    -h|--help)
      cat <<'EOF'
用法: scripts/release_android.sh [--rc [rc.N] | --release] [--skip-checks] [--allow-unsigned] [--dry-run]
  --rc [rc.N]       预发布模式：保持主版本号不变，自动递增 versionCode 与 rc.N 并上传 Pre-release
  --release         正式版模式（默认）：递增 patch 与 versionCode 并发布为 GitHub Latest
  --skip-checks     当前提交刚跑过 scripts/fast_check.sh 时跳过重复全量 analyze/test
  --allow-unsigned  仅 RC 模式有效，允许无正式签名证书时继续上传
  --dry-run         仅计算下一个版本号和将执行的步骤，不做任何修改或上传
EOF
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 1
      ;;
  esac
done

cd "$ROOT_DIR"
branch="$(git branch --show-current)"
[[ -n "$branch" && "$branch" != main && "$branch" != release/* ]] || { echo "请在任务分支打包" >&2; exit 1; }
if (( dry_run == 0 )); then
  [[ -z $(git status --porcelain) ]] || { echo '请先提交工作区变更' >&2; exit 1; }
fi
[[ $(gh repo view --json nameWithOwner --jq .nameWithOwner) == "$REPO" ]]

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
next_number=$((build_number + 1))

if [[ "$mode" == "rc" ]]; then
  if [[ -n "$rc_explicit" ]]; then
    rc_label="$rc_explicit"
  else
    max_rc="$(
      gh api "repos/$REPO/releases?per_page=100" --jq '.[].tag_name' \
        | sed -nE "s/.*-v${major}\.${minor}\.${patch}-rc\.([0-9]+)$/\1/p" \
        | sort -n | tail -1
    )"
    next_rc=$(( ${max_rc:-0} + 1 ))
    rc_label="rc.${next_rc}"
  fi
  next_pubspec_version="${build_name}+${next_number}"
  display_name="${build_name}-${rc_label}"
  commit_msg="build(client): prepare v${display_name} (+${next_number})"
else
  next_patch=$((patch + 1))
  next_pubspec_version="${major}.${minor}.${next_patch}+${next_number}"
  display_name="${major}.${minor}.${next_patch}"
  rc_label=""
  commit_msg="build: prepare client ${next_pubspec_version}"
fi

echo "模式: $mode | 分支: $branch | 版本: $current -> v${display_name} (+${next_number})"
if (( dry_run == 1 )); then
  echo "[dry-run] pubspec.yaml -> version: $next_pubspec_version"
  echo "[dry-run] skip_checks=$skip_checks allow_unsigned=$allow_unsigned"
  exit 0
fi

if (( skip_checks == 0 )); then
  "$ROOT_DIR/scripts/fast_check.sh"
else
  echo "[release] 已启用 --skip-checks，跳过重复 analyze/test"
fi

sed -i -E "s/^version: [0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$/version: $next_pubspec_version/" "$PUBSPEC"

cd "$ROOT_DIR/client"
git commit -m "$commit_msg" -- pubspec.yaml
commit="$(git rev-parse HEAD)"

if [[ "$mode" == "rc" ]]; then
  "$FLUTTER_BIN" build apk --release --no-pub --build-name="$display_name" --build-number="$next_number"
else
  "$FLUTTER_BIN" build apk --release --no-pub
fi

[[ $(git rev-parse HEAD) == "$commit" && -z $(git status --porcelain) ]]
git push origin "$commit:refs/heads/$branch"

upload_args=()
if [[ -n "$rc_label" ]]; then
  upload_args+=(--rc "$rc_label")
fi
if (( allow_unsigned == 1 )); then
  upload_args+=(--allow-unsigned)
fi
"$ROOT_DIR/scripts/upload_client_apk.sh" "${upload_args[@]}"

if [[ "${SPLIT_PER_ABI:-0}" != 1 ]]; then
  echo "通用包: $PWD/build/app/outputs/flutter-apk/app-release.apk"
  exit 0
fi

if [[ "$mode" == "rc" ]]; then
  env ORG_GRADLE_PROJECT_force-version-code-ignoring-abi=true "$FLUTTER_BIN" build apk --release --split-per-abi --no-pub --build-name="$display_name" --build-number="$next_number"
else
  "$FLUTTER_BIN" build apk --release --split-per-abi --no-pub
fi

echo "发布包:"
find build/app/outputs/flutter-apk -maxdepth 1 -type f -name '*-release.apk' -printf '  %p (%s bytes)\n' | sort

# Publish the compact Android build alongside the already verified universal APK.
if [[ "$mode" == rc ]]; then
  cd "$ROOT_DIR"
  scripts/upload_client_apk.sh --rc "$rc_label" --arm64
fi
