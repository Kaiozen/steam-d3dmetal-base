#!/bin/bash
set -Eeuo pipefail

VERSION="1.3.4"
BOTTLE="${1:-}"
RESOURCE_DIR="${KAIOZEN_RESOURCE_DIR:-$(cd "$(dirname "$0")/../Resources" 2>/dev/null && pwd || true)}"
TESTED_PREVIEW_VERSION="20260717"
TESTED_BUILD="27.0.0.40734"
MIN_STABLE_VERSION="26.3.0"
R6_SHA="909cdb681583542e4def4f6650fa3af6ff0ce079045e967faab2ad712995eaf9"

die() {
  printf '\nERROR: %s\n' "$*" >&2
  exit 1
}

[[ -n "$BOTTLE" ]] || die "No Steam bottle was selected."

find_crossover() {
  if [[ -n "${KAIOZEN_CROSSOVER_APP:-}" && -d "${KAIOZEN_CROSSOVER_APP}" ]]; then
    case "$(basename "${KAIOZEN_CROSSOVER_APP}")" in
      "CrossOver Preview.app"|"CrossOver.app")
        printf '%s\n' "${KAIOZEN_CROSSOVER_APP}"
        return 0
        ;;
      *)
        [[ "${KAIOZEN_ALLOW_CUSTOM_CROSSOVER:-0}" == "1" ]] || return 1
        printf '%s\n' "${KAIOZEN_CROSSOVER_APP}"
        return 0
        ;;
    esac
  fi

  local p
  for p in \
    "$HOME/Applications/CrossOver Preview.app" \
    "/Applications/CrossOver Preview.app" \
    "$HOME/Applications/CrossOver.app" \
    "/Applications/CrossOver.app"
  do
    [[ -x "$p/Contents/SharedSupport/CrossOver/bin/wine" ]] && {
      printf '%s\n' "$p"
      return 0
    }
  done
  return 1
}

CXAPP="$(find_crossover || true)"
[[ -n "$CXAPP" ]] || die "CrossOver Preview or CrossOver was not found in Applications."

CXROOT="$CXAPP/Contents/SharedSupport/CrossOver"
BOTTLES="${KAIOZEN_BOTTLE_ROOT:-$HOME/Library/Application Support/CrossOver/Bottles}"
PREFIX="$BOTTLES/$BOTTLE"
STEAM="$PREFIX/drive_c/Program Files (x86)/Steam"
SYS="$PREFIX/drive_c/windows/system32"
COMPAT="$STEAM/PerfMonCompat"
STATE="$PREFIX/.KaiozenSteamD3DMetal"
CONF="$PREFIX/cxbottle.conf"
USERREG="$PREFIX/user.reg"
WINDOWFIX="$PREFIX/drive_c/windows/UniversalGameWindowFix.exe"
HOOK="$PREFIX/scripts.d/90.kaiozen_steam_d3dmetal"

[[ "$(uname -m)" == "arm64" ]] || die "This release currently supports Apple Silicon Macs only."
[[ -x "$CXROOT/bin/wine" ]] || die "CrossOver's Wine launcher is missing."
[[ -x "$CXROOT/bin/wineserver" ]] || die "CrossOver's Wine server is missing."
[[ -d "$PREFIX" ]] || die "The selected bottle no longer exists."
[[ -f "$STEAM/steam.exe" ]] || die "Steam is not installed in this bottle yet."
[[ -f "$STEAM/gameoverlayui64.exe" ]] || die "Steam's overlay files are missing. Let Steam finish updating, then try again."
[[ -f "$STEAM/bin/gameoverlayui.dll" ]] || die "Steam's overlay files are incomplete. Let Steam finish updating, then try again."
[[ -f "$SYS/dxgi.dll" ]] || die "This bottle does not contain the D3DMetal DXGI file we need to preserve."
[[ -f "$CONF" ]] || die "This bottle is missing cxbottle.conf."
[[ -f "$USERREG" ]] || die "This bottle is missing user.reg."

for p in \
  "$RESOURCE_DIR/bin/r6-dxgi.dll" \
  "$RESOURCE_DIR/bin/pdh.dll" \
  "$RESOURCE_DIR/bin/telemetry-helper" \
  "$RESOURCE_DIR/bin/gpu-budget-probe" \
  "$RESOURCE_DIR/bin/portable-bootstrap.exe" \
  "$RESOURCE_DIR/bin/polish-sources.exe" \
  "$RESOURCE_DIR/bin/UniversalGameWindowFix.exe"
do
  [[ -e "$p" ]] || die "The app is incomplete: $(basename "$p") is missing. Download a fresh copy."
done

CX_VERSION="$(/usr/bin/defaults read "$CXAPP/Contents/Info" CFBundleShortVersionString 2>/dev/null || true)"
CX_BUILD="$(/usr/bin/defaults read "$CXAPP/Contents/Info" CFBundleVersion 2>/dev/null || true)"
CX_NAME="$(basename "$CXAPP")"

if [[ "$CX_NAME" != "CrossOver Preview.app" && "$CX_NAME" != "CrossOver.app" && "${KAIOZEN_ALLOW_CUSTOM_CROSSOVER:-0}" != "1" ]]; then
  die "Use the official CrossOver Preview or CrossOver app."
fi

version_ge() {
  /usr/bin/awk -v a="$1" -v b="$2" 'BEGIN {
    na=split(a,A,"."); nb=split(b,B,"."); n=(na>nb?na:nb);
    for(i=1;i<=n;i++){x=A[i]+0;y=B[i]+0;if(x>y)exit 0;if(x<y)exit 1}
    exit 0
  }'
}

SUPPORT_TIER="blocked"
if [[ "$CX_NAME" == "CrossOver Preview.app" ]]; then
  if [[ "$CX_VERSION" == "$TESTED_PREVIEW_VERSION" && "$CX_BUILD" == "$TESTED_BUILD" ]]; then
    SUPPORT_TIER="verified"
  elif [[ "$CX_VERSION" =~ ^[0-9]{8}$ ]] && (( 10#$CX_VERSION >= 10#$TESTED_PREVIEW_VERSION )); then
    SUPPORT_TIER="compatible"
  else
    die "This CrossOver Preview is older than the first supported Preview build."
  fi
else
  if version_ge "$CX_VERSION" "$MIN_STABLE_VERSION"; then
    SUPPORT_TIER="compatible"
  else
    die "This CrossOver version is too old. Use CrossOver $MIN_STABLE_VERSION or newer."
  fi
fi

D3DMETAL_FRAMEWORK="$CXROOT/lib/apple_gptk/external/D3DMetal.framework"
[[ -d "$D3DMETAL_FRAMEWORK" ]] || D3DMETAL_FRAMEWORK="$(/usr/bin/find "$CXROOT/lib" -type d -name D3DMetal.framework -print -quit 2>/dev/null || true)"
D3DMETAL_WINE_DXGI="$CXROOT/lib/apple_gptk/wine/x86_64-windows/dxgi.dll"
[[ -f "$D3DMETAL_WINE_DXGI" ]] || D3DMETAL_WINE_DXGI="$(/usr/bin/find "$CXROOT/lib" -type f -path '*apple_gptk*x86_64-windows/dxgi.dll' -print -quit 2>/dev/null || true)"

[[ -n "$D3DMETAL_FRAMEWORK" && -d "$D3DMETAL_FRAMEWORK" ]] || die "This CrossOver build does not include D3DMetal."
[[ -n "$D3DMETAL_WINE_DXGI" && -f "$D3DMETAL_WINE_DXGI" ]] || die "This CrossOver build does not include the x86-64 D3DMetal DXGI file."

runtime_dxgi_info="$(/usr/bin/file "$D3DMETAL_WINE_DXGI" 2>/dev/null || true)"
[[ "$runtime_dxgi_info" == *"PE32+"* && "$runtime_dxgi_info" == *"x86-64"* ]] || die "This CrossOver build does not have the x86-64 D3DMetal file this patch needs."

bottle_dxgi_info="$(/usr/bin/file "$SYS/dxgi.dll" 2>/dev/null || true)"
[[ "$bottle_dxgi_info" == *"PE32+"* && "$bottle_dxgi_info" == *"x86-64"* ]] || die "Use a 64-bit Steam bottle."

export COMMAND_MODE=unix2003
export CX_APP_BUNDLE_PATH="$CXAPP"
export CX_BOTTLE_PATH="$BOTTLES"
export CX_MANAGED_BOTTLE_PATH="/Library/Application Support/CrossOver/Bottles"
export CX_ROOT="$CXROOT"
export CX_BOTTLE="$BOTTLE"
export WINEPREFIX="$PREFIX"
export PYTHONPATH="$CXROOT/lib/python"
export PATH="$CXROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin"

mkdir -p "$STATE" "$COMPAT" "$PREFIX/scripts.d" "$STATE/transactions"

LAST_LOG="$STATE/last-install.log"
: > "$LAST_LOG"
exec > >(/usr/bin/tee -a "$LAST_LOG") 2>&1

say_progress() {
  printf '@@PROGRESS %s %s\n' "$1" "$2"
  printf '%s\n' "$2" > "$STATE/last-stage.txt"
}

echo "Steam D3DMetal Setup $VERSION"
echo "CrossOver: $CX_NAME $CX_VERSION ($CX_BUILD)"
echo "Support tier: $SUPPORT_TIER"
echo "Bottle: $BOTTLE"

# No Wine program is allowed to hold the GUI open forever.
run_timeout() {
  local seconds="$1"
  shift
  local pid elapsed rc
  "$@" &
  pid=$!
  elapsed=0

  while kill -0 "$pid" >/dev/null 2>&1; do
    if (( elapsed >= seconds )); then
      kill "$pid" >/dev/null 2>&1 || true
      sleep 1
      kill -9 "$pid" >/dev/null 2>&1 || true
      wait "$pid" >/dev/null 2>&1 || true
      return 124
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  if wait "$pid"; then
    rc=0
  else
    rc=$?
  fi
  return "$rc"
}

run_wine() {
  local seconds="$1"
  shift
  local output="$STATE/last-wine-command.log"
  local rc=0
  : > "$output"

  run_timeout "$seconds" "$CXROOT/bin/wine" "$@" >"$output" 2>&1 || rc=$?
  if [[ "$rc" == "0" ]]; then
    return 0
  fi

  cat "$output" 2>/dev/null || true
  if [[ "$rc" == "124" ]]; then
    echo "Wine command timed out after ${seconds}s."
    "$CXROOT/bin/wineserver" -k >/dev/null 2>&1 || true
  fi
  return "$rc"
}

# Start every click from a stopped bottle so user.reg is a stable snapshot.
"$CXROOT/bin/wineserver" -k >/dev/null 2>&1 || true
sleep 1

TX="$(mktemp -d "$STATE/transactions/tx.XXXXXX")"
TXFILES="$TX/files"
mkdir -p "$TXFILES"

cp -p "$CONF" "$TX/cxbottle.conf"
cp -p "$USERREG" "$TX/user.reg"

backup_target() {
  local target="$1"
  local name="$2"
  if [[ -e "$target" ]]; then
    echo 1 > "$TX/$name.present"
    cp -p "$target" "$TXFILES/$name"
  else
    echo 0 > "$TX/$name.present"
  fi
}

restore_target() {
  local target="$1"
  local name="$2"
  local present
  present="$(cat "$TX/$name.present" 2>/dev/null || echo 0)"
  if [[ "$present" == "1" ]]; then
    mkdir -p "$(dirname "$target")"
    cp -p "$TXFILES/$name" "$target"
  else
    rm -f "$target"
  fi
}

STARTROOT="$PREFIX/drive_c/users/crossover/AppData/Roaming/Microsoft/Windows/Start Menu"
PROGRAMS_STEAM="$STARTROOT/Programs/Steam/Steam.lnk"
STARTROOT_PERF="$STARTROOT/PerfMon.lnk"
USER_SUPPORT="$STARTROOT/Programs/Steam/Steam Support Center.url"
COMMON_STEAM="$PREFIX/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Steam/Steam.lnk"
COMMON_SUPPORT="$PREFIX/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Steam/Steam Support Center.url"
USER_DESKTOP="$PREFIX/drive_c/users/crossover/Desktop/Steam.lnk"
PUBLIC_DESKTOP="$PREFIX/drive_c/users/Public/Desktop/Steam.lnk"

backup_target "$SYS/dxgi.dll" system32-dxgi.dll
backup_target "$SYS/dxgi_d3dmetal_real.dll" real-dxgi.dll
backup_target "$STEAM/pdh.dll" steam-pdh.dll
backup_target "$COMPAT/telemetry-helper-portable" telemetry-helper-portable
backup_target "$COMPAT/gpu-budget.txt" gpu-budget.txt
backup_target "$STEAM/Steam D3DMetal PerfMon.exe" portable-bootstrap.exe
backup_target "$WINDOWFIX" windowfix.exe
backup_target "$HOOK" lifecycle-hook
backup_target "$STATE/installed.txt" installed-marker
backup_target "$PROGRAMS_STEAM" shortcut-user-programs
backup_target "$STARTROOT_PERF" shortcut-perfmon
backup_target "$USER_SUPPORT" shortcut-user-support
backup_target "$COMMON_STEAM" shortcut-common-programs
backup_target "$COMMON_SUPPORT" shortcut-common-support
backup_target "$USER_DESKTOP" shortcut-user-desktop
backup_target "$PUBLIC_DESKTOP" shortcut-public-desktop

ROLLBACK_ARMED=1
rollback() {
  [[ "${ROLLBACK_ARMED:-0}" == "1" ]] || return 0
  echo
  echo "This try did not finish. Removing every change from this try..."
  set +e
  "$CXROOT/bin/wineserver" -k >/dev/null 2>&1
  sleep 1

  cp -p "$TX/cxbottle.conf" "$CONF"
  cp -p "$TX/user.reg" "$USERREG"

  restore_target "$SYS/dxgi.dll" system32-dxgi.dll
  restore_target "$SYS/dxgi_d3dmetal_real.dll" real-dxgi.dll
  restore_target "$STEAM/pdh.dll" steam-pdh.dll
  restore_target "$COMPAT/telemetry-helper-portable" telemetry-helper-portable
  restore_target "$COMPAT/gpu-budget.txt" gpu-budget.txt
  restore_target "$STEAM/Steam D3DMetal PerfMon.exe" portable-bootstrap.exe
  restore_target "$WINDOWFIX" windowfix.exe
  restore_target "$HOOK" lifecycle-hook
  restore_target "$STATE/installed.txt" installed-marker
  restore_target "$PROGRAMS_STEAM" shortcut-user-programs
  restore_target "$STARTROOT_PERF" shortcut-perfmon
  restore_target "$USER_SUPPORT" shortcut-user-support
  restore_target "$COMMON_STEAM" shortcut-common-programs
  restore_target "$COMMON_SUPPORT" shortcut-common-support
  restore_target "$USER_DESKTOP" shortcut-user-desktop
  restore_target "$PUBLIC_DESKTOP" shortcut-public-desktop

  echo "ROLLBACK_RESULT=PASS"
  set -e
}

trap 'status=$?; if [[ $status -ne 0 ]]; then rollback; fi; exit $status' EXIT

# Keep a durable restore point the first time v1.3 successfully repairs a bottle.
RESTORE_BASE="$STATE/restore-baseline"
if [[ ! -d "$RESTORE_BASE" ]]; then
  mkdir -p "$RESTORE_BASE"
  cp -p "$TX/cxbottle.conf" "$RESTORE_BASE/cxbottle.conf"
  cp -p "$TX/user.reg" "$RESTORE_BASE/user.reg"
  cp -R "$TXFILES" "$RESTORE_BASE/files"
  cp "$TX"/*.present "$RESTORE_BASE/" 2>/dev/null || true
fi

# Remember whether Steam was already configured to auto-start.
STEAM_AUTOSTART=0
/usr/bin/awk '
  index($0, "[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Run]") == 1 {inside=1; next}
  inside && /^\[/ {inside=0}
  inside && /^"Steam"=/ {found=1}
  END {exit found ? 0 : 1}
' "$TX/user.reg" && STEAM_AUTOSTART=1 || true

say_progress 0.06 "Checking the bottle"

say_progress 0.14 "Setting D3DMetal"
tmp_conf="$STATE/cxbottle.conf.tmp"
/usr/bin/awk '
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

say_progress 0.22 "Measuring graphics memory"
budget="$("$RESOURCE_DIR/bin/gpu-budget-probe")"
[[ "$budget" =~ ^[0-9]+$ ]] || die "The Mac graphics-memory check returned an invalid value."
printf '%s\n' "$budget" > "$COMPAT/gpu-budget.txt"

say_progress 0.34 "Installing the Steam overlay fix"
actual_r6="$(/usr/bin/shasum -a 256 "$RESOURCE_DIR/bin/r6-dxgi.dll" | /usr/bin/awk '{print $1}')"
[[ "$actual_r6" == "$R6_SHA" ]] || die "The bundled overlay file failed its safety check."

current_sha="$(/usr/bin/shasum -a 256 "$SYS/dxgi.dll" | /usr/bin/awk '{print $1}')"

if [[ "$current_sha" == "$R6_SHA" ]]; then
  [[ -f "$SYS/dxgi_d3dmetal_real.dll" ]] || {
    # Repair a half-finished R6 state from an older installer using any known
    # preserved original before giving up.
    if [[ -f "$TXFILES/real-dxgi.dll" ]]; then
      cp -p "$TXFILES/real-dxgi.dll" "$SYS/dxgi_d3dmetal_real.dll"
    elif [[ -f "$STATE/restore-baseline/files/system32-dxgi.dll" ]] &&
         [[ "$(/usr/bin/shasum -a 256 "$STATE/restore-baseline/files/system32-dxgi.dll" | /usr/bin/awk '{print $1}')" != "$R6_SHA" ]]; then
      cp -p "$STATE/restore-baseline/files/system32-dxgi.dll" "$SYS/dxgi_d3dmetal_real.dll"
    elif [[ -f "$STATE/backup/system32-dxgi.dll" ]] &&
         [[ "$(/usr/bin/shasum -a 256 "$STATE/backup/system32-dxgi.dll" | /usr/bin/awk '{print $1}')" != "$R6_SHA" ]]; then
      cp -p "$STATE/backup/system32-dxgi.dll" "$SYS/dxgi_d3dmetal_real.dll"
    else
      die "The overlay bridge is present but its saved D3DMetal file is missing."
    fi
  }
else
  # Always preserve the exact DXGI already inside this bottle. This is what
  # keeps the patch tied to the user's own CrossOver/D3DMetal version.
  cp -p "$SYS/dxgi.dll" "$SYS/dxgi_d3dmetal_real.dll"
  cp -p "$RESOURCE_DIR/bin/r6-dxgi.dll" "$SYS/dxgi.dll"
fi

say_progress 0.48 "Installing performance monitor support"
cp -f "$RESOURCE_DIR/bin/pdh.dll" "$STEAM/pdh.dll"
cp -f "$RESOURCE_DIR/bin/telemetry-helper" "$COMPAT/telemetry-helper-portable"
chmod +x "$COMPAT/telemetry-helper-portable"
cp -f "$RESOURCE_DIR/bin/portable-bootstrap.exe" "$STEAM/Steam D3DMetal PerfMon.exe"
rm -f "$COMPAT/telemetry.bin" "$COMPAT/telemetry.bin.tmp" "$COMPAT/portable-launcher-error.txt"
: > "$COMPAT/pdhshim.log"
: > "$COMPAT/telemetry-helper.log"

say_progress 0.60 "Preparing automatic settings"
# Registry values are written directly to this bottle's user.reg only after
# every Wine helper has stopped. This avoids CrossOver wrapper/flush races.

say_progress 0.70 "Installing normal Mac window controls"
cp -f "$RESOURCE_DIR/bin/UniversalGameWindowFix.exe" "$WINDOWFIX"

say_progress 0.78 "Making copied bottles keep the fix"
cat > "$HOOK" <<'HOOKFILE'
#!/bin/sh
COMPAT="$WINEPREFIX/drive_c/Program Files (x86)/Steam/PerfMonCompat"
case "$1" in
  create|restore|upgrade-from|create-stub|update-stub)
    chmod +x "$COMPAT/telemetry-helper-portable" 2>/dev/null || true
    rm -f "$COMPAT/telemetry.bin" "$COMPAT/telemetry.bin.tmp" 2>/dev/null || true
    ;;
esac
exit 0
HOOKFILE
chmod +x "$HOOK"

say_progress 0.86 "Making the normal Steam button use the fix"
# This Windows helper creates the canonical Steam.lnk pointing at the bootstrap.
# It is critical because clicking a direct steam.exe shortcut would skip
# -no-dwrite and the performance helper.
run_wine 25 "$RESOURCE_DIR/bin/polish-sources.exe" ||
  die "CrossOver could not update the Steam shortcut."

# cxmenu only refreshes the Mac-side view of the already-correct .lnk. If an
# older CrossOver build does not provide it, reopening CrossOver will rescan.
if [[ -x "$CXROOT/bin/cxmenu" ]]; then
  run_timeout 20 "$CXROOT/bin/cxmenu" --bottle "$BOTTLE" --sync --mode install >/dev/null 2>&1 || true
fi

say_progress 0.92 "Saving the finished settings"
# Stop Wine first. From this point onward, user.reg is edited directly and no
# Wine process is started again during this transaction.
"$CXROOT/bin/wineserver" -k >/dev/null 2>&1 || true
sleep 2

regfile_set_value() {
  local section="$1"
  local name="$2"
  local line="$3"
  local tmp="$STATE/user.reg.tmp"

  REG_SECTION="$section" REG_NAME="$name" REG_LINE="$line" \
  /usr/bin/awk '
    BEGIN {
      section = ENVIRON["REG_SECTION"]
      name = ENVIRON["REG_NAME"]
      line = ENVIRON["REG_LINE"]
      in_target = 0
      found_section = 0
      wrote_value = 0
    }

    substr($0,1,1) == "[" {
      if (in_target && !wrote_value) {
        print line
        wrote_value = 1
      }

      if (index($0, section) == 1) {
        in_target = 1
        found_section = 1
        wrote_value = 0
      } else {
        in_target = 0
      }

      print
      next
    }

    in_target && index($0, "\"" name "\"=") == 1 {
      if (!wrote_value) {
        print line
        wrote_value = 1
      }
      next
    }

    { print }

    END {
      if (in_target && !wrote_value)
        print line

      if (!found_section) {
        print ""
        print section
        print line
      }
    }
  ' "$USERREG" > "$tmp"

  cat "$tmp" > "$USERREG"
  rm -f "$tmp"
}

regfile_delete_value() {
  local section="$1"
  local name="$2"
  local tmp="$STATE/user.reg.tmp"

  REG_SECTION="$section" REG_NAME="$name" \
  /usr/bin/awk '
    BEGIN {
      section = ENVIRON["REG_SECTION"]
      name = ENVIRON["REG_NAME"]
      in_target = 0
    }

    substr($0,1,1) == "[" {
      in_target = (index($0, section) == 1)
      print
      next
    }

    in_target && index($0, "\"" name "\"=") == 1 {
      next
    }

    { print }
  ' "$USERREG" > "$tmp"

  cat "$tmp" > "$USERREG"
  rm -f "$tmp"
}

# These are the complete universal registry settings for the patch.
regfile_set_value \
  '[Software\\Wine\\DllOverrides]' \
  dxgi \
  '"dxgi"="native,builtin"'

regfile_set_value \
  '[Software\\Wine\\AppDefaults\\gameoverlayui64.exe\\DllOverrides]' \
  pdh \
  '"pdh"="native,builtin"'

regfile_set_value \
  '[Software\\Microsoft\\Windows\\CurrentVersion\\Run]' \
  CrossOverUniversalGameWindowFix \
  '"CrossOverUniversalGameWindowFix"="C:\\windows\\UniversalGameWindowFix.exe"'

# Old development-only game rules are unnecessary once the bottle-wide value
# exists. Removing them keeps duplicates generic.
regfile_delete_value \
  '[Software\\Wine\\AppDefaults\\PEAK.exe\\DllOverrides]' \
  dxgi

regfile_delete_value \
  '[Software\\Wine\\AppDefaults\\Rhythm Doctor.exe\\DllOverrides]' \
  dxgi

# Preserve the user's existing Steam auto-start choice, but route it through
# the bootstrap so -no-dwrite, PerfMon, and the window helper are never skipped.
if [[ "$STEAM_AUTOSTART" == "1" ]]; then
  regfile_set_value \
    '[Software\\Microsoft\\Windows\\CurrentVersion\\Run]' \
    Steam \
    '"Steam"="\"C:\\Program Files (x86)\\Steam\\Steam D3DMetal PerfMon.exe\""'
fi

reg_file_has() {
  local section="$1"
  local exact_line="$2"

  # CrossOver user.reg section names contain literal doubled backslashes.
  # Passing them with awk -v interprets backslash escapes and changes the
  # string. ENVIRON preserves the registry text byte-for-byte.
  REG_VERIFY_SECTION="$section" REG_VERIFY_EXACT="$exact_line" \
  /usr/bin/awk '
    BEGIN {
      section = ENVIRON["REG_VERIFY_SECTION"]
      exact = ENVIRON["REG_VERIFY_EXACT"]
      inside = 0
      found = 0
    }

    index($0, section) == 1 {
      inside = 1
      next
    }

    inside && substr($0,1,1) == "[" {
      inside = 0
    }

    inside && $0 == exact {
      found = 1
    }

    END {
      exit found ? 0 : 1
    }
  ' "$USERREG"
}

dump_reg_section() {
  local section="$1"

  REG_VERIFY_SECTION="$section" \
  /usr/bin/awk '
    BEGIN {
      section = ENVIRON["REG_VERIFY_SECTION"]
      inside = 0
    }

    index($0, section) == 1 {
      inside = 1
    }

    inside {
      if (substr($0,1,1) == "[" && index($0, section) != 1)
        exit
      print
    }
  ' "$USERREG"
}

say_progress 0.96 "Checking everything"

[[ "$(/usr/bin/shasum -a 256 "$SYS/dxgi.dll" | /usr/bin/awk '{print $1}')" == "$R6_SHA" ]] || die "The Steam overlay bridge did not stay installed."
[[ -f "$SYS/dxgi_d3dmetal_real.dll" ]] || die "The saved D3DMetal file is missing."
[[ -f "$STEAM/pdh.dll" ]] || die "The performance-monitor file is missing."
[[ -x "$COMPAT/telemetry-helper-portable" ]] || die "The performance helper is not ready."
[[ -s "$COMPAT/gpu-budget.txt" ]] || die "The GPU memory measurement is missing."
[[ -f "$STEAM/Steam D3DMetal PerfMon.exe" ]] || die "The fixed Steam launcher is missing."
[[ -f "$WINDOWFIX" ]] || die "The window helper is missing."
[[ -x "$HOOK" ]] || die "The copy-safe helper is missing."
[[ -f "$PROGRAMS_STEAM" ]] || die "The fixed Steam shortcut was not created."

if ! reg_file_has '[Software\\Wine\\DllOverrides]' '"dxgi"="native,builtin"'; then
  echo "Registry section seen on disk:"
  dump_reg_section '[Software\\Wine\\DllOverrides]' || true
  die "The bottle-wide Steam game setting was not saved."
fi

if ! reg_file_has '[Software\\Wine\\AppDefaults\\gameoverlayui64.exe\\DllOverrides]' '"pdh"="native,builtin"'; then
  echo "Registry section seen on disk:"
  dump_reg_section '[Software\\Wine\\AppDefaults\\gameoverlayui64.exe\\DllOverrides]' || true
  die "The performance-monitor setting was not saved."
fi

if ! reg_file_has '[Software\\Microsoft\\Windows\\CurrentVersion\\Run]' '"CrossOverUniversalGameWindowFix"="C:\\windows\\UniversalGameWindowFix.exe"'; then
  echo "Registry section seen on disk:"
  dump_reg_section '[Software\\Microsoft\\Windows\\CurrentVersion\\Run]' || true
  die "The window-helper setting was not saved."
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
gpu_budget_bytes=$budget
global_dxgi=native,builtin
steam_no_dwrite=bootstrap
window_fix=bootstrap_and_run_key
transaction=$TX
EOF2

echo "PUBLIC-$VERSION" > "$COMPAT/install-version.txt"

ROLLBACK_ARMED=0
trap - EXIT

say_progress 1.0 "Steam is fixed"
echo
echo "SETUP_RESULT=PASS"
echo "OVERLAY=READY"
echo "PERFORMANCE_MONITOR=READY"
echo "GAME_WINDOWS=READY"
echo "DUPLICATE_SAFE=READY"
echo "BOTTLE=$BOTTLE"
echo "GPU_BUDGET_BYTES=$budget"
echo "NEXT=Open Steam normally from CrossOver."
