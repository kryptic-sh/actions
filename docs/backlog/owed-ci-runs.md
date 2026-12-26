# Main branches whose last CI run is still owed

2026-12-26

Work on the repositories was paused with these `main` runs cancelled, most of
them for want of a macOS runner; the commits behind them are docs, or were green
on their branch. Re-run CI for the tip of `main` and fix what is red:

- buffr, dsplr, gatr, gpur, heapr, hjkl (`CI` and `Nix`), hodl, inbx, krypt,
  sqeel, tikr.

A job that waited too long for a runner ends as `cancelled`, not as a failure.
