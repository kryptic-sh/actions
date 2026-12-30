# kryptic-sh/actions

Shared composite GitHub Actions for the `kryptic-sh` repositories. Each action
is one directory at the repo root, so a caller writes
`uses: kryptic-sh/actions/<name>@<sha> # vX.Y.Z`.
[`cancel-closed-pr`](#cancel-closed-pr) is a reusable workflow rather than an
action: it lives in `.github/workflows/`, and a job calls it.

| Action                                               | What it does                                                                  |
| ---------------------------------------------------- | ----------------------------------------------------------------------------- |
| [`crates-publish`](#crates-publish)                  | Publishes a Cargo workspace to crates.io in dependency order, safe to re-run. |
| [`github-release`](#github-release)                  | Creates a GitHub release whose body is the changelog's section for the tag.   |
| [`alpine-apk`](#alpine-apk)                          | Builds an Alpine `.apk` from a release's musl tarball and uploads it.         |
| [`aur-bin`](#aur-bin)                                | Renders a release's PKGBUILD and `.SRCINFO` and pushes them to the AUR.       |
| [`brew-tap`](#brew-tap)                              | Renders a release's Homebrew formula and pushes it to the Homebrew tap.       |
| [`scoop-bucket`](#scoop-bucket)                      | Renders a release's Scoop manifest and pushes it to the Scoop bucket.         |
| [`cargo-deny`](#cargo-deny-cargo-audit-and-machete)  | Runs a pinned cargo-deny against the repo's `deny.toml`.                      |
| [`cargo-audit`](#cargo-deny-cargo-audit-and-machete) | Runs a pinned cargo-audit over the repo's `Cargo.lock`.                       |
| [`machete`](#cargo-deny-cargo-audit-and-machete)     | Runs a pinned cargo-machete to find unused dependencies.                      |
| [`rust-setup`](#rust-setup)                          | Installs a Rust toolchain, following `rust-toolchain.toml`, and caches cargo. |
| [`rust-checks`](#rust-checks)                        | Runs fmt, doc, clippy, build, nextest, doc tests and more in one job.         |
| [`miri`](#miri)                                      | Installs nightly with miri and runs `cargo miri test` over the repo.          |
| [`ci-verdict`](#ci-verdict)                          | One pass/fail verdict over a workflow's `needs`, with a results table.        |
| [`docs-lists`](#docs-lists)                          | Checks that the backlog and plan lists match the files beside them.           |
| [`cancel-closed-pr`](#cancel-closed-pr)              | Reusable workflow: cancels the CI runs of a merged or closed pull request.    |

## Using an action

- **Pin a release's commit SHA**, with its version in a comment:
  `@<sha> # vX.Y.Z`. A ruleset keeps `v*` tags from being moved or deleted.
  Dependabot's `github-actions` ecosystem bumps the pin and the comment. The
  examples show the tag for readability; use its SHA.
- **Secrets are inputs.** A composite action cannot read `secrets`, so the
  caller passes `token: ${{ secrets.CARGO_REGISTRY_TOKEN }}`.
- **Job-level settings stay with the caller:** `environment`, `permissions`,
  `needs`, `if`, `container` and `strategy`. The actions set none of them.
- **Every publishing action takes `dry-run`** (default `false`), so a caller can
  rehearse on pushes to `main` and publish on tags.
- **Linux runners only** (`ubuntu-latest` and the like), except
  [`rust-setup`](#rust-setup), [`rust-checks`](#rust-checks) and
  [`docs-lists`](#docs-lists) (below): the scripts use GNU `date` and `sed -i`
  and bash 4 features. `crates-publish` also needs cargo 1.90 or later, which
  packages and publishes several `-p` crates at once.
- The caller checks out the repository and installs the toolchain (Rust for
  `crates-publish`, `cargo-deny`, `cargo-audit` and `machete`, which
  [`rust-setup`](#rust-setup) does); those actions do neither. `miri` installs
  its own nightly. `gh`, `jq` and `curl` come with GitHub's runners.

## crates-publish

Built from the publish loop the org's repos grew. It:

- publishes the workspace's crates in dependency order, taken from
  `cargo metadata`: path dependencies between members, normal and build kinds.
  Dev-dependencies are ignored on purpose: a member and its test helper often
  depend on each other that way, and counting those edges would report a cycle
  that does not exist for publishing (cargo strips only the path-only
  dev-dependencies from the published manifest; a versioned one stays in it);
- skips a version already on crates.io **only when it is the same code** as this
  tree, and fails otherwise: publishing the rest of a release against someone
  else's upload is permanent. A matching checksum settles it. A mismatch does
  not, because cargo packs the commit sha (`.cargo_vcs_info.json`) and the
  workspace `Cargo.lock` into every `.crate`, so a crate whose version was not
  bumped never matches when packaged from a later commit. On a mismatch the
  published `.crate` is downloaded from `static.crates.io` (and checked against
  the index checksum), both are unpacked and compared file by file, modes
  included, with those two files left out: if only they differ the crate is
  unchanged and is skipped with a `::notice::`; any other difference fails with
  an `::error::` naming the crate and the files (sources changed, version not
  bumped). `Cargo.toml` is compared as packaged, so a difference there fails
  even when only another cargo version caused it (the error says so). A
  comparison that cannot be made, such as a failed download, fails. A published
  version that is yanked fails too: cut a new version;
- retries a `429` by the RFC 1123 timestamp crates.io gives (an 11-minute wait
  when there is none), each wait with up to 30 seconds added at random, for as
  long as the run's waits for all crates together stay within 90 minutes; a wait
  that would pass that is not started and the run fails. The rate limit is the
  account's, so this lets a release wait out another repository's. A job with a
  shorter `timeout-minutes` ends the wait first. crates.io limits new crates
  more tightly (by default a burst of 5, then one per 10 minutes), so a first
  release of more than about 13 new crates passes the 90 minutes and fails; each
  re-run continues where it stopped, skipping what is published;
- retries an upload crates.io answered with a server error (a 5xx status or its
  "Application Error" page) after 60 seconds, up to three times. The upload can
  still commit after the error, so the crates.io API is asked whether the
  version landed right away and again after the wait, before each retry, and
  that counts as published. An API that answers neither 200 nor 404 is asked
  again (four asks, 15 seconds apart) and the run fails rather than upload on a
  guess. After such an error, an upload refused as already existing counts the
  same once the API lists the version;
- retries a publish that fails because cargo cannot resolve a dependency
  (`no matching package named` or
  `failed to select a version for the requirement`), which is a crate uploaded
  moments ago that cargo's resolver, reading the index through a cache, does not
  see yet. The error names the dependency: when it is a crate this run publishes
  or verifies before this one, the action waits (up to `index-wait`) for that
  crate's version in the index, then retries after 60 seconds, up to 12 times.
  Any other dependency (not a workspace crate, or one that comes later in the
  order or outside `crates`) is a real error and fails at once; an error naming
  none is retried the same 12 times without the index wait;
- waits for the sparse index to list each version before publishing the crates
  that depend on it, polling every 15 seconds with `Cache-Control: no-cache`
  (which asks the CDN in front of the index not to serve a cached copy; that
  index.crates.io honours it is not verified) for up to `index-wait` seconds,
  and fails when that is exceeded: the index has lagged an upload by hours.

A dry run packages every crate, compares each one already on crates.io with this
tree, runs `cargo publish --dry-run` on the crates not yet published, and only
reads crates.io and its index. How a changed-but-unbumped crate counts depends
on whether the commit is a release candidate, because versions are bumped only
when a release is cut and between cuts the sources normally differ from the
published ones. It is one when some crate that is already on crates.io (at
another version) is not there at the version this tree has: a bump. The
preflight prints a `::notice::` naming the crate that made the commit one.

- **A release candidate** (the bump commit, say): a changed published crate
  fails the dry run with the same `::error::` a real run gives.
- **Otherwise** (between cuts): a changed crate only gets a `::warning::` naming
  the crate and the files, and the dry run passes, so a push to the default
  branch stays green. A real run would fail.

A crate that is new to crates.io (no version of it on the index) does not make a
release candidate, so adding a crate between cuts leaves the dry run green. Such
a crate, and any other not yet published, is not rehearsed while a published
crate has changed (the warning above): `cargo publish --dry-run` resolves its
workspace dependencies from crates.io, which holds their old code, so the
rehearsal could fail on an API only this tree has (it is skipped even for a
crate with no workspace dependencies). The run says so with a `::notice::`, and
`rehearsed` stays empty. The workspace's own build covers the new crate until
the cut, whose dry run is a release candidate and rehearses it. A crate whose
name was reserved with an older version, or taken by someone else, counts as
existing, not new, and so as a bump (the notice names it). Conversely, a cut
that only adds a new crate while another published crate changed without a bump
is not a candidate: the dry run passes with warnings, and the real run fails at
its preflight, before anything is uploaded.

A published crate has nothing to rehearse: the dry run reports it with a
`::notice::` and leaves it out. A dependent of such a crate resolves it from
crates.io, as cargo does. A yanked version still fails, and when every crate is
published the dry run succeeds with nothing rehearsed (`order` still lists
them).

### Inputs

| Input               | Default | Meaning                                                                                                                                                                                                                                           |
| ------------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `token`             | `''`    | crates.io API token. Required unless `dry-run` is `true`.                                                                                                                                                                                         |
| `dry-run`           | `false` | Rehearse; publish nothing.                                                                                                                                                                                                                        |
| `crates`            | `''`    | Whitespace-separated crate names in publish order. Default: every workspace member that is not `publish = false` or restricted to another registry, dependencies first.                                                                           |
| `working-directory` | `.`     | Directory holding the workspace `Cargo.toml`.                                                                                                                                                                                                     |
| `index-wait`        | `3600`  | Seconds (up to six digits) to wait for the sparse index to list each crate after its upload, and for a dependency a publish could not resolve. Fails the run when exceeded. An hour by default; crcbl, whose index lagged for hours, uses `7200`. |
| `verify`            | `true`  | `false` passes `--no-verify` to every `cargo publish`, a dry run included.                                                                                                                                                                        |

`verify: false` skips the build `cargo publish` does of each crate from its
package. The trade-off: that build is the check that the published tarball
compiles on its own, so use it only when the caller's own job has already built
every crate from its package (a `cargo package` over the workspace, as a
`package` job does) on the same commit. The release then compiles the engine
once, not twice; with a large workspace under crates.io's publish rate limit the
second build is the expensive one. Nothing else the action checks changes.

An explicit `crates` list may be separated by any whitespace, newlines included.
It must name publishable members, list each once, and put every crate after the
listed crates it depends on; it need not be complete. A repository without a
tracked `Cargo.lock` works: `--locked` does not require one.

### Outputs

| Output      | Meaning                                                                                                                                                                                                               |
| ----------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `published` | Space-separated crates this run published (not the ones it skipped).                                                                                                                                                  |
| `order`     | Space-separated crates in the order they are published, or would be in a dry run.                                                                                                                                     |
| `rehearsed` | Space-separated. Empty in a real run. In a dry run, the crates rehearsed, in order; crates whose version is already on crates.io are not listed. Empty in a dry run while a published crate has changed between cuts. |

## github-release

Creates a release for a `vX.Y.Z` tag. The body is the changelog's `## [X.Y.Z]`
section (the tag without its `v`), which runs to the next `## [` heading or the
reference-link block. The action fails if the changelog has no such section, has
it twice, or has it empty, and refuses a tag that does not start with `v`. A tag
with a hyphen (`v1.2.3-rc1`) is marked a prerelease. If the release already
exists (a re-run), its notes are replaced and the files not yet on it are
uploaded; a file whose name is already on it fails unless `overwrite: true` is
set, which replaces existing assets (for example to finish a release whose
upload failed part-way). Two files with one basename cannot both be attached.
When the run was not triggered by the tag itself (a `workflow_dispatch`, say),
the tag must exist in the checkout and point at `GITHUB_SHA`, or the action
fails. A dry run skips that check.

### Inputs

| Input       | Default           | Meaning                                                                                                                                   |
| ----------- | ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------- |
| `tag`       | `github.ref_name` | The tag to release.                                                                                                                       |
| `changelog` | `CHANGELOG.md`    | Changelog holding the section.                                                                                                            |
| `files`     | `''`              | Newline-separated shell globs to attach, each file once. `**`, `~` and `$VAR` are not expanded. A glob matching nothing fails the action. |
| `overwrite` | `false`           | On a re-run, replace assets already on the release. Without it, an asset name already there fails the action.                             |
| `token`     | `github.token`    | Token for `gh`; the job needs `contents: write`.                                                                                          |
| `dry-run`   | `false`           | Print the body and the file list; create nothing.                                                                                         |

There are no outputs.

## Package metadata from Cargo

`alpine-apk`, `aur-bin`, `brew-tap` and `scoop-bucket` take what describes the
package from its `Cargo.toml`, so that file is the only place a package value is
written. Each runs `cargo metadata --no-deps` in its `working-directory` input
(default `.`) and reads the workspace member named by its `package` input
(default the `name` input, which defaults to the repository's name): a repo
whose binary ships from `krypt-cli` passes `package: krypt-cli`. A missing
`cargo`, a failing `cargo metadata` or a `package` that is not a member of the
workspace fails the action, so the caller's job checks the repository out first
(GitHub's Ubuntu runners have `cargo` and `jq`).

**An input wins; else the Cargo value; else the action fails, naming the Cargo
key to add.** An empty input counts as not given, so an input cannot blank a
value Cargo has. The values:

| Value                    | Cargo source                                                                  | Used by                                 |
| ------------------------ | ----------------------------------------------------------------------------- | --------------------------------------- |
| `description`            | `description`                                                                 | all four                                |
| `license`                | `license`                                                                     | all four                                |
| `maintainer`             | the first of `authors`, as written                                            | `aur-bin`, `alpine-apk`                 |
| `url` / `homepage`       | `homepage`, else `repository` without a trailing `.git`, else the GitHub URL  | all four                                |
| `binaries`               | the package's bin targets, else the name                                      | all four                                |
| `completions`, `man`     | `[package.metadata.kryptic]` `completions`, `man`, else `false`               | `aur-bin`, `alpine-apk`, `brew-tap`     |
| `doc-binaries`           | `[package.metadata.kryptic]` `doc-binaries`, else the name                    | `aur-bin`, `alpine-apk`, `brew-tap`     |
| `depends`                | `[package.metadata.kryptic.<aur, alpine or scoop>]` `depends`, else none      | `aur-bin`, `alpine-apk`, `scoop-bucket` |
| `optdepends`             | `[package.metadata.kryptic.aur]` `optdepends`, one entry per line, else none  | `aur-bin`                               |
| `notes`                  | `[package.metadata.kryptic.scoop]` `notes`, else none                         | `scoop-bucket`                          |
| `description` (Homebrew) | `[package.metadata.kryptic.brew]` `description`, else the Cargo `description` | `brew-tap`                              |

- **Binaries.** With no `binaries` input, every bin target of the package is
  installed, not just the one named after it: a crate with a bin target its
  release archive does not hold (a dev tool, say) must pass `binaries`, or the
  install fails.
- **License.** Cargo's `license` must be SPDX identifiers joined by `OR`.
  `aur-bin`, `brew-tap` and `scoop-bucket` write them as their list of
  alternatives (an Arch array, `any_of:`, `MIT|Apache-2.0`); `alpine-apk` keeps
  the expression. `AND`, `WITH`, parentheses, or a crate with only
  `license-file`, fail: pass the `license` input instead.
- **Version.** The package version still comes from the tag (or the `version`
  input). A real run also fails when Cargo's `version` is not the tag without
  its `v`; a dry run, which may rehearse an older release, only warns.
- **Templates** take the same values: `{NAME}`, `{DESCRIPTION}`, `{LICENSE}`,
  `{HOMEPAGE}` and, for `aur-bin` and `alpine-apk`, `{MAINTAINER}` are filled in
  beside `{VERSION}` and the checksums. `{LICENSE}` is written as the generated
  file writes it after `license`: `'MIT' 'Apache-2.0'` for `aur-bin`
  (`license=({LICENSE})`), `"MIT"` or `any_of: ["MIT", "Apache-2.0"]` for
  `brew-tap` (`license {LICENSE}`), `MIT|Apache-2.0` for `scoop-bucket` and the
  expression for `alpine-apk`; `scoop-bucket` escapes each value for a JSON
  string. A template needs only the values it holds a placeholder for (and
  `aur-bin` always needs a maintainer, for its `LICENSE`), so a missing Cargo
  key fails only when it is used. A template that still holds a literal value is
  used as written.

Values Cargo has no field for live in the packaged crate's
`[package.metadata.kryptic]` table. Inputs still win over it. A key the actions
do not know, or a value of the wrong type, fails the action, so a typo is never
silently ignored:

```toml
[package.metadata.kryptic]
completions = true # `<binary> --completions bash|zsh|fish`
man = "dir" # `<binary> --man-dir <DIR>`, every page; true is `<binary> --man`, one page
doc-binaries = ["tmxr"] # the binaries those two run; default: the name

[package.metadata.kryptic.aur]
depends = ["glibc"]
optdepends = ["wl-clipboard: copying on Wayland"]

[package.metadata.kryptic.alpine]
depends = ["tzdata"]

[package.metadata.kryptic.scoop]
depends = ["nerd-fonts/Hack-NF"]
notes = "Enable PowerShell completions: add 'tmxr --completions powershell | Out-String | Invoke-Expression' to your $PROFILE."

[package.metadata.kryptic.brew]
# Only when the crate's description breaks Homebrew's rules for desc.
description = "Tmux-style terminal multiplexer"
```

`completions`, `man` and `doc-binaries` are read by `scoop-bucket` too and
ignored there: Scoop installs no completions. A release of these actions older
than a key refuses it, so a repo moves the pins of all four before it, or in the
same commit as it, sets `man = "dir"` or `doc-binaries`.

### Completions and man pages

`aur-bin`, `alpine-apk` and `brew-tap` install what the packaged binaries write
about themselves, when the package is built, in generated mode (a template
carries its own lines):

- **`completions: true`** runs `<binary> --completions bash|zsh|fish` and
  installs each output as that shell's completions.
- **`man: true`** runs `<binary> --man` and installs its output as
  `man1/<binary>.1`: one page, for a binary with no subcommands.
- **`man: dir`** runs `<binary> --man-dir <DIR>` on an empty directory that
  exists, and installs every page the binary writes there, whatever their names
  and number, each in the section its name ends in: `tool.1` and `tool-run.1` in
  `man1`, `tool.5` in `man5`. That is what clap_mangen's `generate_to` writes, a
  page per subcommand.
- **`doc-binaries`** lists the binaries those run, each with completions and
  pages of its own; the default is the one called `<name>`. Each must be among
  `binaries`, or the action fails, as it does for one listed twice.

The package build fails, rather than install a file that is empty or not a page,
when a command fails or exits 0 with no output, and when `--man-dir` writes no
`<binary>.1`, an empty page, or anything that is not a regular file named
`<page>.<1-9>` (a `README`, a hidden file, a directory, a link). It also fails
when two of `doc-binaries` write a page of the same name: a binary `tool` with a
subcommand `sync` writes `tool-sync.1`, and so does a binary `tool-sync`, so one
of them has to leave its page out. `alpine-apk` builds the package in the
release job and fails there; the PKGBUILD and the formula run on the user's
machine, so check a release's binaries before publishing those two.

## alpine-apk

Builds an x86_64 Alpine package from a release's
`<name>-v<version>-x86_64-unknown-linux-musl.tar.gz` (the binaries, `LICENSE`
and `README.md` at its top level), and uploads the `.apk` and its `.sha256` to
the tag's release. The caller's job is a plain `ubuntu-latest` job with no
`container:`: the action runs Alpine itself with `docker run`, from an image
pinned by digest in `alpine-apk/action.yml` (the `image` input's default, the
only place it is set, with the Alpine and abuild versions it holds). The abuild
keys and the built package are found by search, not assumed, so abuild 3.17 and
3.18 both work.

- **Generated APKBUILD** (the default): from `name`, `version`, `description`,
  `url`, `license`, `maintainer`, `binaries`, `depends`, `completions`, `man`
  and `doc-binaries`, each from the package's `Cargo.toml` when its input is
  empty (see [Package metadata from Cargo](#package-metadata-from-cargo)). The
  maintainer is the first of the crate's `authors`, written as it is there; a
  crate with no `authors` and no `maintainer` input fails. A description longer
  than abuild's 128 characters fails. It installs each binary in `/usr/bin`,
  `LICENSE` and `README.md`, and optionally the binaries' completions and man
  pages, compressed with gzip (see
  [Completions and man pages](#completions-and-man-pages)). Release binaries are
  prebuilt, so it sets `options="!check !strip"`.
- **`template`**: a repo's own `APKBUILD.in`, with `{VERSION}` and
  `{SHA512_X86_64}` filled in from the version and the tarball, and `{NAME}`,
  `{DESCRIPTION}`, `{LICENSE}`, `{HOMEPAGE}` and `{MAINTAINER}` from the values
  above. Any other `{PLACEHOLDER}` fails the action. Regular files beside the
  template (an `install=` script, say) are copied beside the APKBUILD. Its
  `source=` must name the asset as above: the action puts the tarball in
  abuild's distfile cache under that name, so nothing is fetched while building.
- **Real run**: downloads the asset from the tag's release with `curl -fsSL`,
  builds, and uploads with `gh release upload --clobber`, so the release must
  exist (run `github-release` first) and a re-run replaces the files. A tag that
  does not start with `v` fails, as does a `version`, or a Cargo `version`, that
  is not the tag without its `v`.
- **Dry run**: builds from the `tarball` input and uploads nothing. The package
  is left in the working directory, as in a real run.

### Inputs

| Input               | Default                                               | Meaning                                                                                                                                                                                   |
| ------------------- | ----------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `name`              | the repository's name                                 | Package name: lower-case letters, digits, `.`, `_`, `+`, `-`.                                                                                                                             |
| `package`           | the name                                              | The Cargo package to read, a member of the workspace in `working-directory`.                                                                                                              |
| `working-directory` | `.`                                                   | Where `cargo metadata` runs.                                                                                                                                                              |
| `version`           | the tag without its v                                 | Package version: digits and letters with `.` and `_`, no hyphen (a `v1.2.3-rc1` tag is refused).                                                                                          |
| `tag`               | `github.ref_name`                                     | The release tag, `vX.Y.Z`.                                                                                                                                                                |
| `description`       | Cargo's `description`                                 | One-line description, at most 128 characters.                                                                                                                                             |
| `url`               | Cargo's `homepage`, else `repository`, else GitHub    | Package homepage.                                                                                                                                                                         |
| `license`           | Cargo's `license`                                     | SPDX licence expression.                                                                                                                                                                  |
| `maintainer`        | the first of Cargo's `authors`                        | The `# Maintainer:` header.                                                                                                                                                               |
| `binaries`          | Cargo's bin targets, else the name                    | Whitespace-separated binaries in the tarball to install in `/usr/bin`.                                                                                                                    |
| `depends`           | `[package.metadata.kryptic.alpine]` `depends`         | Whitespace-separated Alpine package names needed at run time, such as libraries the binary loads with `dlopen`. Bare names only: no `so:` or `cmd:` dependencies, no version constraints. |
| `completions`       | `[package.metadata.kryptic]` `completions`, `false`   | `true` installs bash, zsh and fish completions from `<binary> --completions <shell>`.                                                                                                     |
| `man`               | `[package.metadata.kryptic]` `man`, `false`           | `true` installs the man page from `<binary> --man`, `dir` every page from `<binary> --man-dir <DIR>`.                                                                                     |
| `doc-binaries`      | `[package.metadata.kryptic]` `doc-binaries`, the name | Whitespace-separated binaries `completions` and `man` run, each among `binaries`.                                                                                                         |
| `template`          | `''`                                                  | Path of an `APKBUILD.in` to use instead of generating one.                                                                                                                                |
| `token`             | `github.token`                                        | Token for `gh`; the job needs `contents: write`.                                                                                                                                          |
| `image`             | see `action.yml`                                      | Alpine image to build in, pinned by digest.                                                                                                                                               |
| `dry-run`           | `false`                                               | Build from `tarball` and upload nothing.                                                                                                                                                  |
| `tarball`           | `''`                                                  | Dry run only: the local tarball to build from, in place of the release asset.                                                                                                             |

Two pitfalls when calling it:

- **Pass `tag` when the job can run on a branch.** It defaults to
  `github.ref_name`, which on a `workflow_dispatch` is a branch name, and a real
  run refuses it. A job that dispatches must pass the tag explicitly.
- **Guard against prerelease tags.** A hyphenated tag such as `v1.2.3-rc1` fails
  with "is not an apk version": a package version cannot hold a hyphen. Give the
  job an `if:` that skips them, for example
  `if: ${{ !contains(github.ref_name, '-') }}`. A skipped job reports `skipped`,
  so a verdict job that requires every result to be `success` must allow that
  one.

### Outputs

| Output   | Meaning                                                      |
| -------- | ------------------------------------------------------------ |
| `apk`    | Absolute path of the built `.apk`, in the working directory. |
| `sha256` | SHA-256 of the `.apk`, as written to its `.sha256` file.     |
| `image`  | The image the package was built in.                          |

```yaml
alpine:
  needs: [publish-github-release]
  runs-on: ubuntu-latest
  permissions:
    contents: write
  steps:
    - uses: actions/checkout@v7
    # The rest comes from the tmxr-cli package's Cargo.toml.
    - uses: kryptic-sh/actions/alpine-apk@v0.11.1
      with:
        package: tmxr-cli
```

## aur-bin

Publishes a release's prebuilt Linux binaries as the AUR package `<name>-bin`.
For each architecture in `arches` (`x86_64` and `aarch64` by default) it reads
the checksum from the release's `<asset>.sha256` file, downloaded with
`curl -fsSL` (a missing file, an empty one or an error page fails the action;
none is ever taken for a checksum), renders a `PKGBUILD`, and has
`makepkg --printsrcinfo` write the `.SRCINFO` in an Arch container the action
runs itself, from an image pinned by digest in `aur-bin/action.yml` (the `image`
input's default). The image ages, so the container first refreshes the keyring
(`pacman -Sy archlinux-keyring`), which a package signed by a newer key needs,
and then upgrades everything (`pacman -Su`); `-Sy` is never run without the
`-Su` after it. The caller's job is a plain `ubuntu-latest` job with no
`container:`, after `actions/checkout`: the package's metadata comes from its
`Cargo.toml` (see [Package metadata from Cargo](#package-metadata-from-cargo)).

The release's assets are one tarball per architecture, named by the `asset`
input (default `<name>-v<version>-<arch>-unknown-linux-gnu.tar.gz`, `<arch>`
being `x86_64` or `aarch64`), for the architectures in `arches` only, each with
a `.sha256` asset beside it, and hold the binaries, `LICENSE` and `README.md` at
their top level.

- **Generated PKGBUILD** (the default): from `name`, `version`, `description`,
  `url`, `license`, `maintainer`, `binaries`, `depends`, `optdepends`,
  `completions`, `man`, `doc-binaries`, `pkgrel`, `asset` and `arches`, the
  metadata from the package's `Cargo.toml` when its input is empty. A
  description from Cargo gets ` (binary release)` added, as AUR `-bin` packages
  say; a `description` input is used exactly as given. The maintainer is the
  first of the crate's `authors`, written as it is there (no `at`/`dot`
  spelling); a crate with no `authors` and no `maintainer` input fails. It
  installs each binary in `/usr/bin`, `LICENSE` and `README.md`, and optionally
  the binaries' completions and man pages, which makepkg compresses (see
  [Completions and man pages](#completions-and-man-pages)). It provides and
  conflicts with `<name>`. For tmxr's inputs the result is the same code as
  tmxr's own `PKGBUILD-bin.in` filled in (`tests/aur-bin.sh` compares them).
- **`template`**: a repo's own `PKGBUILD-bin.in`, with `{VERSION}` and the
  `{SHA256_X86_64}` and `{SHA256_AARCH64}` of each architecture in `arches`
  filled in, the placeholders the repos use today, so an existing template works
  as it is, and `{NAME}`, `{DESCRIPTION}`, `{LICENSE}` (`license=({LICENSE})`),
  `{HOMEPAGE}` and `{MAINTAINER}` from the values above. It holds a placeholder
  for each listed architecture and for no other: a missing one, or one left over
  for an unlisted architecture, fails the action, as does any other
  `{PLACEHOLDER}`.
- **`LICENSE`**: the action writes the AUR repository's `LICENSE` itself, in
  either mode: the 0BSD license, which Arch's RFC 40 puts AUR package sources
  under, with the maintainer as the copyright holder. It is not the package's
  own license, which the PKGBUILD installs from the tarball.
- **`files`**: files that go beside the PKGBUILD and into the AUR repository:
  the `.gitignore` the repos keep in `pkg/aur/`, and an `install=` script a
  template names. A `LICENSE` among them fails the action, since it would
  replace the one the action writes. They are added with `git add -f`, because
  the AUR repositories' `.gitignore` excludes everything it does not list.
- **Checks**, whichever way the PKGBUILD was made, on the `.SRCINFO` makepkg
  wrote: one package named `<name>-bin`, `arch` equal to `arches`, the release's
  version as `pkgver`, a numeric `pkgrel`, the fetched checksum as
  `sha256sums_<arch>`, and each `source_<arch>` ending in the asset that
  checksum came from. A template with a hard-coded version or checksum fails
  here. A prerelease tag such as `v1.2.3-rc1` fails because a pkgver cannot hold
  a hyphen.
- **Real run**: pushes to `ssh://aur@aur.archlinux.org/<pkgname>.git` branch
  `master` with the commit message `<pkgname> <pkgver>-<pkgrel>`, and does
  nothing when the files are what the AUR already has. The tag must start with
  `v`, and `version` and Cargo's `version` must be the tag without it. The key
  is written to a mode 600 file in a fresh directory and deleted at the end; ssh
  runs with `StrictHostKeyChecking=yes` against the AUR's host keys pinned in
  `aur-bin/known_hosts`, and with `-F /dev/null` so the runner's ssh
  configuration is ignored. The paths in `GIT_SSH_COMMAND` are absolute and set
  in the script: a `~` in a value from an `env:` block is never expanded, ssh
  would not find the pinned host keys, and strict checking would fail with "No
  ED25519 host key is known". Only the step that pushes sees the key, and it is
  never printed.
- **Dry run**: renders and checks as above, downloading the `.sha256` files, and
  pushes nothing, so the release for the tag must exist. To rehearse on a branch
  pass the last release's `tag`.

### Inputs

| Input               | Default                                               | Meaning                                                                                                        |
| ------------------- | ----------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| `ssh-key`           | `''`                                                  | Private key of an AUR account that maintains the package. Required unless `dry-run`.                           |
| `name`              | the repository's name                                 | Upstream name, as the assets are named. The package is `<name>-bin`.                                           |
| `package`           | the name                                              | The Cargo package to read, a member of the workspace in `working-directory`.                                   |
| `working-directory` | `.`                                                   | Where `cargo metadata` runs.                                                                                   |
| `version`           | the tag without its v                                 | Package version: digits and letters with `.`, `_` and `+`, no hyphen.                                          |
| `tag`               | `github.ref_name`                                     | The release tag, `vX.Y.Z`.                                                                                     |
| `description`       | Cargo's `description` and ` (binary release)`         | One-line description, used as given.                                                                           |
| `url`               | Cargo's `homepage`, else `repository`, else GitHub    | Package homepage.                                                                                              |
| `license`           | Cargo's `license`, split at `OR`                      | Whitespace-separated SPDX identifiers (an Arch `license` array).                                               |
| `maintainer`        | the first of Cargo's `authors`                        | The `# Maintainer:` header, and the copyright holder of the AUR repository's `LICENSE`.                        |
| `binaries`          | Cargo's bin targets, else the name                    | Whitespace-separated binaries in the tarball to install in `/usr/bin`.                                         |
| `depends`           | `[package.metadata.kryptic.aur]` `depends`            | Whitespace-separated Arch packages needed at run time, each with an optional constraint such as `glibc>=2.39`. |
| `optdepends`        | `[package.metadata.kryptic.aur]` `optdepends`         | Optional dependencies, one `package: reason` per line.                                                         |
| `completions`       | `[package.metadata.kryptic]` `completions`, `false`   | `true` installs bash, zsh and fish completions from `<binary> --completions <shell>`.                          |
| `man`               | `[package.metadata.kryptic]` `man`, `false`           | `true` installs the man page from `<binary> --man`, `dir` every page from `<binary> --man-dir <DIR>`.          |
| `doc-binaries`      | `[package.metadata.kryptic]` `doc-binaries`, the name | Whitespace-separated binaries `completions` and `man` run, each among `binaries`.                              |
| `pkgrel`            | `1`                                                   | The generated PKGBUILD's `pkgrel`. A template sets its own.                                                    |
| `asset`             | `{NAME}-v{VERSION}-{ARCH}-unknown-linux-gnu.tar.gz`   | Asset name; `{VERSION}` and `{ARCH}` are required, `{NAME}` is the name.                                       |
| `arches`            | `x86_64 aarch64`                                      | Whitespace-separated architectures the release ships a tarball and `.sha256` for: `x86_64`, `aarch64` or both. |
| `template`          | `''`                                                  | Path of a `PKGBUILD-bin.in` to use instead of generating one.                                                  |
| `files`             | `''`                                                  | Whitespace-separated files that go beside the PKGBUILD and into the AUR repository; not a `LICENSE`.           |
| `image`             | see `action.yml`                                      | Arch image `.SRCINFO` is written in, pinned by digest.                                                         |
| `dry-run`           | `false`                                               | Render and check; push nothing.                                                                                |

### Outputs

| Output      | Meaning                                                                                |
| ----------- | -------------------------------------------------------------------------------------- |
| `pkgname`   | The AUR package, always `<name>-bin`.                                                  |
| `pkgver`    | The version in the `.SRCINFO`.                                                         |
| `pkgrel`    | The release number in the `.SRCINFO`.                                                  |
| `directory` | Absolute path of the directory the files were rendered into, under `RUNNER_TEMP`.      |
| `pkgbuild`  | Absolute path of the rendered `PKGBUILD`.                                              |
| `srcinfo`   | Absolute path of the `.SRCINFO`.                                                       |
| `pushed`    | `true` when a commit was pushed, `false` for a dry run or when the AUR was up to date. |

Which repos fit which mode, from their `pkg/aur/PKGBUILD-bin.in` today:

- **Generated**: tmxr, gatr, hrdr, hudr, infr, sqeel, krypt, crcbl, gpur, hodl,
  lyr, hjkl, and inbx and pikr with `arches: x86_64` (they ship no aarch64
  tarball). They differ only in description, `url`, `depends`, `optdepends`,
  `binaries` (inbx installs two) and whether the binary writes its own
  completions and man page (`completions: 'true'`, `man: 'true'`).
- **Template**: grft (an `install=` script, passed in `files`), dsplr (installs
  completions and a man page that ship as files in the tarball, not generated by
  the binary) and buffr (an `/opt` tree, symlinks, a desktop file and icon; its
  assets are named `buffr-<version>-<arch>.tar.gz`, so it also passes
  `asset: buffr-{VERSION}-{ARCH}.tar.gz`).

```yaml
aur:
  needs: [publish-github-release]
  runs-on: ubuntu-latest
  environment: release
  if: ${{ !contains(github.ref_name, '-') }}
  steps:
    - uses: actions/checkout@v7
    # The rest comes from the tmxr-cli package's Cargo.toml.
    - uses: kryptic-sh/actions/aur-bin@v0.11.1
      with:
        ssh-key: ${{ secrets.AUR_SSH_KEY }}
        package: tmxr-cli
        files: pkg/aur/.gitignore
```

The `if:` skips prerelease tags, which the action refuses: a skipped job reports
`skipped`, so a verdict job that requires every result to be `success` must
allow that one. `environment: release` is where the `AUR_SSH_KEY` secret lives.
Pass `tag` explicitly when the job can run on a branch (a `workflow_dispatch`),
as for `alpine-apk`.

## brew-tap

Publishes a release's prebuilt macOS (and optionally Linux) binaries as a
Homebrew formula in `kryptic-sh/homebrew-tap`, at `Formula/<name>.rb`. For each
target in `targets` (`aarch64-apple-darwin` alone by default: macOS for Apple
Silicon) it reads the checksum from the release's `<asset>.sha256` file,
downloaded with `curl -fsSL` (a missing file, an empty one or an error page
fails the action; none is ever taken for a checksum), renders the formula, and
runs `brew style` on it. The caller's job is a plain `ubuntu-latest` job, which
has Homebrew installed (the action looks for `brew` on the `PATH`, then in
`$HOMEBREW_PREFIX` (default `/home/linuxbrew/.linuxbrew`, where Ubuntu runners
have it off the `PATH`), and fails if it finds none: a formula that was not
styled is not published), after `actions/checkout`: the package's metadata comes
from its `Cargo.toml` (see
[Package metadata from Cargo](#package-metadata-from-cargo)).

The release's assets are one tarball per target, named by the `asset` input
(default `<name>-v<version>-<target>.tar.gz`), each with a `.sha256` asset
beside it, holding the binaries at their top level.

`targets` holds `aarch64` for each OS it names, and `x86_64` as well for Linux;
macOS may leave out `x86_64` (Apple Silicon alone) but never `aarch64`, so an
Intel-only list fails. A list for Apple Silicon alone has `aarch64-apple-darwin`
as its only target: a formula for both OSes needs both macOS architectures (see
the generated formula below), so `aarch64-apple-darwin` with the Linux targets
fails too. A release that still ships Intel macOS passes
`targets: aarch64-apple-darwin x86_64-apple-darwin`.

- **Generated formula** (the default): from `name`, `version`, `description`,
  `homepage`, `license`, `binaries`, `completions`, `man`, `doc-binaries`,
  `asset` and `targets`, the metadata from the package's `Cargo.toml` when its
  input is empty. Before `brew style` runs, the description is checked against
  Homebrew's rules for `desc`, transcribed from its `desc_helper.rb`, and a
  failure names the rule: no leading or trailing whitespace; "command-line",
  never "command line" or "commandline"; no leading A, An or The; a capital
  first letter unless the first word is iOS, iPhone or macOS; not starting with
  the formula's name (with or without its hyphens, or with spaces between its
  letters); no full stop at the end unless it ends in "etc."; at most 80
  characters. That check covers those rules only: `brew style` stays the final
  word, and alone catches an emoji or other Unicode symbol. A crate whose
  description cannot follow them sets `description` in
  `[package.metadata.kryptic.brew]`, which is used in its place. It installs
  each binary in `bin`, optionally the binaries' completions and man pages (see
  [Completions and man pages](#completions-and-man-pages)), and tests that
  `<name> --version` prints the formula's version. Several `license` identifiers
  mean any of them (`license any_of: [...]`). The url and sha256 of each OS are
  chosen with `if Hardware::CPU.arm?` ... `else` ... `end` (aarch64 first), not
  with `on_arm` and `on_intel` blocks: `brew style` (the
  `FormulaAudit/ComponentsOrder` cop) refuses `url` and `sha256` inside those.
  Homebrew loads a formula on every OS and refuses the whole tap if one has no
  URL there, so a formula for one OS keeps the `if`/`else` at the top level with
  `depends_on :macos` (or `:linux`), and one for both puts one in an `on_macos`
  block and one in an `on_linux` block, so every OS has its URLs. A formula for
  `aarch64-apple-darwin` alone has no branch at all: its one `url`, `version`
  and `sha256` sit among the header fields (in the order the
  `FormulaAudit/ComponentsOrder` cop asks for), so every machine Homebrew loads
  it on finds a URL, and `depends_on arch: :arm64` and `depends_on :macos` keep
  it to Apple Silicon. `brew style` refuses a `url` directly inside `on_macos`,
  which is why a formula for both OSes cannot leave out Intel macOS. For tmxr's
  inputs the result installs and tests what tmxr's own `pkg/homebrew/tmxr.rb.in`
  filled in does (`tests/brew-tap.sh` compares the header fields, the `install`
  and `test` blocks and the url and sha256 pairs, not the layout nor the check
  that no completions or man page is empty).
- **`template`**: a repo's own formula template, with `{VERSION}` and the
  `{SHA256_AARCH64_DARWIN}`, `{SHA256_X86_64_DARWIN}`, `{SHA256_AARCH64_LINUX}`
  and `{SHA256_X86_64_LINUX}` of each target in `targets` filled in, the
  placeholders the repos use today, and `{NAME}`, `{DESCRIPTION}` (checked as
  above), `{LICENSE}` (`license {LICENSE}`) and `{HOMEPAGE}` from the values
  above. It holds a placeholder for each listed target and for no other: a
  missing one, or one left over for an unlisted target (a
  `{SHA256_X86_64_DARWIN}` when `targets` is `aarch64-apple-darwin` alone),
  fails the action, as does any other `{PLACEHOLDER}`. A Ruby `#{...}`
  interpolation is not a placeholder. The template must itself pass
  `brew style`: the repos' current templates pick the url with `on_arm` and
  `on_intel` blocks, which it refuses, so each has to move to the
  `if Hardware::CPU.arm?` layout above before it is passed here.
- **Checks**, whichever way the formula was made, on the file that is pushed:
  the class is the one Homebrew derives from `<name>` (`tmxr` is `Tmxr`), there
  is exactly one `version` line and it is the release's, there is one `url` and
  one `sha256` for each target and no other, each `url` is literally
  `https://github.com/<repository>/releases/download/v<version>/<asset>` for its
  target's asset, each `sha256` is the checksum fetched for that asset, and each
  `url` sits in its own target's branch: under `on_macos` or `on_linux` for its
  OS (or outside both when the targets are one OS's) and in the
  `if Hardware::CPU.arm?` branch or the `else` of its architecture (`on_arm` and
  `on_intel` count too), so a template that gives Apple Silicon the x86_64
  binary fails. When it is the only target, its `url` sits in no OS or CPU
  branch at all, so a template that puts it inside `if Hardware::CPU.arm?` or
  `on_macos` fails. A `url` for a target that `targets` does not list fails,
  naming the target. A template with a hard-coded version or checksum, a `url`
  that names another file or an interpolated one, or an extra `url` (a `head`
  block) fails here. A prerelease tag such as `v1.2.3-rc1` fails because the
  tap's newest version would become the prerelease. Then `brew style` runs on
  `Formula/<name>.rb`. `brew audit` is not run: it takes a formula in a tap, not
  a file.
- **Real run**: pushes to `git@github.com:kryptic-sh/homebrew-tap.git` branch
  `main` with the commit message `<name> <version>`, and does nothing when the
  file is what the tap already has. The tag must start with `v`, and `version`
  and Cargo's `version` must be the tag without it. The key is written to a mode
  600 file in a fresh directory and deleted at the end; ssh runs with
  `StrictHostKeyChecking=yes` against GitHub's host keys pinned in
  `brew-tap/known_hosts`, and with `-F /dev/null` so the runner's ssh
  configuration is ignored. The paths in `GIT_SSH_COMMAND` are absolute and set
  in the script: a `~` in a value from an `env:` block is never expanded, ssh
  would not find the pinned host keys, and strict checking would fail with "No
  ED25519 host key is known". Only the step that pushes sees the key, and it is
  never printed.
- **Dry run**: renders and checks as above, downloading the `.sha256` files, and
  pushes nothing, so the release for the tag must exist. To rehearse on a branch
  pass the last release's `tag`.

### Inputs

| Input               | Default                                                                     | Meaning                                                                                                                                                                                                              |
| ------------------- | --------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `ssh-key`           | `''`                                                                        | A deploy key with write access to the tap. Required unless `dry-run`.                                                                                                                                                |
| `name`              | the repository's name                                                       | Upstream name, as the assets are named, and the formula's name: lower-case letters, digits and hyphens.                                                                                                              |
| `package`           | the name                                                                    | The Cargo package to read, a member of the workspace in `working-directory`.                                                                                                                                         |
| `working-directory` | `.`                                                                         | Where `cargo metadata` runs.                                                                                                                                                                                         |
| `version`           | the tag without its v                                                       | Formula version: digits and letters with `.`, `_` and `+`, no hyphen.                                                                                                                                                |
| `tag`               | `github.ref_name`                                                           | The release tag, `vX.Y.Z`.                                                                                                                                                                                           |
| `description`       | `[package.metadata.kryptic.brew]` `description`, else Cargo's `description` | One-line description, following Homebrew's rules for `desc`.                                                                                                                                                         |
| `homepage`          | Cargo's `homepage`, else `repository`, else GitHub                          | Formula homepage.                                                                                                                                                                                                    |
| `license`           | Cargo's `license`, split at `OR`                                            | Whitespace-separated SPDX identifiers; several mean any of them.                                                                                                                                                     |
| `binaries`          | Cargo's bin targets, else the name                                          | Whitespace-separated binaries in the tarball to install in `bin`.                                                                                                                                                    |
| `completions`       | `[package.metadata.kryptic]` `completions`, `false`                         | `true` installs bash, zsh and fish completions from `<binary> --completions <shell>`.                                                                                                                                |
| `man`               | `[package.metadata.kryptic]` `man`, `false`                                 | `true` installs the man page from `<binary> --man`, `dir` every page from `<binary> --man-dir <DIR>`.                                                                                                                |
| `doc-binaries`      | `[package.metadata.kryptic]` `doc-binaries`, the name                       | Whitespace-separated binaries `completions` and `man` run, each among `binaries`.                                                                                                                                    |
| `asset`             | `{NAME}-v{VERSION}-{TARGET}.tar.gz`                                         | Asset name; `{VERSION}` and `{TARGET}` are required, `{NAME}` is the name.                                                                                                                                           |
| `targets`           | `aarch64-apple-darwin`                                                      | Whitespace-separated targets the release ships a tarball and `.sha256` for: `aarch64` and `x86_64` with `apple-darwin` or `unknown-linux-gnu`, both architectures of each OS named, or `aarch64-apple-darwin` alone. |
| `template`          | `''`                                                                        | Path of a formula template to use instead of generating one.                                                                                                                                                         |
| `dry-run`           | `false`                                                                     | Render and check; push nothing.                                                                                                                                                                                      |

### Outputs

| Output      | Meaning                                                                                |
| ----------- | -------------------------------------------------------------------------------------- |
| `name`      | The formula's name.                                                                    |
| `version`   | The formula's version.                                                                 |
| `directory` | Absolute path of the directory the formula was rendered into, under `RUNNER_TEMP`.     |
| `formula`   | Absolute path of the rendered formula, `<directory>/Formula/<name>.rb`.                |
| `pushed`    | `true` when a commit was pushed, `false` for a dry run or when the tap was up to date. |

Which repos fit which mode, from their `pkg/homebrew/<name>.rb.in` today (every
one ships macOS tarballs and no Linux one, so the default `asset` fits them all;
the default `targets` fits each once it ships Apple Silicon alone, and until
then it passes both macOS targets):

- **Generated**: crcbl, gpur, hjkl, hodl, inbx, krypt, lyr and pikr (a binary
  and a `--version` test), and tmxr, hrdr, infr and sqeel with
  `completions: 'true'` and `man: 'true'` (sqeel writes its man page through
  `File.write` and `man1.install`, which installs the same `man1/sqeel.1`). They
  differ only in `description` and `homepage`; the generated formula's header
  comment names the action in place of the repo's template, and the url choice
  is `if Hardware::CPU.arm?` in place of `on_arm` and `on_intel` (which
  `brew style` refuses); what the formula installs and tests is the same. Their
  templates are not used.
- **Template**: gatr and hudr (a second `test` assertion) and grft (a `caveats`
  block). Each of these three templates uses `on_arm` and `on_intel` and has to
  be rewritten to the `if Hardware::CPU.arm?` layout before `brew style` accepts
  it. buffr is a Homebrew Cask pushed to `Casks/buffr.rb`, which this action
  does not do.

```yaml
brew:
  needs: [publish-github-release]
  runs-on: ubuntu-latest
  environment: release
  if: ${{ !contains(github.ref_name, '-') }}
  steps:
    - uses: actions/checkout@v7
    # The rest comes from the tmxr-cli package's Cargo.toml.
    - uses: kryptic-sh/actions/brew-tap@v0.11.1
      with:
        ssh-key: ${{ secrets.BREW_SSH_KEY }}
        package: tmxr-cli
```

The `if:` skips prerelease tags, which the action refuses: a skipped job reports
`skipped`, so a verdict job that requires every result to be `success` must
allow that one. `environment: release` is where the `BREW_SSH_KEY` secret lives.
Pass `tag` explicitly when the job can run on a branch (a `workflow_dispatch`),
as for `alpine-apk`. A repo with a template adds
`template: pkg/homebrew/<name>.rb.in`.

## scoop-bucket

Publishes a release's prebuilt Windows zips as a Scoop manifest in
`kryptic-sh/scoop-bucket`, at `bucket/<name>.json`. For each target in `targets`
(`x86_64-pc-windows-msvc`, the manifest's `64bit`, by default, and
`aarch64-pc-windows-msvc`, its `arm64`) it reads the checksum from the release's
`<asset>.sha256` file, downloaded with `curl -fsSL` (a missing file, an empty
one or an error page fails the action; none is ever taken for a checksum),
renders the manifest and checks it. The caller's job is a plain `ubuntu-latest`
job (the action needs `jq`, which it has), after `actions/checkout`: the
package's metadata comes from its `Cargo.toml` (see
[Package metadata from Cargo](#package-metadata-from-cargo)).

The release's assets are one zip per target, named by the `asset` input (default
`<name>-v<version>-<target>.zip`), each with a `.sha256` asset beside it,
holding the binaries at the top level of the zip (the manifest has no
`extract_dir`).

- **Generated manifest** (the default): from `name`, `version`, `description`,
  `homepage`, `license`, `binaries`, `depends`, `notes`, `asset` and `targets`,
  the metadata from the package's `Cargo.toml` when its input is empty. The JSON
  is written by `jq`, so no text needs escaping, in a fixed key order
  (`version`, `description`, `homepage`, `license`, `architecture`, `depends`,
  `bin`, `notes`, `checkver`, `autoupdate`) and a fixed architecture order
  (`64bit`, then `arm64`) whatever the order of `targets`. Several `license`
  identifiers are joined with `|`, Scoop's "any of"; each of `binaries` gets
  `.exe` in `bin` (one is a string, several an array), and `depends` is a string
  or an array the same way. `checkver` is `{"github": <the repository's URL>}`
  and `autoupdate` points each architecture at the same asset with `$version` in
  place of the version and reads its hash from `$url.sha256`: every manifest the
  repos ship has both, so the output always does. For tmxr's inputs the result
  is tmxr's own `pkg/scoop/tmxr.json.in` filled in (`tests/scoop-bucket.sh`
  compares them with `jq -S`, and does the same for gatr's, which has both
  architectures, and lyr's, which has `depends`; it also shows the comparison
  failing for a missing note, a wrong checksum, a swapped pair of checksums, a
  missing dependency and another binary).
- **`template`**: a repo's own manifest template, with `{VERSION}` and the
  `{SHA256_X86_64_WINDOWS}` and `{SHA256_AARCH64_WINDOWS}` of each target in
  `targets` filled in, the placeholders the repos use today, and `{NAME}`,
  `{DESCRIPTION}`, `{LICENSE}` and `{HOMEPAGE}` from the values above, escaped
  for the JSON string they sit in. It holds a placeholder for each listed target
  and for no other: a missing one, or one left over for an unlisted target,
  fails the action, as does any other `{PLACEHOLDER}`. A template can carry what
  the inputs cannot say (`shortcuts`, `persist`, `extract_dir`...); it is pushed
  as written, not reformatted.
- **Checks**, whichever way the manifest was made, on the file that is pushed:
  it is valid JSON and an object; `version`, `description` and `homepage` are
  non-empty strings, `license` a non-empty string (or an object with an
  `identifier`) and `bin` a file name or a non-empty array of file names and
  `[exe, alias]` arrays (never a bare extension; a `bin` inside each
  `architecture` entry alone does not count); `version` is the release's;
  `architecture` has exactly the keys of `targets` (`64bit`, `arm64`); each
  entry's `url` is literally
  `https://github.com/<repository>/releases/download/v<version>/<asset>` for the
  asset of the target **of its own key** and its `hash` is the checksum fetched
  for that asset, so a manifest that gives Windows on Arm the x86_64 zip fails
  even when each hash is its url's. When `checkver` is there it is
  `{"github": <the repository's URL>}`, the only form the repos use. When
  `autoupdate` is there, its `architecture` has the same keys with the same
  assets under `$version`, its `hash` url is `$url.sha256`, and it has no `url`
  of its own and no `hash` per architecture, so the bucket's own autoupdate
  cannot move users to another file. A template with a hard-coded version or
  checksum, an invalid or missing field, a `url` that names another file, or an
  architecture the targets do not list fails here. A prerelease tag such as
  `v1.2.3-rc1` fails because the bucket's newest version would become the
  prerelease. The manifest is not run through `scoop checkver` or installed:
  nothing on the runner is Scoop.
- **Real run**: pushes to `git@github.com:kryptic-sh/scoop-bucket.git` branch
  `main` with the commit message `<name> <version>`, and does nothing when the
  file is what the bucket already has. The tag must start with `v`, and
  `version` and Cargo's `version` must be the tag without it. The key is written
  to a mode 600 file in a fresh directory and deleted at the end; ssh runs with
  `StrictHostKeyChecking=yes` against GitHub's host keys pinned in
  `scoop-bucket/known_hosts`, and with `-F /dev/null` so the runner's ssh
  configuration is ignored. The paths in `GIT_SSH_COMMAND` are absolute and set
  in the script (see `brew-tap` for why). Only the step that pushes sees the
  key, and it is never printed.
- **Dry run**: renders and checks as above, downloading the `.sha256` files, and
  pushes nothing, so the release for the tag must exist. To rehearse on a branch
  pass the last release's `tag`.

### Inputs

| Input               | Default                                            | Meaning                                                                                                                                                                     |
| ------------------- | -------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `ssh-key`           | `''`                                               | A deploy key with write access to the bucket. Required unless `dry-run`.                                                                                                    |
| `name`              | the repository's name                              | Upstream name, as the assets are named, and the manifest's name: lower-case letters, digits and `.`, `_`, `+`, `-`.                                                         |
| `package`           | the name                                           | The Cargo package to read, a member of the workspace in `working-directory`.                                                                                                |
| `working-directory` | `.`                                                | Where `cargo metadata` runs.                                                                                                                                                |
| `version`           | the tag without its v                              | Manifest version: digits and letters with `.`, `_` and `+`, no hyphen. The release read is `v<version>`, so a dry run with a `version` other than the tag's reads that one. |
| `tag`               | `github.ref_name`                                  | The release tag, `vX.Y.Z`.                                                                                                                                                  |
| `description`       | Cargo's `description`                              | One-line description.                                                                                                                                                       |
| `homepage`          | Cargo's `homepage`, else `repository`, else GitHub | Manifest homepage.                                                                                                                                                          |
| `license`           | Cargo's `license`, split at `OR`                   | Whitespace-separated SPDX identifiers, joined with a bar.                                                                                                                   |
| `binaries`          | Cargo's bin targets, else the name                 | Whitespace-separated binaries in the zip to put on the `PATH`, without `.exe`.                                                                                              |
| `depends`           | `[package.metadata.kryptic.scoop]` `depends`       | Whitespace-separated Scoop packages to install first, `name` or `bucket/name`.                                                                                              |
| `notes`             | `[package.metadata.kryptic.scoop]` `notes`         | One line shown after installing (no newline).                                                                                                                               |
| `asset`             | `{NAME}-v{VERSION}-{TARGET}.zip`                   | Asset name; `{VERSION}` and `{TARGET}` are required, `{NAME}` is the name.                                                                                                  |
| `targets`           | `x86_64-pc-windows-msvc`                           | Whitespace-separated targets the release ships a zip and `.sha256` for: `x86_64-pc-windows-msvc` (`64bit`) and `aarch64-pc-windows-msvc` (`arm64`).                         |
| `template`          | `''`                                               | Path of a manifest template to use instead of generating one.                                                                                                               |
| `dry-run`           | `false`                                            | Render and check; push nothing.                                                                                                                                             |

### Outputs

| Output      | Meaning                                                                                   |
| ----------- | ----------------------------------------------------------------------------------------- |
| `name`      | The manifest's name.                                                                      |
| `version`   | The manifest's version.                                                                   |
| `directory` | Absolute path of the directory the manifest was rendered into, under `RUNNER_TEMP`.       |
| `manifest`  | Absolute path of the rendered manifest, `<directory>/bucket/<name>.json`.                 |
| `pushed`    | `true` when a commit was pushed, `false` for a dry run or when the bucket was up to date. |

Which repos fit which mode, from their `pkg/scoop/<name>.json.in` today (every
one but buffr ships `<name>-v<version>-x86_64-pc-windows-msvc.zip`, and gatr
also `-aarch64-pc-windows-msvc.zip`, with the binary at the top level of the
zip):

- **Generated**: crcbl, gpur, hjkl, krypt and sqeel (a binary; they differ in
  `description` and `homepage`, which is a site for crcbl, hjkl and sqeel),
  grft, hrdr, hudr, infr and tmxr with `notes`, lyr and pikr with `depends` (a
  font from the `nerd-fonts` bucket), and gatr with `targets` of both
  architectures and `notes`. The tests fill tmxr's, gatr's and lyr's templates
  and compare them with the generated manifest; the others were compared by
  reading, and differ from those only in text. The key order differs (pikr's
  template lists `depends` before `architecture`), the content does not.
- **Neither**: buffr. Its zips are named `buffr-<version>-x64.zip` and
  `-arm64.zip` (no `v`, no target triple), which `asset` cannot say, and its
  manifest has `shortcuts`; the action fetches the checksums under `asset` and
  `targets`, so a template alone does not help. See
  [the backlog item](docs/backlog/buffr-own-publish-steps.md).

```yaml
scoop:
  needs: [publish-github-release]
  runs-on: ubuntu-latest
  environment: release
  if: ${{ !contains(github.ref_name, '-') }}
  steps:
    - uses: actions/checkout@v7
    # The rest, notes included, comes from the tmxr-cli package's Cargo.toml.
    - uses: kryptic-sh/actions/scoop-bucket@v0.11.1
      with:
        ssh-key: ${{ secrets.SCOOP_SSH_KEY }}
        package: tmxr-cli
```

The `if:` skips prerelease tags, which the action refuses: a skipped job reports
`skipped`, so a verdict job that requires every result to be `success` must
allow that one. `environment: release` is where the `SCOOP_SSH_KEY` secret
lives. Pass `tag` explicitly when the job can run on a branch (a
`workflow_dispatch`), as for `alpine-apk`. A repo with a template adds
`template: pkg/scoop/<name>.json.in`.

## cargo-deny, cargo-audit and machete

Three small actions that install one cargo tool at an exact version and run it
with the repository's own configuration. The caller checks out the repository
and has `cargo` on `PATH` (a runner's preinstalled Rust does); the actions
install no toolchain.

- **Pinned install.** The tool's prebuilt binary is installed by
  `taiki-e/install-action`, itself pinned by commit sha in each `action.yml`,
  which checks the download against the checksum in its own manifest. This is
  what infr's and crcbl's workflows do; it takes seconds where `cargo install`
  compiles for minutes. The version is an input whose default, in the action's
  `action.yml`, is the one the action was tested with. It must be exact
  (`1.2.3`): `latest`, a partial version such as `0.22` and a list are refused
  before anything is installed, because install-action reads each of them as
  "whatever is newest". A version that is exact but missing from
  install-action's manifest fails too (`fallback: none`) rather than being
  fetched with no checksum to check it against. Nothing is cached: the binary is
  downloaded and verified on every run.
- **The repo's own configuration**: `deny.toml` for `cargo-deny`,
  `.cargo/audit.toml` (and any `ignore` list in it) for `cargo-audit`, and
  `[package.metadata.cargo-machete]` in each `Cargo.toml` for `machete`. Nothing
  is passed on a command line, so a repo's ignores live in its tree.
- **`cargo-deny`** runs `cargo deny --all-features check`: every check, as the
  org's CI jobs do. It fetches the RustSec advisory database as it runs, so a
  quiet repository meets a new advisory on a scheduled run.
- **`cargo-audit`** runs `cargo audit` over the `Cargo.lock` in the working
  directory, fetching the advisory database as it runs. It fails only on a
  vulnerability: an unmaintained or yanked crate is a warning, and `cargo-deny`
  is where those are judged. A repository that does not track `Cargo.lock`
  (libraries often do not) needs a `cargo generate-lockfile` step before this
  action, or there is nothing to audit. A second lockfile, such as a fuzz
  crate's, is a second step with its directory as `working-directory`.
- **`machete`** runs `cargo machete`, which reads manifests and sources without
  building anything, and fails on a dependency nothing uses.

Each takes the same two inputs and has no outputs.

### Inputs

| Input               | Default                       | Meaning                                                                         |
| ------------------- | ----------------------------- | ------------------------------------------------------------------------------- |
| `version`           | see the action's `action.yml` | Exact tool version, `MAJOR.MINOR.PATCH`. Anything else fails before installing. |
| `working-directory` | `.`                           | Directory to run in: the workspace root, or a crate with its own lockfile.      |

```yaml
deps:
  runs-on: ubuntu-latest
  timeout-minutes: 15
  steps:
    - uses: actions/checkout@<sha> # vX.Y.Z
      with:
        persist-credentials: false
    - uses: kryptic-sh/actions/cargo-deny@v0.11.1
    - uses: kryptic-sh/actions/cargo-audit@v0.11.1
    - uses: kryptic-sh/actions/machete@v0.11.1
```

The check actions, `miri` and the packaging actions call the scripts in `lib/`
through a relative path, so a caller must use the repository at one ref, as
`uses: kryptic-sh/actions/<name>@<tag>` does.

## rust-setup

Installs a Rust toolchain and caches cargo's registry and `target/`. It wraps
`actions-rust-lang/setup-rust-toolchain`, pinned by commit sha in its
`action.yml` (which also holds the `rust-cache` version that action uses), the
step the org's workflows repeat in every job.

- **Which toolchain wins.** The first that exists: the `toolchain` input, then
  the nearest `rust-toolchain.toml` or `rust-toolchain` at or above
  `working-directory`, then `stable`. The search stops at the workspace root,
  which is this action's choice (rustup itself walks up to `/`). The log says
  which one won, and an input that overrides a file is noted, with the directory
  it applies to:
  `::notice::toolchain 'stable' overrides /home/runner/work/app/app/rust-toolchain.toml in . only`.
- **A toolchain file is installed by rustup.** The action runs a bare
  `rustup toolchain install` in the file's directory, which adds the file's
  `components` and `targets` but leaves an installed channel as it is, then a
  named `rustup toolchain install` of the toolchain rustup resolved there, which
  syncs the channel to its latest release. A moving channel (`stable`, `beta`,
  `nightly`, a minor version such as `1.85`) is thereby up to date, and a
  runner's older preinstalled one is not the one tested. A file naming a
  toolchain by `path` is left alone. A file naming a toolchain made with
  `rustup toolchain link` is not supported: the named install fails for a
  toolchain rustup did not install, so use `path` (or a `toolchain` input and no
  file) for those. Give the file `profile = "minimal"`: a file read without one
  installs rustup's default profile, with the documentation.
- **Runners.** The self-test runs it with a toolchain file on `ubuntu-latest`
  and `windows-latest`. Under Git Bash the directory it hands to
  `setup-rust-toolchain` and to its own install step is converted to a native
  path with `cygpath -m`, which a Git Bash path such as `/d/a/app/app` is not.
  macOS is not in the self-test: callers' jobs use it there, but nothing here
  runs it.
- **An input only applies inside `working-directory`.** It installs the
  toolchain and sets a `rustup override` for that directory, so other
  directories of the job still follow their own files and the runner's default.
  Passing `toolchain: stable` out of habit is how a repo that pins its channel
  ends up testing another one, so leave it out unless the job needs a different
  channel on purpose, as [`miri`](#miri) does. That override, and the one set
  when there is no file, stay in place for the later steps of the job in that
  directory, and on a self-hosted runner for later jobs; they are not unset.
- **`RUSTUP_TOOLCHAIN` wins over all of it.** A job that sets it runs cargo on
  that toolchain whatever the input, files and overrides say; the action warns
  when it is set, and does not change it.
- **Warnings.** `build-warnings` is exported as `CARGO_BUILD_WARNINGS` and
  defaults to `deny`, as `setup-rust-toolchain` v2 does; cargo 1.97 and later
  honour it, and an older cargo ignores it, so there a warning never fails the
  build. `rustflags` is exported as `RUSTFLAGS` and is empty by default, which
  leaves `build.rustflags` in the repo's cargo config in charge. A
  `CARGO_BUILD_WARNINGS` or `RUSTFLAGS` the job already sets wins over both
  inputs, and so does one an earlier call exported, so a second call in a job
  cannot change them. Pass `build-warnings: ''` to leave it unset. The action
  also sets `CARGO_INCREMENTAL=0`, `CARGO_TERM_COLOR=always` and the other
  defaults of `setup-rust-toolchain`.
- **No `rustup update`.** The org's workflows run
  `rustup update --no-self-update stable` after installing; installing a named
  channel already brings it to its latest release.
- **Cache.** On by default, through `rust-cache`, keyed by the job; `cache-key`
  adds to the key, `cache-shared-key` replaces it so jobs can share a cache, and
  `cache-save-if: 'false'` restores without saving. `cache: 'false'` turns it
  off, for a job that sets its own `rust-cache` step.

### Inputs

| Input               | Default | Meaning                                                                                 |
| ------------------- | ------- | --------------------------------------------------------------------------------------- |
| `toolchain`         | `''`    | Toolchain to install (`stable`, `nightly`, `1.95.0`). Empty follows the toolchain file. |
| `components`        | `''`    | Comma-separated components, such as `rustfmt,clippy`.                                   |
| `targets`           | `''`    | Comma-separated target triples.                                                         |
| `build-warnings`    | `deny`  | `CARGO_BUILD_WARNINGS`: `deny`, `warn` or `allow`; empty leaves it unset.               |
| `rustflags`         | `''`    | `RUSTFLAGS`; empty leaves it unset.                                                     |
| `working-directory` | `.`     | Directory holding the toolchain file, and the workspace to cache.                       |
| `cache`             | `true`  | Cache cargo with `rust-cache`.                                                          |
| `cache-key`         | `''`    | Extra `rust-cache` key beside the job-based one.                                        |
| `cache-shared-key`  | `''`    | `rust-cache` key used instead of the job-based one.                                     |
| `cache-save-if`     | `true`  | `false` restores the cache and never saves it.                                          |

### Outputs

| Output          | Meaning                                                |
| --------------- | ------------------------------------------------------ |
| `rustc-version` | What `rustc --version` reports in `working-directory`. |
| `cargo-version` | What `cargo --version` reports in `working-directory`. |

```yaml
clippy:
  runs-on: ubuntu-latest
  timeout-minutes: 15
  steps:
    - uses: actions/checkout@<sha> # vX.Y.Z
      with:
        persist-credentials: false
    - uses: kryptic-sh/actions/rust-setup@v0.11.1
      with:
        components: clippy
    - run: cargo clippy --all-targets --locked -- -D warnings
```

## rust-checks

A Rust workspace's standard checks in one job, so a repository can run one CI
job per OS instead of a job per check. It sets up the toolchain as
[`rust-setup`](#rust-setup) does, installs cargo-nextest, and runs each check as
a step of its own, in this order:

| Check                 | Command                                                                                                                                                                              | Runs                              |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------- |
| `fmt`                 | `cargo fmt --all -- --check`, or `cargo <fmt-alias> --check` with `fmt-alias` (below)                                                                                                | with `fmt: 'true'`                |
| `doc`                 | `cargo doc --workspace --no-deps --locked --keep-going <features>`, `doc-rustdocflags` in `RUSTDOCFLAGS`                                                                             | with `doc: 'true'`                |
| `audit`               | `cargo audit`                                                                                                                                                                        | with `audit: 'true'`              |
| `deny`                | `cargo deny --all-features check`                                                                                                                                                    | with `deny: 'true'`               |
| `machete`             | `cargo machete`                                                                                                                                                                      | with `machete: 'true'`            |
| `clippy`              | `cargo clippy --workspace --all-targets --locked <extra-clippy-args> -- -D warnings`, without `--workspace` when the arguments select packages or already name the workspace (below) | always                            |
| `clippy-feature-sets` | the same, once per line of `clippy-feature-sets`                                                                                                                                     | when `clippy-feature-sets` is set |
| `clippy-targets`      | the same, with `--target <triple>`, once per target in `clippy-targets`                                                                                                              | when `clippy-targets` is set      |
| `build`               | `cargo build --workspace --locked <features>`                                                                                                                                        | always                            |
| `nextest`             | `cargo nextest run --workspace --locked <features> <nextest-args>`                                                                                                                   | always                            |
| `doc-tests`           | `cargo test --doc --workspace --locked <features>`                                                                                                                                   | unless `doc-tests: 'false'`       |

- **A failing check does not stop the others.** Every check runs once setup has
  succeeded, whatever the checks before it did, so one red run shows every
  failure. The action's last step fails if any check failed, naming them
  (`::error::rust-checks: failed: fmt nextest`), and the `failed-checks` output
  lists them.
- **A failed setup is `setup`.** Setup is the steps `pins` (check the tool
  versions and the fmt-alias, feature, nextest and clippy-targets inputs),
  `resolve` (which toolchain), `sync` (bring a toolchain file's channel up to
  date), `install` (the toolchain, any `clippy-targets`, and the cache restore)
  and `tools` (install them). If one
  fails, no check runs, the last step fails naming that step
  (`::error::rust-checks: setup failed at its 'install' step, so no check ran`),
  `failed-checks` is `setup`, `setup-step` names the step and `setup-ok` is
  `false`. A cache that cannot be restored is not a setup failure: `rust-cache`
  logs an error and carries on, so the job builds from cold.
- **The caller's later steps need `!cancelled()`.** When a check fails, the
  action's step fails, so a later step with the default `if` (`success()`) is
  skipped. A step that should run anyway, such as a repo's own test suite on the
  same build, takes
  `if: ${{ !cancelled() && steps.<id>.outputs.setup-ok == 'true' }}`: it runs
  after a failed check, and not after a failed setup, when there is no toolchain
  to run it with. The job still fails, from the action's step. When the action's
  step is itself skipped, its outputs, `setup-ok` included, are empty, not
  `false`.
- **Setup is `rust-setup`'s**: the same steps, the same toolchain choice
  (`toolchain`, then the nearest `rust-toolchain.toml`, then `stable`), the same
  pinned `setup-rust-toolchain`, `CARGO_BUILD_WARNINGS=deny`, `rustflags` and
  `rust-cache` keyed by the job, the runner's OS and architecture.
  `tests/rust-checks.sh` fails when the two differ in anything but the lines it
  lists. `clippy` is always installed, `rustfmt` with `fmt`, and
  `clippy-targets` as the toolchain's extra targets.
  `save-if: ${{ github.ref == 'refs/heads/main' }}` saves the cache from `main`
  only, and `cache-on-failure: 'false'` skips saving it from a failed job.
- **Pinned tools.** cargo-nextest is installed at `nextest-version`, and
  cargo-audit, cargo-deny and cargo-machete, when their check is on, at
  `audit-version`, `deny-version` and `machete-version`. Each of those left
  empty means the version the
  [`cargo-audit`, `cargo-deny` and `machete`](#cargo-deny-cargo-audit-and-machete)
  actions default to, so that default lives in one place. Every version must be
  exact, and all are installed by `taiki-e/install-action` against its
  manifest's checksums, as those actions do. Each check reads the repo's own
  configuration (`deny.toml`, `.cargo/audit.toml`,
  `[package.metadata.cargo-machete]`).
- **Formatting through an alias.** `fmt-alias` names a cargo alias the repo
  defines in `.cargo/config.toml`, and the fmt check then runs
  `cargo <alias> --check` in `working-directory`, so the repo and CI share one
  set of rustfmt options. For one import per line, the repo has
  `fmtv = "fmt --all -- --config imports_layout=Vertical"` under `[alias]`, and
  the caller passes `fmt: 'true'` and `fmt-alias: fmtv`. The name is a letter,
  then ASCII letters, digits, `_` or `-`; anything else, and `fmt` in any letter
  case (cargo's own command, which would not apply the repo's options), fails
  setup at its `pins` step. A name cargo does not know fails the check.
  `fmt-alias` is ignored while `fmt` is off.
- **Docs.** The doc check passes `--keep-going` (cargo 1.74 or later), so one
  run reports the broken links of every crate, and adds `doc-rustdocflags`
  (default `-D warnings`) to the job's `RUSTDOCFLAGS`, for that check only: a
  repo that denies only some lints passes, say,
  `-D rustdoc::broken_intra_doc_links -D rustdoc::private_intra_doc_links`.
- **Clippy arguments.** `extra-clippy-args` is added to every clippy run (such
  as `--all-features`), and each non-blank line of `clippy-feature-sets` is one
  more run with that line added (`--features profile`, `--no-default-features`).
  Both are split on whitespace with no quoting, and a `--` in either is refused:
  the action passes `-D warnings` itself. Lints beyond that belong in the
  workspace's `[lints]` table. All the feature-set runs are one step; every line
  runs, and each failing one is named. A run whose arguments select packages
  (`-p`, `--package`) leaves out `--workspace`, which would otherwise check
  every member: `-p my-cli --features profile` checks `my-cli` alone. So does a
  run whose arguments already name the workspace (`--workspace`, or its alias
  `--all`), as cargo refuses a second `--workspace`. `clippy-targets` is a
  comma- or whitespace-separated list of Rust target triples (ASCII letters,
  digits, `_` or `-`, starting with a letter or digit); each target is installed
  with the toolchain and checked in one `clippy-targets` step with
  `--target <triple>` and `extra-clippy-args`, carrying on past a failed target
  so every failing target is named. Anything else fails setup at its `pins`
  step.
- **Features.** `<features>` above is what `features`, `all-features` and
  `no-default-features` select, the same for the doc, build, nextest and
  doc-tests checks, and nothing when they are left empty and `false`. `features`
  is a list of ASCII feature names (`name`, `package/name` or `package?/name`)
  separated by commas or whitespace, passed as one `--features`; anything else
  is refused, Unicode feature names included. `all-features` is refused beside
  either of the others, which it would override. Clippy does not take them: its
  features come from `extra-clippy-args` and `clippy-feature-sets` alone, so a
  repo that tests with `all-features: 'true'` lints the same code with
  `extra-clippy-args: --all-features`. A refused input fails setup at its `pins`
  step, so no check runs.
- **nextest arguments.** `nextest-args` is added to `cargo nextest run` alone,
  such as `--no-fail-fast` to run every test after one fails, split on
  whitespace with no quoting. Before any `--` (what follows goes to the test
  binaries), arguments that select packages or the workspace (`-p`, `--package`,
  `--workspace`, `--all`, `--exclude`, `--manifest-path`) are refused, as every
  check runs over the workspace in `working-directory`, and so are arguments
  that select features (`-F`, `--features`, `--all-features`,
  `--no-default-features`), which are the feature inputs' to set.
- **`--locked` everywhere**, so the repo must track `Cargo.lock`. nextest fails
  a workspace with no tests, and `cargo test --doc` one with no library target;
  turn `doc-tests` off for a workspace of binaries.
- **Environment.** Variables the job sets in `env` reach every step of the
  action, and so do those on the action's own step (`env:` beside `uses:`), for
  that step only. Set in the job what the caller's own cargo steps need as well
  (`RUSTFLAGS`, `CARGO_BUILD_WARNINGS`, a feature's variable), so the action and
  those steps build the same way and reuse one build. `rustflags` sets
  `RUSTFLAGS` for the action and the rest of the job, as in `rust-setup`; left
  empty, `build.rustflags` in the repo's cargo config applies
  (`target-cpu=native`, say). A `RUSTFLAGS` or `CARGO_BUILD_WARNINGS` the job or
  the step sets wins over `rustflags` and the action's `deny`. Variables whose
  names start with `CARGO`, `RUST`, `CC`, `CFLAGS`, `CXX` or `CMAKE` are part of
  the cache key.
- **`PATH` is only added to.** The setup and the tool install add directories
  through `GITHUB_PATH` (cargo's `bin`, when rustup has to be installed, and
  install-action's), which puts them in front of `PATH`, and never set `PATH`
  itself, so a tool the caller installed before the action, such as `glslc` for
  a build script, is still found by the checks and by the steps after it.
- **Runners.** The self-test runs it on `ubuntu-latest`, `macos-latest` and
  `windows-latest`. Give `working-directory` as a path relative to the
  workspace: it is every check's working directory, which on Windows must be a
  native path. cargo-audit's Windows release is a zip, which install-action
  unpacks with `unzip` or, where there is none (as on `windows-latest`), with
  `7z`; a Windows runner with neither fails the install when `audit` is on.

### Inputs

| Input                 | Default                       | Meaning                                                                                   |
| --------------------- | ----------------------------- | ----------------------------------------------------------------------------------------- |
| `toolchain`           | `''`                          | Toolchain to install; empty follows the toolchain file, then `stable`.                    |
| `working-directory`   | `.`                           | The workspace root: where every check runs, and the workspace to cache.                   |
| `fmt`                 | `false`                       | Check formatting (installs `rustfmt`).                                                    |
| `fmt-alias`           | `''`                          | A cargo alias the fmt check runs, as `cargo <alias> --check`.                             |
| `doc`                 | `false`                       | Build the docs with `--keep-going`.                                                       |
| `doc-rustdocflags`    | `-D warnings`                 | Added to the job's `RUSTDOCFLAGS` for the doc check; empty adds none.                     |
| `audit`               | `false`                       | Run cargo-audit.                                                                          |
| `audit-version`       | `''`                          | Exact cargo-audit version; empty is the `cargo-audit` action's default.                   |
| `deny`                | `false`                       | Run cargo-deny.                                                                           |
| `deny-version`        | `''`                          | Exact cargo-deny version; empty is the `cargo-deny` action's default.                     |
| `machete`             | `false`                       | Run cargo-machete.                                                                        |
| `machete-version`     | `''`                          | Exact cargo-machete version; empty is the `machete` action's default.                     |
| `features`            | `''`                          | Features for doc, build, nextest and the doc tests, as one `--features`.                  |
| `all-features`        | `false`                       | `--all-features` for doc, build, nextest and the doc tests.                               |
| `no-default-features` | `false`                       | `--no-default-features` for doc, build, nextest and the doc tests.                        |
| `extra-clippy-args`   | `''`                          | Cargo arguments added to every clippy run.                                                |
| `clippy-feature-sets` | `''`                          | One more clippy run per non-blank line, with that line's arguments added.                 |
| `clippy-targets`      | `''`                          | Rust target triples to install and check with `--target`, comma- or whitespace-separated. |
| `doc-tests`           | `true`                        | Run the doc tests.                                                                        |
| `nextest-args`        | `''`                          | Arguments added to `cargo nextest run`, such as `--no-fail-fast`.                         |
| `nextest-version`     | see the action's `action.yml` | Exact cargo-nextest version, `MAJOR.MINOR.PATCH`.                                         |
| `rustflags`           | `''`                          | `RUSTFLAGS`; empty leaves it unset.                                                       |
| `cache`               | `true`                        | Cache cargo with `rust-cache`.                                                            |
| `cache-on-failure`    | `true`                        | `false` does not save the cache from a failed job.                                        |
| `save-if`             | `true`                        | `false` restores the cache and never saves it.                                            |

### Outputs

| Output          | Meaning                                                                                                                                                                                                                          |
| --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `setup-ok`      | `true` when every setup step succeeded, else `false`; empty when the action's step was skipped.                                                                                                                                  |
| `failed-checks` | The checks that failed, space-separated, in the order they ran; `setup` when setup failed and no check ran; empty when every check passed.                                                                                       |
| `setup-step`    | The setup step that failed (`pins`, `resolve`, `sync`, `install` or `tools`), or `unknown` when the last setup step was skipped with none failed before it, or no setup outcome reached the verdict; empty when setup succeeded. |

```yaml
checks:
  name: checks (${{ matrix.os }})
  runs-on: ${{ matrix.os }}
  timeout-minutes: 45
  strategy:
    fail-fast: false
    matrix:
      os: [ubuntu-latest, macos-latest, windows-latest]
  env:
    RUSTFLAGS: -D warnings
  steps:
    - uses: actions/checkout@<sha> # vX.Y.Z
      with:
        persist-credentials: false
    - id: checks
      uses: kryptic-sh/actions/rust-checks@v0.11.1
      with:
        fmt: ${{ matrix.os == 'ubuntu-latest' }}
        doc: ${{ matrix.os == 'ubuntu-latest' }}
        deny: ${{ matrix.os == 'ubuntu-latest' }}
        clippy-feature-sets: |
          -p my-cli --features profile
        cache-on-failure: "false"
        save-if: ${{ github.ref == 'refs/heads/main' }}
    # Runs after a failed check too, but not without a toolchain.
    - name: Platform tests
      if: ${{ !cancelled() && steps.checks.outputs.setup-ok == 'true' }}
      run: cargo test -p my-platform-crate --locked -- --include-ignored
```

## miri

Runs the repo's tests under Miri, which interprets them and reports undefined
behaviour (an out-of-bounds read, a dangling reference, a data race) that a
native run usually passes. It installs nightly with the `miri` component
(through the same pinned `setup-rust-toolchain` as `rust-setup`), builds Miri's
sysroot with `cargo miri setup`, and runs `cargo miri test`.

- **One invocation per line of `tests`.** Each line is the arguments after
  `cargo miri test`, split on whitespace (no quoting), with `--` handing the
  rest to the test binary as cargo does. The org's workflows run Miri over part
  of a crate (`--lib`, a package, `-- --skip sys::`, because Miri cannot run FFI
  or start processes), and several of them need more than one command: for
  example
  ```yaml
  tests: |
    --lib -p crcbl-x11 -- --skip connection::tests::libxcb::
    --tests -p crcbl-core -p crcbl-hal
  ```
  The first failing line stops the run. Left empty, `cargo miri test` runs once
  over everything.
- **Always on `+nightly`.** Every cargo call is `cargo +<toolchain> miri ...`,
  which outranks both a repo's `rust-toolchain.toml` and `rustup override`, so a
  pinned stable channel does not need `RUSTUP_TOOLCHAIN` set around the job. The
  install step still sets a `rustup override` for `working-directory`, which
  stays for the later steps of the job there (and for later jobs on a
  self-hosted runner); it keeps rustup from installing the repo's own pinned
  toolchain to answer a plain `rustc`.
- **`miriflags`** is exported as `MIRIFLAGS`, for options such as
  `-Zmiri-disable-isolation` (tests that read the clock or the environment) or
  `-Zmiri-deterministic-floats`. Empty leaves the job's own `MIRIFLAGS`.
- **Warnings.** The sysroot is built with `CARGO_BUILD_WARNINGS=warn` because
  the manifest `cargo miri setup` generates carries a warning that `deny` would
  fail; the tests run with `build-warnings`, `deny` by default. A
  `CARGO_BUILD_WARNINGS` the job already sets, or an earlier `rust-setup`
  exported, wins over `build-warnings` for the tests; the sysroot build is
  unaffected.
- Miri is slow, so it belongs in a scheduled or path-scoped job with a generous
  `timeout-minutes`, not on every push.

### Inputs

| Input               | Default   | Meaning                                                                     |
| ------------------- | --------- | --------------------------------------------------------------------------- |
| `tests`             | `''`      | One `cargo miri test` argument list per line; empty runs it once with none. |
| `miriflags`         | `''`      | Value for `MIRIFLAGS`; empty keeps the job's own.                           |
| `toolchain`         | `nightly` | Toolchain to run Miri on; empty means `nightly`.                            |
| `build-warnings`    | `deny`    | `CARGO_BUILD_WARNINGS` for the tests; the sysroot build always uses `warn`. |
| `working-directory` | `.`       | Directory to run in: the workspace root, or a crate.                        |
| `cache`             | `true`    | Cache cargo with `rust-cache`.                                              |
| `cache-key`         | `''`      | Extra `rust-cache` key, to tell apart Miri jobs in one workflow.            |

There are no outputs.

```yaml
miri:
  runs-on: ubuntu-latest
  timeout-minutes: 45
  steps:
    - uses: actions/checkout@<sha> # vX.Y.Z
      with:
        persist-credentials: false
    - uses: kryptic-sh/actions/miri@v0.11.1
      with:
        miriflags: -Zmiri-disable-isolation
        tests: |
          --lib -- --skip sys::
          --doc
```

## ci-verdict

The last job of a workflow, the one branch protection requires: it reads the
results of the jobs it `needs` and fails if any did not pass. It replaces the
`CI result` and `tag-release status` jobs the org's workflows each carry a copy
of.

```yaml
ci-result:
  name: CI result
  needs: [fmt, clippy, test]
  if: ${{ !cancelled() }}
  runs-on: ubuntu-latest
  timeout-minutes: 5
  steps:
    - uses: kryptic-sh/actions/ci-verdict@v0.11.1
      with:
        needs: ${{ toJSON(needs) }}
```

- **`if: ${{ !cancelled() }}` on the job is required.** Without an `if`, a
  failed `needs` job skips this one, and a skipped required check reads as
  green. `always()` also runs it after the run was cancelled: the cancelled run
  then waits for a runner and holds its concurrency group, so a newer run cannot
  start. The caller sets the `if`, as with every job-level setting; no checkout
  is needed.
- **In a cancelled run the job ends as `cancelled`**, which a required check
  does not read as a pass.
- **`needs` carries every needed job's outputs**, because `toJSON(needs)` is the
  whole context as one JSON object, and it reaches the script in one environment
  variable. Linux limits a single variable to 128 KiB, past which the step
  cannot start, so a needed job with big outputs can break the verdict while all
  of them passed. Keep large data in artifacts, not job outputs, for jobs the
  verdict needs. Exactly one JSON object is accepted.
- **A job passes with `success`.** `failure`, `cancelled` and anything else
  fail. **`skipped` fails too**, so a publish job skipped because a build before
  it failed cannot read as a pass: that is what `tag-release status` does in the
  org's workflows, and it is the stricter of the two behaviours they have
  (`CI result` there lets any job but `changes` be skipped).
- **`allow-skipped`** names the jobs that may be skipped, for jobs a path filter
  turns off: `allow-skipped: 'docs fuzz'`, or `'*'` for every needed job, as the
  org's `CI result` jobs do. A job in it that ran still has to succeed.
  **`require-success`** names jobs that must succeed even under `'*'`, such as
  the `changes` job that decides which others run: it being skipped would
  otherwise skip everything after it and pass. The names are job ids, as in
  `needs`.
- **Names are checked.** A name in `allow-skipped` or `require-success` that is
  not in `needs` fails the run, so a renamed job cannot leave a stale exception
  behind, and `*` is refused in `require-success`. An empty `needs` fails too.
- **The table** of jobs, results and verdicts is printed in the log and written
  to the job's step summary.
- It does not check that `needs` lists every job of the workflow, or that a
  skipped job was skipped for the right reason. The tmxr-style check that a job
  was skipped exactly when its paths did not change stays in the repo's own
  script.

### Inputs

| Input             | Default | Meaning                                                                        |
| ----------------- | ------- | ------------------------------------------------------------------------------ |
| `needs`           | none    | Required: `toJSON(needs)` of the calling job.                                  |
| `allow-skipped`   | `''`    | Whitespace-separated job ids that may be skipped, or `*` for every needed job. |
| `require-success` | `''`    | Whitespace-separated job ids that must succeed even where `*` allows skipping. |

There are no outputs: the action's own outcome is the verdict.

## docs-lists

Keeps `docs/backlog/README.md` and `docs/plan/README.md` in step with the files
beside them: a list and its files drift apart, and an item nobody lists is work
nobody sees. It runs on Linux, macOS and Windows, after a checkout.

```yaml
- uses: kryptic-sh/actions/docs-lists@v0.11.1
```

Every problem is reported with its file and line, and then the step fails:

- a `.md` file directly in `docs/backlog/` or `docs/plan/` that the directory's
  `README.md` does not link, or a directory with no `README.md`;
- a link in either `README.md` to a file that does not exist. The spelling
  counts, case included, on every runner;
- a backlog or plan file whose name is not kebab-case or starts with a number;
- in `docs/backlog/README.md`, a list line that links an item and holds anything
  else (a status, a second link, a wrapped note, a nested line, or an indented
  paragraph or fence below it), or an item with two list lines;
- in `docs/backlog/README.md`, a list line below the first `##` that links no
  item.

The item's ticket number may follow the link in parentheses,
`- [Title](kebab-name.md) (#123)` or `(ABC-123)`: a project key in capitals,
digits allowed after its first letter, a hyphen and a number. A link's text may
wrap, and emphasis and HTML comments do not count. A list line takes every
indented line after it, blank lines between or not, up to the next unindented
one.

Headings, prose, external links and the lists above the first `##` that link no
item are free, and so is a plan's line.

Only inline links are read, `[text](target)` with an optional quoted title,
outside code spans, fenced code and HTML comments. A file linked any other way,
such as by a reference link or HTML, counts as not listed. An `#anchor` is not
checked, only the file before it. A dead link in a form that is not read, such
as `[a](<gone.md>)`, `[b][r]` or `[d](gone(1).md)`, is not reported. Links in
indented code are read: put an example in a fence.

A repository still on `docs/backlog.md` or `docs/plan/00-index.md` passes that
part with a notice saying which it found, as does one with neither.

### Inputs

| Input               | Default | Meaning                                     |
| ------------------- | ------- | ------------------------------------------- |
| `working-directory` | `.`     | The repository's root, which holds `docs/`. |

There are no outputs.

## cancel-closed-pr

Cancels the queued or running CI runs of a pull request once it is merged or
closed: runners are scarce, and after a merge the run on `main` checks the same
code. It is a reusable workflow, so a job calls it, with the file's full path:

```yaml
name: PR closed

on:
  pull_request:
    types: [closed]

permissions: {}

jobs:
  cancel:
    uses: kryptic-sh/actions/.github/workflows/cancel-closed-pr.yml@v0.11.1
    with:
      group: ci-CI-${{ github.event.pull_request.number }}
```

Concurrency groups are shared by all workflows of a repository, so the called
workflow enters `group` with `cancel-in-progress: true`, which cancels the run
holding it. Its only job is skipped, so it needs no runner. Called from anything
but `pull_request` `closed`, the job runs and fails, after the group has been
cancelled.

- **`group` must be exactly the group the pull request's run got.** The example
  matches this block, in a workflow named `CI`:

  ```yaml
  concurrency:
    group: >-
      ci-${{ github.workflow }}-${{ github.event_name == 'pull_request' &&
      github.event.pull_request.number || (github.event_name == 'push' &&
      github.ref_type == 'branch' && github.run_attempt == 1 && github.ref) ||
      github.run_id }}
    cancel-in-progress: >-
      ${{ github.event_name == 'pull_request' || (github.event_name == 'push' &&
      github.ref_type == 'branch' && github.run_attempt == 1) }}
  ```

  A newer push cancels the older run of its branch or pull request. Every other
  run, such as a tag's, a manual one or a re-run of a push's, gets a group of
  its own from `github.run_id`, since a run that waits in a shared group is
  cancelled when a newer one joins it.

- **Never use `github.ref` or `github.workflow` in `group`.** In the caller,
  `github.workflow` is the caller's own name, and on a merged pull request
  `github.ref` is the base branch (`refs/heads/main`), so the group can be the
  one `main`'s push run holds, which is then cancelled. Write the workflow's
  name out, and `refs/pull/${{ github.event.pull_request.number }}/merge` where
  the pull request workflow's group uses the ref: one with
  `pages-${{ github.ref }}` needs
  `pages-refs/pull/${{ github.event.pull_request.number }}/merge`. No check
  compares the two: a wrong group cancels nothing, or another run.
- GitHub starts no `pull_request` run for a pull request with a merge conflict,
  and a fork's may wait for approval, so closing such a pull request may cancel
  nothing.
- **A workflow without a `concurrency` group** must get one first.
- **The caller has no `concurrency` block with that group:** it would cancel
  itself.
- **For several workflows,** give the job a matrix, one group each:

  ```yaml
  cancel:
    strategy:
      matrix:
        workflow: [CI, Nix]
    uses: kryptic-sh/actions/.github/workflows/cancel-closed-pr.yml@v0.11.1
    with:
      group: ci-${{ matrix.workflow }}-${{ github.event.pull_request.number }}
  ```

### Inputs

| Input   | Default | Meaning                                                    |
| ------- | ------- | ---------------------------------------------------------- |
| `group` | none    | Required: the concurrency group of the pull request's run. |

There are no outputs, and it needs no permissions or secrets.

## Example: a library repo's release job

```yaml
jobs:
  # ... fmt, clippy, test and the rest ...

  release:
    needs: [ci-result]
    if: startsWith(github.ref, 'refs/tags/v')
    runs-on: ubuntu-latest
    environment: release
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@<sha> # vX.Y.Z
      - uses: kryptic-sh/actions/github-release@v0.11.1
        with:
          files: |
            dist/*.tar.gz
            dist/SHA256SUMS
      - uses: kryptic-sh/actions/crates-publish@v0.11.1
        with:
          token: ${{ secrets.CARGO_REGISTRY_TOKEN }}
```

A job that publishes to crates.io, the AUR, the tap or the bucket should run on
a `v*` ref only (a `workflow_dispatch` from a tag included), after every check
job, and name a `release` environment whose deployment policy allows `v*` tags
alone, with no reviewers; add the policy only once every job that names the
environment is gated on a tag ref.

Rehearse on pushes to `main` in a separate job, without the `release`
environment, so no secret is involved (`crates-publish` needs no token in a dry
run). Once a version is published, the rehearsal compares it with the tree and
leaves it out, so it only rehearses the crates that are not yet on crates.io.
Between cuts it stays green, with a warning for each published crate whose
sources changed; once a crate has an unpublished version, such a change fails
it:

```yaml
rehearse-release:
  if: github.ref == 'refs/heads/main'
  runs-on: ubuntu-latest
  timeout-minutes: 30
  permissions:
    contents: read
  steps:
    - uses: actions/checkout@<sha> # vX.Y.Z
    - uses: kryptic-sh/actions/crates-publish@v0.11.1
      with:
        dry-run: "true"
```

`github-release` can be rehearsed the same way by giving `tag` the version about
to be cut (it must have a `## [X.Y.Z]` section) with `dry-run: 'true'`.

## Development

`.github/workflows/ci.yml` runs actionlint and shellcheck, then tests each
action: its script against a local crates.io stand-in
(`tests/crates-publish.sh`), the changelog fixtures (`tests/github-release.sh`),
a fixture tarball built and installed in Alpine (`tests/alpine-apk.sh`), a
PKGBUILD rendered and written to `.SRCINFO` in an Arch container, then pushed to
a local bare repository (`tests/aur-bin.sh`), generated formulas installed with
a real Homebrew (`tests/brew-tap-install.sh`), and the action itself in dry-run
mode against `tests/fixtures/`. `rust-setup` is installed on a fixture that pins
an older channel in `rust-toolchain.toml`, and must report that one, then be
overridden by an input; `miri` runs on a fixture with undefined behaviour
(`tests/fixtures/miri/ub`) that must fail with Miri's own message, and on a
clean one; `ci-verdict` runs on a real `needs` of a succeeded and a skipped job
and on synthetic ones. `docs-lists` is tested on scratch repositories
(`tests/docs-lists.sh`) and run on a fixture whose lists match and one whose
lists do not, both on Linux, macOS and Windows; on Linux the scratch
repositories run a second time with `original-awk`, a newer release of macOS's
awk. `rust-checks` runs every check on a fixture that passes them
(`tests/fixtures/rust-checks`) on Linux, macOS and Windows, with `all-features`
and `nextest-args: --no-fail-fast`, where the docs and nextest's JUnit report
must show the fixture's feature reached them, on a fixture formatted one import
per line (`tests/fixtures/rust-checks-vertical`) with `fmt-alias`, which must
fail without it, with an alias that is missing or refused, and once its imports
are on one line, and on the first fixture with failures planted, where exactly
the planted checks must be named, with the doc tests off, and with a setup that
fails at a refused `features` input, at the tool install and at the toolchain,
where it must report `setup` and the step, and run no check. The check actions
run on fixtures that pass and fixtures that fail (`tests/fixtures/checks/`: a
disallowed licence, a lockfile pinning a crate with a RustSec advisory, an
unused dependency), and a version that is not exact must be refused. The test
scripts run locally too (`tests/alpine-apk.sh` and `tests/aur-bin.sh` need
docker and network; `tests/brew-tap-install.sh` needs Homebrew on Linux, and
adds and removes a tap; `tests/check-fixtures.sh [deny|audit|machete]` needs
those tools on `PATH`, and network for the advisory database;
`tests/miri-fixtures.sh` needs
`rustup toolchain install nightly --component miri`):

```sh
tests/crates-publish.sh
tests/github-release.sh
tests/alpine-apk.sh
tests/aur-bin.sh
tests/brew-tap-install.sh
tests/check-actions.sh
tests/check-fixtures.sh
tests/rust-actions.sh
tests/rust-checks.sh
tests/ci-verdict.sh
tests/miri-script.sh
tests/warnings-fixture.sh deny   # needs cargo 1.97 or later
tests/miri-fixtures.sh
```

No CI job tests [`cancel-closed-pr`](#cancel-closed-pr), which takes a closed
pull request: actionlint lints it, and `.github/workflows/pr-closed.yml` runs it
for real whenever a pull request here is closed, so check a change there.

Plans are in [`docs/plan/`](docs/plan/README.md), open work and decisions in
[`docs/backlog/`](docs/backlog/README.md), and declined ideas in
[`docs/declined.md`](docs/declined.md).

## License

MIT, see [LICENSE](LICENSE).
