#!/usr/bin/env bash
# Read only unless --fix is given. On its own it touches nothing.
#
# Usage: ipile doctor [--network] [--fix [--yes] [--dry-run]]
#
# --fix offers, one at a time, a fix for every problem that has one, then
# checks again. Each fix is the ipile command that already handles that
# case, so doctor holds no repair logic of its own to drift from it.
#
# Doctor calls the same verify() each module runs after applying itself,
# so the diagnostic and the installer can never disagree about what
# "installed" means. It then adds the checks that only make sense across
# modules: does signing actually verify, is every profile whole, did
# core.hooksPath break anything.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname "$0")" >/dev/null 2>&1 && pwd -P)"
IPILE_HOME="$(dirname "$SCRIPT_DIR")"
IPILE_LIB="${IPILE_HOME}/lib"
# State, logs and backups. Beside the install when it is writable, which
# is the curl install in ~/.ipile. A package install lives somewhere only
# root can write, /usr/share/ipile or Homebrew's cellar, so its state goes
# to the XDG state directory instead.
if [ -z "${IPILE_VAR:-}" ]; then
  if [ -w "$IPILE_HOME" ]; then
    IPILE_VAR="${IPILE_HOME}/var"
  else
    IPILE_VAR="${XDG_STATE_HOME:-$HOME/.local/state}/ipile"
  fi
fi
# Set by a package build: apt or brew. Empty for the curl install.
IPILE_PACKAGED="$(cat "${IPILE_HOME}/.packaged" 2>/dev/null || true)"
IPILE_VERSION="$(cat "${IPILE_HOME}/VERSION" 2>/dev/null || printf 'dev')"
IPILE_RUN_ID="doctor"
IPILE_DRY_RUN=0
IPILE_ASSUME_YES=1
export IPILE_HOME IPILE_LIB IPILE_VAR IPILE_VERSION IPILE_RUN_ID IPILE_DRY_RUN IPILE_ASSUME_YES

# shellcheck source=/dev/null
. "${IPILE_LIB}/manifest.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/ui.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/fs.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/os.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/state.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/identity.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/shellfile.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/helpers.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/profiles.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/configfiles.sh"
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/registry.sh"

CHECK_NETWORK=0
FIX=0
FIX_YES=0
FIX_DRY=0
for arg in "$@"; do
  case "$arg" in
    --network) CHECK_NETWORK=1 ;;
    --fix) FIX=1 ;;
    --yes | -y) FIX_YES=1 ;;
    --dry-run) FIX_DRY=1 ;;
    *)
      echo "Usage: ipile doctor [--network] [--fix [--yes] [--dry-run]]"
      exit 1
      ;;
  esac
done

PROBLEMS=0

# === Fixes
#
# fixable <label> <fix...>. Registers a fix for the problem just reported.
# The fix is a function name and its arguments, run only under --fix.
FIX_LABELS=()
FIX_CMDS=()
fixable() {
  local label="$1"
  shift
  local i
  for i in "${!FIX_LABELS[@]}"; do
    [ "${FIX_LABELS[$i]}" = "$label" ] && return 0
  done
  FIX_LABELS+=("$label")
  FIX_CMDS+=("$*")
}

# fix_ipile <args...>. Runs an ipile command as the fix, with the answers
# and dry run doctor was given.
# Passed as flags, not environment: bin/ipile resets both at start.
fix_ipile() {
  local flags=()
  [ "$FIX_YES" -eq 1 ] && flags+=(--yes)
  [ "$FIX_DRY" -eq 1 ] && flags+=(--dry-run)
  "${IPILE_HOME}/bin/ipile" "$@" ${flags[@]+"${flags[@]}"}
}

# fix_signer. Lists the global email and signing key in allowed_signers.
fix_signer() {
  local email pub
  email="$(git config --global user.email 2>/dev/null || true)"
  pub="$(git config --global user.signingkey 2>/dev/null || true)"
  [ -n "$email" ] && [ -f "$pub" ] || {
    fix_ipile git identity
    return
  }
  IPILE_DRY_RUN="$FIX_DRY" ident_register_signer "$email" "$pub"
  ui_ok "Listed ${email} in allowed_signers"
}

# fix_path. Puts ~/.local/bin on PATH the way the installer does.
fix_path() {
  local line='export PATH="$HOME/.local/bin:$PATH"' rc
  for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    [ -f "$rc" ] || continue
    printf '\n%s\n' "$line" | IPILE_DRY_RUN="$FIX_DRY" fs_append_once "$rc" "$line" \
      && ui_ok "Added ~/.local/bin to PATH in $(basename "$rc")"
  done
  ui_info "Open a new shell for it to take effect."
}

# fix_gh_key <full-alias> <auth|signing>. Adds the profile's key to its
# GitHub account through gh.
fix_gh_key() {
  IPILE_DRY_RUN="$FIX_DRY" ident_gh_add_key "$1" "$2"
}

ok() { printf "  %b✓%b  %s\n" "$THEME_GREEN" "$NC" "$*"; }
bad() {
  printf "  %b✗%b  %s\n" "$RED" "$NC" "$*"
  PROBLEMS=$((PROBLEMS + 1))
}
warn() { printf "  %b!%b  %s\n" "$YELLOW" "$NC" "$*"; }
note() { printf "     %b%s%b\n" "$DIM" "$*" "$NC"; }

os_detect || exit 1

ui_banner "ipile doctor" "$IPILE_DISTRO"

# === Modules

echo -e "  ${BOLD}Modules${NC}"
echo ""
for id in $IPILE_MODULES; do
  registry_load "$id" >/dev/null 2>&1 || {
    bad "${id} failed to load"
    continue
  }
  if verify >/dev/null 2>&1; then
    ok "$(printf '%-14s %s' "$id" "$MODULE_TITLE")"
  else
    status=0
    detect >/dev/null 2>&1 || status=$?
    if [ "$status" -eq 1 ]; then
      warn "$(printf '%-14s %s' "$id" "not set up")"
    else
      bad "$(printf '%-14s %s' "$id" "set up but not verifying")"
      fixable "Run ${id} again" fix_ipile "$id"
    fi
  fi
done

# === Commit signing
#
# The check the old tool never had. Signing and verifying are separate
# settings, so a machine can sign every commit correctly and still report
# "No signature" forever.

echo ""
echo -e "  ${BOLD}Commit signing${NC}"
echo ""

fmt="$(git config --global gpg.format 2>/dev/null || true)"
signer="$(git config --global user.signingkey 2>/dev/null || true)"
allowed="$(git config --global gpg.ssh.allowedSignersFile 2>/dev/null || true)"
gpgsign="$(git config --global commit.gpgsign 2>/dev/null || true)"

if [ "$gpgsign" != "true" ]; then
  warn "Commit signing is off"
  note "Turn it on with: ipile git identity"
  fixable "Turn on commit signing" fix_ipile git identity
else
  ok "commit.gpgsign is on"

  if [ "$fmt" = "ssh" ]; then
    ok "gpg.format is ssh"
  else
    bad "gpg.format is '${fmt:-unset}', expected ssh"
    fixable "Set up SSH signing" fix_ipile git identity
  fi

  if [ -n "$signer" ] && [ -f "$signer" ]; then
    ok "Signing key exists: ${signer}"
  else
    bad "Signing key missing or unset: ${signer:-unset}"
    fixable "Set up a signing key" fix_ipile git identity
  fi

  if [ -n "$allowed" ] && [ -f "$allowed" ]; then
    ok "allowed_signers exists: ${allowed}"
    email="$(git config --global user.email 2>/dev/null || true)"
    if [ -n "$email" ] && grep -q "^${email} " "$allowed" 2>/dev/null; then
      ok "Your email is listed in it, so verification will work"
    else
      bad "Your email is not in allowed_signers"
      note "git will sign correctly and still report 'No signature' on verify"
      fixable "List your email and key in allowed_signers" fix_signer
    fi
  else
    bad "No allowed_signers file"
    note "This is why 'git log --show-signature' says No signature"
    note "Fix with: ipile git identity"
    fixable "Create allowed_signers" fix_signer
  fi
fi

# === Identity profiles

echo ""
echo -e "  ${BOLD}Git profiles${NC}"
echo ""

if ident_scan; then
  echo ""
  if [ "${IDENT_SCAN_BROKEN:-0}" -gt 0 ]; then
    bad "${IDENT_SCAN_BROKEN} of ${IDENT_SCAN_COUNT} profile(s) are incomplete"
    note "Repair them with: ipile git accounts"
    fixable "Repair incomplete profiles" fix_ipile git accounts
  else
    ok "All ${IDENT_SCAN_COUNT} profile(s) are complete"
  fi
else
  warn "No profiles configured"
  note "Add some with: ipile git accounts"
fi

# === Default account
#
# Two halves that must agree: the global identity commits are labelled
# with, and the key a plain git@github.com remote pushes with. When they
# belong to different profiles, commits say one account and land on
# another, and nothing errors.

echo ""
echo -e "  ${BOLD}Default account${NC}"
echo ""

default_email="$(git config --global user.email 2>/dev/null || true)"
default_key_info="$(ident_host_default_key github.com 2>/dev/null || true)"
if [ -z "$default_key_info" ]; then
  warn "No SSH key for plain git@github.com remotes"
  note "Pick one with: ipile git default"
  [ -n "$(ident_all_full_aliases)" ] && fixable "Choose the default account" fix_ipile git default
else
  default_key="${default_key_info%|*}"
  ok "git@github.com pushes with $(ident_tilde "$default_key") (${default_key_info#*|})"
  default_profile="$(ident_key_profile "$default_key" 2>/dev/null || true)"
  if [ -n "$default_profile" ] && [ -n "$default_email" ]; then
    profile_email="$(ident_email "$default_profile" 2>/dev/null || true)"
    if [ -n "$profile_email" ] && [ "$profile_email" != "$default_email" ]; then
      bad "Commits default to ${default_email}, but git@github.com pushes as ${default_profile} (${profile_email})"
      note "Make them match with: ipile git default"
      fixable "Make commits and pushes use the same account" fix_ipile git default
    else
      ok "Commit identity and push key both belong to ${default_profile}"
    fi
  fi
fi

use_active="$(state_get git_use_active 2>/dev/null || true)"
if [ -n "$use_active" ]; then
  warn "Using ${use_active} for now, not your default ($(ident_default_full 2>/dev/null || printf 'none'))"
  note "Go back with: ipile git use --back"
fi

if profiles_exists; then
  drift="$(profiles_drift)"
  if [ -z "$drift" ]; then
    ok "Everything matches ~/.config/ipile/profiles"
  else
    bad "Out of step with ~/.config/ipile/profiles:"
    printf '%s\n' "$drift" | while IFS= read -r d; do note "  $d"; done
    note "Apply the profiles file with: ipile git sync"
    fixable "Apply ~/.config/ipile/profiles" fix_ipile git sync
  fi
elif [ -n "$(ident_all_full_aliases)" ]; then
  warn "Your accounts are not in ~/.config/ipile/profiles yet"
  note "Move them into it with: ipile git sync"
  fixable "Move your accounts into ~/.config/ipile/profiles" fix_ipile git sync
fi

if cf_configured; then
  if cf_plan | grep -q '^link|'; then
    warn "Some files from your config repo are not in place"
    note "Put them back with: ipile config apply"
    fixable "Put your config files back in place" fix_ipile config apply
  else
    ok "Your config repo's files are all in place"
  fi
fi

missing_keys=""
for h in $(ident_host_names); do
  k="$(ident_ssh_key_explicit "$h" 2>/dev/null)" || continue
  [ -f "$k" ] || missing_keys="${missing_keys} ${h}"
done
if [ -n "$missing_keys" ]; then
  bad "Host blocks point at keys that are not on disk:${missing_keys}"
  note "See which with: ipile git keys"
  fixable "Repair profiles with missing keys" fix_ipile git accounts
fi

# === Hooks
#
# core.hooksPath is global. Anything installed there that does not chain
# to the repository's own hook silently disables that hook everywhere,
# which is how husky and lefthook break machine wide.

echo ""
echo -e "  ${BOLD}Hooks${NC}"
echo ""

hooks_path="$(git config --global core.hooksPath 2>/dev/null || true)"
if [ -z "$hooks_path" ]; then
  warn "core.hooksPath is not set, so the identity hooks are not active"
  fixable "Install the global hooks" fix_ipile git-hooks
else
  ok "core.hooksPath is ${hooks_path}"
  for h in $IPILE_GIT_HOOKS; do
    if [ -f "${hooks_path}/${h}" ]; then
      if [ -x "${hooks_path}/${h}" ]; then
        # The handover resolves the repo's hook via rev-parse --git-dir
        # rather than a literal .git/hooks path, so look for the variable
        # it lands in, not the path.
        # Case insensitive, and several spellings are valid: the generated
        # passthroughs loop over candidates, pre-push uses LOCAL_HOOK, and
        # pre-commit uses chain_local around find_repo_hook. All hand over.
        if grep -qiE 'local_hook|chain_local|find_repo_hook|/hooks/|\.husky/' "${hooks_path}/${h}" 2>/dev/null; then
          ok "${h} installed and chains to the repository's own hook"
        else
          bad "${h} installed but does NOT chain"
          note "Repository-local ${h} hooks are being silently skipped"
          fixable "Reinstall the global hooks" fix_ipile git-hooks
        fi
      else
        bad "${h} exists but is not executable, so git ignores it"
        fixable "Reinstall the global hooks" fix_ipile git-hooks
      fi
    fi
  done

  # A repository-local core.hooksPath REPLACES the global one rather than
  # adding to it, so the identity hooks above never execute here at all.
  # husky sets exactly this, and it is silent: commits keep working, they
  # just stop picking an identity. Chaining cannot fix it from the global
  # side, because the global side is what got skipped, so the repo's own
  # hook has to call ipile's on the way in.
  if git rev-parse --git-dir >/dev/null 2>&1; then
    local_hooks_path="$(git config --local --get core.hooksPath 2>/dev/null || true)"
    if [ -n "$local_hooks_path" ] && [ "$local_hooks_path" != "$hooks_path" ]; then
      warn "This repo sets core.hooksPath to ${local_hooks_path}, so ipile's hooks are skipped here"
      note "Nothing is broken machine wide. It applies to this repository only."
      note "To get the identity prompt back, add this to the top of its own hook"
      note "(for husky that is .husky/pre-commit and .husky/pre-push):"
      note ""
      note '  G="$(git config --global --get core.hooksPath || true)"'
      note '  [ -n "$G" ] && [ -x "$G/pre-commit" ] && "$G/pre-commit" "$@"'
      note ""
      note "pre-push additionally needs its stdin replayed, since the ref list"
      note "can only be read once. See docs/CONTEXT.md."
    fi
  fi
fi

# === Shell helpers

echo ""
echo -e "  ${BOLD}Shell helpers${NC}"
echo ""

found_helper=0
for rc in $(fs_shell_rcs 2>/dev/null); do
  case "$(helpers_status "$rc")" in
    current)
      ok "Helpers in $(basename "$rc") are current"
      found_helper=1
      ;;
    stale)
      warn "Helpers in $(basename "$rc") are from an older ipile"
      note "Refresh with: ipile git-hooks"
      fixable "Refresh the shell helpers" fix_ipile git-hooks
      found_helper=1
      ;;
    legacy)
      warn "Helpers in $(basename "$rc") predate the managed block"
      note "Refresh with: ipile git-hooks"
      fixable "Refresh the shell helpers" fix_ipile git-hooks
      found_helper=1
      ;;
  esac
done
[ "$found_helper" -eq 0 ] && warn "gclone and gitprofile are not in any rc file"

shell_name="$(basename "${SHELL:-}")"
case "$shell_name" in
  fish | nu)
    warn "Your shell is ${shell_name}, which cannot load these bash functions"
    ;;
esac

# === PATH

echo ""
echo -e "  ${BOLD}Environment${NC}"
echo ""

case ":$PATH:" in
  *":$HOME/.local/bin:"*) ok "~/.local/bin is on PATH" ;;
  *)
    if grep -qsxF 'export PATH="$HOME/.local/bin:$PATH"' "$HOME/.bashrc" "$HOME/.zshrc"; then
      warn "~/.local/bin is not on PATH in this shell yet. Open a new one."
    else
      bad "~/.local/bin is not on PATH, so 'ipile' will vanish on a new shell"
      fixable "Put ~/.local/bin on PATH" fix_path
    fi
    ;;
esac

os_is_wsl && warn "WSL: the ssh-agent does not persist across terminal restarts"
[ "$IPILE_PM" = "none" ] && bad "No supported package manager found on this system"

# === Network

if [ "$CHECK_NETWORK" -eq 1 ]; then
  echo ""
  echo -e "  ${BOLD}Connections${NC}"
  echo ""
  for full in $(ident_all_full_aliases 2>/dev/null); do
    result="$(ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -T "git@${full}" 2>&1 || true)"
    if printf '%s' "$result" | grep -qE "successfully authenticated|Welcome to GitLab|logged in as"; then
      ok "${full} authenticates"
    else
      bad "${full} does not authenticate"
      note "Retry it with: ipile git accounts"
    fi

    # What ssh -T cannot see: whether the key also signs, and whether it
    # is on the right one of your GitHub accounts.
    gh_status="$(ident_gh_key_status "$full")"
    gh_user="$(ident_username "$full" 2>/dev/null || true)"
    case "$gh_status" in
      ok) ok "${full}: $(ident_gh_status_line "$gh_status" "$gh_user")" ;;
      unchecked:*) note "${full}: $(ident_gh_status_line "$gh_status" "$gh_user")" ;;
      *)
        bad "${full}: $(ident_gh_status_line "$gh_status" "$gh_user")"
        note "Add it at https://github.com/settings/keys while signed in as ${gh_user}"
        case "$gh_status" in
          missing-signing) fixable "Add ${full}'s key to ${gh_user} as a signing key" fix_gh_key "$full" signing ;;
          missing-auth) fixable "Add ${full}'s key to ${gh_user} as an authentication key" fix_gh_key "$full" auth ;;
          missing)
            fixable "Add ${full}'s key to ${gh_user} as an authentication key" fix_gh_key "$full" auth
            fixable "Add ${full}'s key to ${gh_user} as a signing key" fix_gh_key "$full" signing
            ;;
        esac
        ;;
    esac
  done
else
  echo ""
  echo -e "  ${DIM}Connection tests skipped. Run 'ipile doctor --network' to include them.${NC}"
fi

# === Verdict

echo ""
ui_rule
if [ "$PROBLEMS" -eq 0 ]; then
  echo -e "  ${THEME_GREEN}${BOLD}No problems found.${NC}"
else
  echo -e "  ${BOLD}${PROBLEMS} problem(s) found.${NC}"
fi
if [ -n "${DOCTOR_BEFORE:-}" ]; then
  echo -e "  ${DIM}Before fixing: ${DOCTOR_BEFORE}. Now: ${PROBLEMS}.${NC}"
fi
ui_rule
echo ""

# === Fixing

if [ "${#FIX_LABELS[@]}" -gt 0 ] && [ "$FIX" -eq 0 ]; then
  echo -e "  ${DIM}${#FIX_LABELS[@]} of these can be fixed for you: ipile doctor --fix${NC}"
  echo ""
fi

if [ "$FIX" -eq 1 ] && [ "${#FIX_LABELS[@]}" -gt 0 ]; then
  fixed=0
  for i in "${!FIX_LABELS[@]}"; do
    echo ""
    if [ "$FIX_YES" -eq 1 ] || IPILE_ASSUME_YES=0 ui_confirm "Fix: ${FIX_LABELS[$i]}?" "y"; then
      ui_info "Fixing: ${FIX_LABELS[$i]}"
      # The fix is a function name and its arguments, recorded above.
      # shellcheck disable=SC2086
      ${FIX_CMDS[$i]} && fixed=$((fixed + 1))
    else
      ui_skip "Skipped: ${FIX_LABELS[$i]}"
    fi
  done

  echo ""
  if [ "$FIX_DRY" -eq 1 ]; then
    ui_info "Dry run, nothing was changed."
  else
    ui_info "Checking again..."
    again=()
    [ "$CHECK_NETWORK" -eq 1 ] && again+=(--network)
    # The +"..." form, because bash 3.2 treats an empty array as unset under -u.
    DOCTOR_BEFORE="$PROBLEMS" exec bash "$0" ${again[@]+"${again[@]}"}
  fi
elif [ "$FIX" -eq 1 ]; then
  ui_info "Nothing to fix."
fi

# Doctor reports, it does not gate. Exiting non-zero would break anyone
# running it in a shell with set -e just to look at the output.
exit 0
