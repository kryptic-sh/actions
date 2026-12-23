# Publish secrets: the `release` environment or the organisation

2026-12-13

`CARGO_REGISTRY_TOKEN`, `AUR_SSH_KEY`, `BREW_SSH_KEY` and `SCOOP_SSH_KEY` are
organisation secrets visible to every repository. No `release` environment holds
a secret, and no repository that uses these actions has its own copy (`gh api`,
2026-12-24). Two recorded decisions contradict each other, and the owner is
asked once for all repositories. It is neither decided nor done.

- **Move them into each repository's `release` environment** (decided
  2026-12-13, in this backlog). The reason recorded: repository and organisation
  secrets reach every job, and only an environment secret is limited to the jobs
  that name the environment, which the `v*` tag policy then guards. The owner
  holds the values, which cannot be read back, and sets each one the
  repository's workflow reads with
  `gh secret set <NAME> --env release -R kryptic-sh/<repo>`. A publish job that
  names no `release` environment has to name one first. An environment secret
  takes precedence over a repository or organisation secret of the same name, so
  a repository uses it once it is set. Deleting or narrowing the organisation
  copies afterwards is a separate destructive step that needs the owner's
  go-ahead: do it repository by repository, once a release has proven the
  environment value.
- **Keep them on the organisation** (decided 2026-12-18, recorded in hudr,
  `a71864d`). The reasons recorded: keys are rotated in one place for every
  repository, and the `release` environment's `v*` tag policy still gates those
  jobs.

No recommendation: the question is which of the two decisions stands.

Whichever it is, the `aur-bin`, `brew-tap` and `scoop-bucket` sections of
`README.md` and the `ssh-key` descriptions in their `action.yml` say the key is
the `release` environment's, which is not true today.
