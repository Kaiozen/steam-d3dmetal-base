#!/bin/bash
set -Eeuo pipefail

VERSION="1.1.0"
BOTTLE="${1:-}"
RESOURCE_DIR="${KAIOZEN_RESOURCE_DIR:-$(cd "$(dirname "$0")/../Resources" 2>/dev/null && pwd || true)}"
TESTED_PREVIEW_VERSION="20260717"
TESTED_BUILD="27.0.0.40734"
MIN_STABLE_VERSION="26.3.0"
R6_SHA="909cdb681583542e4def4f6650fa3af6ff0ce079045e967faab2ad712995eaf9"

say_progress() {
  printf '@@PROGRESS %s %s\n' "$1" "$2"
}

die() {
  printf '\nERROR: %s\n' "$*" >&2
  exit 1
}

[[ -n "$BOTTLE" ]] || die "No Steam bottle was selected."

find_crossover() {
  if [[ -n "${KAIOZEN_CROSSOVER_APP:-}" && -d "${KAIOZEN_CROSSOVER_APP}" ]]; then
    printf '%s\n' "${KAIOZEN_CROSSOVER_APP}"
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
[[ -n "$CXAPP" ]] || die "CrossOver was not found in /Applications or ~/Applications."

CXROOT="$CXAPP/Contents/SharedSupport/CrossOver"
BOTTLES="${KAIOZEN_BOTTLE_ROOT:-$HOME/Library/Application Support/CrossOver/Bottles}"
PREFIX="$BOTTLES/$BOTTLE"
STEAM="$PREFIX/drive_c/Program Files (x86)/Steam"
SYS="$PREFIX/drive_c/windows/system32"
COMPAT="$STEAM/PerfMonCompat"
STATE="$PREFIX/.KaiozenSteamD3DMetal"
BACKUP="$STATE/backup"
CONF="$PREFIX/cxbottle.conf"
WINDOWFIX="$PREFIX/drive_c/windows/UniversalGameWindowFix.exe"

[[ "$(uname -m)" == "arm64" ]] || die "This release currently supports Apple Silicon Macs only."
[[ -x "$CXROOT/bin/wine" ]] || die "CrossOver's Wine launcher is missing."
[[ -d "$PREFIX" ]] || die "The selected bottle no longer exists."
[[ -f "$STEAM/steam.exe" ]] || die "Steam is not installed in this bottle yet."
[[ -f "$STEAM/gameoverlayui64.exe" ]] || die "Steam's overlay files are missing. Finish Steam installation first."
[[ -f "$STEAM/bin/gameoverlayui.dll" ]] || die "Steam's overlay files are incomplete. Let Steam finish updating, then try again."
[[ -f "$SYS/dxgi.dll" ]] || die "This bottle does not contain the D3DMetal DXGI file we need to preserve."
[[ -f "$CONF" ]] || die "This bottle is missing cxbottle.conf."

for p in \
  "$RESOURCE_DIR/bin/r6-dxgi.dll" \
  "$RESOURCE_DIR/bin/pdh.dll" \
  "$RESOURCE_DIR/bin/telemetry-helper" \
  "$RESOURCE_DIR/bin/gpu-budget-probe" \
  "$RESOURCE_DIR/bin/portable-bootstrap.exe" \
  "$RESOURCE_DIR/bin/polish-sources.exe" \
  "$RESOURCE_DIR/bin/dxgi-identity-probe.exe" \
  "$RESOURCE_DIR/bin/UniversalGameWindowFix.exe"
do
  [[ -e "$p" ]] || die "The installer is incomplete: $(basename "$p") is missing."
done

CX_VERSION="$(/usr/bin/defaults read "$CXAPP/Contents/Info" CFBundleShortVersionString 2>/dev/null || true)"
CX_BUILD="$(/usr/bin/defaults read "$CXAPP/Contents/Info" CFBundleVersion 2>/dev/null || true)"
CX_NAME="$(basename "$CXAPP")"

version_ge() {
  /usr/bin/awk -v a="$1" -v b="$2" 'BEGIN {
    na=split(a,A,"."); nb=split(b,B,"."); n=(na>nb?na:nb);
    for(i=1;i<=n;i++){x=A[i]+0;y=B[i]+0;if(x>y)exit 0;if(x<y)exit 1}
    exit 0
  }'
}

SUPPORT_TIER="blocked"
if [[ "$CX_NAME" == *"Preview"* ]]; then
  if [[ "$CX_VERSION" == "$TESTED_PREVIEW_VERSION" && "$CX_BUILD" == "$TESTED_BUILD" ]]; then
    SUPPORT_TIER="verified"
  elif [[ "$CX_VERSION" =~ ^[0-9]{8}$ ]] && (( 10#$CX_VERSION >= 10#$TESTED_PREVIEW_VERSION )); then
    SUPPORT_TIER="compatible"
  else
    die "This CrossOver Preview is older than the first supported Preview build. Please update CrossOver Preview."
  fi
else
  if version_ge "$CX_VERSION" "$MIN_STABLE_VERSION"; then
    SUPPORT_TIER="compatible"
  else
    die "This CrossOver version is too old. Use CrossOver $MIN_STABLE_VERSION or newer."
  fi
fi

D3DMETAL_FRAMEWORK="$CXROOT/lib/apple_gptk/external/D3DMetal.framework"
if [[ ! -d "$D3DMETAL_FRAMEWORK" ]]; then
  D3DMETAL_FRAMEWORK="$(/usr/bin/find "$CXROOT/lib" -type d -name D3DMetal.framework -print -quit 2>/dev/null || true)"
fi
D3DMETAL_WINE_DXGI="$CXROOT/lib/apple_gptk/wine/x86_64-windows/dxgi.dll"
if [[ ! -f "$D3DMETAL_WINE_DXGI" ]]; then
  D3DMETAL_WINE_DXGI="$(/usr/bin/find "$CXROOT/lib" -type f -path '*apple_gptk*x86_64-windows/dxgi.dll' -print -quit 2>/dev/null || true)"
fi
[[ -n "$D3DMETAL_FRAMEWORK" && -d "$D3DMETAL_FRAMEWORK" ]] || die "This CrossOver build does not include the D3DMetal framework this patch needs. No bottle changes were kept."
[[ -n "$D3DMETAL_WINE_DXGI" && -f "$D3DMETAL_WINE_DXGI" ]] || die "This CrossOver build does not include the x86-64 D3DMetal DXGI file this patch needs. No bottle changes were kept."

runtime_dxgi_info="$(/usr/bin/file "$D3DMETAL_WINE_DXGI" 2>/dev/null || true)"
[[ "$runtime_dxgi_info" == *"PE32+"* && "$runtime_dxgi_info" == *"x86-64"* ]] ||   die "The D3DMetal DXGI file is not the x86-64 Windows file this patch expects. Make a Help Report so this CrossOver build can be checked."

bottle_dxgi_info="$(/usr/bin/file "$SYS/dxgi.dll" 2>/dev/null || true)"
[[ "$bottle_dxgi_info" == *"PE32+"* && "$bottle_dxgi_info" == *"x86-64"* ]] ||   die "This Steam bottle does not have a 64-bit DXGI file. Use a 64-bit Steam bottle."

export COMMAND_MODE=unix2003
export CX_APP_BUNDLE_PATH="$CXAPP"
export CX_BOTTLE_PATH="$BOTTLES"
export CX_MANAGED_BOTTLE_PATH="/Library/Application Support/CrossOver/Bottles"
export CX_ROOT="$CXROOT"
export CX_BOTTLE="$BOTTLE"
export WINEPREFIX="$PREFIX"
export PYTHONPATH="$CXROOT/lib/python"
export PATH="$CXROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin"

mkdir -p "$STATE" "$BACKUP" "$COMPAT"

reg_query_value() {
  local key="$1" value="$2" out parsed
  out="$("$CXROOT/bin/wine" reg query "$key" /v "$value" 2>/dev/null || true)"
  parsed="$(printf '%s\n' "$out" | awk -v n="$value" '$1 == n && $2 == "REG_SZ" { $1=""; $2=""; sub(/^[[:space:]]+/, ""); print; exit }')"
  if [[ -n "$parsed" ]]; then
    printf '%s\n' "$parsed"
    return 0
  fi
  return 1
}

capture_reg_value() {
  local tag="$1" key="$2" value="$3" found=""
  [[ -f "$BACKUP/reg-$tag.present" ]] && return 0
  if found="$(reg_query_value "$key" "$value")"; then
    printf '1\n' > "$BACKUP/reg-$tag.present"
    printf '%s\n' "$found" > "$BACKUP/reg-$tag.value"
  else
    printf '0\n' > "$BACKUP/reg-$tag.present"
    : > "$BACKUP/reg-$tag.value"
  fi
}

restore_reg_value() {
  local tag="$1" key="$2" value="$3" present old
  present="$(cat "$BACKUP/reg-$tag.present" 2>/dev/null || echo 0)"
  if [[ "$present" == "1" ]]; then
    old="$(cat "$BACKUP/reg-$tag.value")"
    "$CXROOT/bin/wine" reg add "$key" /v "$value" /t REG_SZ /d "$old" /f >/dev/null 2>&1 || true
  else
    "$CXROOT/bin/wine" reg delete "$key" /v "$value" /f >/dev/null 2>&1 || true
  fi
}

ROLLBACK_ARMED=0
rollback() {
  [[ "$ROLLBACK_ARMED" == "1" ]] || return 0
  echo
  echo "Something went wrong. Restoring the bottle to its pre-patch state…"
  set +e
  "$CXROOT/bin/wineserver" -k >/dev/null 2>&1
  pkill -f "${PREFIX// /[ ]}.*telemetry-helper-portable" >/dev/null 2>&1

  [[ -f "$BACKUP/cxbottle.conf" ]] && cp -p "$BACKUP/cxbottle.conf" "$CONF"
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

  restore_reg_value global-dxgi 'HKCU\Software\Wine\DllOverrides' dxgi
  restore_reg_value overlay-pdh 'HKCU\Software\Wine\AppDefaults\gameoverlayui64.exe\DllOverrides' pdh
  restore_reg_value windowfix-run 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' CrossOverUniversalGameWindowFix
  restore_reg_value steam-run 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' Steam

  rm -f "$STEAM/Steam D3DMetal PerfMon.exe"
  rm -f "$PREFIX/scripts.d/90.kaiozen_steam_d3dmetal"
  "$CXROOT/bin/wineserver" -k >/dev/null 2>&1
  set -e
}
trap 'status=$?; if [[ $status -ne 0 ]]; then rollback; fi; exit $status' EXIT

say_progress 0.05 "Checking CrossOver and Steam"
echo "Steam D3DMetal Setup $VERSION"
echo "CrossOver: $(basename "$CXAPP") $CX_VERSION ($CX_BUILD)"
echo "Support tier: $SUPPORT_TIER"
echo "Bottle: $BOTTLE"

"$CXROOT/bin/wineserver" -k 2>/dev/null || true
sleep 1

if [[ ! -f "$BACKUP/cxbottle.conf" ]]; then
  cp -p "$CONF" "$BACKUP/cxbottle.conf"
fi
pre_patch_dxgi_sha="$(shasum -a 256 "$SYS/dxgi.dll" | awk '{print $1}')"
if [[ ! -f "$BACKUP/system32-dxgi.dll" ]]; then
  if [[ "$pre_patch_dxgi_sha" == "$R6_SHA" && -f "$SYS/dxgi_d3dmetal_real.dll" ]]; then
    # A bottle that was manually patched before using this public installer.
    # Treat the preserved D3DMetal DXGI as the rollback baseline.
    cp -p "$SYS/dxgi_d3dmetal_real.dll" "$BACKUP/system32-dxgi.dll"
  else
    cp -p "$SYS/dxgi.dll" "$BACKUP/system32-dxgi.dll"
  fi
fi
if [[ ! -f "$BACKUP/had-real-name" ]]; then
  if [[ "$pre_patch_dxgi_sha" == "$R6_SHA" ]]; then
    # For a pre-patched R6 bottle, dxgi_d3dmetal_real.dll was part of that patch,
    # not assumed to be an original bottle file.
    echo 0 > "$BACKUP/had-real-name"
  elif [[ -f "$SYS/dxgi_d3dmetal_real.dll" ]]; then
    cp -p "$SYS/dxgi_d3dmetal_real.dll" "$BACKUP/preexisting-dxgi_d3dmetal_real.dll"
    echo 1 > "$BACKUP/had-real-name"
  else
    echo 0 > "$BACKUP/had-real-name"
  fi
fi
if [[ ! -f "$BACKUP/had-steam-pdh" ]]; then
  if [[ -f "$STEAM/pdh.dll" ]]; then
    cp -p "$STEAM/pdh.dll" "$BACKUP/steam-pdh.dll"
    echo 1 > "$BACKUP/had-steam-pdh"
  else
    echo 0 > "$BACKUP/had-steam-pdh"
  fi
fi
if [[ ! -f "$BACKUP/had-windowfix" ]]; then
  if [[ -f "$WINDOWFIX" ]]; then
    cp -p "$WINDOWFIX" "$BACKUP/UniversalGameWindowFix.exe"
    echo 1 > "$BACKUP/had-windowfix"
  else
    echo 0 > "$BACKUP/had-windowfix"
  fi
fi

capture_reg_value global-dxgi 'HKCU\Software\Wine\DllOverrides' dxgi
capture_reg_value overlay-pdh 'HKCU\Software\Wine\AppDefaults\gameoverlayui64.exe\DllOverrides' pdh
capture_reg_value windowfix-run 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' CrossOverUniversalGameWindowFix
capture_reg_value steam-run 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' Steam
ROLLBACK_ARMED=1

say_progress 0.15 "Setting D3DMetal as the bottle renderer"
tmp_conf="$STATE/cxbottle.conf.tmp"
awk '
function emit_missing() {
  if (!have_graphics) print "\"CX_GRAPHICS_BACKEND\" = \"d3dmetal\""
  have_graphics=1
}
BEGIN { in_env=0; saw_env=0; have_graphics=0 }
$0 == "[EnvironmentVariables]" { saw_env=1; in_env=1; print; next }
in_env && /^\[/ { emit_missing(); in_env=0; print; next }
in_env && /^"CX_GRAPHICS_BACKEND"[[:space:]]*=/ { print "\"CX_GRAPHICS_BACKEND\" = \"d3dmetal\""; have_graphics=1; next }
{ print }
END {
  if (in_env) emit_missing()
  if (!saw_env) {
    print ""
    print "[EnvironmentVariables]"
    print "\"CX_GRAPHICS_BACKEND\" = \"d3dmetal\""
  }
}
' "$CONF" > "$tmp_conf"
cat "$tmp_conf" > "$CONF"
rm -f "$tmp_conf"

say_progress 0.25 "Reading this Mac's graphics adapter"
probe_out="$("$CXROOT/bin/wine" "$RESOURCE_DIR/bin/dxgi-identity-probe.exe" 2>&1 || true)"
luid="$(printf '%s\n' "$probe_out" | sed -n 's/^LUID=//p' | tail -1)"
[[ "$luid" =~ ^[0-9A-Fa-f]{8}[[:space:]][0-9A-Fa-f]{8}$ ]] || {
  printf '%s\n' "$probe_out"
  die "Could not read the D3DMetal adapter identity."
}
printf '%s\n' "$luid" > "$COMPAT/adapter-luid.txt"

say_progress 0.32 "Measuring the GPU memory budget"
budget="$("$RESOURCE_DIR/bin/gpu-budget-probe")"
[[ "$budget" =~ ^[0-9]+$ ]] || die "The Metal GPU memory measurement returned an invalid value."
printf '%s\n' "$budget" > "$COMPAT/gpu-budget.txt"

say_progress 0.42 "Installing the D3DMetal overlay bridge"
actual_r6="$(shasum -a 256 "$RESOURCE_DIR/bin/r6-dxgi.dll" | awk '{print $1}')"
[[ "$actual_r6" == "$R6_SHA" ]] || die "The bundled R6 file failed its integrity check."
current_sha="$(shasum -a 256 "$SYS/dxgi.dll" | awk '{print $1}')"

if [[ "$current_sha" == "$R6_SHA" ]]; then
  [[ -f "$SYS/dxgi_d3dmetal_real.dll" ]] || die "R6 is present but its preserved D3DMetal DXGI is missing."
else
  if [[ -f "$SYS/dxgi_d3dmetal_real.dll" ]]; then
    real_sha="$(shasum -a 256 "$SYS/dxgi_d3dmetal_real.dll" | awk '{print $1}')"
    if [[ "$real_sha" != "$current_sha" && ! -f "$STATE/installed.txt" ]]; then
      die "This bottle already has a different DXGI patch. Use a clean Steam bottle or restore that patch first."
    fi
  else
    cp -p "$SYS/dxgi.dll" "$SYS/dxgi_d3dmetal_real.dll"
  fi
  cp -p "$RESOURCE_DIR/bin/r6-dxgi.dll" "$SYS/dxgi.dll"
fi

say_progress 0.55 "Installing Steam performance stats"
cp -f "$RESOURCE_DIR/bin/pdh.dll" "$STEAM/pdh.dll"
cp -f "$RESOURCE_DIR/bin/telemetry-helper" "$COMPAT/telemetry-helper-portable"
chmod +x "$COMPAT/telemetry-helper-portable"
cp -f "$RESOURCE_DIR/bin/portable-bootstrap.exe" "$STEAM/Steam D3DMetal PerfMon.exe"
rm -f "$COMPAT/telemetry.bin" "$COMPAT/telemetry.bin.tmp" "$COMPAT/portable-launcher-error.txt"
: > "$COMPAT/pdhshim.log"
: > "$COMPAT/telemetry-helper.log"

say_progress 0.64 "Making the fix apply to future games"
"$CXROOT/bin/wine" reg add \
  'HKCU\Software\Wine\DllOverrides' \
  /v dxgi /t REG_SZ /d native,builtin /f >/dev/null
"$CXROOT/bin/wine" reg add \
  'HKCU\Software\Wine\AppDefaults\gameoverlayui64.exe\DllOverrides' \
  /v pdh /t REG_SZ /d native,builtin /f >/dev/null

say_progress 0.72 "Adding normal macOS window controls"
cp -f "$RESOURCE_DIR/bin/UniversalGameWindowFix.exe" "$WINDOWFIX"
"$CXROOT/bin/wine" reg add \
  'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' \
  /v CrossOverUniversalGameWindowFix /t REG_SZ \
  /d 'C:\windows\UniversalGameWindowFix.exe' /f >/dev/null

# Respect the user's Steam auto-start preference, but route it through the bootstrap
# so -no-dwrite and telemetry are never skipped.
if reg_query_value 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' Steam >/dev/null 2>&1; then
  "$CXROOT/bin/wine" reg add \
    'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' \
    /v Steam /t REG_SZ \
    /d '"C:\Program Files (x86)\Steam\Steam D3DMetal PerfMon.exe"' /f >/dev/null
fi

say_progress 0.80 "Making the bottle safe to duplicate"
mkdir -p "$PREFIX/scripts.d"
cat > "$PREFIX/scripts.d/90.kaiozen_steam_d3dmetal" <<'HOOK'
#!/bin/sh
COMPAT="$WINEPREFIX/drive_c/Program Files (x86)/Steam/PerfMonCompat"
case "$1" in
  create|restore|upgrade-from|create-stub|update-stub)
    chmod +x "$COMPAT/telemetry-helper-portable" 2>/dev/null || true
    rm -f "$COMPAT/telemetry.bin" "$COMPAT/telemetry.bin.tmp" 2>/dev/null || true
    ;;
esac
exit 0
HOOK
chmod +x "$PREFIX/scripts.d/90.kaiozen_steam_d3dmetal"

say_progress 0.88 "Cleaning up the Steam launcher"
"$CXROOT/bin/wine" "$RESOURCE_DIR/bin/polish-sources.exe"
"$CXROOT/bin/cxmenu" --bottle "$BOTTLE" --sync --mode install >/dev/null 2>&1 || true

say_progress 0.94 "Checking the finished bottle"
[[ "$(shasum -a 256 "$SYS/dxgi.dll" | awk '{print $1}')" == "$R6_SHA" ]] || die "R6 did not stay installed."
[[ -f "$SYS/dxgi_d3dmetal_real.dll" ]] || die "The preserved D3DMetal DXGI is missing."
[[ -x "$COMPAT/telemetry-helper-portable" ]] || die "The performance helper is not executable."
[[ -f "$STEAM/Steam D3DMetal PerfMon.exe" ]] || die "The Steam bootstrap is missing."
[[ -f "$WINDOWFIX" ]] || die "The window helper is missing."

global_dxgi="$(reg_query_value 'HKCU\Software\Wine\DllOverrides' dxgi || true)"
overlay_pdh="$(reg_query_value 'HKCU\Software\Wine\AppDefaults\gameoverlayui64.exe\DllOverrides' pdh || true)"
window_run="$(reg_query_value 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' CrossOverUniversalGameWindowFix || true)"
[[ "$global_dxgi" == "native,builtin" ]] || die "The bottle-wide DXGI setting was not saved."
[[ "$overlay_pdh" == "native,builtin" ]] || die "The Steam overlay performance setting was not saved."
[[ "$window_run" == *"UniversalGameWindowFix.exe"* ]] || die "The macOS window helper was not registered."

say_progress 0.97 "Testing the D3DMetal bridge"
post_probe_out="$("$CXROOT/bin/wine" "$RESOURCE_DIR/bin/dxgi-identity-probe.exe" 2>&1 || true)"
post_luid="$(printf '%s\n' "$post_probe_out" | sed -n 's/^LUID=//p' | tail -1)"
if [[ ! "$post_luid" =~ ^[0-9A-Fa-f]{8}[[:space:]][0-9A-Fa-f]{8}$ || "$post_luid" != "$luid" ]]; then
  printf '%s\n' "$post_probe_out"
  die "The after-patch D3DMetal test did not match the before-patch test. Your old settings will be restored. Make a Help Report for this CrossOver build."
fi

cat > "$STATE/installed.txt" <<EOF2
version=$VERSION
installed_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
bottle=$BOTTLE
crossover_app=$CXAPP
crossover_version=$CX_VERSION
crossover_build=$CX_BUILD
support_tier=$SUPPORT_TIER
r6_sha256=$R6_SHA
adapter_luid=$luid
gpu_budget_bytes=$budget
global_dxgi=native,builtin
steam_no_dwrite=bootstrap
window_fix=enabled
EOF2

echo "PUBLIC-$VERSION" > "$COMPAT/install-version.txt"
"$CXROOT/bin/wineserver" -k 2>/dev/null || true
sleep 1

ROLLBACK_ARMED=0
trap - EXIT
say_progress 1.0 "Ready"
echo
printf 'SETUP_RESULT=PASS\n'
printf 'BOTTLE=%s\n' "$BOTTLE"
printf 'GPU_BUDGET_BYTES=%s\n' "$budget"
printf 'NEXT=Open Steam normally from CrossOver.\n'
