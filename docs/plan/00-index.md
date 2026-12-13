# Plans

`kryptic-sh/actions` holds the shared composite GitHub Actions of the
`kryptic-sh` org's repositories. One line per phase in build order, linking to
its phase file, with its status. Open decisions and deferred work live in the
[backlog](../backlog.md).

- 01 — `crates-publish` and `github-release`, with CI self-tests — done (v0.1.0)
- [02 — `alpine-apk`](02-alpine-apk.md) — next
- [03 — `aur-bin`, `brew-tap`, `scoop-bucket`](03-aur-brew-scoop.md) — planned
- [04 — `release-verify`](04-release-verify.md) — planned
- [05 — shared check actions](05-check-actions.md) — planned
- [06 — migrating the org's repos](06-migration.md) — planned, starts with wave
  0 once 02 is tagged
