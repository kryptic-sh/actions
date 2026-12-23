# Paths that no test or run has covered

2026-12-13

- **`crates-publish`'s resolver-lag and server-error retries** are checked
  against shimmed cargo output only; the patterns come from lyr's and crcbl's
  old scripts and cargo's message shape. The newest releases' logs show neither
  (the `429` retry did run, in hjkl v0.48.0).
- **Whether index.crates.io honours `Cache-Control: no-cache`** is not checked.
- **A dry run's dependent of an already-published crate:** the fixture's crates
  are not on crates.io, so `tests/crates-publish.sh` covers a published leaf
  only, and the dependent case rests on cargo resolving it from crates.io.
- **The "dry run never publishes" assertion** on `publish-calls` has not been
  seen to fire: a real `cargo publish` in the dry run fails that test earlier,
  in the shim's argument handling.
- **`rust-setup` on macOS**, where callers use it: the self-test runs the
  toolchain file on Linux and Windows only.
- **`rust-setup`'s bare `rustup toolchain install` with a legacy one-line
  `rust-toolchain` file:** `tests/rust-actions.sh` covers which file is chosen,
  not the install.
- **`miri`'s `CARGO_BUILD_WARNINGS=warn` for the sysroot build** rests on
  crcbl's workflow; no run without it has shown the failure. A `--doc` line in
  `tests` is not exercised by a fixture either.
