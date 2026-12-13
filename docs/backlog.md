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
