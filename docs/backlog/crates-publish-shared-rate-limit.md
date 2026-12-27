# Two releases at once share the crates.io rate limit

2026-12-27

crates.io limits updates per account, not per crate, and gives a new slot about
once a minute after a burst. While one repository publishes a large workspace,
it takes each slot as it comes, and `publish_crate` in another repository's
release gives up after `MAX_ATTEMPTS`, each time a few seconds after a slot went
to the other run. The jobs that follow the publish are then skipped.

Seen on 2026-12-27: `hudr` 0.8.0 failed after 6 attempts while `hjkl` 0.49.0
published one crate a minute. Its GitHub release was already out, but AUR,
Homebrew and Scoop waited for a manual rerun once `hjkl` was done.

Options: bound the 429 retries by total time instead of attempts, within the
job's timeout, and add a random delay to the wait so that two runs don't always
meet at the same second. A test needs the `always-429` stub to end after more
than today's attempts.
