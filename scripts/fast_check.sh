#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLIENT_DIR="$ROOT_DIR/client"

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

run_analyze=1
targets=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-analyze)
      run_analyze=0
      shift
      ;;
    -h|--help)
      cat <<'EOF'
用法: scripts/fast_check.sh [--no-analyze] [test/xxx_test.dart ...]
  无参数: 自动按需 pub get + flutter analyze --no-pub + 并发全量 flutter test
  传测试路径: 只跑指定测试文件（开发期秒级反馈）
EOF
      exit 0
      ;;
    *)
      targets+=("$1")
      shift
      ;;
  esac
done

cd "$CLIENT_DIR"

# 仅在依赖配置缺失或 pubspec 更新时才执行 pub get，避免每次构建白耗 5-10 秒
pkg_cfg=".dart_tool/package_config.json"
if [[ ! -f "$pkg_cfg" || pubspec.yaml -nt "$pkg_cfg" || ( -f pubspec.lock && pubspec.lock -nt "$pkg_cfg" ) ]]; then
  echo "[fast_check] 检测到依赖更新，执行 pub get..."
  "$FLUTTER_BIN" pub get --offline || "$FLUTTER_BIN" pub get
fi

jobs="$(nproc 2>/dev/null || echo 4)"
if (( jobs > 6 )); then
  jobs=6
elif (( jobs < 1 )); then
  jobs=1
fi

if (( run_analyze == 1 )); then
  echo "[fast_check] flutter analyze --no-pub --no-fatal-infos"
  "$FLUTTER_BIN" analyze --no-pub --no-fatal-infos
fi

if (( ${#targets[@]} > 0 )); then
  echo "[fast_check] 定向测试 (${#targets[@]} 项, -j $jobs)"
  "$FLUTTER_BIN" test --no-pub -j "$jobs" -r failures-only "${targets[@]}"
else
  echo "[fast_check] 全量并发测试 (-j $jobs)"
  "$FLUTTER_BIN" test --no-pub -j "$jobs" -r failures-only
fi
