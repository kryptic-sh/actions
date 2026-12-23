# `ci-verdict` cannot check a scope script's choice

2026-12-13

`allow-skipped` cannot say "skipped if and only if not chosen". krypt and pikr,
whose scope script chooses the jobs, check that a chosen job succeeded and an
unchosen one was skipped in inline Python that no linter reads: krypt then runs
`ci-verdict`, while pikr's `ci-result` is its script alone, and its rule also
covers event-gated jobs that its scope script does not print. tmxr does not
check it: outside the jobs it passes as `require-success`, any job may be
skipped.

The work: give `ci-verdict` a per-job expectation input, a JSON object of job to
`true` (must succeed) or `false` (must be skipped), a new public input. To
replace the scripts it must also fail when the object and `needs` list different
jobs, the job that chooses aside. krypt can pass its script's object; pikr has
to add its event-gated jobs to it first.
