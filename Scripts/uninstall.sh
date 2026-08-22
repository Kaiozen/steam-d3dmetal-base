#!/bin/bash
set -Eeuo pipefail

BOTTLE="${1:-}"
[[ -n "$BOTTLE" ]] || { echo "ERROR: no bottle selected"; exit 2; }

find_crossover() {
  if [[ -n "${KAIOZEN_CROSSOVER_APP:-}" && -d "${KAIOZEN_CROSSOVER_APP}" ]]; then
    printf '%s\n' "${KAIOZEN_CROSSOVER_APP}"
    return 0
  fi
  local p
  for p in "$HOME/Applications/CrossOver Preview.app" "/Applications/CrossOver Preview.app" "$HOME/Applications/CrossOver.app" "/Applications/CrossOver.app"; do
    [[ -d "$p" ]] && { printf '%s\n' "$p"; return 0; }
  done
  return 1
}

CXAPP="$(find_crossover || true)"
[[ -n "$CXAPP" ]] || { echo "ERROR: CrossOver not found"; exit 1; }
CXROOT="$CXAPP/Contents/SharedSupport/CrossOver"
BOTTLES="${KAIOZEN_BOTTLE_ROOT:-$HOME/Library/Application Support/CrossOver/Bottles}"
PREFIX="$BOTTLES/$BOTTLE"
STEAM="$PREFIX/drive_c/Program Files (x86)/Steam"
COMPAT="$STEAM/PerfMonCompat"
SYS="$PREFIX/drive_c/windows/system32"
STATE="$PREFIX/.KaiozenSteamD3DMetal"
BASE="$STATE/restore-baseline"
CONF="$PREFIX/cxbottle.conf"
USERREG="$PREFIX/user.reg"
WINDOWFIX="$PREFIX/drive_c/windows/UniversalGameWindowFix.exe"
HOOK="$PREFIX/scripts.d/90.kaiozen_steam_d3dmetal"

[[ -f "$STATE/installed.txt" ]] || { echo "ERROR: this bottle does not have a recorded Steam D3DMetal Setup installation."; exit 1; }
[[ -d "$BASE" && -f "$BASE/cxbottle.conf" && -f "$BASE/user.reg" ]] || {
  echo "ERROR: the restore snapshot is missing. Make a Help Report before changing more things."
  exit 1
}

STARTROOT="$PREFIX/drive_c/users/crossover/AppData/Roaming/Microsoft/Windows/Start Menu"
PROGRAMS_STEAM="$STARTROOT/Programs/Steam/Steam.lnk"
STARTROOT_PERF="$STARTROOT/PerfMon.lnk"
USER_SUPPORT="$STARTROOT/Programs/Steam/Steam Support Center.url"
COMMON_STEAM="$PREFIX/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Steam/Steam.lnk"
COMMON_SUPPORT="$PREFIX/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Steam/Steam Support Center.url"
USER_DESKTOP="$PREFIX/drive_c/users/crossover/Desktop/Steam.lnk"
PUBLIC_DESKTOP="$PREFIX/drive_c/users/Public/Desktop/Steam.lnk"

restore_target() {
  local target="$1"
  local name="$2"
  local present
  present="$(cat "$BASE/$name.present" 2>/dev/null || echo 0)"
  if [[ "$present" == "1" && -f "$BASE/files/$name" ]]; then
    mkdir -p "$(dirname "$target")"
    cp -p "$BASE/files/$name" "$target"
  else
    rm -f "$target"
  fi
}

echo "Restoring $BOTTLE..."
"$CXROOT/bin/wineserver" -k >/dev/null 2>&1 || true
sleep 1

cp -p "$BASE/cxbottle.conf" "$CONF"
cp -p "$BASE/user.reg" "$USERREG"

restore_target "$SYS/dxgi.dll" system32-dxgi.dll
restore_target "$SYS/dxgi_d3dmetal_real.dll" real-dxgi.dll
restore_target "$STEAM/pdh.dll" steam-pdh.dll
restore_target "$COMPAT/telemetry-helper-portable" telemetry-helper-portable
restore_target "$COMPAT/gpu-budget.txt" gpu-budget.txt
restore_target "$STEAM/Steam D3DMetal PerfMon.exe" portable-bootstrap.exe
restore_target "$WINDOWFIX" windowfix.exe
restore_target "$HOOK" lifecycle-hook
restore_target "$PROGRAMS_STEAM" shortcut-user-programs
restore_target "$STARTROOT_PERF" shortcut-perfmon
restore_target "$USER_SUPPORT" shortcut-user-support
restore_target "$COMMON_STEAM" shortcut-common-programs
restore_target "$COMMON_SUPPORT" shortcut-common-support
restore_target "$USER_DESKTOP" shortcut-user-desktop
restore_target "$PUBLIC_DESKTOP" shortcut-public-desktop

rm -f "$COMPAT/telemetry.bin" "$COMPAT/telemetry.bin.tmp" "$COMPAT/portable-launcher-error.txt"
rm -f "$STATE/installed.txt"

echo "RESTORE_RESULT=PASS"
echo "Steam was kept. The bottle was restored to its pre-v1.3 snapshot."
