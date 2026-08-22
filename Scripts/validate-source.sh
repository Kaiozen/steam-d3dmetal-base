#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "Checking shell syntax..."
for f in setup-bottle.sh uninstall.sh diagnostics.sh add-game.sh gather-report.sh; do
  bash -n "$ROOT/Scripts/$f"
done
bash -n "$ROOT/Install.command"

echo "Checking frozen R6 hash..."
expected=909cdb681583542e4def4f6650fa3af6ff0ce079045e967faab2ad712995eaf9
actual="$(shasum -a 256 "$ROOT/Resources/r6/dxgi.dll" | awk '{print $1}')"
[[ "$actual" == "$expected" ]] || { echo "R6 hash mismatch: $actual"; exit 1; }

echo "Checking universal bottle settings..."
grep -F "HKCU\\Software\\Wine\\DllOverrides" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "/v dxgi /t REG_SZ /d native,builtin" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "CrossOverUniversalGameWindowFix" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "remember_adapter_luid" "$ROOT/Sources/PerfMon/pdhshim.c" >/dev/null
grep -F "launch_window_fix" "$ROOT/Sources/Portable/SteamPerfMonPortable.c" >/dev/null
grep -F "run_wine 20 reg add" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "transactions/tx" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "restore-baseline" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "Use the official CrossOver Preview or CrossOver app" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "MIN_STABLE_VERSION=\"26.3.0\"" "$ROOT/Scripts/setup-bottle.sh" >/dev/null
grep -F "REPORT_PATH=" "$ROOT/Scripts/gather-report.sh" >/dev/null

if grep -E 'x86_64-w64-mingw32-gcc|xcrun clang' "$ROOT/Scripts/setup-bottle.sh" >/dev/null; then
  echo "ERROR: consumer installer tries to compile code locally"
  exit 1
fi

[[ -f "$ROOT/Sources/WindowFix/UniversalGameWindowFix.c" ]]
[[ -f "$ROOT/Sources/App/KaiozenSteamD3DMetalSetup.swift" ]]

if command -v swiftc >/dev/null 2>&1; then
  echo "Checking Swift syntax..."
  swiftc -frontend -parse "$ROOT/Sources/App/KaiozenSteamD3DMetalSetup.swift"
fi

echo "PASS"
