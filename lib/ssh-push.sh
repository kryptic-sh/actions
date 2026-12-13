#!/usr/bin/env bash
# The push side the packaging actions share (aur-bin, brew-tap): the key, the
# pinned host keys, and a clone, commit and push of some files. Sourced by an
# action's push.sh, which defines `fail` (print an ::error:: and exit) and
# keeps what is its own: which inputs it checks, and which test hooks it
# refuses.

# Prints the ssh command git pushes over: the key and the pinned host keys it
# is given, and nothing of the runner's own ssh configuration or host keys.
#   pinned_ssh_command <key-file> <known-hosts-file>
# Both paths are absolute and quoted, and the caller assigns the result in its
# script, not in an `env:` block: a `~` in an env value is never expanded. git
# runs the command through `sh -c`, tilde expansion does not apply to the
# result of a parameter expansion, and ssh does not expand `~` in a `-o` value
# either, so the pin would go unread and StrictHostKeyChecking=yes would fail
# with "No ED25519 host key is known". That is how buffr's v0.14.7 AUR publish
# broke.
#
# -F /dev/null and GlobalKnownHostsFile keep the runner's own ssh configuration
# and host keys out of it: only the pinned host keys count.
pinned_ssh_command() {
  printf "ssh -F /dev/null -i '%s' -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile='%s' -o GlobalKnownHostsFile=/dev/null\n" "$1" "$2"
}

# Writes `<name>=<value>` to GITHUB_OUTPUT, when set.
#   set_output <name> <value>
set_output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
  fi
}

# Reads the key into SSH_KEY and drops it from the environment, so no child
# process inherits it. It is never printed.
load_ssh_key() {
  SSH_KEY=${INPUT_SSH_KEY:-}
  # A job that already exports SSH_KEY would hand the key to git, ssh and cp.
  export -n SSH_KEY
  unset INPUT_SSH_KEY
}

# Ends the script, pushing nothing, for a dry run; refuses a dry-run value that
# is neither true nor false.
#   finish_if_dry_run <dry-run>
finish_if_dry_run() {
  case "$1" in
    true)
      echo "Dry run: pushing nothing."
      set_output pushed false
      exit 0
      ;;
    false) ;;
    *) fail "dry-run must be 'true' or 'false', got '$1'" ;;
  esac
}

# Refuses an empty SSH_KEY and one that is not a PEM or OpenSSH private key.
#   check_ssh_key <what to pass>
check_ssh_key() {
  [ -n "$SSH_KEY" ] || fail "ssh-key is empty; pass $1"
  [[ "$SSH_KEY" == -----BEGIN\ * ]] || fail "ssh-key is not a private key in PEM or OpenSSH format"
}

# Sets REMOTE to the default remote, or to a test hook's local directory,
# which it checks and warns about.
#   resolve_remote <hook-name> <hook-value> <default-remote>
resolve_remote() {
  REMOTE=$3
  if [ -n "$2" ]; then
    [[ "$2" == /* && -d "$2" ]] ||
      fail "$1 must be the absolute path of a directory, got '$2'"
    echo "::warning::$1 is set: pushing to $2. This is for tests only."
    REMOTE=$2
  fi
}

# Clones REMOTE with the key, copies the files in, and pushes one commit to
# the branch, or does nothing when they are what the remote already has. The
# key lives in a mode 600 file of a directory only this user can enter, and is
# removed at the end.
#   ssh_push <scratch-prefix> <known-hosts> <directory> <branch> <message>
#     <label> <file>...
# Each <file> is a path relative to <directory>, kept in the repository.
# `git add -f`: a remote's .gitignore (the AUR repositories') may exclude what
# is new.
ssh_push() {
  local prefix="$1" known_hosts="$2" directory="$3" branch="$4" message="$5"
  local label="$6" scratch file
  shift 6
  scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/${prefix}-push.XXXXXX")
  # shellcheck disable=SC2064 # the path is fixed now
  trap "rm -rf -- '$scratch'" EXIT
  (
    umask 077
    printf '%s\n' "$SSH_KEY" >"$scratch/key"
  )
  chmod 600 "$scratch/key"
  cp "$known_hosts" "$scratch/known_hosts"
  chmod 600 "$scratch/known_hosts"

  # Assigned HERE, from absolute paths, not in an `env:` block (see
  # pinned_ssh_command for why).
  GIT_SSH_COMMAND=$(pinned_ssh_command "$scratch/key" "$scratch/known_hosts")
  export GIT_SSH_COMMAND

  git clone --quiet -- "$REMOTE" "$scratch/repo"
  cd "$scratch/repo" || fail "cannot enter the clone"
  for file in "$@"; do
    mkdir -p "$(dirname "$file")"
    cp "$directory/$file" "$file"
  done
  git add -f -- "$@"
  if git diff --cached --quiet; then
    echo "Nothing to push: ${label} is already up to date."
    set_output pushed false
    exit 0
  fi
  git -c user.name=kryptic-sh-ci -c user.email=ci@kryptic.sh commit --quiet -m "$message"
  git push --quiet origin "HEAD:${branch}"
  echo "Pushed ${message}"
  set_output pushed true
}
