# The default container image digests are not re-pinned

2026-12-14

The default images of `alpine-apk` and `aur-bin` are pinned by digest in their
`action.yml`. Dependabot covers only GitHub Actions here
(`.github/dependabot.yml`), so nothing moves them: bump them with the other
action pins, or give them an updater.

`aur-bin/srcinfo-in-arch.sh` refreshes `archlinux-keyring` before a full upgrade
so that an aged Arch image still works; it has not run with an image old enough
to carry a stale keyring.
