#!/usr/bin/env bash
# Writes the .SRCINFO of the PKGBUILD, inside the Arch container build.sh
# starts.
#
# Mounts (set up by build.sh):
#   /in   the PKGBUILD and the files beside it, read-only
#   /out  where .SRCINFO goes, writable by any user
set -euo pipefail

# The pinned image ages, and a package signed by a key added since it was
# built fails to verify with "unknown trust". So refresh the keyring first,
# then upgrade everything: `-Sy` on its own would leave a refreshed database
# over an old install, a partial upgrade Arch does not support, so it is only
# ever followed by `-Su`.
pacman -Sy --noconfirm archlinux-keyring
pacman -Su --noconfirm

# makepkg refuses to run as root.
useradd -m builder
workdir=/home/builder/pkg
mkdir "$workdir"
cp -R /in/. "$workdir"
chown -R builder: "$workdir"

su builder -c "cd '$workdir' && makepkg --printsrcinfo >/out/.SRCINFO"
