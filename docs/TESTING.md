# Test Plan

## Clean install

1. Start from a fresh CrossOver Preview installation.
2. Create/install a fresh Steam bottle.
3. Apply PerfMonCompat R1.7.1.
4. Apply Portable Lock R1.
5. Apply Portable Polish R3.
6. Clear and rebuild programs in CrossOver.
7. Confirm the bottle shows a normal Steam launcher.
8. Launch Steam.
9. Confirm Steam was started with `-no-dwrite`.
10. Install a test game through Steam if needed and verify the Steam overlay text plus CPU / GPU / RAM counters.

## Duplicate test

1. Duplicate the finished Steam bottle.
2. Launch Steam from the duplicate without reinstalling the portable layer.
3. Confirm the helper starts from the duplicate's own bottle path.
4. Confirm the overlay still works.

## Steam-only export check

Before publishing a bottle archive, confirm:

- no games are installed in the bottle
- no game shortcuts remain
- Steam is logged out
- saved login/session data is not intentionally being distributed
- the bottle still launches correctly after the cleanup
