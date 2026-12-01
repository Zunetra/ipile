#!/usr/bin/env bash
# The projects folder. Sourced by the registry.
#
# Asked once, created if missing, and shared from then on through state:
# guard scans it, cleanup sweeps it, renaming a git profile fixes the
# remotes inside it, and a folder rule can make everything under a
# subfolder commit as one account.

MODULE_TITLE="Projects folder"
MODULE_EMOJI="📁"
MODULE_DESC="Where your projects live, created once and shared"
MODULE_NEEDS=""

describe() {
  cat <<'TXT'
  Sets up the one folder that holds all your projects, ~/Projects unless
  you choose another.

    - Creates it if it does not exist
    - Remembers it, so guard, cleanup and the git account tools all use
      the same folder without asking again
    - Offers a subfolder per git account (~/Projects/work and so on),
      where every repository commits as that account automatically
TXT
}

# workspace_expand <path>. ~ for $HOME, and no trailing slash.
workspace_expand() {
  local p="$1"
  case "$p" in
    '~') p="$HOME" ;;
    '~/'*) p="${HOME}/${p#\~/}" ;;
  esac
  printf '%s' "${p%/}"
}

detect() {
  local root
  root="$(state_get projects_root 2>/dev/null || true)"
  [ -n "$root" ] || return 1
  [ -d "$root" ] || return 2
  return 0
}

apply() {
  local root answer
  root="$(state_get projects_root 2>/dev/null || true)"
  [ -n "$root" ] || root="$HOME/Projects"

  # Not projects_root's question: that one insists the folder exists, and
  # on a fresh machine creating it is the point.
  ui_ask "Where should your projects live?" "$(ident_tilde "$root")" answer || return 1
  root="$(workspace_expand "$answer")"
  case "$root" in
    /*) ;;
    *)
      ui_err "Give a full path, like ~/Projects or /srv/work."
      return 1
      ;;
  esac

  if [ -d "$root" ]; then
    ui_ok "$(ident_tilde "$root") exists"
  else
    fs_mkdir "$root" 755
    ui_ok "Created $(ident_tilde "$root")"
  fi
  state_set projects_root "$root"

  workspace_account_folders "$root"
  return 0
}

# workspace_account_folders <root>. One subfolder per git account, each
# with a folder rule, so a repository cloned there commits as that
# account however it was cloned. Only offered once accounts exist.
workspace_account_folders() {
  local root="$1" short folder
  profiles_exists || return 0
  [ -n "$(profiles_list)" ] || return 0

  echo ""
  ui_info "Each git account can have its own folder, where every repository"
  ui_info "commits as that account."
  for short in $(profiles_list); do
    folder="${root}/${short}"
    if profiles_get_all "$short" folder 2>/dev/null | grep -qxF "$(ident_tilde "$folder")"; then
      ui_ok "$(ident_tilde "$folder") already commits as ${short}"
      continue
    fi
    ui_confirm "Create $(ident_tilde "$folder") for ${short}?" "n" || continue
    fs_mkdir "$folder" 755
    profiles_add_folder "$short" "$(ident_tilde "$folder")"
  done
  profiles_sync --quiet
}

verify() {
  local root
  root="$(state_get projects_root 2>/dev/null || true)"
  [ -n "$root" ] && [ -d "$root" ] || {
    ui_err "No projects folder recorded, or it no longer exists."
    return 1
  }
  return 0
}
