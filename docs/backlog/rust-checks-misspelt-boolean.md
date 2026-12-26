# A misspelt `rust-checks` boolean turns a check off

2026-12-23

`fmt`, `doc`, `audit`, `deny`, `machete` and `doc-tests` are compared with
`'true'` in the `if:` of each step of `rust-checks/action.yml` and never
validated, so `yes` or `1` skips the check, and `verdict.sh` passes a skipped
one. `run.sh --validate` refuses bad values for `all-features` and
`no-default-features` only. Found by reading the code, not reproduced.

The fix: validate all of them in the `pins` step. `fmt`, `doc`, `audit`, `deny`
and `machete` take `true`, `false` or empty (callers pass expressions that can
be empty). `doc-tests` defaults to `true`, so an empty value skips it today and
must be refused. It lands before slice 1 of the
[refactor plan](../plan/refactor.md).
