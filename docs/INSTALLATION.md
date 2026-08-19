# Installation Notes

This project is Steam-only. No game is part of the base.

## Starting point

- CrossOver Preview installed
- a fresh Steam bottle
- Steam installed in that bottle

## Stage 1: PerfMonCompat R1.7.1

Install the compatibility layer and verify the telemetry helper and GPU budget are valid.

## Stage 2: Portable Lock R1

Install the bottle-local bootstrap and portable helper alias.

After this stage, Steam should be started by the bottle-local bootstrap instead of the old external launcher.

## Stage 3: Portable Polish R3

Clean the shortcut sources and use CrossOver's **Clear and Rebuild Programs** command.

The finished bottle view should contain a normal **Steam** launcher and no visible PerfMon helper launcher or Steam Support Center clutter.

## Final check

Launch Steam from CrossOver. Install any test game through Steam if you need to validate the in-game performance overlay. No game is bundled with this base.
