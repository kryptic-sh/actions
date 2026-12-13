# 03 — `aur-bin`, `brew-tap`, `scoop-bucket`

One action per channel, each generating its package file from inputs (name,
version, description, homepage, licence, binaries, release assets and their
checksums), with a `template` input for a repo's own `pkg/*` file instead.

- `aur-bin` (built, awaiting its tag): renders `PKGBUILD` and `.SRCINFO` in an
  Arch container run by the action (keyring refresh, then `pacman -Su`, never
  `-Sy` alone), for `x86_64` and `aarch64` or either, and pushes to
  `aur.archlinux.org/<name>-bin.git` with an SSH key input.
- `brew-tap` (built, awaiting its tag): renders the formula for macOS and/or
  Linux targets and pushes it to `kryptic-sh/homebrew-tap` with an SSH key
  input; `brew style` checks it, `brew audit` is left in the backlog.
- `scoop-bucket` (built, awaiting its tag): renders the manifest with `jq` (or
  fills a repo's template) for `x86_64` and `aarch64` Windows zips or either,
  checks it against the release, and pushes it to `kryptic-sh/scoop-bucket` with
  an SSH key input.
- Checksums come from the release's `.sha256` assets, downloaded with
  `curl -fsSL`, never from a bare `curl` that saves an error page.
- `dry-run` renders and validates (`makepkg --printsrcinfo`, `brew style` or a
  JSON check) and pushes nothing.

Done when self-tests render each file from fixture assets, the generated files
match tmxr's templates in what they install, and each action is tagged with infr
told. All three are built; what is left is the tag and telling infr.
