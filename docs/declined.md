# Declined

Ideas that were considered and left out, with the reason, so they are not
proposed again without new evidence.

## Packaging actions

- **No git identity input or per-repository comments in `aur-bin`.** Every
  surveyed repository commits as `ci@kryptic.sh`, so `push.sh` fixes it. The
  generated PKGBUILD drops the repositories' explanatory comments
  (`options=(!strip !debug)` and the like belong to templates) and does not
  append `(binary release)` to the description: callers pass the full text.
- **No generated-mode inputs for one repository's needs.** grft's `install=`
  script and buffr's `/opt` layout in the AUR package, grft's Alpine
  post-install script, gatr's and hudr's extra `test` assertions and grft's
  `caveats` block in the formula: these use `template` (and `files`). No
  surveyed formula needs `depends_on` beyond `:macos`.

## Check and setup actions

- **The check actions fix their command and take no extra arguments.**
  `cargo-deny` checks everything with `--all-features`, as every surveyed CI job
  did and as `EmbarkStudios/cargo-deny-action` defaults to; ignores for
  `cargo audit` live in the repository's config. Add an input only when a
  repository needs it.
- **`rust-setup` does not parse the channel out of the toolchain file.** A shell
  classifier of moving and pinned channels missed single quotes and
  `1.85-<host>`. The action asks rustup instead (see
  [README](../README.md#rust-setup)), at the cost of one more rustup call for an
  exact version, expected to be cheap and not timed.
- **`miri` keeps the `rustup override` that `setup-rust-toolchain` sets.**
  Without it (`override: 'false'`), the install action's later steps and
  `rust-cache` run `rustc` in a directory whose `rust-toolchain.toml` pins a
  channel, and rustup downloads that toolchain to answer (seen with rustup
  1.29.3). Revisit if upstream gains a way to skip those steps.
- **`miri`'s `tests` lines have no quoting**, so a test filter holding a space
  cannot be passed. No surveyed workflow needs one.

## Publishing and CI

- **`crates-publish` asks the index twice for an unpublished crate** (for its
  version, then for whether the crate exists), because `published_cksum` runs in
  a subshell and cannot hand back the status. One request per unpublished crate
  is not worth a restructure.
- **This repository's `ci-result` keeps its inline `jq`** rather than
  `uses: ./ci-verdict`. It is the gate the `ci-verdict` self-test reports to, so
  a verdict action that wrongly passed everything would pass over its own
  failing test: the gate must not run the code under test.
- **Moving the publish secrets into each repository's `release` environment**,
  2026-12-26, by the owner for every repository. `CARGO_REGISTRY_TOKEN`,
  `AUR_SSH_KEY`, `BREW_SSH_KEY` and `SCOOP_SSH_KEY` stay organisation secrets,
  so that each is rotated in one place. The accepted cost: every job of a
  repository can read them, not only those that name the environment, whose `v*`
  tag policy still gates the publish jobs.
