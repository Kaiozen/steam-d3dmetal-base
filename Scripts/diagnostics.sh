#!/bin/bash
set -euo pipefail
BOTTLE="${1:-}"
[[ -n "$BOTTLE" ]] || { echo "usage: diagnostics.sh <bottle>"; exit 2; }
BOTTLES="${KAIOZEN_BOTTLE_ROOT:-$HOME/Library/Application Support/CrossOver/Bottles}"
PREFIX="$BOTTLES/$BOTTLE"
STEAM="$PREFIX/drive_c/Program Files (x86)/Steam"
COMPAT="$STEAM/PerfMonCompat"
SYS="$PREFIX/drive_c/windows/system32"

echo "=== PATCH STATE ==="
cat "$PREFIX/.KaiozenSteamD3DMetal/installed.txt" 2>/dev/null || echo "Patch marker not found"
echo
echo "=== D3DMETAL BRIDGE ==="
for f in "$SYS/dxgi.dll" "$SYS/dxgi_d3dmetal_real.dll"; do
  if [[ -f "$f" ]]; then shasum -a 256 "$f"; else echo "MISSING: $f"; fi
done
echo
echo "=== STEAM HELPERS ==="
for f in "$STEAM/pdh.dll" "$STEAM/Steam D3DMetal PerfMon.exe" "$COMPAT/telemetry-helper-portable" "$COMPAT/gpu-budget.txt" "$COMPAT/adapter-luid.txt" "$PREFIX/drive_c/windows/UniversalGameWindowFix.exe"; do
  if [[ -e "$f" ]]; then echo "FOUND: $f"; else echo "MISSING: $f"; fi
done
echo
echo "=== TELEMETRY SNAPSHOT ==="
if [[ -f "$COMPAT/telemetry.bin" ]]; then
  echo "FOUND: $COMPAT/telemetry.bin"
  stat -f 'size=%z bytes modified=%Sm' -t '%Y-%m-%d %H:%M:%S' "$COMPAT/telemetry.bin"
else
  echo "No live telemetry file. Start Steam from the patched Steam icon first."
fi
