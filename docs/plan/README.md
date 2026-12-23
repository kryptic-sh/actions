# Plans

`kryptic-sh/actions` holds the shared composite GitHub Actions of the
`kryptic-sh` org's repositories. One line per phase in build order, linking to
its phase file, with its status. Open decisions and deferred work live in the
[backlog](../backlog/README.md).

- 01 — `crates-publish` and `github-release`, with CI self-tests — done (v0.1.0)
- 02 — `alpine-apk` — done (v0.2.0)
- 03 — `aur-bin`, `brew-tap`, `scoop-bucket` — done (v0.6.0)
- [04 — `release-verify`](04-release-verify.md) — planned
- 05 — shared check actions — done (`cargo-deny`, `cargo-audit` and `machete` in
  v0.3.0; `rust-setup`, `miri` and `ci-verdict` in v0.5.0)
- 06 — migrating the org's repos — done: every repository in its waves runs the
  shared actions on its default branch; the releases still to prove are in the
  backlog
- [07 — refactor: file sizes, seams, names and shell idiom](07-refactor.md) —
  planned
