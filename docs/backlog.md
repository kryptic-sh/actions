# actions backlog

Open decisions, deferred work, declined alternatives and coverage notes. When an
item ships, delete it here rather than marking it done (`CHANGELOG.md` and
`git log` hold shipped history).

## Next up (left at the 2026-12-13 wrap-up)

- **Parked: `rust-setup`, `miri` and `ci-verdict` on branch
  `wip-rust-setup-miri-verdict`.** Built and through one review; the coder was
  stopped part way through the round-one fixes, so the branch is unreviewed in
  its current state (`rust-setup/toolchain-notice.sh` was being replaced by
  `resolve-toolchain.sh`). Round one found, still to confirm fixed:
  `miri/run.sh` lets a stdin-reading test swallow the remaining `tests` lines
  (run cargo with `</dev/null`); a `rust-toolchain.toml` naming a moving channel
  is never updated (upstream runs
  `rustup show active-toolchain || rustup toolchain install`); a toolchain file
  above `working-directory` is overridden silently; plus nits (build-warnings
  caveat in `action.yml`, a real warning-fails-build self-test, a
  no-file-no-input self-test, miri's leftover `rustup override`, empty miri
  `toolchain`, `verdict.sh` accepting concatenated JSON, a README note on
  `needs` size, stale counts). Resume with a fresh coder and reviewer from the
  branch; the full gate and a review round are owed before it lands.
- **`crates-publish` fails a real run on any unbumped crate.** cargo packs the
  commit sha (`.cargo_vcs_info.json`) and the workspace `Cargo.lock` into every
  `.crate`, so a version already on crates.io never matches a later commit's
  checksum and the publish stops at that crate, after the GitHub release is
  public. Reproduced for sqeel-config 0.4.0 at sqeel v0.7.1. The dry run skips
  published versions, so `rehearse-release` cannot catch it. Fix: on a mismatch,
  download the published `.crate`, unpack both and compare with those two files
  excluded; skip with a notice when only they differ, fail otherwise (a changed
  crate whose version was not bumped), and do the same comparison in a dry run.
  Ship as a new tag; it blocks sqeel's migration. Repos whose crates all share
  one bumped version (hjkl, rngr, heapr) are not affected on a normal cut.
- **README: libraries that do not track `Cargo.lock`** need a
  `cargo generate-lockfile` step before `cargo-audit` (found by infr in rngr and
  heapr). Document it, or add an opt-in input.
- **Migration wave 0 (plan 06):** hjkl is migrated (6fce91f) but its
  `rehearse-release` does not dry-run `alpine-apk` yet, unlike hodl and inbx;
  add the stub-tarball dry run, prerelease guard and workflow-level `APK_*` env
  as in hodl. hodl (21c9953) and inbx (5413dfd) are migrated; both have a red
  `cargo-deny` from new advisories (see their backlogs). sqeel is parked on
  `wip-shared-actions` in its repo. infr was told about v0.2.0 and v0.3.0; tell
  it about each later tag.

## Decisions for the owner

- **The `release` environment does not protect the secrets.** Repo- and
  org-level secrets reach every job; the environment's `v*` tag policy only
  decides which jobs count as deployments. Real protection means environment
  secrets in each repo's `release` environment, which pulls against keeping them
  at org level.
- **sqeel: put the libraries on `version.workspace = true`?** That avoids
  unbumped-crate publishes entirely but changes sqeel-config's and the other
  libraries' version numbers.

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

- `gh release create` / `edit` / `upload` in `github-release/release.sh` are
  exercised only against a `gh` shim that records their arguments
  (`tests/github-release.sh`); the real `gh` against GitHub runs only in a real
  release. A dry run never calls `gh`.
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
- **Repos that pin older tool versions will need `version` or an upgrade on
  migration:** infr and hjkl pin cargo-deny 0.19.7, crcbl pins cargo-deny 0.20.2
  and cargo-machete 0.9.2 (crcbl's cargo-audit pin, 0.23.0, matches the
  default). Their `deny.toml` files were calibrated against those versions.
