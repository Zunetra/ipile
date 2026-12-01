#!/usr/bin/env bash
# ipile's own shell files. Sourced, never executed. Kept bash 3.2 safe.
#
#   ~/.config/ipile/shell.zsh     loaded by ~/.zshrc
#   ~/.config/ipile/shell.bash    loaded by ~/.bashrc
#
# Everything ipile adds to a shell lives here, as managed blocks: the PATH
# for each toolchain it installs, nvm, cargo, pnpm, and the git helpers.
# The rc files only load this file, with one guarded line.
#
# Two reasons. An rc file that comes from your own config repo is a link
# into that repo, and ipile writing into it would put ipile's lines in your
# commits. And a tool set up in .bashrc alone vanishes the day you switch
# to zsh; written here, every tool lands in both shells at once.

SHELLFILE_DIR="$HOME/.config/ipile"
SHELLFILE_LOADER_BLOCK="loader"

shellfile_path() { printf '%s/shell.%s' "$SHELLFILE_DIR" "$1"; }

# shellfile_set <shell|both> <block>, contents on stdin. Writes one block
# into ipile's file for that shell. Returns 1 when it already matched.
shellfile_set() {
  local which="$1" block="$2" text sh changed=1
  text="$(cat)"
  for sh in zsh bash; do
    [ "$which" = "both" ] || [ "$which" = "$sh" ] || continue
    fs_mkdir "$SHELLFILE_DIR" 700
    if [ ! -f "$(shellfile_path "$sh")" ] && [ "${IPILE_DRY_RUN:-0}" != "1" ]; then
      printf '# Written by ipile. Each block is replaced on update; put your own\n# lines in your rc file instead.\n' >"$(shellfile_path "$sh")"
    fi
    printf '%s\n' "$text" | fs_replace_block "$(shellfile_path "$sh")" "$block" && changed=0
  done
  return "$changed"
}

# shellfile_get <shell> <block>. A block's current contents.
shellfile_get() {
  fs_block_get "$(shellfile_path "$1")" "$2" 2>/dev/null
}

shellfile_unset() {
  local sh
  for sh in zsh bash; do
    fs_remove_block "$(shellfile_path "$sh")" "$1" >/dev/null 2>&1 || true
  done
}

# shellfile_loader_line <shell>. The one line an rc file needs.
shellfile_loader_line() {
  printf '[ -f "$HOME/.config/ipile/shell.%s" ] && . "$HOME/.config/ipile/shell.%s"' "$1" "$1"
}

# shellfile_rc_shell <rc>. Which shell an rc file belongs to.
shellfile_rc_shell() {
  case "$1" in
    *zshrc | *zprofile) printf 'zsh' ;;
    *) printf 'bash' ;;
  esac
}

# shellfile_rc_loads <rc>. True when the rc file loads ipile's file,
# through ipile's block or a line its owner wrote.
shellfile_rc_loads() {
  [ -f "$1" ] && grep -qF ".config/ipile/shell.$(shellfile_rc_shell "$1")" "$1" 2>/dev/null
}

# shellfile_rc_is_linked <rc>. True when the rc file is a symlink, which
# means someone else owns it, usually a config repo. ipile never writes
# into a linked rc file.
shellfile_rc_is_linked() { [ -L "$1" ]; }

# shellfile_hook <rc>. Makes an rc file load ipile's file. A linked rc
# file is reported rather than written: its owner adds the line, once.
# Returns 1 when the rc file still does not load it.
shellfile_hook() {
  local rc="$1" sh
  sh="$(shellfile_rc_shell "$rc")"
  shellfile_rc_loads "$rc" && return 0
  if shellfile_rc_is_linked "$rc"; then
    ui_warn "$(ident_tilde "$rc") is a link into $(ident_tilde "$(readlink "$rc")"), so ipile leaves it alone."
    ui_info "Add this line to that file once, then commit it:"
    ui_info "  $(shellfile_loader_line "$sh")"
    return 1
  fi
  shellfile_loader_line "$sh" | fs_replace_block "$rc" "$SHELLFILE_LOADER_BLOCK" >/dev/null
  ui_ok "$(ident_tilde "$rc") now loads ~/.config/ipile/shell.${sh}"
}

# shellfile_hook_all. shellfile_hook for every rc file there is, creating
# the rc file for a shell that is installed but has none.
shellfile_hook_all() {
  local rc
  if command -v zsh >/dev/null 2>&1 && [ ! -e "$HOME/.zshrc" ]; then
    printf '# Created by ipile.\n' | fs_write "$HOME/.zshrc" 644
  fi
  [ -e "$HOME/.bashrc" ] || [ -e "$HOME/.bash_profile" ] \
    || printf '# Created by ipile.\n' | fs_write "$HOME/.bashrc" 644
  for rc in $(fs_shell_rcs 2>/dev/null); do
    shellfile_hook "$rc" || true
  done
}

# shellfile_path_block. ~/.local/bin, where ipile and the tools it
# installs put their commands.
shellfile_path_block() {
  printf 'case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac\n' \
    | shellfile_set both path >/dev/null || true
}
