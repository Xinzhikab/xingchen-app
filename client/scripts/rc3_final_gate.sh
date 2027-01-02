#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/../.." && pwd)
flutter_bin=${FLUTTER_BIN:-"$HOME/flutter/bin/flutter"}
adb_bin=${ADB_BIN:-"$HOME/android-sdk/platform-tools/adb"}
software_only=false
if [[ ${1:-} == "--software-only" ]]; then
  software_only=true
fi

if [[ ! -x "$flutter_bin" ]]; then
  echo "BLOCKED: Flutter executable is missing at $flutter_bin" >&2
  exit 2
fi
if [[ ! -x "$adb_bin" ]]; then
  echo "BLOCKED: adb executable is missing at $adb_bin" >&2
  exit 2
fi

cd "$repo_root/client"
"$flutter_bin" analyze --no-pub
"$flutter_bin" test --no-pub -r expanded
"$flutter_bin" test --no-pub -r expanded --dart-define=XINGCHEN_SOURCE_PREVIEW=true

devices=$("$adb_bin" devices -l)
printf '%s\n' "$devices"
ready_count=$(printf '%s\n' "$devices" | awk 'NR > 1 && $2 == "device" { count++ } END { print count + 0 }')
if [[ "$ready_count" -lt 1 ]]; then
  if [[ "$software_only" == true ]]; then
    echo "SOFTWARE-ONLY PASS: Flutter suites passed. Android, provider, and two-device checks remain pending."
    exit 0
  fi
  echo "BLOCKED: Flutter suites passed, but no Android device is connected. Real-device acceptance remains pending." >&2
  exit 2
fi

echo "DEVICE AVAILABLE: $ready_count device(s) detected. Complete the RC3 real-device checklist in docs/handoff/current.md before reporting full acceptance."
