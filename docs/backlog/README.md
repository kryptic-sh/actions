# Backlog

Open work only, one line per item: its title, linked to its file in this
directory, and its issue number if it has one. The commit that closes an item
deletes its file and its line.

## Waiting on the owner

- [Refactor plan: whether to start it, and its four decisions](refactor-plan-decisions.md)

## Next

- [A release left half-uploaded cannot be finished by re-running it](half-uploaded-release.md)
- [A misspelt `rust-checks` boolean turns a check off](rust-checks-misspelt-boolean.md)
- [The generated `brew-tap` formula tests a binary it may not install](brew-tap-formula-test-binary.md)
- [The packaging docs put the publish secrets in the wrong place](readme-secret-home.md)

## Publishing and packaging

- [buffr publishes its release, cask and manifest itself](buffr-own-publish-steps.md)
- [The `crates-publish` release candidate rule misses two cases](crates-publish-candidate-rule.md)
- [Two releases at once share the crates.io rate limit](crates-publish-shared-rate-limit.md)
- [The default container image digests are not re-pinned](image-digests-not-repinned.md)
- [Published packaging files are only partly checked](package-output-checks.md)
- [An old or concurrent release can break a tap, bucket or AUR push](publish-downgrade-and-race.md)
- [Releases still to prove through the shared actions](releases-still-to-prove.md)

## Docs

- [README notes on templates and tests are out of date](readme-stale-notes.md)

## Tests and small gaps

- [`ci-verdict` cannot check a scope script's choice](ci-verdict-scope-check.md)
- [Small gaps in `github-release`, `rust-setup` and the self-tests](small-action-gaps.md)
- [Paths that no test or run has covered](untested-paths.md)
