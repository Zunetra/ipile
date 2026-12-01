#!/usr/bin/env bash
# The config repo, workspace, shell and editor modules, against a local
# fake config repo in a sandbox HOME. No network.
#
# Usage: scripts/config-check.sh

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

export HOME="${WORK}/home"
mkdir -p "$HOME/.ssh" "$HOME/Projects"
chmod 700 "$HOME/.ssh"
export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export IPILE_HOME="$ROOT" IPILE_LIB="${ROOT}/lib" IPILE_VAR="${HOME}/.ipile-var"
export IPILE_RUN_ID="test" IPILE_DRY_RUN=0 IPILE_ASSUME_YES=0 NO_COLOR=1
unset SSH_AUTH_SOCK
case "$(git config --global --show-origin --list 2>/dev/null | cut -f1 | sort -u | tr '\n' ' ')" in
  "" | "file:$HOME/"*) ;;
  *)
    echo "Refusing to run: git's global config is outside the sandbox."
    exit 2
    ;;
esac

for f in manifest.sh core/ui.sh core/validate.sh core/fs.sh core/os.sh core/state.sh \
  core/identity.sh core/projects.sh core/profiles.sh core/configfiles.sh core/shellfile.sh core/helpers.sh; do
  # shellcheck source=/dev/null
  . "${IPILE_LIB}/${f}"
done
os_detect >/dev/null 2>&1
IDENTITIES_FILE="$HOME/.gitidentities"
SSH_CONFIG="$HOME/.ssh/config"
PROFILES_DIR="$HOME/.config/ipile"
PROFILES_FILE="${PROFILES_DIR}/profiles"
CF_LINKED_FILE="${PROFILES_DIR}/linked"

# === A fake config repo, with folders that must never be fetched

ORIGIN="${WORK}/origin"
mkdir -p "$ORIGIN/Config/.config/nvim/lua" "$ORIGIN/Config/.config/git" "$ORIGIN/Config/.config/shell" \
  "$ORIGIN/Config/.ssh" "$ORIGIN/Skills/big" "$ORIGIN/Memory"
printf 'export FROM_REPO_ZSH=1\n' >"$ORIGIN/Config/.zshrc"
printf 'export FROM_REPO_BASH=1\n' >"$ORIGIN/Config/.bashrc"
printf 'set number\n' >"$ORIGIN/Config/.vimrc"
printf 'require("config.lazy")\n' >"$ORIGIN/Config/.config/nvim/init.lua"
printf 'return {}\n' >"$ORIGIN/Config/.config/nvim/lua/plugins.lua"
printf 'export EDITOR=nvim\n' >"$ORIGIN/Config/.config/shell/env"
printf '[alias]\n\tst = status\n[pull]\n\trebase = true\n' >"$ORIGIN/Config/.config/git/config"
printf 'Host repo-defined\n  HostName example.org\n  User git\n' >"$ORIGIN/Config/.ssh/config"
head -c 20000 /dev/urandom | base64 >"$ORIGIN/Skills/big/skill.md"
printf 'private notes\n' >"$ORIGIN/Memory/notes.md"
git -C "$ORIGIN" init -q -b main
git -C "$ORIGIN" -c user.name=t -c user.email=t@t add -A
git -C "$ORIGIN" -c user.name=t -c user.email=t@t commit -qm init
git clone -q --bare "$ORIGIN" "${WORK}/origin.git"
git -C "${WORK}/origin.git" config uploadpack.allowFilter true

# === What is already on this machine

printf 'export MINE=1\n' >"$HOME/.bashrc"
mkdir -p "$HOME/.config/nvim"
printf 'my own nvim file\n' >"$HOME/.config/nvim/local.lua"
printf 'Host github-work\n  HostName github.com\n' >"$SSH_CONFIG"
git config --global user.name "Me"

echo "Fetching only the config folder"
cf_set repo "file://${WORK}/origin.git"
cf_set folder Config
cf_set path "~/Projects/config-files"
cf_set mode link
cf_clone >/dev/null 2>&1
REPO="$HOME/Projects/config-files"
check "it cloned" test -d "$REPO/.git"
check "the config folder is there" test -f "$REPO/Config/.zshrc"
check "Skills/ never reached the machine" test ! -e "$REPO/Skills"
check "Memory/ never reached the machine" test ! -e "$REPO/Memory"
check "their contents were never downloaded" \
  bash -c "git -C '$REPO' rev-list --objects --missing=print HEAD 2>/dev/null | grep -q '^?'"

echo "Dry run"
snap() { find "$HOME" -path "$REPO" -prune -o -type f -print -exec cksum {} \; 2>/dev/null | sort; }
before="$(snap)"
IPILE_DRY_RUN=1 cf_apply </dev/null >/dev/null 2>&1
check "a dry run changes nothing" test "$(snap)" = "$before"

echo "Placing"
printf 'y\n' | cf_apply >/dev/null 2>&1
check "~/.zshrc links to the repo" test "$(readlink "$HOME/.zshrc")" = "$REPO/Config/.zshrc"
check "~/.bashrc links to the repo" test "$(readlink "$HOME/.bashrc")" = "$REPO/Config/.bashrc"
check "the old ~/.bashrc was backed up" bash -c "grep -rqx 'export MINE=1' '$IPILE_VAR/backups'"
check "~/.vimrc links to the repo" test -L "$HOME/.vimrc"
check "a folder with nothing at home is linked whole" test -L "$HOME/.config/shell"
check "an existing ~/.config/nvim is walked into, not replaced" test ! -L "$HOME/.config/nvim"
check "its files are linked one by one" test -L "$HOME/.config/nvim/init.lua"
check "and the file that was only at home survived" test -f "$HOME/.config/nvim/local.lua"
check "git's config is never a link" test ! -L "$HOME/.gitconfig"
check "~/.config/git is never linked whole" test ! -L "$HOME/.config/git"
check "it includes the repo's git config" grep -qF "path = ~/Projects/config-files/Config/.config/git/config" "$HOME/.gitconfig"
check "settings from the repo apply through the include" test "$(git config --includes --global alias.st)" = "status"
check "identity set on this machine is untouched" test "$(git config --global user.name)" = "Me"
check "~/.ssh/config is never a link" test ! -L "$SSH_CONFIG"
check "its Include is at the very top" bash -c "sed -n 2p '$SSH_CONFIG' | grep -qxF 'Include ~/Projects/config-files/Config/.ssh/config'"
check "hosts from the repo resolve through it" \
  bash -c "ssh -G -F '$SSH_CONFIG' repo-defined 2>/dev/null | grep -qx 'hostname example.org'"
check "the existing Host block survived" grep -qx "Host github-work" "$SSH_CONFIG"

echo "Running it again"
out="$(printf 'y\n' | cf_apply 2>&1)"
check "nothing left to place" grep -q "0 to link" <<<"$out"
check "no second include in git's config" test "$(grep -c 'ipile config-files >>>' "$HOME/.gitconfig")" -eq 1
check "no second Include in ssh's config" test "$(grep -c '^Include ' "$SSH_CONFIG")" -eq 1

echo "Editing through a link"
printf 'set relativenumber\n' >>"$HOME/.vimrc"
check "the edit landed in the repo" grep -qx "set relativenumber" "$REPO/Config/.vimrc"
out="$(cf_status 2>&1)"
check "status counts what is in place" grep -qE "✓  [0-9]+ in place" <<<"$out"
check "status reports the uncommitted change" grep -q "1 file(s) changed" <<<"$out"

echo "The shell module with a linked .zshrc"
# shellcheck source=/dev/null
. "${IPILE_LIB}/modules/shell.sh"
before_zsh="$(cat "$REPO/Config/.zshrc")"
IPILE_ASSUME_YES=1 apply >"${WORK}/shell.out" 2>&1
check "the repo's .zshrc was not written to" test "$(cat "$REPO/Config/.zshrc")" = "$before_zsh"
check "it said which line to add instead" grep -qF ".config/ipile/shell.zsh" "${WORK}/shell.out"
check "no zsh defaults over the repo's own setup" bash -c "! grep -q '>>> ipile defaults >>>' '$HOME/.config/ipile/shell.zsh' 2>/dev/null"
check "ipile's zsh file still has the PATH block" grep -q ">>> ipile path >>>" "$HOME/.config/ipile/shell.zsh"

echo "The shell module with an rc file ipile owns"
rm -f "$HOME/.bashrc"
printf 'export OWNED=1\n' >"$HOME/.bashrc"
IPILE_ASSUME_YES=1 apply >/dev/null 2>&1
check "the owned .bashrc loads ipile's file" shellfile_rc_loads "$HOME/.bashrc"
check "and gets the bash defaults" grep -q ">>> ipile defaults >>>" "$HOME/.config/ipile/shell.bash"
errs="$(HOME="$HOME" bash -ic 'exit 0' 2>&1 >/dev/null | grep -iE 'syntax error|command not found|unbound' || true)"
check "bash starts cleanly with them" test -z "$errs"

echo "The workspace module"
# shellcheck source=/dev/null
. "${IPILE_LIB}/modules/workspace.sh"
printf '~/Code\n' | apply >/dev/null 2>&1
check "it created the folder" test -d "$HOME/Code"
check "and remembered it" test "$(state_get projects_root)" = "$HOME/Code"
check "verify agrees" verify

echo "The editor module, dry run"
# shellcheck source=/dev/null
. "${IPILE_LIB}/modules/editor.sh"
spec="$(editor_archive)"
check "it picks this machine's archive" grep -qE '^nvim-(linux|macos)-(x86_64|arm64)\.tar\.gz [0-9a-f]{64}$' <<<"$spec"
out="$(IPILE_DRY_RUN=1 editor_install_nvim 2>&1)"
check "a dry run downloads nothing" test ! -e "$HOME/.local/opt"
check "and says what it would check" bash -c "grep -q 'check sha256' <<<\"\$1\" || grep -q 'is installed' <<<\"\$1\"" _ "$out"
out="$(IPILE_DRY_RUN=1 editor_config 2>&1)"
check "the existing nvim config is left alone" grep -qE "config repo|left as it is" <<<"$out"

echo "Turning links back into files"
cf_unlink_all >/dev/null 2>&1
check "~/.vimrc is a real file now" test -f "$HOME/.vimrc" -a ! -L "$HOME/.vimrc"
check "with the same contents" grep -qx "set relativenumber" "$HOME/.vimrc"
check "~/.config/shell is a real folder now" test -d "$HOME/.config/shell" -a ! -L "$HOME/.config/shell"
check "the repo itself is untouched" test -d "$REPO/.git"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "config: ${FAILS} check(s) failed"
  exit 1
fi
echo "config: every check passed"
