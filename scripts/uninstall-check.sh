#!/usr/bin/env bash
# ipile uninstall against a real install in a sandbox HOME: what goes,
# and, more importantly, what stays.
#
# Usage: scripts/uninstall-check.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FAILS=0
pass() { printf '  ok    %s\n' "$1"; }
fail() {
  printf '  FAIL  %s\n' "$1"
  FAILS=$((FAILS + 1))
}
check() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "$label"; else fail "$label"; fi
}

# A release folder built from this checkout, so the installer runs for real.
REL="${WORK}/release"
mkdir -p "$REL"
(cd "$ROOT" && IPILE_BASE_URL="file://${REL}" bash build-and-install.sh >/dev/null 2>&1)
cp "${ROOT}/ipile.tar.gz" "${ROOT}/SHA256SUMS" "${ROOT}/version.txt" "${ROOT}/installer.sh" "$REL/"
(cd "$ROOT" && bash build-and-install.sh >/dev/null 2>&1)

# Every git write in here must land in the sandbox. git reads
# $XDG_CONFIG_HOME/git/config as the global config when ~/.gitconfig is
# missing, so HOME alone is not enough: an earlier version of these tests
# wrote into a real user's config that way.
isolate_git() {
  export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
  case "$(git config --global --show-origin --list 2>/dev/null | cut -f1 | sort -u | tr '\n' ' ')" in
    "" | "file:$HOME/"*) ;;
    *)
      echo "Refusing to run: git's global config is outside the sandbox."
      exit 2
      ;;
  esac
}

# set_up <name>. A fresh HOME with ipile installed and everything it can
# leave behind: helpers, hooks, a profile, a key, a default block.
set_up() {
  export HOME="${WORK}/$1"
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"
  isolate_git
  printf 'export EDITOR=vim\n' >"$HOME/.bashrc"
  export GIT_CONFIG_NOSYSTEM=1 NO_COLOR=1
  unset IPILE_VAR IPILE_LIB IPILE_HOME
  IPILE_BASE_URL="file://${REL}" sh "${REL}/installer.sh" >/dev/null 2>&1

  # Helpers, the way git-hooks writes them.
  (
    export IPILE_LIB="$HOME/.ipile/lib" IPILE_VAR="$HOME/.ipile/var" IPILE_RUN_ID=setup
    for f in core/ui.sh core/validate.sh core/fs.sh core/os.sh core/identity.sh core/shellfile.sh core/helpers.sh; do
      # shellcheck source=/dev/null
      . "${IPILE_LIB}/${f}"
    done
    os_detect >/dev/null 2>&1
    helpers_install "$HOME/.bashrc" >/dev/null 2>&1
  )

  # Hooks: two of ipile's, and one that is somebody else's.
  mkdir -p "$HOME/.git-hooks"
  cp "$HOME/.ipile/lib/assets/hooks/pre-commit" "$HOME/.ipile/lib/assets/hooks/pre-push" "$HOME/.git-hooks/"
  git config --global core.hooksPath "$HOME/.git-hooks"

  # A profile and a default block, which must survive a plain uninstall.
  ssh-keygen -q -t ed25519 -N "" -C me@work.dev -f "$HOME/.ssh/id_ed25519_work"
  {
    printf '# >>> ipile default github.com >>>\nHost github.com\n  IdentityFile ~/.ssh/id_ed25519_work\n# <<< ipile default github.com <<<\n\n'
    printf 'Host github-work\n  HostName github.com\n  IdentityFile ~/.ssh/id_ed25519_work\n'
  } >"$HOME/.ssh/config"
  printf 'github-work|Me Work|me@work.dev|github.com|mework\n' >"$HOME/.gitidentities"
  printf '[user]\n  name = Me Work\n' >"$HOME/.gitconfig-work"
}

echo "Dry run"
set_up dry
snapshot() { find "$HOME" -type f -not -path '*/var/*' -exec cksum {} + 2>/dev/null | sort; }
before="$(snapshot)"
"$HOME/.local/bin/ipile" uninstall --dry-run --yes >/dev/null 2>&1
check "a dry run changes no file" test "$(snapshot)" = "$before"
check "a dry run keeps the command" test -L "$HOME/.local/bin/ipile"

echo "Plain uninstall"
set_up plain
"$HOME/.local/bin/ipile" uninstall --yes >"${WORK}/plain.out" 2>&1
check "the ipile command is gone" test ! -e "$HOME/.local/bin/ipile"
check "~/.ipile is gone apart from var" bash -c "[ \"\$(ls -A '$HOME/.ipile')\" = var ]"
check "the helper block is gone" bash -c "! grep -q 'ipile shell helpers' '$HOME/.bashrc'"
check "the loader is gone from the rc file" bash -c "! grep -q 'ipile loader' '$HOME/.bashrc'"
check "ipile's shell files are gone" test ! -e "$HOME/.config/ipile/shell.bash" -a ! -e "$HOME/.config/ipile/shell.zsh"
check "the user's own rc lines stayed" grep -qxF "export EDITOR=vim" "$HOME/.bashrc"
check "ipile's hooks are gone" test ! -e "$HOME/.git-hooks/pre-commit" -a ! -e "$HOME/.git-hooks/pre-push"
check "core.hooksPath is unset" bash -c "! git config --global --get core.hooksPath"
check "the key stayed" test -f "$HOME/.ssh/id_ed25519_work"
check "the profile Host block stayed" grep -q "^Host github-work$" "$HOME/.ssh/config"
check "the default block stayed" grep -qF "# >>> ipile default github.com >>>" "$HOME/.ssh/config"
check "the identity map stayed" test -s "$HOME/.gitidentities"
check "the profile config stayed" test -f "$HOME/.gitconfig-work"
check "the PATH line stayed, since the default is keep" grep -qxF 'export PATH="$HOME/.local/bin:$PATH"' "$HOME/.bashrc"
check "it printed no update notice" bash -c "! grep -q 'Update available' '${WORK}/plain.out'"

echo "Somebody else's hook"
set_up foreign
printf '#!/bin/sh\necho mine\n' >"$HOME/.git-hooks/commit-msg"
chmod +x "$HOME/.git-hooks/commit-msg"
"$HOME/.local/bin/ipile" uninstall --yes >/dev/null 2>&1
check "their hook is untouched" test -x "$HOME/.git-hooks/commit-msg"
check "core.hooksPath still points at it" test "$(git config --global --get core.hooksPath)" = "$HOME/.git-hooks"

echo "Purge"
set_up purge
mkdir -p "$HOME/.config/ipile"
printf '[profile "work"]\n  name = Me Work\n' >"$HOME/.config/ipile/profiles"
"$HOME/.local/bin/ipile" uninstall --yes --purge >/dev/null 2>&1
check "~/.ipile is gone entirely" test ! -e "$HOME/.ipile"
check "the default block is gone" bash -c "! grep -qF 'ipile default' '$HOME/.ssh/config'"
check "the profile Host block still stayed" grep -q "^Host github-work$" "$HOME/.ssh/config"
check "the profiles file is gone" test ! -e "$HOME/.config/ipile"
check "the key still stayed" test -f "$HOME/.ssh/id_ed25519_work"
check "backups were kept outside ~/.ipile" test -d "$HOME/ipile-uninstall-backup/backups"

echo "Nothing left to remove"
set_up again
"$HOME/.local/bin/ipile" uninstall --yes >/dev/null 2>&1
out="$(IPILE_LIB="${ROOT}/lib" bash "${ROOT}/lib/uninstall.sh" --yes 2>&1)"
check "a second uninstall reports nothing left" grep -q "Only the PATH line is left\|Nothing of ipile's" <<<"$out"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "uninstall: ${FAILS} check(s) failed"
  exit 1
fi
echo "uninstall: every check passed"
