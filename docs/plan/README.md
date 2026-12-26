# Plans

`kryptic-sh/actions` holds the shared composite GitHub Actions of the
`kryptic-sh` org's repositories. One line per phase in build order, linking to
its phase file, with its status. Open decisions and deferred work live in the
[backlog](../backlog/README.md).

- `crates-publish` and `github-release`, with CI self-tests — done (v0.1.0)
- `alpine-apk` — done (v0.2.0)
- `aur-bin`, `brew-tap`, `scoop-bucket` — done (v0.6.0)
- [`release-verify`](release-verify.md) — planned
- Shared check actions — done (`cargo-deny`, `cargo-audit` and `machete` in
  v0.3.0; `rust-setup`, `miri` and `ci-verdict` in v0.5.0)
- Migrating the org's repos — done: every repository in its waves runs the
  shared actions on its default branch; the releases still to prove are in the
  backlog
- [Refactor: file sizes, seams, names and shell idiom](refactor.md) — planned
