#!/usr/bin/env bash
# The .deb and the Homebrew formula: the package installs into a tree only
# root can write, keeps its state in the user's XDG state directory, and
# sends `ipile update` to the package manager.
#
# Usage: scripts/package-check.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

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
export NO_COLOR=1 IPILE_BASE_URL="file:///nonexistent"
unset IPILE_VAR IPILE_LIB IPILE_HOME

echo "Homebrew formula"
sed -e "s|@VERSION@|v9.9.9|g" -e "s|@VERSION_NUMBER@|9.9.9|g" -e "s|@SHA256@|$(printf '0%.0s' {1..64})|g" \
  "${ROOT}/packaging/homebrew/ipile.rb.tmpl" >"${WORK}/ipile.rb"
check "every placeholder is filled in" bash -c "! grep -q '@' '${WORK}/ipile.rb' || ! grep -qE '@[A-Z_]+@' '${WORK}/ipile.rb'"
check "it marks the install as Homebrew's" grep -qF '(libexec/".packaged").write "brew\n"' "${WORK}/ipile.rb"
if command -v ruby >/dev/null 2>&1; then
  check "it is valid Ruby" ruby -c "${WORK}/ipile.rb"
fi

if ! command -v dpkg-deb >/dev/null 2>&1; then
  echo "dpkg-deb is not installed here, so the .deb checks are skipped."
else
  echo "The .deb"
  (cd "$ROOT" && bash build-and-install.sh >/dev/null 2>&1 && bash packaging/build-deb.sh >/dev/null 2>&1)
  DEB="$(ls "${ROOT}"/ipile_*_all.deb 2>/dev/null | head -1)"
  check "it builds" test -f "$DEB"
  check "it depends on git, curl and ssh" bash -c "dpkg-deb -f '$DEB' Depends | grep -q 'git, curl, openssh-client'"
  check "/usr/bin/ipile points into /usr/share/ipile" \
    bash -c "dpkg-deb -c '$DEB' | grep -q 'usr/bin/ipile -> ../share/ipile/bin/ipile'"

  dpkg-deb -x "$DEB" "${WORK}/root"
  chmod -R a-w "${WORK}/root/usr/share/ipile"
  IPILE="${WORK}/root/usr/share/ipile/bin/ipile"

  check "it runs from a tree it cannot write to" test "$("$IPILE" version)" = "v$(dpkg-deb -f "$DEB" Version)"
  check "update points at apt instead of replacing files" bash -c "'$IPILE' update | grep -q 'sudo apt install'"
  "$IPILE" status >/dev/null 2>&1
  check "its state went to the XDG state directory" test -f "$XDG_STATE_HOME/ipile/state"
  check "and not into the package tree" test ! -e "${WORK}/root/usr/share/ipile/var"
  rm -f "$DEB"
fi

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "package: ${FAILS} check(s) failed"
  exit 1
fi
echo "package: every check passed"
