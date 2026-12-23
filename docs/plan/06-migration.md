# 06 — migrating the org's repos

Each repo gets its own phase file in its own `docs/plan/`, and one slice that:

- replaces its job steps with `uses: kryptic-sh/actions/<name>@<sha> # vX.Y.Z`
  (a release's commit SHA with its version; Dependabot's `github-actions`
  ecosystem bumps both);
- follows rngr's and heapr's release jobs: a tag-vs-manifest version check, a
  `github-release` dry run before publishing, `crates-publish`, a crates.io
  check, `github-release` last, and a `rehearse-release` job on `main` running
  every publish action in dry-run;
- gates publishing on every check job, and lets `workflow_dispatch` publish only
  from a `v*` tag;
- restricts its `release` environment to `v*` tags (a tag deployment policy, no
  reviewers), after checking every job using it is gated on a tag ref;
- drops `toolchain: stable` when it moves to `rust-setup`, so the repo's
  `rust-toolchain.toml` is honoured;
- keeps its publish secrets (`CARGO_REGISTRY_TOKEN`, `AUR_SSH_KEY`,
  `BREW_SSH_KEY`, `SCOOP_SSH_KEY`) in its `release` environment, not at repo or
  org level (see the backlog).

Waves, in order:

- 0 — hjkl, hodl, inbx, sqeel: their Alpine build is broken, and is fixed once
  they adopt `alpine-apk` (v0.2.0). Migrated.
- 1 — tmxr: pilot for the full set. Migrated.
- 2 — gpur, lyr, dsplr, crcbl, gatr, hudr, hrdr, grft. gpur, lyr, dsplr, crcbl,
  gatr and hudr are migrated; hrdr and grft are in branch CI.
- 3 — capr, ttyr, vt1k, wayr, langr, krypt, pikr, buffr, tikr. Not started.
- infr, rngr and heapr are migrated by the infr session as each action is
  tagged.

"Migrated" means the repo's main branch runs the shared check and release jobs;
its AUR, Homebrew and Scoop publishing stays on its own steps until it swaps
them for `aur-bin`, `brew-tap` and `scoop-bucket` (v0.6.0). No repo has released
through the shared actions yet.

Each repo's next release is the proof; a repo is done when one has gone out
through the shared actions and `release-verify` passed.
