# actions backlog

Open decisions, deferred work, declined alternatives and coverage notes. When an
item ships, delete it here rather than marking it done (`CHANGELOG.md` and
`git log` hold shipped history).

## Deferred work

- **The later actions belong to the tmxr session**, not this slice:
  `alpine-apk`, `aur-bin`, `brew-tap`, `scoop-bucket`, `release-verify`, and
  possibly `rust-setup`, `cargo-deny`, `cargo-audit`, `machete`, `miri` and
  `ci-verdict`. This repo's CI has its own small verdict job (`ci-result`); a
  shared `ci-verdict` action would replace it.

## Decisions for the owner

- **Callers pinning: exact tag or sha.** The README says exact `vX.Y.Z` tags,
  bumped by Dependabot. A sha pin resists a re-pointed tag but the repo never
  moves tags, and every other org action is pinned by sha with a version
  comment.
- **Whether packaging actions generate their templates from inputs** (PKGBUILD,
  formula, manifest) or take a template path from the caller.
- **Org-level secrets**, so each repo does not carry its own
  `CARGO_REGISTRY_TOKEN` and the like.
- **Whether check actions** (`cargo-deny`, `cargo-audit`, `machete`, `miri`) are
  in scope here at all.
- **Wave order for migrating the existing repos** onto these actions, which
  includes pointing each org caller at the latest tag (v0.1.1 now).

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
