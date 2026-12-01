#!/usr/bin/env bash
# File mutation helpers. Every write to a user's home directory goes
# through this file, which is what makes --dry-run and backups possible
# without each module remembering to opt in.

# run <cmd...>. The single choke point for anything that changes state.
run() {
  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "$*"
    return 0
  fi
  "$@"
}

# === Backups
#
# One directory per invocation, so a run can be reviewed or reversed as a
# unit. Created lazily: a run that changes nothing leaves no directory.

fs_backup_dir() {
  printf '%s/backups/%s' "$IPILE_VAR" "$IPILE_RUN_ID"
}

# fs_backup <path>. Copies a file aside before it is overwritten. A path
# that does not exist yet needs no backup and is not an error.
fs_backup() {
  local target="$1"
  [ -e "$target" ] || return 0

  local dir
  dir="$(fs_backup_dir)"

  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "backup ${target} -> ${dir}/"
    return 0
  fi

  mkdir -p "$dir"
  # Flatten the path into the filename so ~/.ssh/config and ~/config
  # cannot collide inside one backup directory.
  local flat
  flat="$(printf '%s' "${target#$HOME/}" | tr '/' '_')"
  cp -p "$target" "${dir}/${flat}"
  printf '%s\n' "$target" >>"${dir}/MANIFEST"
}

# === Writing

# fs_write <dest> <mode>, content on stdin. Backs up first, always.
fs_write() {
  local dest="$1"
  local mode="${2:-644}"

  fs_backup "$dest"

  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    cat >/dev/null
    ui_dry "write ${dest} (mode ${mode})"
    return 0
  fi

  mkdir -p "$(dirname "$dest")"
  cat >"$dest"
  chmod "$mode" "$dest"
}

# fs_install_asset <asset-name> <dest> [mode]. Copies a file out of
# lib/assets, which is the only place a config file's content is written
# down. Two modules installing the same asset install the same bytes.
fs_install_asset() {
  local asset="$1"
  local dest="$2"
  local mode="${3:-644}"
  local src="${IPILE_LIB}/assets/${asset}"

  if [ ! -f "$src" ]; then
    ui_err "Missing asset: ${asset}"
    return 1
  fi

  fs_write "$dest" "$mode" <"$src"
}

# fs_assets_match <asset-name> <dest>. True when the file on disk is
# byte-identical to the shipped asset. This is how dotfiles detect().
fs_assets_match() {
  local src="${IPILE_LIB}/assets/$1"
  local dest="$2"
  [ -f "$src" ] && [ -f "$dest" ] && cmp -s "$src" "$dest"
}

# === Appending
#
# Appending is always guarded. A block the tool already wrote is never
# written twice, and a block someone else wrote is never rewritten.

# fs_append_once <file> <marker>, content on stdin.
# The marker is grepped for as a fixed string.
fs_append_once() {
  local file="$1"
  local marker="$2"

  if [ -f "$file" ] && grep -qF "$marker" "$file" 2>/dev/null; then
    cat >/dev/null
    return 1
  fi

  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    cat >/dev/null
    ui_dry "append to ${file} (marker: ${marker})"
    return 0
  fi

  fs_backup "$file"
  mkdir -p "$(dirname "$file")"
  cat >>"$file"
  return 0
}

fs_has_marker() {
  local file="$1"
  local marker="$2"
  [ -f "$file" ] && grep -qF "$marker" "$file" 2>/dev/null
}

# === Managed blocks
#
# Text ipile owns inside a file someone else also edits, such as an rc
# file or ~/.gitconfig, fenced by two marker lines:
#
#   # >>> ipile <name> >>>
#   ...
#   # <<< ipile <name> <<<
#
# Appending once and never again, which is what fs_append_once does, means
# a fix to that text never reaches anyone who already has it. A block can
# be found, compared, replaced and removed, so it can.

fs_block_begin() { printf '# >>> ipile %s >>>' "$1"; }
fs_block_end() { printf '# <<< ipile %s <<<' "$1"; }

fs_has_block() {
  [ -f "$1" ] && grep -qxF "$(fs_block_begin "$2")" "$1" 2>/dev/null
}

# fs_block_get <file> <name>. The text between the markers, markers left
# out. Nothing when there is no block.
fs_block_get() {
  [ -f "$1" ] || return 1
  awk -v b="$(fs_block_begin "$2")" -v e="$(fs_block_end "$2")" '
    $0 == e { inside = 0 }
    inside { print }
    $0 == b { inside = 1 }
  ' "$1"
}

# fs_replace_block <file> <name> [mode], new contents on stdin. Replaces
# the block in place, or appends it when the file has none. Returns 1 and
# writes nothing when the block already holds exactly this text, so a
# second run changes nothing and leaves no backup behind.
fs_replace_block() {
  local file="$1" name="$2" mode="${3:-644}"
  local begin end new current before after
  begin="$(fs_block_begin "$name")"
  end="$(fs_block_end "$name")"
  new="$(cat)"

  if fs_has_block "$file" "$name"; then
    current="$(fs_block_get "$file" "$name")"
    [ "$current" = "$new" ] && return 1
    # Read in full before writing: piping a file into a write of itself
    # races the truncate and can empty it.
    before="$(awk -v b="$begin" '$0 == b { exit } { print }' "$file")"
    after="$(awk -v e="$end" 'found { print } $0 == e { found = 1 }' "$file")"
    {
      [ -n "$before" ] && printf '%s\n' "$before"
      printf '%s\n%s\n%s\n' "$begin" "$new" "$end"
      [ -n "$after" ] && printf '%s\n' "$after"
    } | fs_write "$file" "$mode"
    return 0
  fi

  local existing=""
  [ -f "$file" ] && existing="$(cat "$file")"
  {
    [ -n "$existing" ] && printf '%s\n\n' "$existing"
    printf '%s\n%s\n%s\n' "$begin" "$new" "$end"
  } | fs_write "$file" "$mode"
  return 0
}

# fs_remove_block <file> <name> [mode]. Deletes the block and its markers,
# along with the blank line that separated it. Returns 1 when there was
# none.
fs_remove_block() {
  local file="$1" name="$2" mode="${3:-644}" content
  fs_has_block "$file" "$name" || return 1
  # One line of lookbehind, so the blank line fs_replace_block wrote in
  # front of the block goes with it.
  content="$(awk -v b="$(fs_block_begin "$name")" -v e="$(fs_block_end "$name")" '
    $0 == b { skip = 1; if (have && prev ~ /^[[:space:]]*$/) have = 0; next }
    skip && $0 == e { skip = 0; next }
    skip { next }
    { if (have) print prev; prev = $0; have = 1 }
    END { if (have) print prev }
  ' "$file")"
  printf '%s\n' "$content" | fs_write "$file" "$mode"
}

# fs_remove_exact <file> <text-file>. Removes one exact copy of a text
# file's contents, plus the blank line written before it, from a file.
# Used to retire text an older version appended without markers: only an
# untouched copy matches, so anything a person edited is left alone.
# Returns 1 when no exact copy is there.
fs_remove_exact() {
  local file="$1" needle="$2" content
  [ -f "$file" ] && [ -f "$needle" ] || return 1
  content="$(awk -v nf="$needle" '
    BEGIN {
      while ((getline line < nf) > 0) n = n line "\n"
      close(nf)
    }
    { c = c $0 "\n" }
    END {
      i = index(c, "\n" n)
      if (n == "" || i == 0) exit 1
      printf "%s", substr(c, 1, i - 1) substr(c, i + 1 + length(n))
    }
  ' "$file")" || return 1
  printf '%s\n' "$content" | fs_write "$file" "$(fs_mode_of "$file")"
}

# fs_mode_of <file>. Its permission bits, so a rewrite keeps them.
fs_mode_of() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1" 2>/dev/null || printf '644'
}

# === Portability

# sed -i is not portable between GNU and BSD.
fs_sed_inplace() {
  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "sed -i $*"
    return 0
  fi
  if [ "$IPILE_OS" = "mac" ]; then
    sed -i '' "$@"
  else
    sed -i "$@"
  fi
}

fs_mkdir() {
  local dir="$1"
  local mode="${2:-755}"
  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    [ -d "$dir" ] || ui_dry "mkdir -p ${dir} (mode ${mode})"
    return 0
  fi
  mkdir -p "$dir"
  chmod "$mode" "$dir"
}

# === Shell rc files
#
# fs_shell_rcs. Prints every rc file worth writing a shell function into,
# one per line. Unlike the old scripts this is not "zsh or else bash": a
# user with both gets both, so the helpers work in whichever shell they
# open next.
fs_shell_rcs() {
  local found=0
  local rc
  for rc in "$HOME/.zshrc" "$HOME/.bashrc"; do
    if [ -f "$rc" ]; then
      printf '%s\n' "$rc"
      found=1
    fi
  done
  # A login-only macOS setup often has .bash_profile and no .bashrc.
  if [ "$found" -eq 0 ] && [ -f "$HOME/.bash_profile" ]; then
    printf '%s\n' "$HOME/.bash_profile"
    found=1
  fi
  [ "$found" -eq 1 ]
}

# fs_warn_unsupported_shells. fish and nushell cannot source a bash
# function, and silently doing nothing is how the old script lost people.
fs_warn_unsupported_shells() {
  local shell_name
  shell_name="$(basename "${SHELL:-}")"
  case "$shell_name" in
    fish | nu)
      ui_warn "Your shell is ${shell_name}. The gclone and gitprofile helpers are bash functions and will not load there."
      ui_info "Everything else on this machine still works. Only the two helpers are affected."
      ;;
  esac
}
