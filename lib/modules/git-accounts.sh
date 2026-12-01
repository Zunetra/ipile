#!/usr/bin/env bash
# Several git identities on one machine, with the right one selected
# automatically per repository.
#
# The glue is the SSH host alias. Each profile gets a Host block mapping
# a name like github-work to the real host with its own key. A repository
# cloned through that alias has it baked into .git/config, so every future
# push uses the right key with nothing to remember.
#
# This module is additive. It reads what is already on the machine first,
# reports what it found including anything broken, then offers one action
# at a time from a menu. Keys already in ~/.ssh are offered before a new
# one is generated, because a key that is already registered on GitHub is
# worth more than a fresh one that is not.

MODULE_TITLE="Multiple git accounts"
MODULE_EMOJI="👥"
MODULE_DESC="Several identities, one per remote"
MODULE_NEEDS="git-install"

describe() {
  cat <<'TXT'
  Holds any number of git identities on one machine.

    - Shows every profile and every SSH key already on the machine,
      including profiles that are half set up and why
    - Adds accounts one at a time, reusing a key already in ~/.ssh or
      generating a new one, and never touches the profiles already there
    - Renames a profile everywhere at once: its key, SSH config, profile
      config, identity map, and the remotes of repositories cloned with it
    - Repairs incomplete profiles
    - Picks the default account, for commits and for plain
      git@github.com pushes alike

  Files it owns:
    ~/.gitidentities        one line per profile
    ~/.gitconfig-<alias>    that profile's name, email, signing key
    ~/.ssh/config           a Host block per profile, and the default block
    ~/.ssh/id_ed25519_*     keys it generates (adopted keys keep their name)
TXT
}

detect() {
  local count=0
  local full
  for full in $(ident_all_full_aliases 2>/dev/null); do
    count=$((count + 1))
    ident_is_complete "$full" || return 2
  done
  [ "$count" -gt 0 ] || return 1
  return 0
}

# === Helpers

# How an existing account is treated when a new one uses its name:
# "add" never changes it, "update" asks each time. Asked once per run.
ACCOUNTS_MODE=""

# 1 once this run keeps ~/.config/ipile/profiles in step. 0 when the user
# declined moving an existing setup over, which keeps the old behaviour.
ACCOUNTS_PROFILES=0

# accounts_record <full-alias>. Writes a profile's new state into the
# profiles file and regenerates what derives from it.
accounts_record() {
  [ "$ACCOUNTS_PROFILES" = "1" ] || return 0
  profiles_capture "$1" || return 0
  profiles_sync --quiet
}

# accounts_sed_escape <text>. Escapes a literal for the left side of a sed
# s### expression, so a path is matched as text rather than as a pattern.
accounts_sed_escape() {
  printf '%s' "$1" | sed 's/[]\/$*.^[#]/\\&/g'
}

# accounts_sed_escape_repl <text>. The same for the right side, where only
# the delimiter, & and backslash are special.
accounts_sed_escape_repl() {
  printf '%s' "$1" | sed 's/[\\&#]/\\&/g'
}

# accounts_replace_key_path <old-key> <new-key>. Points every IdentityFile
# in ~/.ssh/config that names the old key at the new one, in both the ~
# and the absolute spelling.
accounts_replace_key_path() {
  local old="$1" new="$2" old_t new_t
  [ -f "$SSH_CONFIG" ] || return 0
  old_t="$(ident_tilde "$old")"
  new_t="$(ident_tilde "$new")"
  grep -qF "$old" "$SSH_CONFIG" 2>/dev/null || grep -qF "$old_t" "$SSH_CONFIG" 2>/dev/null || return 0

  fs_backup "$SSH_CONFIG"
  local repl
  repl="$(accounts_sed_escape_repl "$new_t")"
  fs_sed_inplace "s#$(accounts_sed_escape "$old_t")\$#${repl}#" "$SSH_CONFIG"
  fs_sed_inplace "s#$(accounts_sed_escape "$old")\$#${repl}#" "$SSH_CONFIG"
}

# accounts_rename_host_token <old> <new>. Renames one name on Host lines,
# matching the whole token so github-work never touches github-workplace.
accounts_rename_host_token() {
  local old="$1" new="$2" content
  [ -f "$SSH_CONFIG" ] || return 0
  content="$(awk -v o="$old" -v n="$new" '
    tolower($1) == "host" {
      line = $1
      for (i = 2; i <= NF; i++) line = line " " ($i == o ? n : $i)
      match($0, /^[[:space:]]*/)
      print substr($0, 1, RLENGTH) line
      next
    }
    { print }
  ' "$SSH_CONFIG")"
  printf '%s\n' "$content" | fs_write "$SSH_CONFIG" 600
}

# accounts_move_key <old-key> <new-key>. Renames a keypair and points every
# reference at its new name: Host blocks, the global signing key, and the
# default block. allowed_signers stores the key itself rather than its
# path, so it needs no change.
accounts_move_key() {
  local old="$1" new="$2" host default_info
  [ "$old" = "$new" ] && return 0

  if [ -e "$new" ] || [ -e "${new}.pub" ]; then
    ui_err "$(ident_tilde "$new") already exists. Nothing was renamed."
    return 1
  fi

  # Renaming the file ssh falls back to for a plain git@github.com would
  # break every remote that relies on it, silently. Pin it explicitly
  # first, under its new name.
  for host in $(ident_known_hosts); do
    default_info="$(ident_host_default_key "$host" 2>/dev/null)" || continue
    if [ "${default_info%|*}" = "$old" ] && [ "${default_info#*|}" = "implicit" ]; then
      ui_info "$(ident_tilde "$old") is what plain git@${host} uses today."
      ui_info "Adding a Host ${host} block so that keeps working under the new name."
      ident_write_default_block "$host" "$new"
    fi
  done

  run mv "$old" "$new" || return 1
  [ -f "${old}.pub" ] && run mv "${old}.pub" "${new}.pub"
  accounts_replace_key_path "$old" "$new"

  if [ "$(git config --global user.signingkey 2>/dev/null || true)" = "${old}.pub" ]; then
    run git config --global user.signingkey "${new}.pub"
  fi

  ui_ok "Renamed $(ident_tilde "$old") to $(ident_tilde "$new")"
}

# === Choosing a key

# accounts_choose_key <alias> <email>. Offers the keys already in ~/.ssh
# that no profile uses, then a fresh one. Leaves the chosen private key in
# ACCOUNTS_KEY and 1 in ACCOUNTS_KEY_ADOPTED when it already existed.
accounts_choose_key() {
  local alias="$1" email="$2"
  local target key info type comment labels=() keys=() choice d host tag

  target="$(ident_key_path "$alias")"
  ACCOUNTS_KEY="$target"
  ACCOUNTS_KEY_ADOPTED=0

  while IFS= read -r key; do
    [ -n "$key" ] || continue
    ident_key_profile "$key" >/dev/null 2>&1 && continue
    info="$(ident_key_info "$key" 2>/dev/null || printf '||')"
    type="$(printf '%s' "$info" | cut -d'|' -f1)"
    comment="$(printf '%s' "$info" | cut -d'|' -f3)"
    tag=""
    for host in $(ident_known_hosts); do
      d="$(ident_host_default_key "$host" 2>/dev/null)" || continue
      [ "${d%|*}" = "$key" ] && tag="${tag}, used by plain git@${host}"
    done
    labels+=("$(ident_tilde "$key")  ${type:-key}${comment:+, ${comment}}${tag}")
    keys+=("$key")
  done <<EOF
$(ident_list_keys)
EOF

  if [ "${#keys[@]}" -eq 0 ]; then
    ident_ensure_key "$target" "$email" "$alias" || return 1
    return 0
  fi

  echo ""
  echo -e "  ${BOLD}Which SSH key should this account use?${NC}"
  echo -e "  ${DIM}Reuse a key if it is already added to this account on the host.${NC}"
  echo ""
  labels+=("Generate a new key at $(ident_tilde "$target")")
  ui_menu choice "${labels[@]}" || return 1

  if [ "$choice" -gt "${#keys[@]}" ]; then
    ident_ensure_key "$target" "$email" "$alias" || return 1
    return 0
  fi

  key="${keys[$((choice - 1))]}"
  ACCOUNTS_KEY="$key"
  ACCOUNTS_KEY_ADOPTED=1

  if [ "$key" != "$target" ] && [ ! -e "$target" ]; then
    if ui_confirm "Rename it to $(ident_tilde "$target") so the name says which account it is?" "n"; then
      accounts_move_key "$key" "$target" && ACCOUNTS_KEY="$target"
    else
      ui_info "Keeping the name $(ident_tilde "$key"). The Host block will point at it."
    fi
  fi
  return 0
}

# === Existing profiles

# Folds a global identity that predates this tool into a named profile,
# so someone who ran plain git for years does not lose it or end up with
# it duplicated as a second account. Its key is offered for reuse, which
# is what stops it being replaced by a brand new key nobody registered.
accounts_fold_orphan() {
  local name email alias full full_existing
  name="$(git config --global user.name 2>/dev/null || true)"
  email="$(git config --global user.email 2>/dev/null || true)"

  [ -n "$name" ] && [ -n "$email" ] || return 0

  for full_existing in $(ident_all_full_aliases); do
    [ "$(ident_email "$full_existing" 2>/dev/null || true)" = "$email" ] && return 0
  done

  echo ""
  ui_info "Found a global git identity that is not yet a named profile:"
  ui_info "  ${name} <${email}>"
  echo ""
  ui_confirm "Turn it into a named profile so it can sit alongside the others?" "y" || return 0

  ui_ask_valid "Give it a short alias (personal, work, client):" "personal" alias \
    valid_alias "Lowercase letters, digits, dot, dash, underscore. It becomes a filename." || return 1
  full="$(ident_full_alias "github.com" "$alias")"

  accounts_choose_key "$alias" "$email" || return 1

  ident_write_ssh_block "$full" "github.com" "$ACCOUNTS_KEY"
  ident_write_gitconfig "$alias" "$name" "$email" "${ACCOUNTS_KEY}.pub"
  ident_write_map_line "$full" "$name" "$email" "github.com" ""
  ident_register_signer "$email" "${ACCOUNTS_KEY}.pub"
  ui_ok "Existing identity folded in as ${full}, using $(ident_tilde "$ACCOUNTS_KEY")."
  accounts_record "$full"
}

# accounts_fix_repos <old-full> <new-full> <old-pub> <new-pub>. Finds
# repositories under the projects folder whose remotes go through the old
# alias, or whose local signing key is the old path, and offers to point
# them at the new names. A renamed alias otherwise breaks every push from
# those repositories with "Could not resolve hostname".
accounts_fix_repos() {
  local old_full="$1" new_full="$2" old_pub="$3" new_pub="$4"
  local root gitdir repo remote url found="" n=0

  projects_root root || {
    ui_info "No projects folder set, so no repositories were checked."
    ui_info "In each repo cloned as ${old_full}: git remote set-url origin ${new_full}:<owner>/<repo>.git"
    return 0
  }

  while IFS= read -r gitdir; do
    [ -n "$gitdir" ] || continue
    repo="${gitdir%/.git}"
    for remote in $(git -C "$repo" remote 2>/dev/null); do
      url="$(git -C "$repo" remote get-url "$remote" 2>/dev/null || true)"
      case "$url" in
        "${old_full}:"* | "git@${old_full}:"*)
          found="${found}${repo}|remote|${remote}|${url}
"
          n=$((n + 1))
          ;;
      esac
    done
    if [ -n "$old_pub" ] && [ "$(git -C "$repo" config --local user.signingkey 2>/dev/null || true)" = "$old_pub" ]; then
      found="${found}${repo}|signingkey||
"
      n=$((n + 1))
    fi
  done <<EOF
$(find "$root" -maxdepth 4 -name .git -prune 2>/dev/null)
EOF

  [ "$n" -gt 0 ] || {
    ui_info "No repositories under ${root} use ${old_full}."
    return 0
  }

  echo ""
  ui_info "These still point at ${old_full}:"
  printf '%s' "$found" | while IFS='|' read -r repo kind remote url; do
    [ -n "$repo" ] || continue
    if [ "$kind" = "remote" ]; then
      printf "     %s  %b%s -> %s%b\n" "$(ident_tilde "$repo")" "$DIM" "$remote" "$url" "$NC"
    else
      printf "     %s  %blocal signing key%b\n" "$(ident_tilde "$repo")" "$DIM" "$NC"
    fi
  done
  echo ""
  ui_confirm "Update them to ${new_full}?" "y" || {
    ui_info "Left as they are. Update one by hand with: git remote set-url origin ${new_full}:<owner>/<repo>.git"
    return 0
  }

  printf '%s' "$found" | while IFS='|' read -r repo kind remote url; do
    [ -n "$repo" ] || continue
    if [ "$kind" = "remote" ]; then
      run git -C "$repo" remote set-url "$remote" "${url/$old_full:/$new_full:}"
    else
      run git -C "$repo" config --local user.signingkey "$new_pub"
    fi
  done
  ui_ok "Repositories updated."
}

# Renaming moves every source together. Doing three of the four is what
# leaves the drift this module exists to report.
accounts_rename() {
  local full="$1"
  local short new_short new_full host key new_key old_pub new_pub

  short="$(ident_short_alias "$full")"
  host="$(ident_host "$full")"

  ui_ask "New alias for ${full} (Enter keeps '${short}'):" "$short" new_short || return 0
  [ "$new_short" = "$short" ] && return 0

  # Only the new alias is validated, never the default. The default is
  # whatever is already on disk, and a legacy alias that fails today's
  # rule must stay keepable.
  if ! valid_alias "$new_short"; then
    ui_err "Lowercase letters, digits, dot, dash, underscore. It becomes a filename."
    ui_warn "Keeping ${short}. Nothing was renamed."
    return 0
  fi

  new_full="$(ident_full_alias "$host" "$new_short")"
  if ident_has_host_block "$new_full" || [ -f "$HOME/.gitconfig-${new_short}" ]; then
    ui_err "${new_full} already exists. Nothing was renamed."
    return 0
  fi

  key="$(ident_profile_key "$full")"
  old_pub="${key}.pub"
  new_pub="$old_pub"
  ui_info "Renaming ${full} to ${new_full}..."

  # A key ipile generated is named after its alias, so it follows the
  # rename. An adopted key keeps the name it came with.
  if [ "$key" = "$(ident_key_path "$short")" ] && [ -f "$key" ]; then
    new_key="$(ident_key_path "$new_short")"
    accounts_move_key "$key" "$new_key" || return 1
    new_pub="${new_key}.pub"
  fi

  ident_has_host_block "$full" && accounts_rename_host_token "$full" "$new_full"

  if [ -f "$HOME/.gitconfig-${short}" ]; then
    run mv "$HOME/.gitconfig-${short}" "$HOME/.gitconfig-${new_short}"
    if [ "$(git config -f "$HOME/.gitconfig-${new_short}" user.signingkey 2>/dev/null || true)" = "$old_pub" ] \
      || [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
      run git config -f "$HOME/.gitconfig-${new_short}" user.signingkey "$new_pub"
    fi
  fi

  if fs_has_marker "$IDENTITIES_FILE" "${full}|"; then
    fs_backup "$IDENTITIES_FILE"
    # The delimiter cannot be | here: the field separator is itself a pipe.
    fs_sed_inplace "s#^${full}|#${new_full}|#" "$IDENTITIES_FILE"
  fi

  ui_ok "Renamed to ${new_full}."
  if [ "$ACCOUNTS_PROFILES" = "1" ]; then
    profiles_rename "$short" "$new_short"
    accounts_record "$new_full"
  fi
  accounts_fix_repos "$full" "$new_full" "$old_pub" "$new_pub"
}

# accounts_pick_profile <varname> <prompt>. Menu over every profile.
accounts_pick_profile() {
  local varname="$1" prompt="$2" full labels=() aliases=() choice
  for full in $(ident_all_full_aliases); do
    labels+=("${full}  $(ident_name "$full" 2>/dev/null || true)")
    aliases+=("$full")
  done
  [ "${#aliases[@]}" -gt 0 ] || return 1
  echo ""
  echo -e "  ${BOLD}${prompt}${NC}"
  echo ""
  ui_menu choice "${labels[@]}" || return 1
  eval "${varname}=\"\${aliases[\$((choice - 1))]}\""
}

# Repairs the sources a profile is missing, without asking for anything
# it can read off the sources that do exist.
accounts_repair() {
  local full="$1"
  local short host probe name email
  short="$(ident_short_alias "$full")"
  host="$(ident_host "$full")"
  probe="$(ident_probe "$full")"

  [ "$probe" = "ICSK" ] && return 0

  name="$(ident_name "$full" 2>/dev/null || true)"
  email="$(ident_email "$full" 2>/dev/null || true)"
  if [ -z "$name" ] && [ -f "$HOME/.gitconfig-${short}" ]; then
    name="$(git config -f "$HOME/.gitconfig-${short}" user.name 2>/dev/null || true)"
    email="$(git config -f "$HOME/.gitconfig-${short}" user.email 2>/dev/null || true)"
  fi

  echo ""
  ui_warn "${full} is incomplete: $(ident_explain_probe "$probe")"
  ui_confirm "Repair it?" "y" || return 0

  [ -n "$name" ] || ui_ask_valid "Full name for ${full}:" "" name \
    valid_freetext "Enter a name. The | character is not allowed." || return 1
  [ -n "$email" ] || ui_ask_valid "Email for ${full}:" "" email \
    valid_email "Enter a full email address, like you@example.com." || return 1

  local key
  key="$(ident_profile_key "$full")"

  # No key and no Host block naming one: offer the keys already on disk
  # before generating, exactly as adding an account does.
  if [ "${probe:3:1}" = "." ]; then
    if [ "${probe:2:1}" = "." ]; then
      accounts_choose_key "$short" "$email" || return 1
      key="$ACCOUNTS_KEY"
    else
      ident_ensure_key "$key" "$email" "$full" || return 1
    fi
  fi
  [ "${probe:2:1}" = "." ] && ident_write_ssh_block "$full" "$host" "$key"
  [ "${probe:1:1}" = "." ] && ident_write_gitconfig "$short" "$name" "$email" "${key}.pub"
  [ "${probe:0:1}" = "." ] && ident_write_map_line "$full" "$name" "$email" "$host" ""

  ident_register_signer "$email" "${key}.pub"
  ui_ok "${full} repaired."
  accounts_record "$full"
}

# === Adding

# accounts_ask_mode. Asked before the first account added in a run, when
# any already exist.
accounts_ask_mode() {
  local choice
  [ -n "$ACCOUNTS_MODE" ] && return 0
  [ -n "$(ident_all_full_aliases)" ] || {
    ACCOUNTS_MODE="add"
    return 0
  }
  echo ""
  echo -e "  ${BOLD}You already have accounts here.${NC}"
  echo ""
  ui_menu choice \
    "Add only: never change an existing account" \
    "Add, and let me update an existing account when a name matches" \
    "!Start fresh: back up and remove every existing account (keys are kept)" || return 1
  case "$choice" in
    1) ACCOUNTS_MODE="add" ;;
    2) ACCOUNTS_MODE="update" ;;
    3)
      accounts_start_fresh || return 1
      ACCOUNTS_MODE="add"
      ;;
  esac
}

# accounts_start_fresh. Backs up and removes every profile ipile knows,
# so accounts can be added from nothing. SSH keys are never touched: one
# may still be registered on an account you will add back. Host blocks
# that are not a profile's, and the global git identity, stay too.
accounts_start_fresh() {
  local full short host gc
  if [ "${IPILE_ASSUME_YES:-0}" = "1" ]; then
    ui_err "Starting fresh removes every account, so it is never done under --yes."
    return 1
  fi

  echo ""
  ui_warn "This removes every account below. Each file is backed up first."
  for full in $(ident_all_full_aliases); do
    printf "     %s  %b%s%b\n" "$full" "$DIM" "$(ident_email "$full" 2>/dev/null || true)" "$NC"
  done
  echo ""
  ui_info "Removed: ~/.gitconfig-<alias>, each profile's Host block, ~/.gitidentities,"
  ui_info "the profiles file's accounts, ipile's default block and includeIf rules."
  ui_info "Kept: every SSH key, other Host blocks, and your global git identity."
  echo ""
  ui_type_word "fresh" "Type 'fresh' to remove them:" || return 1

  for full in $(ident_all_full_aliases); do
    short="$(ident_short_alias "$full")"
    if [ -f "$HOME/.gitconfig-${short}" ]; then
      fs_backup "$HOME/.gitconfig-${short}"
      run rm -f -- "$HOME/.gitconfig-${short}"
    fi
    ident_remove_host_block "$full" >/dev/null 2>&1 || true
    if profiles_has "$short"; then
      fs_backup "$PROFILES_FILE"
      run git config -f "$PROFILES_FILE" --remove-section "profile.${short}"
    fi
  done

  if [ -s "$IDENTITIES_FILE" ]; then
    : | fs_write "$IDENTITIES_FILE" 644
  fi
  if profiles_exists && [ -n "$(profiles_default_get || true)" ]; then
    run git config -f "$PROFILES_FILE" --unset default.profile
  fi
  if [ -f "$SSH_CONFIG" ]; then
    for host in $(sed -n 's/^# >>> ipile default \(.*\) >>>$/\1/p' "$SSH_CONFIG"); do
      fs_remove_block "$SSH_CONFIG" "default ${host}" 600 >/dev/null 2>&1 || true
    done
  fi
  gc="$(ident_global_gitconfig)"
  fs_remove_block "$gc" "$INCLUDES_BLOCK" >/dev/null 2>&1 || true
  state_set git_use_active "" 2>/dev/null || true

  ui_ok "Every account is removed. Backups: $(fs_backup_dir)"
}

# accounts_existing_choice <full>. What to do when a new account's name is
# taken. Leaves keep, update, replace or skip in ACCOUNTS_ACTION.
accounts_existing_choice() {
  local full="$1" choice
  if [ "$ACCOUNTS_MODE" = "add" ]; then
    ui_warn "${full} already exists, and this run only adds. Choose another name."
    ACCOUNTS_ACTION="keep"
    return 0
  fi
  echo ""
  ui_warn "${full} already exists (key $(ident_tilde "$(ident_profile_key "$full")"))."
  ui_menu choice \
    "Keep it as it is, and add the new account under another name" \
    "Update it: new name, email or username, same key" \
    "Replace its key with a new one (the old key is backed up)" \
    "Skip this account" || return 1
  case "$choice" in
    1) ACCOUNTS_ACTION="keep" ;;
    2) ACCOUNTS_ACTION="update" ;;
    3) ACCOUNTS_ACTION="replace" ;;
    *) ACCOUNTS_ACTION="skip" ;;
  esac
}

# accounts_regenerate_key <key> <email> <label>. Backs the old pair up,
# then makes a new one at the same path, so the Host block still fits.
accounts_regenerate_key() {
  local key="$1" email="$2" label="$3"
  fs_backup "$key"
  fs_backup "${key}.pub"
  run rm -f -- "$key" "${key}.pub"
  ident_ensure_key "$key" "$email" "$label"
}

# accounts_drop_map_line <full>. Removes a profile's identity map line, so
# the updated one can replace it rather than sit beside it.
accounts_drop_map_line() {
  local full="$1" content
  fs_has_marker "$IDENTITIES_FILE" "${full}|" || return 0
  content="$(awk -v p="${full}|" 'index($0, p) != 1' "$IDENTITIES_FILE")"
  printf '%s\n' "$content" | fs_write "$IDENTITIES_FILE" 644
}

accounts_add_one() {
  local alias name username email host full label
  ACCOUNTS_ACTION=""
  accounts_ask_mode || return 1

  echo ""
  ui_rule
  echo -e "  ${BOLD}New account${NC}"
  ui_rule
  echo ""

  ui_ask_valid "Short alias for this account (personal, work, client):" "" alias \
    valid_alias "Lowercase letters, digits, dot, dash, underscore. It becomes a filename." || return 1
  ui_ask_valid "Full name, as it appears on commits:" "" name \
    valid_freetext "Enter a name. The | character is not allowed." || return 1
  ui_ask_host "Git host:" "github.com" host || return 1
  ui_ask_username "Username on ${host}:" "" username || return 1
  ui_ask_valid "Email address:" "" email \
    valid_email "Enter a full email address, like you@example.com." || return 1

  full="$(ident_full_alias "$host" "$alias")"
  label="$(hostname 2>/dev/null || printf 'this machine') ${alias}"

  echo ""
  ui_info "Alias     ${full}"
  ui_info "Name      ${name}"
  ui_info "Host      ${host}"
  ui_info "Username  ${username}"
  ui_info "Email     ${email}"
  echo ""
  ui_confirm "Add this account?" "y" || {
    ui_skip "Skipped."
    return 0
  }

  # An existing account is never changed without a choice. This module's
  # contract is that it never damages what is already there.
  while [ -f "$HOME/.gitconfig-${alias}" ] || ident_has_host_block "$full"; do
    accounts_existing_choice "$full" || return 1
    case "$ACCOUNTS_ACTION" in
      keep)
        ui_ask_valid "Another alias for the new account:" "" alias \
          valid_alias "Lowercase letters, digits, dot, dash, underscore. It becomes a filename." || return 1
        full="$(ident_full_alias "$host" "$alias")"
        label="$(hostname 2>/dev/null || printf 'this machine') ${alias}"
        ACCOUNTS_ACTION=""
        ;;
      update | replace) break ;;
      *)
        ui_skip "Left ${full} untouched."
        return 0
        ;;
    esac
  done

  local key
  case "$ACCOUNTS_ACTION" in
    update)
      key="$(ident_profile_key "$full")"
      ACCOUNTS_KEY_ADOPTED=1
      accounts_drop_map_line "$full"
      ;;
    replace)
      key="$(ident_profile_key "$full")"
      accounts_regenerate_key "$key" "$email" "$full" || return 1
      ACCOUNTS_KEY_ADOPTED=0
      accounts_drop_map_line "$full"
      ;;
    *)
      accounts_choose_key "$alias" "$email" || return 1
      key="$ACCOUNTS_KEY"
      ;;
  esac

  ident_write_ssh_block "$full" "$host" "$key"
  ident_add_to_agent "$key"

  # A reused key may already be on the account. Registering it twice is
  # harmless on GitHub but the copy and paste steps are not, so ask.
  if [ "$ACCOUNTS_KEY_ADOPTED" = "1" ] \
    && ui_confirm "Is $(ident_tilde "$key") already added to ${username} on ${host}?" "y"; then
    ui_info "Skipping registration. The connection test below checks it."
  elif ! ident_gh_upload "${key}.pub" "$label"; then
    ident_manual_register "${key}.pub" "$host" "$username" "$label"
  fi

  ident_test_connection "$full" "${key}.pub" "$host" "$username" "$label" || true

  ident_write_gitconfig "$alias" "$name" "$email" "${key}.pub"
  ident_write_map_line "$full" "$name" "$email" "$host" "$username"
  ident_register_signer "$email" "${key}.pub"

  ui_ok "${full} is configured."
  accounts_record "$full"
  return 0
}

# accounts_add_folder. Claims a folder for a profile, so every repository
# under it commits as that profile, however it was cloned.
accounts_add_folder() {
  local full short folder
  accounts_pick_profile full "Which account should a folder use?" || return 1
  short="$(ident_short_alias "$full")"

  ui_info "Every repository under this folder will commit as ${full},"
  ui_info "including ones cloned with plain git clone. Repositories whose"
  ui_info "remote uses another account's alias still follow that remote."
  ui_ask_valid "Folder:" "$HOME/Projects/${short}" folder \
    valid_dir "That is not a directory. Create it first, or paste the output of pwd from inside it." || return 1

  profiles_add_folder "$short" "$(ident_tilde "${folder%/}")"
  profiles_sync --quiet
  ui_ok "Repositories under $(ident_tilde "${folder%/}") now commit as ${full}."
}

# === Overview

accounts_overview() {
  echo ""
  echo -e "  ${BOLD}Profiles${NC}"
  echo ""
  if ident_scan; then
    echo ""
    ui_info "${IDENT_SCAN_COUNT} profile(s), ${IDENT_SCAN_BROKEN} incomplete."
  else
    ui_info "None yet."
  fi
  ident_print_keys
}

# === apply

apply() {
  ident_init
  accounts_overview
  accounts_fold_orphan || return 1

  # The profiles file: kept in step when it exists or when this machine
  # has no profiles yet. A machine with profiles but no file is shown the
  # file it would get and asked first.
  if profiles_exists || profiles_ensure || [ -z "$(ident_all_full_aliases)" ]; then
    ACCOUNTS_PROFILES=1
    profiles_exists && profiles_sync --quiet
  fi

  # Non-interactive: repair what is broken, choose a default only if
  # there is none, and stop. A menu has nobody to answer it.
  if [ "${IPILE_ASSUME_YES:-0}" = "1" ]; then
    local full
    for full in $(ident_all_full_aliases); do
      accounts_repair "$full" || return 1
    done
    [ -n "$(git config --global user.email 2>/dev/null || true)" ] || ident_pick_default
    return 0
  fi

  local choice target count broken
  while true; do
    count="$(ident_all_full_aliases | grep -c . || true)"
    broken=0
    for target in $(ident_all_full_aliases); do
      ident_is_complete "$target" || broken=$((broken + 1))
    done

    echo ""
    ui_rule
    echo -e "  ${BOLD}What would you like to do?${NC}"
    ui_rule
    echo ""

    local labels=("Add an account")
    local actions=("add")
    if [ "$count" -gt 0 ]; then
      labels+=("Rename a profile" "Change the default account")
      actions+=("rename" "default")
      if [ "$ACCOUNTS_PROFILES" = "1" ]; then
        labels+=("Use an account for everything in a folder")
        actions+=("folder")
      fi
    fi
    if [ "$broken" -gt 0 ]; then
      labels+=("Repair incomplete profiles (${broken})")
      actions+=("repair")
    fi
    labels+=("Show profiles and keys again" "Done")
    actions+=("show" "done")

    ui_menu choice "${labels[@]}" || return 1
    case "${actions[$((choice - 1))]}" in
      add) accounts_add_one || return 1 ;;
      rename)
        accounts_pick_profile target "Rename which profile?" && accounts_rename "$target"
        ;;
      default) ident_pick_default ;;
      folder) accounts_add_folder ;;
      repair)
        for target in $(ident_all_full_aliases); do
          accounts_repair "$target" || return 1
        done
        ;;
      show) accounts_overview ;;
      done) break ;;
    esac
  done

  echo ""
  ui_info "Clone as a chosen identity with:  gclone <url>"
  ui_info "See every key and who uses it:    ipile git keys"
  ui_info "Switch the default later:         ipile git default"
  return 0
}

verify() {
  local count=0
  local full
  for full in $(ident_all_full_aliases 2>/dev/null); do
    count=$((count + 1))
  done
  [ "$count" -gt 0 ] || return 1
  [ -f "$IDENTITIES_FILE" ] || return 1
  return 0
}
