#!/usr/bin/env bash
# dev-cleanup against a fake projects folder in a sandbox HOME: a dry run
# deletes nothing, --yes deletes only old build output, skip paths are
# never touched, and --restore leaves linked rc files and other credential
# helpers alone. --system and --docker only ever run as a dry run here.
#
# Usage: scripts/cleanup-check.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
CLEAN="${ROOT}/lib/assets/bin/dev-cleanup"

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
mkdir -p "$HOME"
export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
unset DEV_CLEANUP_SKIP
case "$(git config --global --show-origin --list 2>/dev/null | cut -f1 | sort -u | tr '\n' ' ')" in
  "" | "file:$HOME/"*) ;;
  *)
    echo "Refusing to run: git's global config is outside the sandbox."
    exit 2
    ;;
esac

P="$HOME/Projects"
old() { touch -d '60 days ago' "$@" 2>/dev/null || touch -t "$(date -v-60d +%Y%m%d%H%M 2>/dev/null)" "$@"; }

# mkart <path>. A build folder with a file in it, 60 days old.
mkart() {
  mkdir -p "$1"
  printf 'x\n' >"$1/f"
  old "$1/f" "$1"
}
mkart "$P/app/node_modules"
mkart "$P/app/dist"
mkart "$P/crate/target"
printf '[package]\nname = "c"\n' >"$P/crate/Cargo.toml"
mkart "$P/notes/target"
mkart "$P/keep/me/node_modules"
mkdir -p "$P/fresh/node_modules" && printf 'x\n' >"$P/fresh/node_modules/f"
printf 'console.log(1)\n' >"$P/app/index.js"
old "$P/app/index.js"

mkdir -p "$XDG_CONFIG_HOME/ipile"
git config -f "$XDG_CONFIG_HOME/ipile/profiles" --add cleanup.skip "/Projects/keep"

echo "Dry run"
bash "$CLEAN" --modules --targets --builds --path "$P" >"${WORK}/dry.out" 2>&1
check "it reports old node_modules" grep -q "app/node_modules" "${WORK}/dry.out"
check "nothing was deleted" test -d "$P/app/node_modules" -a -d "$P/crate/target" -a -d "$P/app/dist"

echo "With --yes"
bash "$CLEAN" --modules --targets --builds --path "$P" --yes >"${WORK}/yes.out" 2>&1
check "old node_modules is gone" test ! -e "$P/app/node_modules"
check "old target/ is gone" test ! -e "$P/crate/target"
check "a folder named target with no Cargo.toml beside it is kept" test -d "$P/notes/target"
check "old dist/ is gone" test ! -e "$P/app/dist"
check "source files are untouched" test -f "$P/app/index.js"
check "a skip path from the profiles file is untouched" test -d "$P/keep/me/node_modules"
check "build output younger than the threshold is untouched" test -d "$P/fresh/node_modules"

echo "Skips from the environment"
mkart "$P/client/node_modules"
DEV_CLEANUP_SKIP="/Projects/client" bash "$CLEAN" --modules --path "$P" --yes >/dev/null 2>&1
check "DEV_CLEANUP_SKIP is honoured" test -d "$P/client/node_modules"

echo "--restore"
mkdir -p "$HOME/repo"
printf 'export FROM_REPO=1\n' >"$HOME/repo/.bashrc"
ln -s "$HOME/repo/.bashrc" "$HOME/.bashrc"
git config --global credential.helper libsecret
bash "$CLEAN" --restore --yes >"${WORK}/restore.out" 2>&1
check "a linked .bashrc is not written to" test "$(cat "$HOME/repo/.bashrc")" = "export FROM_REPO=1"
check "it says to add the line in the repo" grep -q "is a link" "${WORK}/restore.out"
check "a non-store credential helper is left alone" test "$(git config --global credential.helper)" = "libsecret"
git config --global credential.helper store
bash "$CLEAN" --restore --yes >/dev/null 2>&1
check "a plain store helper is moved under XDG" \
  test "$(git config --global credential.helper)" = "store --file $XDG_CONFIG_HOME/git/credentials"

echo "--caches"
mkdir -p "$HOME/.cache/node/corepack" "$HOME/.cache/typescript"
printf 'x\n' >"$HOME/.cache/node/corepack/f"
printf 'x\n' >"$HOME/.cache/typescript/f"
# npm, pnpm and go can point at real caches through the environment, so stand-ins take their place.
mkdir -p "${WORK}/stubs"
for tool in npm pnpm go; do
  printf '#!/bin/sh\nexit 0\n' >"${WORK}/stubs/${tool}"
  chmod +x "${WORK}/stubs/${tool}"
done
env -u NPM_CONFIG_CACHE PATH="${WORK}/stubs:${PATH}" bash "$CLEAN" --caches --path "$P" --yes >"${WORK}/caches.out" 2>&1
check "a tool cache is cleared" test ! -e "$HOME/.cache/typescript"
check "corepack's pnpm and yarn are kept" test -f "$HOME/.cache/node/corepack/f"

echo "--system, dry run only"
bash "$CLEAN" --system >"${WORK}/system.out" 2>&1
check "it names this machine's package cache cleaner" \
  grep -qE "would run: (sudo apt-get clean|sudo dnf clean all|sudo pacman -Sc|sudo zypper clean|sudo apk cache clean|brew cleanup)|no supported package manager" "${WORK}/system.out"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "cleanup: ${FAILS} check(s) failed"
  exit 1
fi
echo "cleanup: every check passed"
