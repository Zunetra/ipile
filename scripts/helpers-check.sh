#!/usr/bin/env bash
# The shell helper block: retiring what older versions appended, writing
# the managed block, refreshing it, and removing it, against throwaway rc
# files in a sandbox HOME.
#
# Usage: scripts/helpers-check.sh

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
mkdir -p "$HOME"
export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export IPILE_HOME="$ROOT" IPILE_LIB="${ROOT}/lib" IPILE_VAR="${HOME}/.ipile-var"
export IPILE_RUN_ID="test" IPILE_DRY_RUN=0 IPILE_ASSUME_YES=0 NO_COLOR=1
for f in manifest.sh core/ui.sh core/validate.sh core/fs.sh core/os.sh core/state.sh core/identity.sh core/shellfile.sh core/helpers.sh; do
  # shellcheck source=/dev/null
  . "${IPILE_LIB}/${f}"
done
os_detect >/dev/null 2>&1

RC="$HOME/.bashrc"
USER_TOP='export EDITOR=vim
alias ll="ls -la"'
USER_BOTTOM='export PATH="$HOME/bin:$PATH"'

# legacy_rc. An rc file the way 1.0.x left it: the user's own lines, then
# each helper appended after a blank line, then more of the user's lines.
legacy_rc() {
  {
    printf '%s\n' "$USER_TOP"
    for f in gitidentity gclone gremote gitprofile; do
      printf '\n'
      cat "${IPILE_LIB}/assets/shell/legacy/${f}.sh"
    done
    printf '%s\n' "$USER_BOTTOM"
  } >"$RC"
}

outside() { helpers_outside_block "$RC"; }

echo "Moving a 1.0.x install over"
legacy_rc
check "the old helpers are seen as legacy" test "$(helpers_status "$RC")" = "legacy"
helpers_install "$RC" >/dev/null 2>&1
check "no helper is left loose in the rc file" bash -c "! helpers_outside_blocks '$RC' | grep -qE '^(gclone|gremote|gitprofile|_ipile_identities_file)\\(\\)'"
check "the rc file loads ipile's shell file" shellfile_rc_loads "$RC"
check "ipile's shell file holds the helpers" helpers_shellfile_current bash
check "the block is current" test "$(helpers_status "$RC")" = "current"
check "the user's own lines are all still there" bash -c "grep -qxF 'export EDITOR=vim' '$RC' && grep -qxF 'alias ll=\"ls -la\"' '$RC' && grep -qxF 'export PATH=\"\$HOME/bin:\$PATH\"' '$RC'"
check "bash can load every helper from it" bash -c "source '$RC' && type gclone gremote gitprofile _ipile_key_for"
if command -v zsh >/dev/null 2>&1; then
  check "zsh can load every helper from it" zsh -c "source '$RC' && whence gclone gremote gitprofile _ipile_key_for"
fi

echo "Running it again"
backups_before="$(find "$IPILE_VAR" -type f 2>/dev/null | wc -l)"
check "a second install reports no change" bash -c "! (HOME='$HOME' IPILE_LIB='$IPILE_LIB' IPILE_VAR='$IPILE_VAR' IPILE_RUN_ID=test2; for f in core/ui.sh core/fs.sh core/helpers.sh; do . \"\$IPILE_LIB/\$f\"; done; helpers_install '$RC')"
check "and leaves no new backup" test "$(find "$IPILE_VAR" -type f 2>/dev/null | wc -l)" -eq "$backups_before"
check "the rc file still has exactly one loader" test "$(grep -cxF '# >>> ipile loader >>>' "$RC")" -eq 1

echo "An edited old copy"
legacy_rc
sed -i.bak 's/Clone as which identity?/Pick an identity:/' "$RC" && rm -f "${RC}.bak"
out="$(helpers_install "$RC" 2>&1)"
check "the edit is reported, not deleted" grep -q "edited gclone()" <<<"$out"
check "the edited copy is still there" grep -qF "Pick an identity:" "$RC"
check "the untouched helpers were retired from the rc file" bash -c "[ \"\$(grep -c '^gremote()' '$RC')\" -eq 0 ]"
check "the block comes after it, so it wins" bash -c "source '$RC' && type gclone | grep -q 'Clone as which identity?'"
check "the block counts as current" test "$(helpers_status "$RC")" = "current"

echo "A block from an older ipile"
{
  printf '%s\n\n' "$USER_TOP"
  printf '%s\n' "$(fs_block_begin "$HELPERS_OLD_RC_BLOCK")"
  printf '# an older version of the helpers\ngclone() { echo old; }\n'
  printf '%s\n' "$(fs_block_end "$HELPERS_OLD_RC_BLOCK")"
  printf '%s\n' "$USER_BOTTOM"
} >"$RC"
check "it is seen as stale" test "$(helpers_status "$RC")" = "stale"
helpers_refresh >/dev/null 2>&1
check "refresh brings it current" test "$(helpers_status "$RC")" = "current"
check "and moves it out of the rc file" bash -c "! grep -qF '# >>> ipile shell helpers >>>' '$RC'"
check "the line after the block survived" grep -qxF 'export PATH="$HOME/bin:$PATH"' "$RC"

echo "Refresh never adds helpers to a shell that had none"
printf 'export ZDOTDIR_TEST=1\n' >"$HOME/.zshrc"
helpers_refresh >/dev/null 2>&1
check ".zshrc was left without helpers" test "$(helpers_status "$HOME/.zshrc")" = "missing"
check ".zshrc is byte for byte the same" test "$(cat "$HOME/.zshrc")" = "export ZDOTDIR_TEST=1"

echo "An rc file that is a link into a config repo"
mkdir -p "$HOME/repo"
printf 'export FROM_REPO=1\n' >"$HOME/repo/.zshrc"
ln -sf "$HOME/repo/.zshrc" "$HOME/.zshrc"
before_repo="$(cat "$HOME/repo/.zshrc")"
out="$(helpers_install "$HOME/.zshrc" 2>&1)"
check "the repo's file is not written to" test "$(cat "$HOME/repo/.zshrc")" = "$before_repo"
check "it is still a link" test -L "$HOME/.zshrc"
check "ipile says which line to add, instead" grep -qF '.config/ipile/shell.zsh' <<<"$out"
printf '%s\n' "$(shellfile_loader_line zsh)" >>"$HOME/repo/.zshrc"
check "once the owner adds the line, it counts as current" test "$(helpers_status "$HOME/.zshrc")" = "current"
check "zsh loads the helpers through the link" bash -c "command -v zsh >/dev/null || exit 0; HOME='$HOME' zsh -c 'source ~/.zshrc && whence gclone'"
rm -f "$HOME/.zshrc"

echo "Removing the helpers"
printf '%s\n%s\n' "$USER_TOP" "$USER_BOTTOM" >"$RC"
original="$(cat "$RC")"
helpers_install "$RC" >/dev/null 2>&1
helpers_remove "$RC" >/dev/null 2>&1
check "removal gives back the original file exactly" test "$(cat "$RC")" = "$original"
legacy_rc
helpers_remove "$RC" >/dev/null 2>&1
check "removal also retires untouched old copies" test "$(helpers_status "$RC")" = "missing"

echo "A dry run right after an upgrade"
APP="${WORK}/app"
mkdir -p "$APP"
cp -R "${ROOT}/bin" "${ROOT}/lib" "$APP/"
printf 'v9.9.9\n' >"${APP}/VERSION"
rm -rf "$HOME"
mkdir -p "$HOME"
legacy_rc
app_ipile() {
  IPILE_VAR="${WORK}/app-var" IPILE_BASE_URL="file://${WORK}/no-release" bash "${APP}/bin/ipile" "$@" </dev/null
}
home_snapshot() { (cd "$HOME" && find . | sort && find . -type f -exec cksum {} + | sort); }
home_before="$(home_snapshot)"
for args in "run --dry-run --yes" "plan --yes" "--dry-run --yes"; do
  # shellcheck disable=SC2086
  app_ipile $args >"${WORK}/dry.out" 2>&1
  check "ipile ${args}: writes no state" test ! -e "${WORK}/app-var"
  check "ipile ${args}: leaves the home folder as it was" test "$(home_snapshot)" = "$home_before"
done
app_ipile status >/dev/null 2>&1
check "the next real command refreshes the helpers" test "$(helpers_status "$RC")" = "current"
check "and remembers the version" grep -qxF 'helpers_version=v9.9.9' "${WORK}/app-var/state"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "helpers: ${FAILS} check(s) failed"
  exit 1
fi
echo "helpers: every check passed"
