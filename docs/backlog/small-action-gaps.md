# Small gaps in `github-release`, `rust-setup` and the self-tests

2026-12-13

- **`github-release` skips the tag-matches-`GITHUB_SHA` check in a dry run**,
  since the self-test runs on a branch with no `v1.0.0` tag. Only a real run is
  guarded; decide whether a dry run should warn instead.
- **`rust-setup` fails on a toolchain file naming a linked toolchain**
  (`rustup toolchain link`), as the README says: the named install cannot
  install it. Telling the two apart needs a rustup command read from its docs.
  Not tried; no repository of ours links toolchains.
- **The `aur-bin`, `brew-tap` and `scoop-bucket` self-tests fail on a fork:**
  their urls come from `GITHUB_REPOSITORY`, and the fixtures name
  `kryptic-sh/actions`.
