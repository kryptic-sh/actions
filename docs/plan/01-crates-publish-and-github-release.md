# Phase 01: crates-publish and github-release

Status: built, awaiting the first release (tag and its CI run).

## What it ships

- `crates-publish`: publishes a Cargo workspace to crates.io in dependency
  order. Inputs `token`, `dry-run`, `crates`, `working-directory`; outputs
  `published` and `order`.
- `github-release`: creates a GitHub release from a `vX.Y.Z` tag, with the
  changelog's `## [X.Y.Z]` section as the body. Inputs `tag`, `changelog`,
  `files`, `token`, `overwrite`, `dry-run`.
- `.github/workflows/ci.yml`: actionlint, shellcheck, the two test scripts, a
  dry-run self-test of each action against `tests/fixtures/`, and a verdict job.

## Rules the actions hold to

- A version already on crates.io is skipped only when its checksum matches the
  local package; a mismatch or a yanked version fails before anything is
  published.
- A 429 is waited out by the server's timestamp, and the sparse index must list
  a version before its dependents publish.
- Inputs reach scripts through `env:`; the token is dropped from the environment
  after it is read and handed only to the real `cargo publish`.
- A release never silently replaces published assets: `overwrite` is opt-in.

## To finish

- Cut the first release (BCTP) once CI is green on `main`, then point callers at
  the tag.
- Leftovers are in the [backlog](../backlog.md); delete this file when the phase
  is closed out.
