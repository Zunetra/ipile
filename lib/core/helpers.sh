#!/usr/bin/env bash
# The shell helpers: gclone, gremote, gitprofile and the identity
# functions they share. Sourced, never executed. Kept bash 3.2 safe.
#
# They live in ipile's own shell files (lib/core/shellfile.sh), one block
# per shell, which the rc files load. Two older layouts are moved over:
#
#   1.0.x    each helper appended to the rc file once, never updated
#   earlier  one "shell helpers" block inside the rc file itself
#
# Neither survives a config repo whose .zshrc is a link, which ipile must
# never write into. The shell file does.

# The files, in the order they are written: gitidentity first, because the
# other three call its functions.
HELPERS_FILES="gitidentity gclone gremote gitprofile"
HELPERS_BLOCK="helpers"
# The block name an earlier build wrote straight into rc files.
HELPERS_OLD_RC_BLOCK="shell helpers"

# helpers_marker <file>. The function name 1.0.x matched on, used to spot
# a copy outside any block.
helpers_marker() {
  case "$1" in
    gitidentity) printf '_ipile_identities_file()' ;;
    *) printf '%s()' "$1" ;;
  esac
}

# helpers_content. The block body, exactly as it is written.
helpers_content() {
  local f first=1
  for f in $HELPERS_FILES; do
    [ "$first" -eq 1 ] || printf '\n'
    first=0
    cat "${IPILE_LIB}/assets/shell/${f}.sh"
  done
}

# helpers_outside_blocks <rc>. The rc file with every ipile block left
# out, for spotting helpers an older version appended loose.
helpers_outside_blocks() {
  awk '
    /^# >>> ipile .* >>>$/ { skip = 1; next }
    /^# <<< ipile .* <<<$/ { skip = 0; next }
    !skip { print }
  ' "$1"
}

# helpers_has_legacy <rc>. True when a helper sits loose in the rc file,
# as 1.0.x wrote it.
helpers_has_legacy() {
  local f
  [ -f "$1" ] || return 1
  for f in $HELPERS_FILES; do
    helpers_outside_blocks "$1" | grep -qF "$(helpers_marker "$f")" && return 0
  done
  return 1
}

# helpers_shellfile_current <shell>. True when ipile's file for that
# shell holds exactly the helpers that ship.
helpers_shellfile_current() {
  [ "$(shellfile_get "$1" "$HELPERS_BLOCK")" = "$(helpers_content)" ]
}

# helpers_status <rc>. One of:
#   current   the rc file loads ipile's file, and it holds today's helpers
#   stale     helpers from an older layout or an older ipile
#   legacy    1.0.x helpers loose in the rc file
#   missing   none
helpers_status() {
  local rc="$1" sh
  [ -f "$rc" ] || {
    printf 'missing'
    return 0
  }
  sh="$(shellfile_rc_shell "$rc")"
  if fs_has_block "$rc" "$HELPERS_OLD_RC_BLOCK"; then
    printf 'stale'
  elif shellfile_rc_loads "$rc" && [ -n "$(shellfile_get "$sh" "$HELPERS_BLOCK")" ]; then
    # An edited 1.0.x copy left loose is accepted: the rc file loads
    # ipile's file after it, so ipile's version is the one that counts.
    if helpers_shellfile_current "$sh"; then printf 'current'; else printf 'stale'; fi
  elif helpers_has_legacy "$rc"; then
    printf 'legacy'
  else
    printf 'missing'
  fi
}

# helpers_retire_legacy <rc>. Removes each helper 1.0.x appended, but only
# an untouched copy of what it shipped. A copy someone edited stays, and
# ipile's file, loaded after it, takes over, since the last definition of
# a shell function is the one that counts.
helpers_retire_legacy() {
  local rc="$1" f
  for f in $HELPERS_FILES; do
    helpers_outside_blocks "$rc" | grep -qF "$(helpers_marker "$f")" || continue
    if fs_remove_exact "$rc" "${IPILE_LIB}/assets/shell/legacy/${f}.sh"; then
      ui_ok "Retired the old ${f} in $(ident_tilde "$rc")"
    else
      ui_warn "$(ident_tilde "$rc") has an edited $(helpers_marker "$f") of its own. Left as it is."
      ui_info "ipile's file is loaded after it, so ipile's version is the one your shell uses."
    fi
  done
}

# helpers_install <rc>. Writes today's helpers into ipile's files, moves
# an older layout out of the rc file, and makes the rc file load ipile's
# file. Returns 1 when everything was already current.
helpers_install() {
  local rc="$1" changed=1
  if ! shellfile_rc_is_linked "$rc"; then
    helpers_retire_legacy "$rc"
    fs_remove_block "$rc" "$HELPERS_OLD_RC_BLOCK" >/dev/null 2>&1 && changed=0
  fi
  helpers_content | shellfile_set both "$HELPERS_BLOCK" && changed=0
  shellfile_path_block
  if ! shellfile_rc_loads "$rc"; then
    shellfile_hook "$rc" && changed=0
  fi
  return "$changed"
}

# helpers_refresh. Brings the helpers up to date wherever they already
# are, and adds them nowhere new. Run after an update, so it must never
# put helpers into a shell that never had them.
helpers_refresh() {
  local rc n=0
  for rc in $(fs_shell_rcs 2>/dev/null); do
    case "$(helpers_status "$rc")" in
      stale | legacy) helpers_install "$rc" >/dev/null && n=$((n + 1)) ;;
    esac
  done
  [ "$n" -gt 0 ] && ui_ok "Shell helpers refreshed. Open a new shell to use them."
  return 0
}

# helpers_remove <rc>. Takes the helpers back out: ipile's block, the
# loader in an rc file ipile owns, and any untouched 1.0.x copies.
helpers_remove() {
  local rc="$1" removed=1 f
  shellfile_unset "$HELPERS_BLOCK"
  if ! shellfile_rc_is_linked "$rc"; then
    fs_remove_block "$rc" "$HELPERS_OLD_RC_BLOCK" >/dev/null 2>&1 && removed=0
    fs_remove_block "$rc" "$SHELLFILE_LOADER_BLOCK" >/dev/null 2>&1 && removed=0
    for f in $HELPERS_FILES; do
      fs_remove_exact "$rc" "${IPILE_LIB}/assets/shell/legacy/${f}.sh" && removed=0
    done
  fi
  return "$removed"
}
