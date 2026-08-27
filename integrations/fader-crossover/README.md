# Fader CrossOver

CrossOver-aware compatibility build of the MIT-licensed
[pantafive/fader](https://github.com/pantafive/fader).

It is global. No per-bottle audio patch is required.

When a Core Audio process belongs to a CrossOver Wine process, the monitor reads
`CX_BOTTLE` / `WINEPREFIX` and the Windows command line. Fader then gets a
stable synthetic app identity such as:

- `P5X · Persona 5x`
- `Rhythm Doctor · Steam Games`
- `Steam · Steam Games`

If Wine does not expose a useful `.exe` for that process, the entry falls back
to `CrossOver · <Bottle>` so that bottle still gets its own slider.

The stock Fader app is not modified. This compatibility build is deliberately
not App Sandbox constrained because it needs to inspect Wine process arguments.
