# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `crates-publish`: publishes a Cargo workspace to crates.io in dependency
  order. Skips a version already published only when its checksum matches the
  local package (and refuses a yanked one), retries a 429 by the server's
  timestamp, and waits for the sparse index before publishing dependents. Inputs
  `token`, `dry-run`, `crates` (any whitespace, newlines included),
  `working-directory`; outputs `published` and `order`.
- `github-release`: creates a GitHub release whose body is the changelog's
  `## [X.Y.Z]` section for the tag, failing when it is missing, empty or
  duplicated. Inputs `tag`, `changelog`, `files`, `token`, `overwrite` (replace
  assets already on the release on a re-run), `dry-run`.

[Unreleased]: https://github.com/kryptic-sh/actions/commits/main
