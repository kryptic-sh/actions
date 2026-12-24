# Main branches whose last CI run is still owed

2026-12-24

Work on the repositories was paused with these `main` runs cancelled or not
finished, most of them for want of a macOS runner; the commits behind them are
docs, or were green on their branch. Re-run CI for the tip of `main` and fix
what is red:

- actions, buffr, crcbl, dsplr, gatr, gpur, heapr, hjkl (`CI` and `Nix`), hodl,
  inbx, krypt, sqeel, tikr, tmxr.
- ttyr: once its run for `chore: bump version` is green, tag `v0.3.2`.

A job that waited too long for a runner ends as `cancelled`, not as a failure.
