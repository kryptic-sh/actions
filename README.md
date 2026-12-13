# kryptic-sh/actions

Shared composite GitHub Actions for the `kryptic-sh` repositories. Each action
is one directory at the repo root, so a caller writes
`uses: kryptic-sh/actions/<name>@vX.Y.Z`.

| Action                                               | What it does                                                                  |
| ---------------------------------------------------- | ----------------------------------------------------------------------------- |
| [`crates-publish`](#crates-publish)                  | Publishes a Cargo workspace to crates.io in dependency order, safe to re-run. |
| [`github-release`](#github-release)                  | Creates a GitHub release whose body is the changelog's section for the tag.   |
| [`alpine-apk`](#alpine-apk)                          | Builds an Alpine `.apk` from a release's musl tarball and uploads it.         |
| [`cargo-deny`](#cargo-deny-cargo-audit-and-machete)  | Runs a pinned cargo-deny against the repo's `deny.toml`.                      |
| [`cargo-audit`](#cargo-deny-cargo-audit-and-machete) | Runs a pinned cargo-audit over the repo's `Cargo.lock`.                       |
| [`machete`](#cargo-deny-cargo-audit-and-machete)     | Runs a pinned cargo-machete to find unused dependencies.                      |

## Using an action

- **Pin an exact tag**, `@vX.Y.Z`. Tags are never moved; Dependabot's
  `github-actions` ecosystem bumps them.
- **Secrets are inputs.** A composite action cannot read `secrets`, so the
  caller passes `token: ${{ secrets.CARGO_REGISTRY_TOKEN }}`.
- **Job-level settings stay with the caller:** `environment`, `permissions`,
  `needs`, `if`, `container` and `strategy`. The actions set none of them.
- **Every publishing action takes `dry-run`** (default `false`), so a caller can
  rehearse on pushes to `main` and publish on tags.
- **Linux runners only** (`ubuntu-latest` and the like): the scripts use GNU
  `date` and `sed -i` and bash 4 features. `crates-publish` also needs cargo
  1.90 or later, which packages and publishes several `-p` crates at once.
- The caller checks out the repository and installs the toolchain (Rust for
  `crates-publish`, `cargo-deny`, `cargo-audit` and `machete`); the actions do
  neither. `gh`, `jq` and `curl` come with GitHub's runners.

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
  when there is none), up to six attempts per crate;
- waits for the sparse index to list each version before publishing the crates
  that depend on it.

A dry run packages every crate, compares each one already on crates.io with this
tree, runs `cargo publish --dry-run` on the crates not yet published, and only
reads crates.io and its index. How a changed-but-unbumped crate counts depends
on whether the commit is a release candidate, because versions are bumped only
when a release is cut and between cuts the sources normally differ from the
published ones:

- **Some crate is not on crates.io yet** (the bump commit, say): the commit is a
  release candidate, so a changed published crate fails the dry run with the
  same `::error::` a real run gives.
- **Every crate is already published** (between cuts): a changed crate only gets
  a `::warning::` naming the crate and the files, and the dry run passes, so a
  push to the default branch stays green. A real run would fail.

A published crate that is unchanged has nothing to rehearse: the dry run reports
it with a `::notice::` and leaves it out. A dependent of such a crate resolves
it from crates.io, as cargo does. A yanked version still fails, and when every
crate is published the dry run succeeds with nothing rehearsed (`order` still
lists them).

A crate added between cuts and not yet published makes every push a release
candidate, so any published crate changed since the last cut fails the rehearsal
until the cut.

### Inputs

| Input               | Default | Meaning                                                                                                                                                                 |
| ------------------- | ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `token`             | `''`    | crates.io API token. Required unless `dry-run` is `true`.                                                                                                               |
| `dry-run`           | `false` | Rehearse; publish nothing.                                                                                                                                              |
| `crates`            | `''`    | Whitespace-separated crate names in publish order. Default: every workspace member that is not `publish = false` or restricted to another registry, dependencies first. |
| `working-directory` | `.`     | Directory holding the workspace `Cargo.toml`.                                                                                                                           |

An explicit `crates` list may be separated by any whitespace, newlines included.
It must name publishable members, list each once, and put every crate after the
listed crates it depends on; it need not be complete. A repository without a
tracked `Cargo.lock` works: `--locked` does not require one.

### Outputs

| Output      | Meaning                                                                                                                                          |
| ----------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| `published` | Space-separated crates this run published (not the ones it skipped).                                                                             |
| `order`     | Space-separated crates in the order they are published, or would be in a dry run.                                                                |
| `rehearsed` | Space-separated. Empty in a real run. In a dry run, the crates rehearsed, in order; crates whose version is already on crates.io are not listed. |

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
  `url`, `license`, `binaries`, `depends`, `completions` and `man`. It installs
  each binary in `/usr/bin`, `LICENSE` and `README.md`, and optionally
  `<name> --completions bash|zsh|fish` output as the three completion files and
  `<name> --man` output as `man1/<name>.1.gz`. Release binaries are prebuilt, so
  it sets `options="!check !strip"`.
- **`template`**: a repo's own `APKBUILD.in`, with `{VERSION}` and
  `{SHA512_X86_64}` filled in from the version and the tarball. Any other
  `{PLACEHOLDER}` fails the action. Regular files beside the template (an
  `install=` script, say) are copied beside the APKBUILD. Its `source=` must
  name the asset as above: the action puts the tarball in abuild's distfile
  cache under that name, so nothing is fetched while building.
- **Real run**: downloads the asset from the tag's release with `curl -fsSL`,
  builds, and uploads with `gh release upload --clobber`, so the release must
  exist (run `github-release` first) and a re-run replaces the files. A tag that
  does not start with `v` fails, as does a `version` that is not the tag without
  its `v`.
- **Dry run**: builds from the `tarball` input and uploads nothing. The package
  is left in the working directory, as in a real run.

### Inputs

| Input         | Default               | Meaning                                                                                                                                                                                   |
| ------------- | --------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `name`        | the repository's name | Package name: lower-case letters, digits, `.`, `_`, `+`, `-`.                                                                                                                             |
| `version`     | the tag without its v | Package version: digits and letters with `.` and `_`, no hyphen (a `v1.2.3-rc1` tag is refused).                                                                                          |
| `tag`         | `github.ref_name`     | The release tag, `vX.Y.Z`.                                                                                                                                                                |
| `description` | `''`                  | One-line description. Required unless `template` is set.                                                                                                                                  |
| `url`         | the repository's URL  | Package homepage.                                                                                                                                                                         |
| `license`     | `''`                  | SPDX licence expression. Required unless `template` is set.                                                                                                                               |
| `binaries`    | the package name      | Whitespace-separated binaries in the tarball to install in `/usr/bin`.                                                                                                                    |
| `depends`     | `''`                  | Whitespace-separated Alpine package names needed at run time, such as libraries the binary loads with `dlopen`. Bare names only: no `so:` or `cmd:` dependencies, no version constraints. |
| `completions` | `false`               | Install bash, zsh and fish completions from `<name> --completions <shell>`.                                                                                                               |
| `man`         | `false`               | Install the man page from `<name> --man`.                                                                                                                                                 |
| `template`    | `''`                  | Path of an `APKBUILD.in` to use instead of generating one.                                                                                                                                |
| `token`       | `github.token`        | Token for `gh`; the job needs `contents: write`.                                                                                                                                          |
| `image`       | see `action.yml`      | Alpine image to build in, pinned by digest.                                                                                                                                               |
| `dry-run`     | `false`               | Build from `tarball` and upload nothing.                                                                                                                                                  |
| `tarball`     | `''`                  | Dry run only: the local tarball to build from, in place of the release asset.                                                                                                             |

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
    - uses: kryptic-sh/actions/alpine-apk@v0.3.0
      with:
        description: A tmux-style terminal multiplexer
        license: MIT
        completions: 'true'
        man: 'true'
```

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
    - uses: kryptic-sh/actions/cargo-deny@v0.3.0
    - uses: kryptic-sh/actions/cargo-audit@v0.3.0
    - uses: kryptic-sh/actions/machete@v0.3.0
```

The three actions call the scripts in `lib/` through a relative path, so a
caller must use the repository at one ref, as
`uses: kryptic-sh/actions/<name>@<tag>` does.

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
      - uses: kryptic-sh/actions/github-release@v0.3.0
        with:
          files: |
            dist/*.tar.gz
            dist/SHA256SUMS
      - uses: kryptic-sh/actions/crates-publish@v0.3.0
        with:
          token: ${{ secrets.CARGO_REGISTRY_TOKEN }}
```

Rehearse on pushes to `main` in a separate job, without the `release`
environment, so no approval or secret is involved (`crates-publish` needs no
token in a dry run). Once a version is published, the rehearsal compares it with
the tree and leaves it out, so it only rehearses the crates that are not yet on
crates.io. Between cuts it stays green, with a warning for each published crate
whose sources changed; once a crate has an unpublished version, such a change
fails it:

```yaml
rehearse-release:
  if: github.ref == 'refs/heads/main'
  runs-on: ubuntu-latest
  timeout-minutes: 30
  permissions:
    contents: read
  steps:
    - uses: actions/checkout@<sha> # vX.Y.Z
    - uses: kryptic-sh/actions/crates-publish@v0.3.0
      with:
        dry-run: 'true'
```

`github-release` can be rehearsed the same way by giving `tag` the version about
to be cut (it must have a `## [X.Y.Z]` section) with `dry-run: 'true'`.

## Development

`.github/workflows/ci.yml` runs actionlint and shellcheck, then tests each
action: its script against a local crates.io stand-in
(`tests/crates-publish.sh`), the changelog fixtures (`tests/github-release.sh`)
or a fixture tarball built and installed in Alpine (`tests/alpine-apk.sh`), and
the action itself in dry-run mode against `tests/fixtures/`. The check actions
run on fixtures that pass and fixtures that fail (`tests/fixtures/checks/`: a
disallowed licence, a lockfile pinning a crate with a RustSec advisory, an
unused dependency), and a version that is not exact must be refused. The test
scripts run locally too (`tests/alpine-apk.sh` needs docker and network;
`tests/check-fixtures.sh [deny|audit|machete]` needs those tools on `PATH`, and
network for the advisory database):

```sh
tests/crates-publish.sh
tests/github-release.sh
tests/alpine-apk.sh
tests/check-actions.sh
tests/check-fixtures.sh
```

The plan and open decisions are in [`docs/plan/`](docs/plan/00-index.md) and
[`docs/backlog.md`](docs/backlog.md).

## License

MIT, see [LICENSE](LICENSE).
