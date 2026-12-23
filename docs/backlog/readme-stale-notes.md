# README notes on templates and tests are out of date

2026-12-22

Checked against the sibling repositories 2026-12-24:

- `brew-tap`: the `template` bullet and "Which repos fit which mode" say the
  repositories' templates use `on_arm` and `on_intel`, must be rewritten, and
  pass both macOS targets until they ship Apple Silicon alone. gatr's, hudr's
  and grft's templates have one `url` outside any branch and have released, and
  the generated-mode repositories have no template left.
- `scoop-bucket`: "Which repos fit which mode" speaks of each repository's
  `pkg/scoop/<name>.json.in` "today"; only buffr still has one.
- `aur-bin`: "Which repos fit which mode" speaks of each repository's
  `pkg/aur/PKGBUILD-bin.in` "today" and lists dsplr under Template; only buffr
  and grft still have that file, and dsplr uses generated mode.
- "Development": the list of test scripts omits `tests/brew-tap.sh`,
  `tests/scoop-bucket.sh`, `tests/crate-metadata.sh` and `tests/docs-lists.sh`,
  which CI runs.
