#!/bin/bash
set -Eeuo pipefail

BOTTLE="${1:-}"
CXAPP="${KAIOZEN_CROSSOVER_APP:-}"
BOTTLES="${KAIOZEN_BOTTLE_ROOT:-$HOME/Library/Application Support/CrossOver/Bottles}"

find_crossover() {
  if [[ -n "$CXAPP" && -d "$CXAPP" ]]; then
    printf '%s\n' "$CXAPP"
    return 0
  fi
  local p dir
  for p in \
    "$HOME/Applications/CrossOver Preview.app" \
    "/Applications/CrossOver Preview.app" \
    "$HOME/Applications/CrossOver.app" \
    "/Applications/CrossOver.app"
  do
    [[ -x "$p/Contents/SharedSupport/CrossOver/bin/wine" ]] && { printf '%s\n' "$p"; return 0; }
  done
  for dir in "$HOME/Applications" "/Applications"; do
    [[ -d "$dir" ]] || continue
    while IFS= read -r -d '' p; do
      [[ -x "$p/Contents/SharedSupport/CrossOver/bin/wine" ]] && { printf '%s\n' "$p"; return 0; }
    done < <(/usr/bin/find "$dir" -maxdepth 1 -type d -iname '*crossover*.app' -print0 2>/dev/null)
  done
  return 1
}

CXAPP="$(find_crossover || true)"
[[ -n "$CXAPP" ]] || { echo "ERROR: CrossOver was not found." >&2; exit 1; }
CXROOT="$CXAPP/Contents/SharedSupport/CrossOver"
CX_VERSION="$(/usr/bin/defaults read "$CXAPP/Contents/Info" CFBundleShortVersionString 2>/dev/null || true)"
CX_BUILD="$(/usr/bin/defaults read "$CXAPP/Contents/Info" CFBundleVersion 2>/dev/null || true)"

STAMP="$(date -u +%Y%m%d-%H%M%S)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/SteamD3DMetalReport.XXXXXX")"
REPORT="$WORK/report.txt"
README="$WORK/README.txt"
OUT="$HOME/Desktop/Steam-D3DMetal-Help-Report-$STAMP.zip"
trap 'rm -rf "$WORK"' EXIT

redact() {
  /usr/bin/sed "s#${HOME//\#/\\#}#~#g"
}

hash_or_missing() {
  local file="$1"
  if [[ -f "$file" ]]; then
    printf '%s  %s\n' "$(/usr/bin/shasum -a 256 "$file" | /usr/bin/awk '{print $1}')" "$(basename "$file")"
  else
    printf 'MISSING  %s\n' "$(basename "$file")"
  fi
}

{
  echo "STEAM D3DMETAL HELP REPORT"
  echo "report_version=1"
  echo "created_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "[MAC]"
  /usr/bin/sw_vers 2>/dev/null || true
  echo "machine_arch=$(uname -m)"
  echo
  echo "[CROSSOVER]"
  echo "name=$(basename "$CXAPP")"
  echo "version=$CX_VERSION"
  echo "build=$CX_BUILD"
  echo "app_path=$(printf '%s' "$CXAPP" | redact)"
  if [[ -x "$CXROOT/bin/wine" ]]; then
    /usr/bin/file "$CXROOT/bin/wine" 2>/dev/null | redact || true
  else
    echo "wine_launcher=MISSING"
  fi
  echo
  echo "[D3DMETAL]"
  FRAMEWORK="$CXROOT/lib/apple_gptk/external/D3DMetal.framework"
  [[ -d "$FRAMEWORK" ]] || FRAMEWORK="$(/usr/bin/find "$CXROOT/lib" -type d -name D3DMetal.framework -print -quit 2>/dev/null || true)"
  RUNTIME_DXGI="$CXROOT/lib/apple_gptk/wine/x86_64-windows/dxgi.dll"
  [[ -f "$RUNTIME_DXGI" ]] || RUNTIME_DXGI="$(/usr/bin/find "$CXROOT/lib" -type f -path '*apple_gptk*x86_64-windows/dxgi.dll' -print -quit 2>/dev/null || true)"
  [[ -n "$FRAMEWORK" && -d "$FRAMEWORK" ]] && echo "framework=FOUND" || echo "framework=MISSING"
  if [[ -f "$RUNTIME_DXGI" ]]; then
    /usr/bin/file "$RUNTIME_DXGI" 2>/dev/null | redact || true
    hash_or_missing "$RUNTIME_DXGI"
  else
    echo "x64_dxgi=MISSING"
  fi

  if [[ -n "$BOTTLE" && -d "$BOTTLES/$BOTTLE" ]]; then
    PREFIX="$BOTTLES/$BOTTLE"
    STEAM="$PREFIX/drive_c/Program Files (x86)/Steam"
    SYS="$PREFIX/drive_c/windows/system32"
    CONF="$PREFIX/cxbottle.conf"
    echo
    echo "[STEAM BOTTLE]"
    echo "name=$BOTTLE"
    [[ -f "$STEAM/steam.exe" ]] && echo "steam=FOUND" || echo "steam=MISSING"
    [[ -f "$PREFIX/.KaiozenSteamD3DMetal/installed.txt" ]] && {
      echo "patch_marker=FOUND"
      /usr/bin/sed -E 's#^crossover_app=.*#crossover_app=<redacted>#' "$PREFIX/.KaiozenSteamD3DMetal/installed.txt" 2>/dev/null || true
    } || echo "patch_marker=MISSING"

    echo
    echo "[BOTTLE DXGI]"
    for file in "$SYS/dxgi.dll" "$SYS/dxgi_d3dmetal_real.dll"; do
      if [[ -f "$file" ]]; then
        /usr/bin/file "$file" 2>/dev/null | redact || true
        hash_or_missing "$file"
      else
        echo "MISSING: $(basename "$file")"
      fi
    done

    echo
    echo "[BOTTLE SETTINGS]"
    if [[ -f "$CONF" ]]; then
      /usr/bin/grep -E '^"(CX_GRAPHICS_BACKEND|WINEMSYNC)"[[:space:]]*=' "$CONF" 2>/dev/null || true
    else
      echo "cxbottle.conf=MISSING"
    fi

    echo
    echo "[PATCH FILES]"
    for file in \
      "$STEAM/pdh.dll" \
      "$STEAM/Steam D3DMetal PerfMon.exe" \
      "$STEAM/PerfMonCompat/telemetry-helper-portable" \
      "$STEAM/PerfMonCompat/gpu-budget.txt" \
      "$PREFIX/drive_c/windows/UniversalGameWindowFix.exe" \
      "$PREFIX/scripts.d/90.kaiozen_steam_d3dmetal"
    do
      [[ -e "$file" ]] && echo "FOUND: $(basename "$file")" || echo "MISSING: $(basename "$file")"
    done
    echo "INFO: adapter LUID is learned inside the Steam overlay; no adapter-luid.txt file is required."

    if [[ -x "$CXROOT/bin/wine" ]]; then
      export CX_APP_BUNDLE_PATH="$CXAPP"
      export CX_BOTTLE_PATH="$BOTTLES"
      export CX_ROOT="$CXROOT"
      export CX_BOTTLE="$BOTTLE"
      export WINEPREFIX="$PREFIX"
      export PATH="$CXROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin"
      echo
      echo "[PATCH REGISTRY]"
      "$CXROOT/bin/wine" reg query 'HKCU\Software\Wine\DllOverrides' /v dxgi 2>/dev/null || true
      "$CXROOT/bin/wine" reg query 'HKCU\Software\Wine\AppDefaults\gameoverlayui64.exe\DllOverrides' /v pdh 2>/dev/null || true
      "$CXROOT/bin/wine" reg query 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' /v CrossOverUniversalGameWindowFix 2>/dev/null || true
    fi
  else
    echo
    echo "[STEAM BOTTLE]"
    echo "No Steam bottle was selected."
  fi

  echo
  echo "[PRIVACY]"
  echo "Steam login files=NOT COLLECTED"
  echo "Steam userdata=NOT COLLECTED"
  echo "Steam browser cache=NOT COLLECTED"
  echo "Game files=NOT COLLECTED"
  echo "Home path=REDACTED"
} > "$REPORT"

cat > "$README" <<'TXT'
This ZIP is made for a GitHub support issue.

It contains only a small technical report about macOS, CrossOver, D3DMetal, the selected Steam bottle, and this patch.
It does not collect Steam login files, Steam userdata, browser cache, screenshots, or game files.

Attach this ZIP to:
https://github.com/Kaiozen/steam-d3dmetal-base/issues/new
TXT

/usr/bin/ditto -c -k --keepParent "$WORK" "$OUT"
printf 'REPORT_PATH=%s\n' "$OUT"
printf 'REPORT_RESULT=PASS\n'
