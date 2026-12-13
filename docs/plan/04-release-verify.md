# 04 — `release-verify`

Runs last in a tag's pipeline and fails if anything the release claims did not
land: the GitHub release's expected assets, each crate's version on crates.io,
the AUR package version, the tap formula's and bucket manifest's versions.
Inputs name what to expect; each check is skipped only when its input is empty.
Replaces the `tag-release status` jobs that only read `needs` results.

Done when a self-test passes against a known published release of an org repo
and fails against a version that does not exist, and it is tagged with infr
told.
