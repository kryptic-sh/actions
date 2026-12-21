# brew-tap fixtures

Fixtures for the brew-tap action and `tests/brew-tap.sh`.

- `assets/` stands in for a release's download directory: `.sha256` files for
  the fixture package `fixtool`. Version 1.0.0 is complete (the four targets);
  2.0.0 has an empty aarch64 macOS checksum, 3.0.0 one that is an error page,
  and 5.0.0 has the two macOS checksums and no Linux ones, as a macOS-only
  release has none. Each checksum is the SHA-256 of `fixture-<target>` and a
  newline, which `tests/brew-tap-verify.sh` holds as literals.
- `template/` is a repo's formula template for the macOS targets, with a
  `caveats` block the generated mode has no input for. `template-all/` is one
  for all four targets, in the `on_macos` and `on_linux` layout. The templates
  choose their url with `if Hardware::CPU.arm?`, the layout `brew style`
  accepts. `template-arm/` is one for `aarch64-apple-darwin` alone, its one
  `url` and `sha256` among the header fields with `depends_on arch: :arm64`.
  With `aarch64-apple-darwin` as the only target, `template/` is refused for its
  `{SHA256_X86_64_DARWIN}` and `template-noplaceholder/` for its hard-coded
  Intel download, and `template-arm-branch/` and `template-arm-onmacos/` for
  putting the one url inside `if Hardware::CPU.arm?` (with no `else`) and inside
  `on_macos`, which leaves some machine Homebrew loads the formula on without a
  URL.
- `template-metadata/` is a template for `aarch64-apple-darwin` alone holding
  the metadata placeholders, `{NAME}`, `{DESCRIPTION}`, `{LICENSE}` and
  `{HOMEPAGE}`.
- `template-bad/`, `template-stale/`, `template-noversion/`, `template-nosum/`,
  `template-wrongurl/`, `template-badclass/`, `template-extraurl/`,
  `template-noplaceholder/`, `template-swapped/` and `template-style/` are
  templates the action must refuse: an unknown placeholder, a hard-coded
  version, no version line at all, a hard-coded checksum, each url with its own
  checksum but in the other CPU's branch, an aarch64 url that names the x86_64
  file, another class's name, a third `url` line, no placeholder for a listed
  target, and a formula that agrees with the release but that `brew style`
  rejects (a single-quoted string). `template-bad` and `template-nosum` carry a
  comment line, `# checksums: {SHA256_AARCH64_DARWIN} {SHA256_X86_64_DARWIN}`,
  holding the placeholders the action requires of every listed target: without
  it the presence check fires first, and `template-bad`'s unknown placeholder
  would never reach the unfilled-placeholder check, nor `template-nosum`'s
  hard-coded checksum the sha256 check.
- `tmxr/tmxr.rb.in` is a copy of tmxr's own template, in the `on_arm` and
  `on_intel` layout `brew style` refuses. It is only read, never styled: the
  generated formula must install and test what it does, and carry its url and
  sha256 pairs (`tests/brew-tap.sh` compares those, not the layout).
