# aur-bin fixtures

Fixtures for the aur-bin action and `tests/aur-bin.sh`.

- `assets/` stands in for a release's download directory: `.sha256` files for
  the fixture package `fixtool`. Version 1.0.0 is complete; 2.0.0 has an empty
  x86_64 checksum, 3.0.0 one that is an error page, and 5.0.0 has no aarch64
  checksum at all, as an x86_64-only release has none.
- `template/` is a repo's `PKGBUILD-bin.in` with its `install=` script, and a
  `LICENSE` the `files` input must refuse: the action writes the AUR
  repository's `LICENSE` itself.
- `template-metadata/` is a template holding the metadata placeholders,
  `{NAME}`, `{DESCRIPTION}`, `{LICENSE}`, `{HOMEPAGE}` and `{MAINTAINER}`.
- `template-x86_64/` is a template for an x86_64-only release.
- `template-bad/`, `template-stale/`, `template-nosum/`, `template-badname/`,
  `template-archmismatch/`, `template-wrongsource/`, `template-split/` and
  `template-badrel/` are templates the action must refuse: an unknown
  placeholder, a hard-coded version, hard-coded checksums, another package's
  name, an `arch` of both architectures with only x86_64's source and checksum,
  an x86_64 source that names a different file, a split package, and `pkgrel=0`.
  `template-bad` and `template-nosum` carry a comment line,
  `# checksums: {SHA256_X86_64} {SHA256_AARCH64}`, holding the placeholders the
  action requires of every listed architecture: without it the presence check
  fires first, and `template-bad`'s unknown placeholder would never reach the
  unfilled-placeholder check, nor `template-nosum`'s hard-coded checksums the
  `.SRCINFO` checksum check.
- `tmxr/PKGBUILD-bin.in` is the PKGBUILD the generated mode is expected to
  render for tmxr's inputs; `tests/aur-bin.sh` checks the generated PKGBUILD
  against it.
