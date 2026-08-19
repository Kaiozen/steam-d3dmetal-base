# Steam D3DMetal Base for CrossOver Preview

This project packages the Steam-only CrossOver setup I use on Apple Silicon.
There are no games in the base bottle. Install whatever game you want after the Steam base is working.

The goal is simple: start with CrossOver Preview, end with a clean Steam bottle that keeps the fixes and performance-monitor compatibility inside the bottle so the setup can be duplicated safely.

## What the finished bottle contains

- Steam
- D3DMetal
- the R6 DXGI compatibility layer
- Steam overlay text rendering fix (`-no-dwrite`)
- PerfMonCompat R1.7.1
- bottle-local telemetry helper
- portable Steam bootstrap
- clean Steam launcher in CrossOver

It does **not** include any game.

## Why this exists

Steam itself runs under CrossOver, but a few pieces of the Windows Steam experience are rough around the edges on this setup. This project keeps the working fixes together so the result behaves like a reusable Steam base instead of a pile of one-off Terminal commands.

## Current install pipeline

The known-good setup is built in three stages:

1. **PerfMonCompat R1.7.1** adds the app-local PDH compatibility shim and Apple GPU telemetry used by Steam's performance monitor.
2. **Portable Lock R1** moves startup into the bottle so the bottle no longer depends on an external launcher app or a hard-coded bottle path.
3. **Portable Polish R3** cleans the actual Windows shortcut sources so CrossOver presents one normal Steam launcher.

The known-good payloads are in [`payload/`](payload/).

## Finished user experience

The bottle should show one normal **Steam** launcher.

Clicking it starts the bottle-local bootstrap, which starts the telemetry helper and launches Steam with the required `-no-dwrite` flag. The user does not need Terminal for normal use after installation.

## Games

This repository intentionally does not ship a game.

Once Steam is working, install games through Steam normally. Game-specific fixes should live in separate bottles or be layered on top of a duplicate of this Steam base.

## Launcher UI

`launcher-ui/` contains a SwiftUI macOS front-end scaffold for turning the install flow into a guided app.

The design uses native macOS controls, sidebar navigation, switches, progress states, and restrained animation. It also includes a placeholder hero-image slot. No copyrighted Zenless Zone Zero artwork is bundled in the repository.

## Testing before a public release

Do not call a build public-ready until it passes all of these:

- fresh CrossOver Preview install
- fresh Steam bottle
- all three setup stages complete without manual file edits
- Steam opens from the normal CrossOver launcher
- Steam starts with `-no-dwrite`
- overlay text is readable
- CPU / GPU / RAM performance-monitor values appear in a game that exposes the Steam overlay
- the bottle can be duplicated and the duplicate still works
- the bottle contains no game files before export

See [`docs/TESTING.md`](docs/TESTING.md) for the checklist.

## Exporting the working bottle

CrossOver can export a bottle as a `.cxarchive` from the **Bottle** menu. That is useful for your own backup or moving the bottle to another Mac.

For a public release, be careful with a bottle archive because a bottle can contain application data and saved user data. Log out of Steam and inspect the bottle before sharing an archive.

## Repo layout

- `payload/` known-good installer stages
- `launcher-ui/` SwiftUI launcher source
- `docs/` installation and test notes
- `scripts/` helper wrappers

## Status

The Steam-only bottle setup is proven on the original machine. The public installer still needs a clean-machine test before I would call it foolproof for strangers.
