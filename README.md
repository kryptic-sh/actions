# kryptic-sh/actions

Shared composite GitHub Actions for the `kryptic-sh` repositories. Each action
is one directory at the repo root, so a caller writes
`uses: kryptic-sh/actions/<name>@vX.Y.Z`.

| Action                              | What it does                                                                  |
| ----------------------------------- | ----------------------------------------------------------------------------- |
| [`crates-publish`](#crates-publish) | Publishes a Cargo workspace to crates.io in dependency order, safe to re-run. |
| [`github-release`](#github-release) | Creates a GitHub release whose body is the changelog's section for the tag.   |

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
  `crates-publish`); the actions do neither. `gh`, `jq` and `curl` come with
  GitHub's runners.

## crates-publish

Built from the publish loop the org's repos grew. It:

- publishes the workspace's crates in dependency order, taken from
  `cargo metadata`: path dependencies between members, normal and build kinds.
  Dev-dependencies are ignored on purpose: a member and its test helper often
  depend on each other that way, and counting those edges would report a cycle
  that does not exist for publishing (cargo strips only the path-only
  dev-dependencies from the published manifest; a versioned one stays in it);
- skips a version already on crates.io **only when its checksum matches** the
  `.crate` this tree packages, and fails otherwise: publishing the rest of a
  release against someone else's upload is permanent. A matching version that is
  yanked fails too: cut a new version;
- retries a `429` by the RFC 1123 timestamp crates.io gives (an 11-minute wait
  when there is none), up to six attempts per crate;
- waits for the sparse index to list each version before publishing the crates
  that depend on it.

A dry run packages every crate not yet published, runs `cargo publish --dry-run`
on them, and only reads crates.io and its index. A version already on crates.io
has nothing to rehearse, and cargo writes the commit sha into the `.crate`, so a
later commit never matches it: the dry run reports it with a `::notice::`,
leaves it out and does not compare checksums. A dependent of such a crate
resolves it from crates.io, as cargo does. A yanked version still fails, and
when every crate is published the dry run succeeds with nothing rehearsed
(`order` still lists them). Only a real run compares checksums: it skips a match
and fails on a mismatch.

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
      - uses: kryptic-sh/actions/github-release@v0.1.1
        with:
          files: |
            dist/*.tar.gz
            dist/SHA256SUMS
      - uses: kryptic-sh/actions/crates-publish@v0.1.1
        with:
          token: ${{ secrets.CARGO_REGISTRY_TOKEN }}
```

Rehearse on pushes to `main` in a separate job, without the `release`
environment, so no approval or secret is involved (`crates-publish` needs no
token in a dry run). Once a version is published, the rehearsal skips it until
the next version bump, so it stays green on later commits but only rehearses the
crates that are not yet on crates.io:

```yaml
rehearse-release:
  if: github.ref == 'refs/heads/main'
  runs-on: ubuntu-latest
  timeout-minutes: 30
  permissions:
    contents: read
  steps:
    - uses: actions/checkout@<sha> # vX.Y.Z
    - uses: kryptic-sh/actions/crates-publish@v0.1.1
      with:
        dry-run: 'true'
```

`github-release` can be rehearsed the same way by giving `tag` the version about
to be cut (it must have a `## [X.Y.Z]` section) with `dry-run: 'true'`.

## Development

`.github/workflows/ci.yml` runs actionlint and shellcheck, then tests each
action: its script against a local crates.io stand-in
(`tests/crates-publish.sh`) or the changelog fixtures
(`tests/github-release.sh`), and the action itself in dry-run mode against
`tests/fixtures/`. Both test scripts run locally too:

```sh
tests/crates-publish.sh
tests/github-release.sh
```

The plan and open decisions are in [`docs/plan/`](docs/plan/00-index.md) and
[`docs/backlog.md`](docs/backlog.md).

## License

MIT, see [LICENSE](LICENSE).
