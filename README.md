# Steam D3DMetal Setup

A native macOS app that fixes a Steam bottle in CrossOver with D3DMetal.

The normal path is three steps:

1. Open **Steam D3DMetal Setup**.
2. Pick the Steam bottle.
3. Click **Fix Steam**.

The app checks CrossOver first, saves a backup, and installs the complete bottle-local fix. It no longer runs an external Wine/DXGI probe during setup, so the patch cannot sit forever at an adapter-reading step.

## Requirements

For the normal user, setup is deliberately small:

- **Apple Silicon Mac**
- **CrossOver Preview or CrossOver**
- **Windows 11 bottle**
- **D3DMetal enabled for that bottle**
- **Steam installed and fully updated inside the bottle**

Then open **Steam D3DMetal Setup**, pick that bottle, and click **Fix Steam**.

The release app already contains the R6 bridge, PerfMon files, native telemetry helper, GPU-budget probe, Steam bootstrap, shortcut helper, and macOS window helper. Release users do **not** need Terminal, Homebrew, Python, Xcode, MinGW, manual DLL copying, or a separate patch for each game.

## What it fixes

**Fix Steam installs the whole compatibility stack in one pass.** There is no separate R6 step, PerfMon step, `-no-dwrite` step, registry step, or window-fix step for the user.


- Steam Shift+Tab overlay can use the frozen R6 D3DMetal bridge.
- Friends, chat, and game invites use the same Steam overlay path.
- Steam performance text is readable.
- Steam's Full Details view can show CPU, GPU, GPU memory, and RAM data.
- GPU memory is measured from the Mac's own Metal working-set budget.
- The DXGI rule is bottle-wide, so new games installed in the same Steam bottle inherit it automatically.
- The Steam launcher is bottle-local, so a copied bottle does not depend on the old bottle name or Mac username. The same launcher also starts the macOS window helper every time Steam starts.
- Windowed games can get normal macOS resize and green-button behavior when the game allows it.
- CrossOver is cleaned down to one normal Steam launcher.
- Original files and settings are backed up before the patch changes them.

The patch does **not** replace Wine, replace D3DMetal, install another graphics backend, or modify Valve's Steam DLLs.

## CrossOver support

### Fully tested

- CrossOver Preview `20260717`
- build `27.0.0.40734`
- Wine `11.12`
- Apple Silicon
- D3DMetal

### Current normal CrossOver

The current stable Mac release on August 22, 2026 is CrossOver `26.3.0`. The app accepts CrossOver 26.3.0 and newer when the required x86-64 D3DMetal files are present. Unknown future builds are treated as compatible-but-unverified and the Help Report records their exact runtime details.

CodeWeavers changelog: https://www.codeweavers.com/crossover/changelog

### Newer CrossOver Preview builds

Preview builds dated `20260717` or newer can be checked automatically. The app does not trust a version number by itself. It requires:

- the official app name `CrossOver Preview.app`
- D3DMetal framework present
- x86-64 D3DMetal `dxgi.dll` present
- a 64-bit Steam bottle DXGI

Custom or renamed CrossOver copies are never picked automatically. That prevents a modified game-specific CrossOver copy from being mistaken for the tested Preview runtime.

The performance monitor no longer needs an installer-time `adapter-luid.txt`. The PDH shim starts with the known D3DMetal instance identifier and then learns the actual LUID from the exact DXGI adapter Steam enumerates inside the overlay process.

Some ARM64 CrossOver Preview builds released after July 2026 do not contain D3DMetal. Those builds are blocked by design. When CodeWeavers adds the required D3DMetal path, the same compatibility checks can allow it without hard-coding a new build number.

## If a future CrossOver update breaks the patch

Click **Make a Help Report**.

The app makes a small ZIP on the Desktop, opens Finder, and opens a GitHub issue page. Drag the ZIP into the issue and click **Submit new issue**.

The report collects only patch and compatibility information. It does not collect:

- Steam login files
- Steam userdata
- Steam browser cache
- screenshots
- game files

Support issues go here:
https://github.com/Kaiozen/steam-d3dmetal-base/issues

## No Steam bottle yet?

Click **Install Steam**. The app downloads the official Windows Steam installer from Valve and opens it with the official CrossOver app. Steam's own installer and account sign-in still belong to Valve; once Steam exists in the bottle, **Fix Steam** performs the overlay, performance-monitor, launcher, D3DMetal, duplication, and macOS-window fixes automatically.

Steam itself is not included in this repository.

## What gets changed

The main graphics path becomes:

```text
Steam / game
    ↓
bottle-wide dxgi = native,builtin
    ↓
R6 system32 dxgi.dll
    ↓
dxgi_d3dmetal_real.dll
    ↓
CrossOver D3DMetal
    ↓
Metal
```

Steam starts through the bottle-local helper:

```text
Steam icon
    ↓
Steam D3DMetal PerfMon.exe
    ├─ telemetry-helper-portable
    ├─ UniversalGameWindowFix.exe
    └─ steam.exe -no-dwrite
```

The frozen R6 binary must have SHA-256:

```text
909cdb681583542e4def4f6650fa3af6ff0ce079045e967faab2ad712995eaf9
```

## Safety

Every time **Fix Steam** is clicked, the app first stops that bottle and makes a fresh transaction snapshot of every file, shortcut, registry file, and bottle setting it will touch. If any required step fails, only the changes from that click are removed.

After the first successful v1.3.4 install, a durable restore point is also kept under:

```text
<Bottle>/.KaiozenSteamD3DMetal/restore-baseline
```

Every CrossOver/Wine command has a hard timeout, so the GUI cannot wait forever on a helper process.

Advanced also has **Restore Old Settings** for a manual restore later.

## For people who do not want technical setup

Release users do not need Homebrew, MinGW, Python, Xcode, or Terminal. GitHub Actions builds the helper files and packs them inside the app.

## Building and releases

The repository includes:

- native SwiftUI setup app
- frozen R6 source and binary
- PerfMon PDH shim
- IOKit telemetry helper
- Metal GPU-budget probe
- bottle-local Steam bootstrap
- shortcut cleaner
- universal macOS window helper
- safe patch / rollback scripts
- help-report generator
- GitHub compatibility-report template
- GitHub Actions release workflow

Tagged public releases are set up to require Developer ID signing and Apple notarization credentials. See [`docs/RELEASING.md`](docs/RELEASING.md).

## Design

The app uses native SwiftUI controls, system text, one main action at a time, short plain-language instructions, progressive disclosure for technical details, VoiceOver labels, keyboard default actions, system light/dark appearance, and Reduce Motion support.

The design follows established Apple accessibility and human-interface guidance. The project does not claim that it ran its own human-subject usability study. See [`docs/DESIGN.md`](docs/DESIGN.md).

## License

Kaiozen code is MIT licensed. CrossOver, D3DMetal, and Steam are separate products and are not redistributed by this project. See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
