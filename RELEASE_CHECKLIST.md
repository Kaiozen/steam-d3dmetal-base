# Release checklist

A public tag should not be made until these checks pass.

## Build

- GitHub Actions source validation passes.
- R6 resource hash is `909cdb681583542e4def4f6650fa3af6ff0ce079045e967faab2ad712995eaf9`.
- Windows helper build passes.
- Apple Silicon native helper build passes.
- SwiftUI app builds for macOS 13+.
- Public build is Developer ID signed and notarized.

## Verified Preview build

- CrossOver Preview `20260717` / `27.0.0.40734` is shown as **Tested**.
- With no Steam bottle, **Install Steam** downloads from Valve and opens the installer in CrossOver.
- After Steam setup, the new bottle appears without restarting the setup app.
- One click on **Fix Steam** finishes successfully.
- CrossOver shows one normal Steam launcher.
- Steam launches through `Steam D3DMetal PerfMon.exe` and runs as `steam.exe -no-dwrite`.

## Current stable CrossOver

- CrossOver `26.3.0` is accepted only when its D3DMetal framework and x86-64 D3DMetal DXGI are present.
- The pre-patch DXGI adapter test succeeds.
- The post-patch DXGI adapter test returns the same LUID.
- A failed post-patch test triggers rollback.

## Newer Preview / future stable behavior

- A newer build with the expected D3DMetal x86-64 layout can reach the safety test.
- A build without D3DMetal is blocked before the patch starts.
- A build with a changed or incompatible DXGI path fails closed.
- **Make a Help Report** creates a ZIP and opens Finder plus the GitHub issue page.
- The report contains no Steam login files, Steam userdata, browser cache, screenshots, or game files.

## Runtime

Test at least two unrelated 64-bit Steam games.

- Game launches on D3DMetal.
- Shift+Tab opens Steam Overlay.
- Friends / chat opens.
- An invite can be sent in a game that supports Steam invites.
- Performance Full Details text is readable.
- CPU, GPU, GPU memory, and RAM update.
- GPU total matches the target Mac's Metal working-set budget.
- No per-game `dxgi=native,builtin` key is required.
- A normal windowed game receives macOS resize / green-button behavior.
- Borderless/full-screen mode is not forced resizable by the window helper.

## Duplicate

- Quit the bottle.
- CrossOver `Bottle > Duplicate Bottle`.
- Open Steam in the duplicate.
- Bootstrap resolves the duplicate's own helper path.
- Fresh telemetry is created in the duplicate.
- `steam.exe -no-dwrite` is still used.
- A newly installed game inherits the bottle-wide DXGI route without an app-specific registry entry.

## Restore

- **Restore Old Settings** restores original DXGI and bottle settings.
- Pre-existing `pdh.dll` is restored if there was one.
- Pre-existing registry values are restored instead of blindly deleted.
- Steam remains installed and its launcher points back to Valve `steam.exe`.


## v1.3 transaction safety

- [ ] Click Fix Steam on a clean Steam bottle and reach the explicit **Steam is fixed** screen.
- [ ] Confirm `OVERLAY=READY`, `PERFORMANCE_MONITOR=READY`, `GAME_WINDOWS=READY`, and `DUPLICATE_SAFE=READY` in the installer log.
- [ ] Confirm the Steam shortcut targets `Steam D3DMetal PerfMon.exe`.
- [ ] Confirm the bootstrap starts `telemetry-helper-portable`, `UniversalGameWindowFix.exe`, and `steam.exe -no-dwrite`.
- [ ] Force one required Wine command to fail and verify only that click's changes are rolled back from the fresh transaction snapshot.
- [ ] Confirm Help Report includes `last_stage` and the tail of `last-install.log`.
- [ ] Confirm renamed/custom CrossOver apps are not selected automatically.
