# The packaging docs put the publish secrets in the wrong place

2026-12-26

The `aur-bin`, `brew-tap` and `scoop-bucket` sections of `README.md`, and the
`ssh-key` descriptions in their `action.yml`, say the key is the `release`
environment's. The keys are organisation secrets, and
[stay there](../declined.md#publishing-and-ci). Say so, and keep the advice to
name a `release` environment with a `v*` tag policy, which still gates the job.
