#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BOTTLES="$HOME/Library/Application Support/CrossOver/Bottles"
map=()
while IFS= read -r -d '' p; do
  name="${p#$BOTTLES/}"; name="${name%%/*}"
  found=0
  for existing in "${map[@]:-}"; do [[ "$existing" == "$name" ]] && found=1; done
  [[ "$found" == 1 ]] || map+=("$name")
done < <(find "$BOTTLES" -path '*/drive_c/Program Files (x86)/Steam/steam.exe' -print0 2>/dev/null)

if [[ ${#map[@]} -eq 0 ]]; then
  echo "No Steam bottle found."
  echo "Open the Swift app and choose Install Steam, or install Steam in CrossOver first."
  exit 1
fi

echo "Steam bottles:"
for i in "${!map[@]}"; do printf '  %d) %s\n' "$((i+1))" "${map[$i]}"; done
read -r -p "Choose bottle [1]: " n
n="${n:-1}"
[[ "$n" =~ ^[0-9]+$ && "$n" -ge 1 && "$n" -le ${#map[@]} ]] || { echo "Invalid choice"; exit 2; }
BOTTLE="${map[$((n-1))]}"
KAIOZEN_RESOURCE_DIR="$HERE/Resources" "$HERE/Scripts/setup-bottle.sh" "$BOTTLE"
