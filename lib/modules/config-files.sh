#!/usr/bin/env bash
# Your own config repo, placed into $HOME. Sourced by the registry.
#
# The logic lives in lib/core/configfiles.sh, shared with
# `ipile config status|pull|apply` and with uninstall.

MODULE_TITLE="Your config files"
MODULE_EMOJI="🗂"
MODULE_DESC="Shell, editor and tool configs from your own git repo"
MODULE_NEEDS="git-install"

describe() {
  cat <<'TXT'
  Puts the configs you keep in a git repo into place: .zshrc, .bashrc,
  .vimrc, ~/.config/nvim and anything else in its config folder.

    - Fetches only that one folder, never the rest of the repo
    - Uses a clone you already have, if you point it there
    - Links each file, so editing it edits the repo copy, ready to commit
    - Backs up whatever it replaces, after showing you the list
    - git's config and ~/.ssh/config are never linked: they include the
      repo's copy, so ipile's own writes stay out of your repo

  Skipping is fine. Without a config repo the shell and editor modules
  set up sensible defaults instead.
TXT
}

detect() {
  cf_configured || return 1
  [ -d "$(cf_src)" ] || return 2
  cf_plan | grep -q '^link|' && return 2
  return 0
}

apply() {
  local repo folder path default_path root

  if ! cf_configured; then
    echo ""
    ui_info "If you keep your dotfiles in a git repo, ipile can put them in place."
    ui_info "Public repos work over https with no key. Leave it empty to skip."
    ui_ask_optional "Config repo URL:" repo || return 1
    if [ -z "$repo" ]; then
      ui_skip "No config repo. The shell and editor modules will use defaults."
      return 0
    fi
    ui_ask "Folder inside the repo that mirrors your home folder:" "Config" folder || return 1

    root="$(state_get projects_root 2>/dev/null || printf '%s' "$HOME/Projects")"
    default_path="${root}/config-files"
    ui_ask "Where should the clone live?" "$(ident_tilde "$default_path")" path || return 1

    cf_set repo "$repo"
    cf_set folder "$folder"
    cf_set path "$(ident_tilde "$(cf_expand "$path")")"
    cf_set mode link
  fi

  cf_clone || return 1
  cf_apply || return 1

  # The rc files may now be links into the repo. ipile never writes into
  # those, so check they load ipile's shell file and say how if not.
  shellfile_hook_all
  return 0
}

verify() {
  cf_configured || return 0
  [ -d "$(cf_src)" ] || {
    ui_err "$(ident_tilde "$(cf_src)") is missing."
    return 1
  }
  if cf_plan | grep -q '^link|'; then
    ui_err "Some config files are not in place. Run: ipile config apply"
    return 1
  fi
  return 0
}
