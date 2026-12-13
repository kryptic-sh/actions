# actions backlog

Open decisions, deferred work, declined alternatives and coverage notes. When an
item ships, delete it here rather than marking it done (`CHANGELOG.md` and
`git log` hold shipped history).

## Decisions for the owner

- **Repo-level secrets shadow the org's.** `CARGO_REGISTRY_TOKEN`,
  `AUR_SSH_KEY`, `BREW_SSH_KEY` and `SCOOP_SSH_KEY` exist as org secrets visible
  to all repos, and a repo secret of the same name wins over them. A migrated
  repo uses the org value only once its own copy is deleted. Secret values
  cannot be read back to compare, so deleting a repo's copy is the owner's call,
  repo by repo, once a release has proven the org value works.

## Coverage gaps

- **`github-release` skips the tag-matches-`GITHUB_SHA` check in a dry run.**
  The CI self-test runs on a branch with no `v1.0.0` tag, so the check would
  fail it. Only a real run is guarded; decide whether a dry run should warn
  instead.
- **The "dry run never publishes" test was shown red only indirectly.** Making
  the dry run call a real `cargo publish` fails `tests/crates-publish.sh` at the
  dry-run step (the shim's argument handling rejects the multi-`-p` call) rather
  than at the `publish-calls` assertion itself; that assertion has not been seen
  to fire on its own.
- **`--locked` with no `Cargo.lock`** was checked by hand on a one-dependency
  workspace (it works, cargo verifies against its own lock) and by the
  lockfile-less case in `tests/crates-publish.sh`, whose fixture has no external
  dependency.
- **The `crates-publish` token handoff** is checked only against a shim: the
  shim sees no token on any call but a real publish, and the real cargo's use of
  `CARGO_REGISTRY_TOKEN` is not exercised.

- Not verified locally, left to CI: the two `selftest-*` jobs (the actions run
  through `uses: ./...` on a GitHub runner), the `actionlint` job's
  `go install`, and `gh release create` / `gh release edit` /
  `gh release upload` in `github-release/release.sh`, which only a real release
  exercises. A dry run never calls `gh`.
- `crates-publish`'s real publish path is tested against a `cargo publish` shim
  and a local index, never crates.io. The index and API URLs are overridable by
  the test-only `CRATES_PUBLISH_TEST_INDEX_URL` and
  `CRATES_PUBLISH_TEST_API_URL`, honoured for localhost URLs only.
- actionlint does not read `action.yml` files, so the composite actions' own
  YAML is covered only by the self-tests running them.
- The self-tests query crates.io read-only for the fixture crate names
  (`kryptic-actions-fixture-*`). If anyone registers those names, a dry run
  leaves them out and rehearses nothing; the self-test checks the `rehearsed`
  output against the fixture's two crates, so it fails loudly instead of passing
  vacuously.
- **A dry run's dependent of an already-published crate is not tested.** The
  fixture's crates are not on the real crates.io, so rehearsing `app` with
  `core` left out fails in cargo's own resolution
  (`no matching package named ... found`). `tests/crates-publish.sh` covers the
  leaf-published case (`core` rehearsed, `app` left out) only; the dependent
  case rests on cargo resolving the crate from crates.io, which is unverified
  here.

- **`alpine-apk`'s real path is unverified end to end.** `gh release upload` is
  exercised only against a shim that records its arguments, and the download
  only against a `curl` shim serving the fixture; a real release exercises both,
  as for `github-release`.
- **`alpine-apk` was run locally under rootless podman, not Docker.** `docker`
  here is podman, where the container's root is the invoking user. The `/out`
  directory is made world-writable so a root-owned file written by a real Docker
  daemon can still be removed by the runner user; that path is unverified until
  CI runs it.
- **`alpine-apk` generated APKBUILDs drop the `# Maintainer:` header** and the
  explanatory comments the repos' templates carry. abuild builds without them;
  decide whether a `maintainer` input is wanted when the repos migrate.
- **`alpine-apk` does not cover grft's post-install script without a template.**
  grft needs `template` (its `install=` script is copied from beside the
  template); no generated-mode input exists for it, on purpose, as one repo does
  not justify an input.

- **The check actions' CI self-tests have not run on a GitHub runner.**
  `selftest-cargo-deny`, `selftest-cargo-audit` and `selftest-machete` need
  `taiki-e/install-action` to run in a composite action; the local runs
  (`tests/check-actions.sh`, `tests/check-fixtures.sh`) used the same tool
  versions downloaded from their GitHub releases, not install-action. Not
  verified: that install-action at the pinned sha installs these three versions
  (its manifests at that sha list them), and that `~/.cargo/bin` is on `PATH`
  afterwards. That `fallback: none` fails for a version missing from the
  manifest was checked by running install-action's own `main.sh` locally, not
  through the action.
- **`audit-bad`'s lockfile pins a vulnerable crate on purpose** (smallvec 1.6.0,
  RUSTSEC-2021-0003), so it is committed as `Cargo.lock.fixture`: a `Cargo.lock`
  there would raise Dependabot alerts on this repository. The self-test job and
  `tests/check-fixtures.sh` copy it into place as `Cargo.lock` (uncommitted)
  before running. The advisory is permanent, but the audit self-test needs
  network for the RustSec database and fails if GitHub is unreachable.
- **The check actions fix their command and take no extra arguments.**
  `cargo-deny` always passes `--all-features` and checks everything, as every CI
  job surveyed does; `EmbarkStudios/cargo-deny-action`'s defaults are the same:
  its `arguments` default to `--all-features` and its `command` to `check`. No
  repo passes `--ignore` to `cargo audit` (ignores live in config), so there is
  no input for one. Add an input only when a migrating repo needs it.
- **Default versions were run against the org's repos, not tuned for them.**
  cargo-deny 0.22.3 passed on tmxr, gatr, grft and infr and fails crcbl on
  advisories (new RustSec findings and yanked crates in its lockfile, not a
  config incompatibility). A repo whose `deny.toml` needs an older cargo-deny
  sets `version`.
- **The helpers are reached by `../lib` from the action's directory.** That
  holds for `uses: kryptic-sh/actions/<name>@<tag>`, which checks out the whole
  repository, and is unverified until a tagged release is used from another
  repository.
- **Repos that pin older tool versions will need `version` or an upgrade on
  migration:** infr and hjkl pin cargo-deny 0.19.7, crcbl pins cargo-deny 0.20.2
  and cargo-machete 0.9.2 (crcbl's cargo-audit pin, 0.23.0, matches the
  default). Their `deny.toml` files were calibrated against those versions.
