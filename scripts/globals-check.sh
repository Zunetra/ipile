#!/usr/bin/env bash
# git-globals presets, the editor, the new aliases run in a real repo, a
# config repo's settings being kept, and the account collision helpers.
#
# Usage: scripts/globals-check.sh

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

new_home() {
  export HOME="${WORK}/$1"
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"
  export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
  export IPILE_HOME="$ROOT" IPILE_LIB="${ROOT}/lib" IPILE_VAR="${HOME}/.ipile-var"
  export IPILE_RUN_ID="test" IPILE_DRY_RUN=0 IPILE_ASSUME_YES=1 NO_COLOR=1
  case "$(git config --global --show-origin --list 2>/dev/null | cut -f1 | sort -u | tr '\n' ' ')" in
    "" | "file:$HOME/"*) ;;
    *)
      echo "Refusing to run: git's global config is outside the sandbox."
      exit 2
      ;;
  esac
  local f
  for f in manifest.sh core/ui.sh core/validate.sh core/fs.sh core/os.sh core/state.sh \
    core/identity.sh core/profiles.sh core/configfiles.sh; do
    # shellcheck source=/dev/null
    . "${IPILE_LIB}/${f}"
  done
  os_detect >/dev/null 2>&1
  IDENTITIES_FILE="$HOME/.gitidentities"
  SSH_CONFIG="$HOME/.ssh/config"
  PROFILES_DIR="$HOME/.config/ipile"
  PROFILES_FILE="${PROFILES_DIR}/profiles"
  touch "$SSH_CONFIG" "$IDENTITIES_FILE"
  # shellcheck source=/dev/null
  . "${IPILE_LIB}/modules/git-globals.sh"
}

echo "Recommended preset, the default"
new_home rec
apply >/dev/null 2>&1
check "pull rebases" test "$(git config --global pull.rebase)" = "true"
check "fixups autosquash" test "$(git config --global rebase.autosquash)" = "true"
check "the editor is set to something installed" test -n "$(git config --global core.editor)"
check "verify agrees" verify

echo "Minimal preset"
new_home min
state_set git_globals_preset minimal
apply >/dev/null 2>&1
check "pull keeps merging, as before presets" test "$(git config --global pull.rebase)" = "false"
check "no recommended extras" bash -c "! git config --global rebase.autosquash"
check "verify agrees" verify

echo "A chosen editor"
new_home editor
state_set git_editor nano
apply >/dev/null 2>&1
check "core.editor is the chosen one" test "$(git config --global core.editor)" = "nano"

echo "Your config repo's settings are kept"
new_home repo
mkdir -p "$HOME/cfg/Config/.config/git"
git -C "$HOME/cfg" init -q
printf '[pull]\n\trebase = false\n' >"$HOME/cfg/Config/.config/git/config"
cf_set repo "file://${HOME}/cfg"
cf_set folder Config
cf_set path "~/cfg"
printf '[include]\n\tpath = ~/cfg/Config/.config/git/config\n' >"$HOME/.gitconfig"
out="$(apply 2>&1)"
check "ipile did not write pull.rebase over it" bash -c "! git config --global --no-includes pull.rebase"
check "it says which it kept" grep -q "Kept from your config repo:.*pull.rebase" <<<"$out"
check "the repo's value applies" test "$(git config --includes --global pull.rebase)" = "false"
check "verify does not count kept keys as missing" verify

echo "The new aliases, in a real repository"
new_home aliases
apply >/dev/null 2>&1
git config --global user.name t
git config --global user.email t@t
git config --global commit.gpgsign false
git init -q -b main "$HOME/origin"
git -C "$HOME/origin" commit -q --allow-empty -m init
git clone -q "$HOME/origin" "$HOME/work"
cd "$HOME/work" || exit 1
git switch -q -c feature
git commit -q --allow-empty -m one
git push -q -u origin feature 2>/dev/null
git switch -q main
git -C "$HOME/origin" branch -q -D feature
git fetch -q --prune
check "git root prints the top of the repo" test "$(git root)" = "$HOME/work"
check "git gone lists a branch whose remote was deleted" test "$(git gone)" = "feature"
printf 'x\n' >file && git add file && git commit -q -m file
check "git amend works" git amend
check "git last shows a commit" bash -c "git last | grep -q '^commit '"
check "git sync rebases onto the upstream" git sync
check "git pushf is force-with-lease" test "$(git config --global alias.pushf)" = "push --force-with-lease"
cd "$ROOT" || exit 1

echo "Adding an account whose name is taken"
new_home collide
# shellcheck source=/dev/null
. "${IPILE_LIB}/modules/git-accounts.sh"
printf 'github-work|Me Work|me@work.dev|github.com|mework\ngithub-side|S|s@s|github.com|s\n' >"$IDENTITIES_FILE"
accounts_drop_map_line github-work
check "the old map line is dropped" bash -c "! grep -q '^github-work|' '$IDENTITIES_FILE'"
check "the other profiles stay" grep -q "^github-side|" "$IDENTITIES_FILE"
ssh-keygen -q -t ed25519 -N "" -C old -f "$HOME/.ssh/id_ed25519_work"
old_fp="$(ssh-keygen -lf "$HOME/.ssh/id_ed25519_work.pub" | awk '{print $2}')"
IPILE_ASSUME_YES=1 accounts_regenerate_key "$HOME/.ssh/id_ed25519_work" me@work.dev github-work >/dev/null 2>&1
check "replacing makes a new key at the same path" \
  bash -c "[ -f '$HOME/.ssh/id_ed25519_work' ] && [ \"\$(ssh-keygen -lf '$HOME/.ssh/id_ed25519_work.pub' | awk '{print \$2}')\" != '$old_fp' ]"
check "the old key is backed up" bash -c "ls '$IPILE_VAR'/backups/*/.ssh_id_ed25519_work >/dev/null 2>&1 || ls '$IPILE_VAR'/backups/*/ | grep -q id_ed25519_work"
ACCOUNTS_MODE="add"
accounts_existing_choice github-work >/dev/null 2>&1
check "in add-only mode a taken name asks for another" test "$ACCOUNTS_ACTION" = "keep"

echo "Starting fresh"
new_home fresh
# shellcheck source=/dev/null
. "${IPILE_LIB}/modules/git-accounts.sh"
for a in personal work; do
  ssh-keygen -q -t ed25519 -N "" -C "me@${a}.dev" -f "$HOME/.ssh/id_ed25519_${a}"
  printf '\nHost github-%s\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_%s\n' "$a" "$a" >>"$SSH_CONFIG"
  printf '[user]\n  name = Me %s\n  email = me@%s.dev\n' "$a" "$a" >"$HOME/.gitconfig-${a}"
  printf 'github-%s|Me %s|me@%s.dev|github.com|me%s\n' "$a" "$a" "$a" "$a" >>"$IDENTITIES_FILE"
done
printf '\nHost codeberg.org\n  HostName codeberg.org\n' >>"$SSH_CONFIG"
git config --global user.email me@personal.dev
printf 'y\n' | IPILE_ASSUME_YES=0 profiles_ensure >/dev/null 2>&1
profiles_sync --quiet >/dev/null 2>&1
ident_set_default github-personal >/dev/null 2>&1

check "start fresh is refused under --yes" bash -c "! (IPILE_ASSUME_YES=1; $(declare -f accounts_start_fresh ui_err); accounts_start_fresh)"
printf 'nope\n' | IPILE_ASSUME_YES=0 timeout 5 bash -c "$(declare -f); accounts_start_fresh" >/dev/null 2>&1
check "a wrong word changes nothing" test -f "$HOME/.gitconfig-work"

printf 'fresh\n' | IPILE_ASSUME_YES=0 accounts_start_fresh >/dev/null 2>&1
check "the profile configs are gone" test ! -e "$HOME/.gitconfig-work" -a ! -e "$HOME/.gitconfig-personal"
check "the profile Host blocks are gone" bash -c "! grep -qE '^Host github-(work|personal)$' '$SSH_CONFIG'"
check "a Host block that is not a profile's stays" grep -qx "Host codeberg.org" "$SSH_CONFIG"
check "the default block is gone" bash -c "! grep -q 'ipile default' '$SSH_CONFIG'"
check "the identity map is empty" test ! -s "$IDENTITIES_FILE"
check "the profiles file has no accounts" test -z "$(profiles_list)"
check "the includeIf rules are gone" bash -c "! grep -q 'ipile identities' '$HOME/.gitconfig'"
check "every key is kept" test -f "$HOME/.ssh/id_ed25519_work" -a -f "$HOME/.ssh/id_ed25519_personal"
check "the global identity is kept" test "$(git config --global user.email)" = "me@personal.dev"
check "the removed files were backed up" bash -c "ls -A '$IPILE_VAR'/backups/*/ | grep -q 'gitconfig-work'"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "globals: ${FAILS} check(s) failed"
  exit 1
fi
echo "globals: every check passed"
