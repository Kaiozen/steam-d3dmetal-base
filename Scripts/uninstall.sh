#!/bin/bash
set -euo pipefail

BOTTLE="${1:-}"
RESOURCE_DIR="${KAIOZEN_RESOURCE_DIR:-$(cd "$(dirname "$0")/../Resources" 2>/dev/null && pwd || true)}"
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
BACKUP="$STATE/backup"
CONF="$PREFIX/cxbottle.conf"
WINDOWFIX="$PREFIX/drive_c/windows/UniversalGameWindowFix.exe"

[[ -f "$STATE/installed.txt" ]] || { echo "ERROR: this bottle does not have a recorded Kaiozen patch installation."; exit 1; }

export COMMAND_MODE=unix2003
export CX_APP_BUNDLE_PATH="$CXAPP"
export CX_BOTTLE_PATH="$BOTTLES"
export CX_ROOT="$CXROOT"
export CX_BOTTLE="$BOTTLE"
export WINEPREFIX="$PREFIX"
export PATH="$CXROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin"

restore_reg_value() {
  local tag="$1" key="$2" value="$3" present old
  present="$(cat "$BACKUP/reg-$tag.present" 2>/dev/null || echo 0)"
  if [[ "$present" == "1" ]]; then
    old="$(cat "$BACKUP/reg-$tag.value")"
    "$CXROOT/bin/wine" reg add "$key" /v "$value" /t REG_SZ /d "$old" /f >/dev/null
  else
    "$CXROOT/bin/wine" reg delete "$key" /v "$value" /f >/dev/null 2>&1 || true
  fi
}

echo "Restoring $BOTTLE…"
"$CXROOT/bin/wineserver" -k 2>/dev/null || true
pkill -f 'telemetry-helper-portable' 2>/dev/null || true

[[ -f "$BACKUP/system32-dxgi.dll" ]] && cp -p "$BACKUP/system32-dxgi.dll" "$SYS/dxgi.dll"
if [[ "$(cat "$BACKUP/had-real-name" 2>/dev/null || echo 0)" == "1" && -f "$BACKUP/preexisting-dxgi_d3dmetal_real.dll" ]]; then
  cp -p "$BACKUP/preexisting-dxgi_d3dmetal_real.dll" "$SYS/dxgi_d3dmetal_real.dll"
else
  rm -f "$SYS/dxgi_d3dmetal_real.dll"
fi

if [[ "$(cat "$BACKUP/had-steam-pdh" 2>/dev/null || echo 0)" == "1" && -f "$BACKUP/steam-pdh.dll" ]]; then
  cp -p "$BACKUP/steam-pdh.dll" "$STEAM/pdh.dll"
else
  rm -f "$STEAM/pdh.dll"
fi

if [[ "$(cat "$BACKUP/had-windowfix" 2>/dev/null || echo 0)" == "1" && -f "$BACKUP/UniversalGameWindowFix.exe" ]]; then
  cp -p "$BACKUP/UniversalGameWindowFix.exe" "$WINDOWFIX"
else
  rm -f "$WINDOWFIX"
fi

[[ -f "$BACKUP/cxbottle.conf" ]] && cp -p "$BACKUP/cxbottle.conf" "$CONF"

restore_reg_value global-dxgi 'HKCU\Software\Wine\DllOverrides' dxgi
restore_reg_value overlay-pdh 'HKCU\Software\Wine\AppDefaults\gameoverlayui64.exe\DllOverrides' pdh
restore_reg_value windowfix-run 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' CrossOverUniversalGameWindowFix
restore_reg_value steam-run 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' Steam

rm -f "$STEAM/Steam D3DMetal PerfMon.exe"
rm -f "$PREFIX/scripts.d/90.kaiozen_steam_d3dmetal"
rm -rf "$COMPAT"

if [[ -f "$RESOURCE_DIR/bin/polish-sources.exe" ]]; then
  "$CXROOT/bin/wine" "$RESOURCE_DIR/bin/polish-sources.exe" --vanilla >/dev/null 2>&1 || true
  "$CXROOT/bin/cxmenu" --bottle "$BOTTLE" --sync --mode install >/dev/null 2>&1 || true
fi

rm -f "$STATE/installed.txt"
"$CXROOT/bin/wineserver" -k 2>/dev/null || true

echo "RESTORE_RESULT=PASS"
echo "Steam was kept. The D3DMetal patch and helper files were removed."
