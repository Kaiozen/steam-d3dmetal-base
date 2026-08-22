# Technical layout

## Compatibility gate

The patch has two support levels.

### Verified

CrossOver Preview `20260717`, build `27.0.0.40734`, Wine `11.12` is the exact build used to prove the current stack.

### Compatible by safety test

The installer also accepts:

- normal CrossOver `26.3.0` or newer
- CrossOver Preview dated `20260717` or newer

Only if the installation contains the D3DMetal framework and the x86-64 D3DMetal Wine `dxgi.dll` used by this patch.

The setup script then checks that the target bottle has a 64-bit DXGI file, sets D3DMetal, reads the adapter identity before patching, installs the patch, and reads the adapter identity again. A mismatch triggers automatic rollback.

This is intentionally different from claiming that every future CrossOver version is already verified. A future layout or runtime change fails closed and can be reported with the built-in Help Report tool.

## R6

The release uses the frozen R6 `system32\\dxgi.dll` with SHA-256:

`909cdb681583542e4def4f6650fa3af6ff0ce079045e967faab2ad712995eaf9`

On a clean target bottle, the existing D3DMetal-facing `system32\\dxgi.dll` is preserved as `dxgi_d3dmetal_real.dll`. R6 delegates to that file instead of replacing CrossOver's rendering runtime.

The installer sets the bottle-wide Wine DLL override:

`HKCU\\Software\\Wine\\DllOverrides` → `dxgi=native,builtin`

This is not scoped to one game executable. New games in the same Steam bottle inherit the rule.

## Steam overlay text

The bottle-local bootstrap launches Valve's real `steam.exe` with `-no-dwrite`. The flag applies to Steam, not to the games.

## PerfMonCompat

The Windows `pdh.dll` shim is scoped only to `gameoverlayui64.exe` with:

`pdh=native,builtin`

The native telemetry helper reads CPU/RAM and direct IOKit AGX GPU telemetry. A Metal probe records `recommendedMaxWorkingSetSize` during installation. A DXGI probe records the target bottle's adapter LUID. Both values are stored under `Steam\\PerfMonCompat` for the PDH shim.

## Portable launch

`Steam D3DMetal PerfMon.exe` contains Windows paths only. At runtime it asks Wine to resolve the current bottle's Unix path, starts `telemetry-helper-portable`, waits for a fresh PMON v4 snapshot, and starts `steam.exe -no-dwrite`.

The bottle hook under `scripts.d` restores the native helper executable bit and removes stale copied telemetry after bottle create/restore/upgrade operations.

## macOS window helper

`UniversalGameWindowFix.exe` watches ordinary visible top-level Windows game windows. When a titled window is non-resizable it adds `WS_THICKFRAME | WS_MAXIMIZEBOX` and sends `SWP_FRAMECHANGED`, which lets Wine's macOS driver expose normal resizable / green-button behavior. Borderless/full-screen windows, dialogs, tiny helper windows, and Steam service/overlay processes are skipped.

## Shortcut polish

The shortcut cleaner removes duplicate Steam and support-center sources that CrossOver can discover from several Windows known-folder roots. It creates one canonical `Steam.lnk` whose executable is the bottle-local bootstrap while the icon still comes from Valve's real `steam.exe`.

## Help Report

`Scripts/gather-report.sh` creates a small ZIP containing:

- macOS version and machine architecture
- CrossOver name, version, and build
- D3DMetal file presence and hashes
- selected bottle name
- DXGI file types and hashes
- only the patch-related bottle settings and registry values
- patch helper presence

It intentionally does not read Steam login files, Steam userdata, Steam browser cache, screenshots, or game files. The home directory path is redacted.
