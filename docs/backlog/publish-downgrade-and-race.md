# An old or concurrent release can break a tap, bucket or AUR push

2026-12-14

- **Downgrade.** Re-running an old tag's job, or a `workflow_dispatch` with an
  old `tag`, renders that release and pushes it over the newer one (`aur-bin`,
  `brew-tap`, `scoop-bucket`). For the AUR a guard needs the repository's
  `.SRCINFO` and `vercmp`, which is in the Arch container while `push.sh` runs
  on the host. Options: move the push into the container, or leave it to the
  caller's job conditions.
- **Race.** `brew-tap` and `scoop-bucket` push to one shared `main` each, and
  `ssh_push` (`lib/ssh-push.sh`) has no fetch, rebase or retry, so of two
  repositories releasing at once the slower push is rejected as non
  fast-forward; re-running it works. A `git pull --rebase` and one retry would
  fix it, with its own test. None has been seen.

`scoop-bucket/known_hosts` is a copy of `brew-tap/known_hosts`, kept equal by
`tests/scoop-bucket.sh`; a change to `ssh_push` could move one copy into `lib/`.
