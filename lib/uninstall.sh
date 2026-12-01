#!/usr/bin/env bash
# ipile uninstall. Removes ipile itself, and nothing your git accounts
# need to keep working.
#
# Two kinds of thing ipile leaves on a machine, and they are treated
# differently on purpose:
#
#   ipile itself     ~/.ipile, the ipile command, the shell helper block,
#                    the global hooks. Removed.
#   your identities  SSH keys, Host blocks, ~/.gitconfig-<alias>,
#                    ~/.gitidentities, allowed_signers, the default block,
#                    the includeIf rules, ~/.config/ipile/profiles. Kept,
#                    because they are plain ssh and git configuration that
#                    work without ipile, and losing them would lock you
#                    out of your own accounts.
#
# --purge also removes ipile's managed blocks and its state, logs and
# backups. Keys are never removed, with or without it.
#
# Usage: ipile uninstall [--dry-run] [--yes] [--purge]

set -uo pipefail

for f in manifest.sh core/ui.sh core/validate.sh core/fs.sh core/os.sh \
  core/state.sh core/identity.sh core/profiles.sh core/configfiles.sh core/shellfile.sh core/helpers.sh; do
  # shellcheck source=/dev/null
  . "${IPILE_LIB}/${f}"
done

PURGE=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) IPILE_DRY_RUN=1 ;;
    --yes | -y) IPILE_ASSUME_YES=1 ;;
    --purge) PURGE=1 ;;
    *)
      ui_err "Unknown option: ${arg}"
      echo "Usage: ipile uninstall [--dry-run] [--yes] [--purge]"
      exit 1
      ;;
  esac
done
export IPILE_DRY_RUN IPILE_ASSUME_YES

os_detect >/dev/null 2>&1 || true

INSTALL_DIR="$HOME/.ipile"
LINK="$HOME/.local/bin/ipile"
HOOKS_DIR="$HOME/.git-hooks"
PROFILES_DIR="$HOME/.config/ipile"
PATH_LINE='export PATH="$HOME/.local/bin:$PATH"'

# Backups normally live in ~/.ipile/var, which --purge deletes. Point them
# somewhere that outlives the uninstall so the backup is still there to
# restore from afterwards.
if [ "$PURGE" -eq 1 ]; then
  IPILE_VAR="$HOME/ipile-uninstall-backup"
  export IPILE_VAR
fi

# === What is here
#
# Built as a list first and shown before anything changes, so the one
# confirmation covers exactly what will happen.

PLAN=""
plan() { PLAN="${PLAN}$1
"; }

# The install directory, but never a source checkout: running uninstall
# from a clone must not delete the clone.
# install_has_more_than_var. True when ~/.ipile holds anything besides the
# var/ a previous plain uninstall kept, so a second run has nothing to do.
install_has_more_than_var() {
  local entry
  for entry in "$INSTALL_DIR"/* "$INSTALL_DIR"/.[!.]*; do
    [ -e "$entry" ] || continue
    [ "$entry" = "${INSTALL_DIR}/var" ] && continue
    return 0
  done
  return 1
}

# A package install is removed by its package manager. Everything else
# below still applies, since helpers and hooks live in your home.
case "${IPILE_PACKAGED:-}" in
  apt) plan "ipile itself was installed as a .deb: remove it afterwards with sudo apt remove ipile" ;;
  brew) plan "ipile itself was installed with Homebrew: remove it afterwards with brew uninstall ipile" ;;
esac

remove_install=0
if [ -d "$INSTALL_DIR" ] && { [ "$PURGE" -eq 1 ] || install_has_more_than_var; }; then
  if [ -e "${INSTALL_DIR}/.git" ]; then
    ui_warn "${INSTALL_DIR} is a git checkout, not an install. It will not be deleted."
  else
    remove_install=1
    if [ "$PURGE" -eq 1 ]; then
      plan "Delete ${INSTALL_DIR}, including its logs and backups"
    else
      plan "Delete ${INSTALL_DIR}, keeping ${INSTALL_DIR}/var (logs, backups)"
    fi
  fi
fi

remove_link=0
if [ -L "$LINK" ]; then
  case "$(readlink "$LINK")" in
    "$INSTALL_DIR"/*)
      remove_link=1
      plan "Remove the ipile command at ${LINK}"
      ;;
  esac
fi

helper_rcs=""
for rc in $(fs_shell_rcs 2>/dev/null); do
  case "$(helpers_status "$rc")" in
    current | stale | legacy)
      helper_rcs="${helper_rcs} ${rc}"
      plan "Remove the shell helpers (gclone, gremote, gitprofile) from ${rc}"
      ;;
  esac
done

# Only hook files ipile wrote, recognised by the line every one of them
# carries. Anything else in the folder is someone else's and stays.
hook_files=""
foreign_hooks=0
if [ -d "$HOOKS_DIR" ]; then
  for h in "$HOOKS_DIR"/*; do
    [ -f "$h" ] || continue
    if grep -q "Installed by ipile" "$h" 2>/dev/null; then
      hook_files="${hook_files} ${h}"
    else
      foreign_hooks=1
    fi
  done
fi
hooks_path="$(git config --global --get core.hooksPath 2>/dev/null || true)"
unset_hooks_path=0
if [ -n "$hook_files" ]; then
  plan "Remove ipile's global git hooks from ${HOOKS_DIR}"
  if [ "$hooks_path" = "$HOOKS_DIR" ] && [ "$foreign_hooks" -eq 0 ]; then
    unset_hooks_path=1
    plan "Unset git's global core.hooksPath, so repositories use their own hooks again"
  fi
fi

path_rcs=""
for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
  [ -f "$rc" ] && grep -qxF "$PATH_LINE" "$rc" 2>/dev/null && path_rcs="${path_rcs} ${rc}"
done

purge_blocks=""
if [ "$PURGE" -eq 1 ]; then
  if [ -f "$SSH_CONFIG" ]; then
    for host in $(sed -n 's/^# >>> ipile default \(.*\) >>>$/\1/p' "$SSH_CONFIG"); do
      purge_blocks="${purge_blocks} ${host}"
      plan "Remove ipile's default block for ${host} from ~/.ssh/config"
    done
  fi
  fs_has_block "$(ident_global_gitconfig)" "identities" \
    && plan "Remove ipile's includeIf rules from $(ident_tilde "$(ident_global_gitconfig)")"
  [ -d "$PROFILES_DIR" ] && plan "Delete ${PROFILES_DIR} (the profiles file)"
fi

echo ""
echo -e "  ${BOLD}Uninstall ipile${NC}"
echo ""

if [ -z "$PLAN" ] && [ -z "$path_rcs" ]; then
  ui_info "Nothing of ipile's is installed here."
  exit 0
fi

if [ -n "$PLAN" ]; then
  printf '%s' "$PLAN" | while IFS= read -r line; do
    [ -n "$line" ] && printf "  %b-%b  %s\n" "$YELLOW" "$NC" "$line"
  done
fi

echo ""
echo -e "  ${BOLD}Kept${NC}  ${DIM}your git accounts keep working without ipile${NC}"
echo ""
printf "     %s\n" "SSH keys in ~/.ssh, always"
printf "     %s\n" "Profile Host blocks, ~/.gitconfig-*, ~/.gitidentities, allowed_signers"
if [ "$PURGE" -eq 0 ]; then
  printf "     %s\n" "The default block, the includeIf rules, ~/.config/ipile  (--purge removes them)"
fi
printf "     %s\n" "Anything a module installed: Node, Rust, packages, editor configs"
echo ""

if [ -z "$PLAN" ]; then
  ui_info "Only the PATH line is left, see below."
elif ! ui_confirm "Uninstall?" "y"; then
  ui_info "Nothing was changed."
  exit 0
fi

# === Removing

# Links into your config repo become real copies first, so nothing is
# left pointing at a repo you might delete later.
cf_unlink_all

if [ "$remove_link" -eq 1 ]; then
  run rm -f "$LINK" && ui_ok "Removed ${LINK}"
fi

for rc in $helper_rcs; do
  helpers_remove "$rc" && ui_ok "Removed the shell helpers from ${rc}"
done
# ipile's own shell files, and the line that loads them from rc files
# ipile owns. A linked rc file keeps its line: it is guarded, so it does
# nothing once the file is gone, and it belongs to its repo.
for rc in $(fs_shell_rcs 2>/dev/null); do
  shellfile_rc_is_linked "$rc" || fs_remove_block "$rc" "$SHELLFILE_LOADER_BLOCK" >/dev/null 2>&1 || true
done
for sh in zsh bash; do
  [ -f "$(shellfile_path "$sh")" ] && run rm -f "$(shellfile_path "$sh")"
done

for h in $hook_files; do
  run rm -f "$h"
done
[ -n "$hook_files" ] && ui_ok "Removed ipile's hooks from ${HOOKS_DIR}"
if [ "$unset_hooks_path" -eq 1 ]; then
  run git config --global --unset core.hooksPath
  run rmdir "$HOOKS_DIR" 2>/dev/null || true
  ui_ok "Unset core.hooksPath"
fi

if [ "$PURGE" -eq 1 ]; then
  for host in $purge_blocks; do
    fs_remove_block "$SSH_CONFIG" "default ${host}" 600 && ui_ok "Removed the default block for ${host}"
  done
  fs_remove_block "$(ident_global_gitconfig)" "identities" && ui_ok "Removed the includeIf rules"
  if [ -d "$PROFILES_DIR" ]; then
    fs_backup "${PROFILES_DIR}/profiles"
    run rm -rf "$PROFILES_DIR" && ui_ok "Deleted ${PROFILES_DIR}"
  fi
fi

if [ "$remove_install" -eq 1 ]; then
  if [ "$PURGE" -eq 1 ]; then
    run rm -rf "$INSTALL_DIR"
  else
    for entry in "$INSTALL_DIR"/* "$INSTALL_DIR"/.[!.]*; do
      [ -e "$entry" ] || continue
      [ "$entry" = "${INSTALL_DIR}/var" ] && continue
      run rm -rf "$entry"
    done
  fi
  ui_ok "Deleted ${INSTALL_DIR}$([ "$PURGE" -eq 0 ] && printf ', kept var/')"
fi

# The PATH line is asked about separately, defaulting to keep: other
# tools such as pipx install into ~/.local/bin too, and removing it would
# break them in a way nobody would trace back to this.
if [ -n "$path_rcs" ]; then
  echo ""
  ui_info "The installer added this line to put ~/.local/bin on your PATH:"
  ui_info "  ${PATH_LINE}"
  ui_info "Other tools may rely on it too."
  if ui_confirm "Remove it?" "n"; then
    local_content=""
    for rc in $path_rcs; do
      # An exact whole-line filter, read in full before writing.
      local_content="$(grep -vxF "$PATH_LINE" "$rc" || true)"
      printf '%s\n' "$local_content" | fs_write "$rc" "$(fs_mode_of "$rc")"
      ui_ok "Removed it from ${rc}"
    done
  fi
fi

echo ""
if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
  ui_info "Dry run. Nothing was changed."
else
  ui_ok "ipile is uninstalled. Open a new shell to drop the helpers from this one."
  [ -d "$(fs_backup_dir)" ] && ui_info "Backups of every changed file: $(fs_backup_dir)"
  ui_info "Reinstall any time: curl -fsSL https://github.com/Zunetra/ipile/releases/latest/download/installer.sh | sh"
fi
echo ""
