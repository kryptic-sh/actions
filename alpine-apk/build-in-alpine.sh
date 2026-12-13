#!/bin/sh
# Builds the .apk inside the Alpine container build.sh starts. POSIX sh: the
# image has no bash until it is installed, and none is needed.
#
# Mounts (set up by build.sh):
#   /in    the APKBUILD and any files beside it, read-only
#   /dist  the release tarball the APKBUILD names, read-only
#   /out   where the finished .apk goes
# Environment: NAME is the package name.
set -eu

: "${NAME:?}"

apk add --no-cache alpine-sdk
# `abuild -r` installs the package's depends from the repository index, and
# --no-cache leaves none on disk. Older images (apk-tools 2) need this to find
# any dependency; newer ones build without it.
apk update

adduser -D builder
addgroup builder abuild
srcdest=/var/cache/distfiles
mkdir -p "$srcdest"
chmod a+w "$srcdest"
cp /dist/* "$srcdest/"
workdir=/home/builder/pkg
mkdir "$workdir"
cp -R /in/. "$workdir"
chown -R builder "$workdir"

su builder -c 'abuild-keygen -a -n'
# abuild 3.17 keeps its keys in ~/.abuild, 3.18 in ~/.config/abuild: find the
# public key and install it before abuild signs the index.
pubkey=$(find /home/builder -name '*.rsa.pub' -print -quit)
if [ -z "$pubkey" ]; then
  echo "::error::abuild-keygen wrote no public key"
  find /home/builder -name '*.rsa*'
  exit 1
fi
cp "$pubkey" /etc/apk/keys/

# -P pins the package destination, which abuild otherwise picks between
# ~/.local/share/abuild and ~/packages by what exists. -s pins the source cache
# the tarball was copied into above: abuild 3.18 defaults to it only when
# ~/.cache/abuild is missing and it is writable, so it is not left implicit.
repodest=/home/builder/packages
su builder -c "cd '$workdir' && abuild -F -r -P '$repodest' -s '$srcdest'"

# Packages land in <repodest>/<repo>/<arch>/. abuild may split out -doc and
# completion packages beside the main one, so match the version after the
# name. `2>/dev/null || true` keeps a missing directory from aborting the step
# before the check below.
apk_file=$(find "$repodest" -name "$NAME-[0-9]*.apk" -print -quit 2>/dev/null || true)
if [ -z "$apk_file" ]; then
  echo "::error::no .apk produced"
  find "$repodest" -type f 2>/dev/null || true
  exit 1
fi
cp "$apk_file" /out/
