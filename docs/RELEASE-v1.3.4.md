# Steam D3DMetal Setup v1.3.4

First public GUI release.

## What you need

- Apple Silicon Mac
- CrossOver Preview or CrossOver
- A Windows 11 bottle
- D3DMetal selected for that bottle
- Steam already installed and fully updated in the bottle

That is all the end user needs. The release app includes the patch files and helpers itself.

## One-button patch

Open **Steam D3DMetal Setup.app**, choose the Steam bottle, and click **Fix Steam**.

The app automatically:

- keeps games on D3DMetal
- installs the R6 DXGI bridge
- makes the DXGI rule bottle-wide for Steam games
- fixes the Steam Shift+Tab overlay path
- fixes friends, chat, and game invites through the overlay
- starts Steam with `-no-dwrite` so overlay/performance text is readable
- installs CPU, GPU, GPU-memory, and RAM performance-monitor support
- measures the Mac GPU memory budget
- installs the normal macOS window/green-button helper for ordinary windowed games
- makes the normal Steam launcher use the fixed bootstrap
- makes copied CrossOver bottles keep the patch
- backs up every changed file/settings before patching
- rolls back the current attempt if a required step fails
- can make a small Help Report for future CrossOver compatibility problems

## v1.3.4 repair

v1.3.4 fixes the final CrossOver `user.reg` verifier. CrossOver registry section names contain literal doubled backslashes. The previous verifier interpreted those backslashes through `awk -v`, which could falsely report failure at the final verification step and roll back an otherwise-correct patch.

v1.3.4 preserves and compares registry strings byte-for-byte and includes a regression test for CrossOver's real registry format.

## Tested configuration

Fully tested on CrossOver Preview `20260717`, build `27.0.0.40734`, Wine `11.12`, Apple Silicon, D3DMetal.

Newer official CrossOver Preview and normal CrossOver builds are checked for the required D3DMetal runtime. If a future build changes something important, use **Make a Help Report** in the app.

## macOS security

If the repository has Apple Developer ID and notarization secrets configured, the release build is signed/notarized automatically. Otherwise the first public build is ad-hoc signed and macOS may require **right-click → Open** the first time.
