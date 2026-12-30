# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `rust-checks`: a `clippy-targets` input. Accepts a comma- or
  whitespace-separated list of Rust target triples, validates and installs them
  with the toolchain, and runs `cargo clippy --target <triple>` for each in a
  `clippy-targets` step (with `extra-clippy-args`), carrying on past a failed
  target so every failing target is reported. Anything outside ASCII target
  triple characters (`[A-Za-z0-9_-]`, starting with a letter or digit) fails
  setup at its `pins` step.

## [0.11.1] - 2026-12-28

### Changed

- `crates-publish`: a `429` is retried for as long as the run's rate-limit
  waits, all crates together, stay within 90 minutes, in place of six attempts
  per crate, so a release is no longer given up on while another repository's
  takes the account's publish slots. Each wait has up to 30 seconds added at
  random. A publish job needs a `timeout-minutes` long enough for that wait.
  crates.io limits new crates more tightly (by default a burst of 5, then one
  per 10 minutes), so a first release of more than about 13 new crates passes
  the 90 minutes and fails; each re-run continues where it stopped, skipping
  what is published.
- `ci-verdict`: the documented job condition is `if: ${{ !cancelled() }}` in
  place of `always()`, which kept a cancelled run waiting for a runner while it
  held back the newer one. Change it in your workflow; the action is the same.
- `cancel-closed-pr.yml`: the README's `concurrency` example gives each tag and
  manual run, and each push run started again by hand, a group of its own. In
  the old example's shared group, a newer run could cancel it, for a tag only
  while it waited. Change it in your workflow; the reusable workflow is the
  same.

## [0.11.0] - 2026-12-26

### Added

- `rust-checks`: a `fmt-alias` input. With `fmt: 'true'`, the fmt check runs
  `cargo <alias> --check`, an alias from the repo's `.cargo/config.toml`, so a
  repo can check formatting with its own rustfmt options, such as
  `imports_layout=Vertical`. A name that is not a plain alias name, or is
  cargo's own `fmt` in any letter case, is refused, and an alias cargo does not
  know fails the check. Empty, the default, keeps `cargo fmt --all -- --check`.

### Changed

- **Breaking:** `docs-lists`: a plan file is `docs/plan/<kebab-name>.md`, like a
  backlog item. A name that starts with a number, `NN-kebab-name.md` included,
  is now refused: rename the plan and every link to it when moving to this
  version.

## [0.10.0] - 2026-12-26

### Added

- `.github/workflows/cancel-closed-pr.yml`, a reusable workflow that cancels the
  queued or running CI runs of a merged or closed pull request, without using a
  runner. A job calls it on `pull_request` `closed` with the input `group`, the
  concurrency group of the runs to cancel.
- `docs-lists`: fails, naming file and line, when `docs/backlog/README.md` or
  `docs/plan/README.md` does not match the files beside it: an unlisted file, a
  relative link to nothing, a file name in the wrong form, a backlog item listed
  twice, a backlog list line holding more than its link and ticket number
  (`(#123)` or `(ABC-123)`), or one below the first `##` linking no item. A list
  still on the `docs/backlog.md` or `docs/plan/00-index.md` layout is skipped
  with a notice. Runs on Linux, macOS and Windows; input `working-directory`.

## [0.9.0] - 2026-12-22

### Added

- `alpine-apk`, `aur-bin`, `brew-tap`: `man` takes a third value, `dir` (`"dir"`
  in `[package.metadata.kryptic]`), for a CLI with a man page per subcommand.
  The package runs `<binary> --man-dir <DIR>` and installs every page the binary
  writes there, each in the section its name ends in (`tool-run.1` in `man1`,
  `tool.5` in `man5`). The package build fails when there is no `<binary>.1`,
  when a page is empty, and when anything written is not a regular file named
  `<page>.<1-9>`.
- The same three: a `doc-binaries` input and `[package.metadata.kryptic]` key,
  the binaries `completions` and `man` run, for a package with more than one
  documented binary. The default is still the one called `<name>`. Each must be
  among `binaries`, and two that write a man page of the same name fail the
  package build. `scoop-bucket` accepts both new metadata values and ignores
  them; a 0.8.x release of any of the four actions refuses them, so move the
  pins first or in the same commit.

### Changed

- `alpine-apk`: `completions` or `man` with a named binary that `binaries` does
  not list fails the action, as in `aur-bin` and `brew-tap`, instead of failing
  in the container or packaging the documentation of a binary it leaves out.

### Fixed

- `alpine-apk`, `brew-tap`: a binary that exits 0 and prints nothing for
  `--completions` or `--man` fails the package build or the install, as in
  `aur-bin`, instead of installing an empty file. The generated APKBUILD and
  formula gain that check wherever `completions` or `man` is on; nothing else in
  them changes.

## [0.8.1] - 2026-12-22

### Added

- `rust-checks`: `features`, `all-features` and `no-default-features` inputs,
  passed as `--features`, `--all-features` and `--no-default-features` to the
  doc, build, nextest and doc-tests checks, so a workspace that tests an opt-in
  feature keeps that coverage. Left empty and `false`, the default, every
  command is the same as before. Clippy does not take them (its features stay in
  `extra-clippy-args` and `clippy-feature-sets`). `features` must be ASCII
  feature names (`name`, `package/name` or `package?/name`) separated by commas
  or whitespace, `all-features` is refused beside either of the others, the two
  booleans refuse anything but `true` or `false`, and a refused input fails
  setup at its `pins` step before any check runs.
- `rust-checks`: a `nextest-args` input, added to `cargo nextest run` alone,
  such as `--no-fail-fast`, split on whitespace with no quoting. Before any
  `--`, arguments that select packages or the workspace (`-p`, `--package`,
  `--workspace`, `--all`, `--exclude`, `--manifest-path`) or features (`-F`,
  `--features`, `--all-features`, `--no-default-features`) fail setup at its
  `pins` step.

## [0.8.0] - 2026-12-22

### Added

- `rust-checks`: a Rust workspace's standard checks in one job, for a CI job per
  OS. Every check runs in `working-directory` (default `.`), the workspace root,
  which is also what is cached. It sets up the toolchain and cache with
  `rust-setup`'s steps (with a `toolchain` input that, when empty, follows the
  nearest `rust-toolchain.toml` or `rust-toolchain` at or above
  `working-directory` and falls back to `stable`, and `rustflags`, `cache`,
  `cache-on-failure` and `save-if` inputs), installs cargo-nextest at the pinned
  `nextest-version`, then runs each check as its own step: `fmt`, `doc`
  (`--keep-going`, with `doc-rustdocflags`), `audit`, `deny` and `machete` when
  their input is `true` (at `audit-version`, `deny-version` and
  `machete-version`, or their own action's default when empty), clippy (plus one
  run per line of `clippy-feature-sets`, with `extra-clippy-args` added to every
  run, and without `--workspace` for a run that selects packages with `-p` or
  already passes `--workspace` or its alias `--all`), `cargo build`,
  `cargo nextest run` and, unless `doc-tests` is `false`, the doc tests, all
  with `--locked`. A failing check does not stop the ones after it; the last
  step fails naming every failed check, also given as the `failed-checks`
  output, which is `setup` when setup failed and no check ran; the `setup-step`
  output names the setup step that failed. `setup-ok` says whether setup
  succeeded, for a caller's own later steps to gate on with `!cancelled()`.
- `alpine-apk`, `aur-bin`, `brew-tap`, `scoop-bucket`: package metadata from the
  packaged crate's `Cargo.toml`, read with `cargo metadata --no-deps` in the new
  `working-directory` input from the workspace member named by the new `package`
  input (default the `name` input). An input still wins; an empty one takes
  Cargo's `description` (with ` (binary release)` added for `aur-bin`; a
  `description` input is used exactly as given), `license`, `homepage` (else
  `repository` without a trailing `.git`, else the GitHub URL), first `authors`
  entry (the maintainer) and bin targets (else the name); a value neither gives
  fails naming the Cargo key to add. A `license` of identifiers joined by `OR`
  becomes `aur-bin`'s array, `brew-tap`'s `any_of:` and `scoop-bucket`'s `|`
  list, and stays an expression for `alpine-apk`; `AND`, `WITH`, parentheses or
  a `license-file` alone fail. A missing `cargo`, a failing `cargo metadata` or
  a `package` that is not a workspace member fails the action.
- The same four: a `[package.metadata.kryptic]` table in the packaged crate for
  what Cargo has no field for, each the default of the matching input:
  `completions` and `man` (for `alpine-apk`, `aur-bin` and `brew-tap`, else
  `false` as before), `aur.depends`, `aur.optdepends`, `alpine.depends`,
  `scoop.depends`, `scoop.notes` and `brew.description` (used by `brew-tap` in
  place of the crate's description). An unknown key or a value of the wrong type
  fails the action.
- The same four: templates get `{NAME}`, `{DESCRIPTION}`, `{LICENSE}` and
  `{HOMEPAGE}` (and `{MAINTAINER}` for `aur-bin` and `alpine-apk`) filled from
  the same values a generated file uses, escaped for a JSON string in
  `scoop-bucket`. A template only needs the values it holds a placeholder for.
- `aur-bin`: writes the AUR repository's `LICENSE` itself, in generated and
  template mode: the 0BSD license that Arch's RFC 40 puts AUR package sources
  under, with the maintainer as the copyright holder, and pushes it beside the
  `PKGBUILD` and `.SRCINFO`.
- `brew-tap`: before `brew style`, the description is checked against the rules
  of Homebrew's `desc_helper.rb` (no leading or trailing whitespace,
  "command-line" spelled with its hyphen, no leading A, An or The, a capital
  first letter unless the first word is iOS, iPhone or macOS, not starting with
  the formula name in any spelling Homebrew catches, no full stop unless it ends
  in "etc.", at most 80 characters), and a failure names the rule. Its emoji and
  symbol rule is left to `brew style`, which still has the final word.
- `alpine-apk`: a description longer than abuild's 128 characters fails before
  the build.

### Changed

- **Breaking:** `alpine-apk`, `aur-bin`, `brew-tap`, `scoop-bucket`: the caller
  must check the repository out (`actions/checkout`) and have `cargo` on the
  runner, even with every metadata input given: the package's `Cargo.toml` is
  always read, and a real run fails when its `version` is not the tag without
  its `v` (a dry run warns). A repo whose root is not the workspace passes
  `working-directory`; one whose packaged crate is not named after the
  repository passes `package`.
- **Breaking:** `aur-bin`, `alpine-apk`: the `maintainer` defaults
  (`kryptic.sh <hello at kryptic dot sh>` and `mxaddict <mxaddict@kryptic.sh>`)
  are gone. The maintainer is the first of the crate's `authors`, written as it
  is there; a crate with no `authors` and no `maintainer` input fails.
- **Breaking:** `aur-bin`: a `LICENSE` in `files` fails, since the action now
  writes the AUR repository's `LICENSE` itself. Drop `pkg/aur/LICENSE` from
  `files`.
- **Breaking:** `alpine-apk`, `aur-bin`, `brew-tap`, `scoop-bucket`: `binaries`
  defaults to every bin target of the package, not to the name. A crate with a
  bin target its release archive does not hold must pass `binaries`, or the
  install fails.
- **Breaking:** `alpine-apk`, `aur-bin`, `brew-tap`, `scoop-bucket`: with no
  `url` or `homepage` input, the homepage is the crate's `homepage`, else its
  `repository` without a trailing `.git`, and only then the GitHub URL it always
  was. A crate that sets either publishes a different homepage with no input
  changed, and in `brew-tap` that value must also pass the formula text check
  and `brew style`. Pass `url` (`alpine-apk`, `aur-bin`) or `homepage`
  (`brew-tap`, `scoop-bucket`) to keep the old one.

### Fixed

- `cargo-audit`: the install failed on Windows runners without `unzip`, which
  `windows-latest` no longer has (actions/runner-images#15504): cargo-audit's
  Windows release is a zip. `cargo-audit`, `cargo-deny` and `machete` now pin
  `taiki-e/install-action` v2.91.5, which unpacks it with `7z` when `unzip` is
  missing.

## [0.7.0] - 2026-12-22

### Added

- `brew-tap`: `targets` may be `aarch64-apple-darwin` alone (macOS for Apple
  Silicon only). The generated formula for it has no OS or CPU branch: its one
  `url`, `version` and `sha256` sit among the header fields, with
  `depends_on arch: :arm64` and `depends_on :macos`. A template for it must keep
  its `url` outside every branch too. Every other list still needs both
  architectures of each OS it names, so an Intel-only list, a Linux list with
  one architecture and `aarch64-apple-darwin` beside the Linux targets are
  refused.

### Changed

- **Breaking:** `brew-tap`: `targets` now defaults to `aarch64-apple-darwin`
  alone (macOS for Apple Silicon), not
  `aarch64-apple-darwin x86_64-apple-darwin`. A caller whose release still ships
  Intel macOS must pass `targets: aarch64-apple-darwin x86_64-apple-darwin`; one
  that passes both already is unchanged. A template still holding
  `{SHA256_X86_64_DARWIN}` fails under the new default with
  `has {SHA256_X86_64_DARWIN}, but targets does not list x86_64-apple-darwin`.
- `brew-tap`: a template holding a `{SHA256_<ARCH>_<OS>}` placeholder for a
  target `targets` does not list now fails naming the placeholder and the
  target, instead of as an unfilled placeholder, and a formula with a `url` for
  an unlisted target's asset fails naming that target, instead of on the count
  of `url` and `sha256` pairs.

## [0.6.4] - 2026-12-17

### Added

- `alpine-apk`: optional `maintainer` input (default
  `mxaddict <mxaddict@kryptic.sh>`), emitting `# Maintainer:` as the first line
  of generated `APKBUILD`s, matching `aur-bin`.

## [0.6.3] - 2026-12-17

### Fixed

- `alpine-apk`, `aur-bin`: pull the default pinned container images from
  Google's Docker Hub mirror (`mirror.gcr.io/library/alpine:3.25` and
  `mirror.gcr.io/library/archlinux:base-devel`, pinned by digest) instead of
  unauthenticated Docker Hub, avoiding `429 Too Many Requests` pull rate limits
  on GitHub Actions runners. The older Alpine fixture image used by
  `alpine-apk`'s self-test (`tests/fixtures/alpine-apk/old-image`,
  `alpine:3.24.4`) now pulls from `mirror.gcr.io` as well.

## [0.6.2] - 2026-12-14

### Fixed

- `rust-setup`: with a toolchain file (`rust-toolchain.toml` or
  `rust-toolchain`) in the repository, the action failed on Windows runners with
  "The directory name is invalid". The file and its directory are now passed on
  as native paths (`D:/a/app/app`) instead of Git Bash ones (`/d/a/app/app`).
  Linux and macOS are unchanged, as is a repository with no toolchain file.
  `miri` was not affected. `rust-setup`'s self-test now also runs on
  `windows-latest`, and the README's runner note exempts it from "Linux runners
  only".

## [0.6.1] - 2026-12-14

### Fixed

- `aur-bin`: the generated `PKGBUILD`'s `package()` now fails when the shipped
  binary fails, instead of installing an empty completions file or man page.
  Each `--completions <shell>` and `--man` output is written to a file under
  `$srcdir`, checked to be non-empty, then installed; the install destinations
  and modes are unchanged. A repo's own `PKGBUILD-bin.in` is not touched by
  this: one that pipes the binary into `install` has the same flaw.

## [0.6.0] - 2026-12-14

### Added

- `aur-bin`: renders a release's `PKGBUILD` for the AUR package `<name>-bin`,
  has `makepkg --printsrcinfo` write the `.SRCINFO` in an Arch container the
  action runs (`archlinux:base-devel` pinned by digest; it refreshes
  `archlinux-keyring`, then runs `pacman -Su`, so an aged image still verifies
  packages), and pushes both to `ssh://aur@aur.archlinux.org/<pkgname>.git` with
  the commit message `<pkgname> <pkgver>-<pkgrel>`, or does nothing when the AUR
  is up to date. Checksums come from the release's `.sha256` assets, downloaded
  with `curl -fsSL`; a missing, empty or malformed one fails the action. The
  `.SRCINFO` is checked against the release (one package named `<name>-bin`,
  `arch`, `pkgver`, a numeric `pkgrel`, the checksum of each architecture in
  `arches`, each source naming the asset its checksum came from) whether the
  PKGBUILD was generated or a template. Inputs: `ssh-key`, `name`, `version`,
  `tag`, `description`, `url`, `license`, `maintainer`, `binaries`, `depends`,
  `optdepends`, `completions`, `man`, `pkgrel`, `asset`
  (`{NAME}-v{VERSION}-{ARCH}-unknown-linux-gnu.tar.gz`), `arches` (`x86_64`,
  `aarch64` or both, for releases such as inbx's and pikr's that ship no aarch64
  tarball), `template` (a repo's `PKGBUILD-bin.in` with `{VERSION}`,
  `{SHA256_X86_64}` and `{SHA256_AARCH64}` for each of `arches` filled in),
  `files` (the `LICENSE`, `.gitignore` or `install=` script that goes into the
  AUR repository), `image` and `dry-run`. `arches`, `license`, `binaries` and
  `depends` are lists split on any whitespace, a YAML block scalar's newlines
  included, and rendered with one space between words. Outputs: `pkgname`,
  `pkgver`, `pkgrel`, `directory`, `pkgbuild`, `srcinfo` and `pushed`. The SSH
  key is written to a mode 600 file, only the pushing step sees it, and ssh pins
  the AUR's host keys with `StrictHostKeyChecking=yes`.
- `brew-tap`: renders a release's Homebrew formula and pushes it to
  `Formula/<name>.rb` of `kryptic-sh/homebrew-tap` (branch `main`, over
  `git@github.com:kryptic-sh/homebrew-tap.git`) with the commit message
  `<name> <version>`, or does nothing when the tap is up to date. Checksums come
  from the release's `.sha256` assets, downloaded with `curl -fsSL`; a missing,
  empty or malformed one fails the action. The formula is checked against the
  release (its class, exactly one `version` line that is the release's, one
  `url` and `sha256` for each target, each `url` the release asset the checksum
  came from and in the branch of its own OS and CPU, no `{PLACEHOLDER}` left)
  whether it was generated or a template, then `brew style` runs on
  `Formula/<name>.rb` with the Homebrew the runner has; the action fails where
  there is none. Inputs: `ssh-key`, `name`, `version`, `tag`, `description`,
  `homepage`, `license` (several identifiers mean `any_of`), `binaries`,
  `completions`, `man`, `asset` (`{NAME}-v{VERSION}-{TARGET}.tar.gz`), `targets`
  (`aarch64` and `x86_64` with `apple-darwin` or `unknown-linux-gnu`, both
  architectures of each OS named; macOS by default), `template` (a repo's
  `pkg/homebrew/<name>.rb.in` with `{VERSION}` and `{SHA256_AARCH64_DARWIN}`,
  `{SHA256_X86_64_DARWIN}`, `{SHA256_AARCH64_LINUX}` or `{SHA256_X86_64_LINUX}`
  for each of `targets` filled in) and `dry-run`. `targets`, `license` and
  `binaries` are lists split on any whitespace, a YAML block scalar's newlines
  included. Outputs: `name`, `version`, `directory`, `formula` and `pushed`. The
  SSH key is written to a mode 600 file, only the pushing step sees it, and ssh
  pins GitHub's host keys with `StrictHostKeyChecking=yes`.
- `scoop-bucket`: renders a release's Scoop manifest and pushes it to
  `bucket/<name>.json` of `kryptic-sh/scoop-bucket` (branch `main`, over
  `git@github.com:kryptic-sh/scoop-bucket.git`) with the commit message
  `<name> <version>`, or does nothing when the bucket is up to date. Checksums
  come from the release's `.sha256` assets, downloaded with `curl -fsSL`; a
  missing, empty or malformed one fails the action. The manifest is written by
  `jq` (with the `checkver` and `autoupdate` every repo's manifest has) or
  filled in from a repo's template, then checked against the release whichever
  way it was made: valid JSON, an object with `version` (the release's),
  `description`, `homepage`, `license` and `bin`, `architecture` keys equal to
  the targets, each entry's `url` the release asset of its own architecture and
  its `hash` that asset's checksum (a swapped `64bit` and `arm64` fails), and no
  `{PLACEHOLDER}` left. A template's `checkver` and `autoupdate` are optional,
  but when present `checkver` must be
  `{"github": "https://github.com/<repository>"}` and `autoupdate` must have
  `architecture` urls naming the release asset of each target (`$version` in
  place of the version), no `url` of its own, no `hash` per architecture, and
  `hash.url` `$url.sha256`; anything else is refused, so the bucket's autoupdate
  cannot move users to another file. Inputs: `ssh-key`, `name`, `version`,
  `tag`, `description`, `homepage`, `license` (several are joined with `|`),
  `binaries`, `depends`, `notes`, `asset` (`{NAME}-v{VERSION}-{TARGET}.zip`),
  `targets` (`x86_64-pc-windows-msvc` for `64bit` by default, and
  `aarch64-pc-windows-msvc` for `arm64`), `template` (a repo's
  `pkg/scoop/<name>.json.in` with `{VERSION}`, `{SHA256_X86_64_WINDOWS}` and
  `{SHA256_AARCH64_WINDOWS}` for each of `targets` filled in) and `dry-run`.
  `targets`, `license`, `binaries` and `depends` are lists split on any
  whitespace, a YAML block scalar's newlines included. Outputs: `name`,
  `version`, `directory`, `manifest` and `pushed`. The SSH key is written to a
  mode 600 file, only the pushing step sees it, and ssh pins GitHub's host keys
  with `StrictHostKeyChecking=yes`.
- `crates-publish`: input `index-wait` (default `3600`, seconds; at most six
  digits, anything else is refused), how long to wait for the sparse index to
  list each crate after its upload before the crates that depend on it; the run
  fails when it is exceeded. It was a fixed 600 s, shorter than the lags the
  index has shown (hours, in crcbl's v0.10.0), so a repo with such a lag sets it
  higher (crcbl uses `7200`).
- `crates-publish`: input `verify` (default `true`). `false` passes
  `--no-verify` to every `cargo publish`, a dry run included, for a caller whose
  own job has already built every crate from its package; the release then does
  not compile each crate a second time.
- `crates-publish`: a publish that fails because cargo cannot resolve a
  dependency (`no matching package named`,
  `failed to select a version for the requirement`), a crate uploaded moments
  ago that cargo's cached index read does not show yet, waits for the named
  crate's version in the index when this run publishes or verifies it before the
  failing one, and is retried after 60 s, up to 12 times. An error naming any
  other crate (not in the workspace, later in the order or outside `crates`)
  fails at once.
- `crates-publish`: an upload crates.io answers with a server error (a 5xx
  status, or its "Application Error" page) is retried after 60 s, up to three
  times. The API is asked whether the version landed anyway right away and again
  after the wait, and that counts as published; an API that gives no answer is
  asked again and the run fails rather than upload on a guess. After such an
  error, an upload refused as already existing counts the same once the API
  lists the version. A `429` is handled as before.

### Changed

- `crates-publish`: the sparse index is read with `Cache-Control: no-cache`
  (asking the CDN not to serve a cached copy) and polled every 15 s instead of
  every 5 s.
- `crates-publish` dry run: a crate added between cuts no longer turns it red. A
  release candidate, which makes a changed but unbumped published crate an
  error, was any commit with a crate missing from crates.io, so a new crate made
  every published crate changed since the last cut an error until the next bump.
  It is now a commit where a crate already on crates.io (at another version) is
  missing at this tree's version, that is a bump, and the preflight names that
  crate; a crate with no version on crates.io no longer counts. While a
  published crate has changed (the warning between cuts), the crates not yet
  published are not rehearsed, with a `::notice::`, since
  `cargo publish --dry-run` resolves their workspace dependencies from
  crates.io's old code; `rehearsed` is empty then.

## [0.5.0] - 2026-12-14

### Added

- `rust-setup`: installs a Rust toolchain and caches cargo, through
  `actions-rust-lang/setup-rust-toolchain` pinned by sha. With no `toolchain`
  input it installs what the nearest `rust-toolchain.toml` (or `rust-toolchain`)
  at or above `working-directory` names, up to the workspace, and `stable` when
  there is none; an input wins over both, and the log says which of the three
  won, which ends the habit of passing `toolchain: stable` over a pinned
  channel. The input applies inside `working-directory` only. A file is
  installed by a bare `rustup toolchain install`, which adds its components and
  targets, followed by a named install of the toolchain rustup resolved, which
  syncs the channel, so a moving one (`stable`, `beta`, `nightly`, `1.85`) is
  brought up to date, not left at a runner's older preinstalled one. A
  `RUSTUP_TOOLCHAIN` set in the job outranks all of it, and the action warns. An
  input, or no file, leaves a `rustup override` for `working-directory` that
  stays for later steps (and later jobs on a self-hosted runner). Inputs:
  `toolchain`, `components`, `targets`, `build-warnings`
  (`CARGO_BUILD_WARNINGS`, default `deny`; cargo 1.97 and later honour it),
  `rustflags` (`RUSTFLAGS`, default unset; a `CARGO_BUILD_WARNINGS` or
  `RUSTFLAGS` the job already sets, or an earlier call exported, wins over both
  inputs), `working-directory`, `cache` and `cache-key`, `cache-shared-key` and
  `cache-save-if` for `rust-cache`. Outputs: `rustc-version` and
  `cargo-version`.
- `miri`: installs nightly with the `miri` component, builds Miri's sysroot and
  runs `cargo miri test`, always as `cargo +<toolchain>` so a repo's
  `rust-toolchain.toml` cannot override the channel. `tests` holds one
  `cargo miri test` argument list per line (a `--` hands the rest to the test
  binary, as for `--skip sys::`), the first failing line stops the run, and
  empty runs it once over everything; cargo is run with no stdin, so a test that
  reads it cannot swallow the lines after its own. `miriflags` sets `MIRIFLAGS`;
  `toolchain` (default `nightly`, also when empty; it leaves a `rustup override`
  for `working-directory` that stays for later steps), `build-warnings` (a
  `CARGO_BUILD_WARNINGS` the job already sets, or an earlier `rust-setup`
  exported, wins over it), `working-directory`, `cache` and `cache-key` are the
  other inputs. The sysroot is built with `CARGO_BUILD_WARNINGS=warn`, whatever
  the job sets. There are no outputs.
- `ci-verdict`: gives one verdict on a workflow's `toJSON(needs)`, replacing the
  `CI result` and `tag-release status` jobs the repos each copy. A needed job
  passes with `success`; `failure`, `cancelled` and `skipped` fail, so a job
  skipped after an earlier failure cannot read as green. `allow-skipped` lists
  the job ids that may be skipped (or `*` for all of them) and `require-success`
  the ones that must succeed even then, such as `changes`. A name in either list
  that is not among the needed jobs fails (and `*` is refused in
  `require-success`), and so does an empty `needs`. The results are printed as a
  table and written to the step summary. `needs` must be exactly one JSON
  object. The calling job still needs `if: always()`.

## [0.4.0] - 2026-12-13

### Changed

- `crates-publish` dry run: it now packages every crate and compares each
  version already on crates.io by content (see Fixed below), instead of leaving
  it out unexamined. When some crate is not on crates.io yet (a release
  candidate), a changed-but-unbumped published crate fails the dry run, so
  `rehearse-release` catches it before the release. When every crate is
  published (between cuts, as versions are bumped only at a release), it only
  warns, naming the crate and files, and passes. Published crates are still not
  rehearsed and not listed in `rehearsed`.

### Fixed

- `crates-publish`: a crate whose version was not bumped no longer stops a real
  run. cargo packs the commit sha (`.cargo_vcs_info.json`) and the workspace
  `Cargo.lock` into every `.crate`, so such a crate never matched the published
  checksum from a later commit. On a mismatch the published `.crate` is now
  downloaded from `static.crates.io`, checked against the index checksum, and
  compared file by file, modes included, with those two files left out: only
  they differing skips the crate with a `::notice::`, any other difference (a
  changed source, file or mode) fails naming the crate and the files. A
  comparison that cannot be completed (failed download, unpack or `diff`) fails.
  `Cargo.toml` is compared as packaged, so a difference there fails even when
  only another cargo version caused it; the error says so.

## [0.3.0] - 2026-12-13

### Added

- `cargo-deny`, `cargo-audit` and `machete`: each installs one cargo tool at an
  exact version and runs it against the caller's repository with the repo's own
  configuration (`deny.toml`, `.cargo/audit.toml`,
  `[package.metadata.cargo-machete]`). The prebuilt binary comes from
  `taiki-e/install-action`, pinned by sha and checksum-verified, with
  `fallback: none` so a version missing from its manifest fails instead of being
  fetched unchecked; nothing is cached. `version` defaults to the pin in each
  `action.yml` (cargo-deny 0.22.3, cargo-audit 0.23.0 and cargo-machete 0.10.1
  in this release) and must be `MAJOR.MINOR.PATCH`, so `latest`, a partial
  version or a list fails before installing. `working-directory` (default `.`)
  says where to run. `cargo-deny` runs `cargo deny --all-features check`,
  `cargo-audit` runs `cargo audit`, and `machete` runs `cargo machete`. The
  caller installs Rust, as for `crates-publish`. There are no outputs.

## [0.2.0] - 2026-12-13

### Added

- `alpine-apk`: builds an x86_64 Alpine `.apk` from a release's
  `<name>-v<version>-x86_64-unknown-linux-musl.tar.gz` inside an Alpine
  container it starts with `docker run`, from an image pinned by digest (the
  `image` input, default Alpine 3.25), and uploads the `.apk` and its `.sha256`
  to the tag's release. The abuild public key and the built package are found by
  search, so abuild 3.17 and 3.18 both work. The APKBUILD is generated from
  `name`, `version`, `description`, `url`, `license`, `binaries`, `depends`,
  `completions` and `man`, or taken from a repo's `APKBUILD.in` with `template`
  (`{VERSION}` and `{SHA512_X86_64}` filled in, any other placeholder fails, and
  files beside it are copied along). A real run refuses a tag that does not
  start with `v` and a `version` that is not the tag without its `v`; a
  hyphenated (prerelease) tag is refused as "not an apk version"; `dry-run`
  builds from the `tarball` input and uploads nothing. Outputs: `apk`, `sha256`
  and `image`.

## [0.1.1] - 2026-12-13

### Added

- `crates-publish`: output `rehearsed`. Empty in a real run. In a dry run, the
  crates rehearsed, in order; crates whose version is already on crates.io are
  not listed. A caller can tell a rehearsal that ran from one that had nothing
  to do.

### Fixed

- `crates-publish`: a dry run no longer fails on a version already on crates.io
  whose checksum differs from the local `.crate` (every later commit differs,
  because cargo writes the commit sha into `.cargo_vcs_info.json`, so a
  rehearsal on every push to `main` went red until the next version bump). A dry
  run now leaves out any version already on crates.io, whatever its checksum,
  and no longer compares checksums: it prints a `::notice::` and packages and
  dry-run publishes the rest. With every crate published it succeeds with
  nothing rehearsed, and `order` still lists them. A yanked version still fails
  a dry run, and a real run is unchanged: it skips a matching checksum and fails
  on a mismatch or a yanked version.

## [0.1.0] - 2026-12-13

### Added

- `crates-publish`: publishes a Cargo workspace's crates to crates.io in
  dependency order. Members with `publish = false` or a registry list without
  crates.io are left out, and dev-dependencies do not count as ordering edges.
  Fails on a dependency cycle. Before publishing anything it packages every
  crate (`cargo package --locked --no-verify`; `cargo publish` builds each one
  as it uploads) and compares each version already on crates.io with the local
  `.crate`: a matching checksum is skipped on a re-run, a different checksum or
  a yanked version fails the run. A 429 is retried after the time the server
  names (6 attempts in all), or after 660 seconds when it names none, and after
  each upload it waits up to 600 seconds for the sparse index to list the
  version before publishing dependents. Needs a Linux runner (GNU `date`,
  bash 4) and cargo 1.90 or later. Inputs: `token` (required unless `dry-run`),
  `dry-run` (package, verify and check crates.io read-only, publish nothing),
  `crates` (publish order, separated by any whitespace, newlines included; each
  must be a publishable member, listed once and after its dependencies; default:
  every publishable member in dependency order), `working-directory` (default
  `.`). Outputs: `published` (crates this run uploaded, kept up to date if a
  later crate fails) and `order` (the crates in the order they are, or would be,
  published).
- `github-release`: creates a GitHub release for a `vX.Y.Z` tag whose body is
  the changelog's `## [X.Y.Z]` section, failing when that section is missing,
  empty or duplicated. A tag with a hyphen (`v1.2.3-rc1`) is a prerelease. In a
  real run, fails when the tag is not the commit the workflow runs for. On a
  re-run the existing release gets its notes refreshed and missing files
  attached; an asset already on it fails the run unless `overwrite` is set.
  Attached files come from shell globs, and a glob that matches nothing or two
  files with one name fail the run. Needs a Linux runner (bash 4, GNU `sed`).
  Inputs: `tag` (default `github.ref_name`), `changelog` (default
  `CHANGELOG.md`), `files` (newline-separated globs; `**`, `~` and `$VAR` are
  not expanded), `token` (default `github.token`, needs contents write),
  `overwrite`, `dry-run` (print the body and file list, create nothing).

[Unreleased]: https://github.com/kryptic-sh/actions/compare/v0.11.1...HEAD
[0.11.1]: https://github.com/kryptic-sh/actions/compare/v0.11.0...v0.11.1
[0.11.0]: https://github.com/kryptic-sh/actions/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/kryptic-sh/actions/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/kryptic-sh/actions/compare/v0.8.1...v0.9.0
[0.8.1]: https://github.com/kryptic-sh/actions/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/kryptic-sh/actions/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/kryptic-sh/actions/compare/v0.6.4...v0.7.0
[0.6.4]: https://github.com/kryptic-sh/actions/compare/v0.6.3...v0.6.4
[0.6.3]: https://github.com/kryptic-sh/actions/compare/v0.6.2...v0.6.3
[0.6.2]: https://github.com/kryptic-sh/actions/compare/v0.6.1...v0.6.2
[0.6.1]: https://github.com/kryptic-sh/actions/compare/v0.6.0...v0.6.1
[0.6.0]: https://github.com/kryptic-sh/actions/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/kryptic-sh/actions/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/kryptic-sh/actions/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/kryptic-sh/actions/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/kryptic-sh/actions/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/kryptic-sh/actions/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/kryptic-sh/actions/releases/tag/v0.1.0
