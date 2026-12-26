# Releases still to prove through the shared actions

2026-12-13

Every repository in the `migration` plan's waves runs the shared actions on its
default branch. The plan, now retired, called a repository done when a release
of it had gone out through them and `release-verify`
([its plan](../plan/release-verify.md), not built) had passed.

Checked 2026-12-24 from each repository's tags:

- **No release through the actions yet:** capr, langr and vt1k (the newest tag
  predates the move), and dsplr (no tag).
- **Released through them in part:** buffr
  ([its own steps](buffr-own-publish-steps.md)) and crcbl, which publishes its
  crates with its own script (tracked in crcbl).

On each repository's first such release, check that what the release claims
landed.
