# 05 — shared check actions

Taken from infr's and crcbl's cron, the most hardened copies in the survey.

- `rust-setup`: checkout-independent toolchain install plus cache. Follows
  `rust-toolchain.toml` when the repo has one and no `toolchain` input is given;
  five repos today override their pin by passing `toolchain: stable`.
- `cargo-deny`, `cargo-audit`, `machete`: shipped in v0.3.0. Each installs a
  pinned tool version (no `@main`) and runs it with the repo's own config.
- `miri`: nightly with miri, flags and test filter as inputs.
- `ci-verdict`: the `toJSON(needs)` check behind `CI result` and
  `tag-release status`, failing on any needed job that failed or was cancelled,
  with an input for jobs allowed to be skipped.

fmt, clippy and the test runs stay in each repo: their flags differ and the
steps are a line each.

`rust-setup`, `miri` and `ci-verdict` are built, self-tested in CI and awaiting
the v0.5.0 tag.

Done when each has a self-test that is shown to go red (a fixture with an
advisory, an unused dependency, a miri UB case, a failed `needs` entry), and
each is tagged with infr told.
