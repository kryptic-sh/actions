# buffr publishes its release, cask and manifest itself

2026-12-14

buffr's `ci.yml` uses `aur-bin` for the AUR, but creates its GitHub release with
`softprops/action-gh-release` and pushes its Homebrew cask and Scoop manifest
with its own steps.

- **GitHub release:** `softprops/action-gh-release` with generated notes, not
  `github-release`, whose body is the changelog's section for the tag.
- **Cask:** buffr pushes `Casks/buffr.rb`, built from a dmg. A cask has none of
  a formula's structure that `brew-tap` checks (`class`, `url` followed by
  `sha256`), so it needs its own action or a `cask` mode.
- **Scoop:** its zips are `buffr-<version>-x64.zip` and `-arm64.zip` (no `v`, no
  target triple) with `{SHA256_X64}` and `{SHA256_ARM64}` in its template, while
  `scoop-bucket`'s `asset` knows `{NAME}`, `{VERSION}` and `{TARGET}`. Either
  rename the assets, or add an `{ARCH}` token to `asset` and the placeholders.
  The template also carries `shortcuts`.
