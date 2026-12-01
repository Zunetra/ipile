#!/usr/bin/env bash
# The profiles file: one place where every git account is written down.
# Sourced, never executed. Kept bash 3.2 safe.
#
#   ~/.config/ipile/profiles
#
#   [profile "work"]
#       name = Me Work
#       email = me@work.dev
#       host = github.com
#       username = mework
#       key = ~/.ssh/id_ed25519_work
#       folder = ~/Projects/work
#   [default]
#       profile = work
#
# It is git's own config format, so `git config -f` reads and writes it and
# no parser is needed. Everything else about a profile is generated from
# it by profiles_sync: ~/.gitidentities, ~/.gitconfig-<alias>, the Host
# block's IdentityFile, allowed_signers, the default block and the
# includeIf rules. Every change ipile makes updates this file and the
# generated ones together, and `ipile git sync` applies a hand edit.
#
# Nothing reads profiles from here at run time. The hooks, the helpers and
# identity.sh keep reading the generated files, which is what lets a
# machine that has not moved to the profiles file yet keep working.

PROFILES_DIR="$HOME/.config/ipile"
PROFILES_FILE="${PROFILES_DIR}/profiles"
INCLUDES_BLOCK="identities"

profiles_exists() { [ -f "$PROFILES_FILE" ]; }

# === Reading

# profiles_list. Every profile's short alias, in file order.
profiles_list() {
  profiles_exists || return 0
  git config -f "$PROFILES_FILE" --name-only --get-regexp '^profile\..*\.name$' 2>/dev/null \
    | sed 's/^profile\.//; s/\.name$//'
}

profiles_get() {
  git config -f "$PROFILES_FILE" --get "profile.${1}.${2}" 2>/dev/null
}

profiles_get_all() {
  git config -f "$PROFILES_FILE" --get-all "profile.${1}.${2}" 2>/dev/null
}

profiles_has() {
  profiles_exists && [ -n "$(profiles_get "$1" name)" ]
}

profiles_default_get() {
  profiles_exists && git config -f "$PROFILES_FILE" --get default.profile 2>/dev/null
}

# profiles_full <short>. The SSH alias, github-work for work on github.com.
profiles_full() {
  ident_full_alias "$(profiles_get "$1" host || printf 'github.com')" "$1"
}

# profiles_key <short>. The private key path, ~ expanded.
profiles_key() {
  local k
  k="$(profiles_get "$1" key)" || k=""
  [ -n "$k" ] || k="$(ident_key_path "$1")"
  printf '%s' "${k/#\~/$HOME}"
}

# === Writing

profiles_init() {
  profiles_exists && return 0
  fs_mkdir "$PROFILES_DIR" 700
  if [ "${IPILE_DRY_RUN:-0}" != "1" ]; then
    printf '# Your git accounts, written down once.\n# Edit by hand, then run: ipile git sync\n' >"$PROFILES_FILE"
    chmod 600 "$PROFILES_FILE"
  fi
}

profiles_set() {
  profiles_init
  [ -f "$PROFILES_FILE" ] && fs_backup "$PROFILES_FILE"
  run git config -f "$PROFILES_FILE" "profile.${1}.${2}" "$3"
}

profiles_add_folder() {
  profiles_init
  fs_backup "$PROFILES_FILE"
  run git config -f "$PROFILES_FILE" --add "profile.${1}.folder" "$2"
}

profiles_remove_folder() {
  fs_backup "$PROFILES_FILE"
  run git config -f "$PROFILES_FILE" --fixed-value --unset "profile.${1}.folder" "$2"
}

profiles_default_set() {
  profiles_init
  fs_backup "$PROFILES_FILE"
  run git config -f "$PROFILES_FILE" default.profile "$1"
}

profiles_rename() {
  profiles_has "$1" || return 0
  fs_backup "$PROFILES_FILE"
  run git config -f "$PROFILES_FILE" --rename-section "profile.${1}" "profile.${2}"
  [ "$(profiles_default_get)" = "$1" ] && run git config -f "$PROFILES_FILE" default.profile "$2"
  return 0
}

# profiles_capture <full-alias>. Writes a profile's current state, read
# off the generated files, into the profiles file. Folders already there
# are kept, since nothing else records them.
profiles_capture() {
  local full="$1" short name email host username key
  short="$(ident_short_alias "$full")"
  name="$(ident_name "$full" 2>/dev/null || true)"
  email="$(ident_email "$full" 2>/dev/null || true)"
  if [ -z "$name" ] && [ -f "$HOME/.gitconfig-${short}" ]; then
    name="$(git config -f "$HOME/.gitconfig-${short}" user.name 2>/dev/null || true)"
    email="$(git config -f "$HOME/.gitconfig-${short}" user.email 2>/dev/null || true)"
  fi
  [ -n "$name" ] && [ -n "$email" ] || return 1
  host="$(ident_host "$full")"
  username="$(ident_username "$full" 2>/dev/null || true)"
  key="$(ident_tilde "$(ident_profile_key "$full")")"

  profiles_set "$short" name "$name"
  profiles_set "$short" email "$email"
  profiles_set "$short" host "$host"
  [ -n "$username" ] && profiles_set "$short" username "$username"
  profiles_set "$short" key "$key"
  return 0
}

# === Moving an existing machine over

# profiles_draft <file>. Writes what the profiles file would hold, built
# from the profiles already on disk, without touching the real one.
profiles_draft() {
  local out="$1" full short name email host username key global_email
  global_email="$(git config --global user.email 2>/dev/null || true)"
  printf '# Your git accounts, written down once.\n# Edit by hand, then run: ipile git sync\n' >"$out"
  for full in $(ident_all_full_aliases); do
    short="$(ident_short_alias "$full")"
    name="$(ident_name "$full" 2>/dev/null || true)"
    email="$(ident_email "$full" 2>/dev/null || true)"
    if [ -z "$name" ] && [ -f "$HOME/.gitconfig-${short}" ]; then
      name="$(git config -f "$HOME/.gitconfig-${short}" user.name 2>/dev/null || true)"
      email="$(git config -f "$HOME/.gitconfig-${short}" user.email 2>/dev/null || true)"
    fi
    [ -n "$name" ] && [ -n "$email" ] || continue
    host="$(ident_host "$full")"
    username="$(ident_username "$full" 2>/dev/null || true)"
    key="$(ident_tilde "$(ident_profile_key "$full")")"
    git config -f "$out" "profile.${short}.name" "$name"
    git config -f "$out" "profile.${short}.email" "$email"
    git config -f "$out" "profile.${short}.host" "$host"
    [ -n "$username" ] && git config -f "$out" "profile.${short}.username" "$username"
    git config -f "$out" "profile.${short}.key" "$key"
    [ "$email" = "$global_email" ] && git config -f "$out" default.profile "$short"
  done
}

# profiles_ensure. Moves a machine with profiles but no profiles file over,
# after showing exactly what would be saved. Returns 1 when there is no
# profiles file afterwards, which callers treat as "keep working the old
# way" rather than as an error.
profiles_ensure() {
  profiles_exists && return 0
  [ -n "$(ident_all_full_aliases)" ] || return 1

  local draft
  draft="$(mktemp)"
  profiles_draft "$draft"
  if [ -z "$(git config -f "$draft" --get-regexp '^profile\.' 2>/dev/null)" ]; then
    rm -f "$draft"
    return 1
  fi

  echo ""
  ui_rule
  echo -e "  ${BOLD}Your accounts can now live in one file${NC}"
  ui_rule
  echo ""
  ui_info "ipile would save this as ~/.config/ipile/profiles:"
  echo ""
  sed 's/^/     /' "$draft"
  echo ""
  ui_info "Your SSH config, keys and git config stay as they are. From now on"
  ui_info "this file is the one to edit, and 'ipile git sync' applies it."
  echo ""
  if ! ui_confirm "Save it?" "y"; then
    rm -f "$draft"
    ui_info "Not saved. Everything keeps working as before."
    return 1
  fi

  fs_mkdir "$PROFILES_DIR" 700
  fs_write "$PROFILES_FILE" 600 <"$draft"
  rm -f "$draft"
  ui_ok "Saved ~/.config/ipile/profiles"
  return 0
}

# === Generating

# profiles_git_supports_hasconfig. includeIf "hasconfig:remote.*.url:" is
# git 2.36 and later. Older git ignores a condition it does not know,
# which would leave the rule silently dead, so it is not written there.
profiles_git_supports_hasconfig() {
  local v major minor
  v="$(git --version 2>/dev/null | sed -n 's/^git version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')"
  [ -n "$v" ] || return 1
  major="${v% *}"
  minor="${v#* }"
  [ "$major" -gt 2 ] || { [ "$major" -eq 2 ] && [ "$minor" -ge 36 ]; }
}

# profiles_includes_text. The includeIf rules: one set per profile matching
# its SSH alias in any remote URL, so a repository cloned through the
# alias commits as that profile with no hook involved, plus one rule per
# folder the profile claims.
profiles_includes_text() {
  local short full folder hasconfig=0
  profiles_git_supports_hasconfig && hasconfig=1
  printf '# Generated by ipile from ~/.config/ipile/profiles. Change that file, then: ipile git sync\n'
  for short in $(profiles_list); do
    full="$(profiles_full "$short")"
    if [ "$hasconfig" -eq 1 ]; then
      # */** rather than **: in git's matching ** only spans folders right
      # after a slash, so alias:** would match nothing at all.
      printf '[includeIf "hasconfig:remote.*.url:%s:*/**"]\n\tpath = ~/.gitconfig-%s\n' "$full" "$short"
      printf '[includeIf "hasconfig:remote.*.url:git@%s:*/**"]\n\tpath = ~/.gitconfig-%s\n' "$full" "$short"
      printf '[includeIf "hasconfig:remote.*.url:ssh://git@%s/**"]\n\tpath = ~/.gitconfig-%s\n' "$full" "$short"
    fi
    while IFS= read -r folder; do
      [ -n "$folder" ] || continue
      # gitdir: matches by prefix only with a trailing slash.
      case "$folder" in */) ;; *) folder="${folder}/" ;; esac
      printf '[includeIf "gitdir:%s"]\n\tpath = ~/.gitconfig-%s\n' "$folder" "$short"
    done <<EOF
$(profiles_get_all "$short" folder)
EOF
  done
}

# profiles_includes_last. In git config the last value wins, and an include
# takes effect where it sits. A [user] section git appends below the block
# later, which `git config --global user.name` does when there was none,
# would override every profile. Moves the block back to the end when that
# has happened. Returns 0 when it moved.
profiles_includes_last() {
  local gc end_line user_line
  gc="$(ident_global_gitconfig)"
  fs_has_block "$gc" "$INCLUDES_BLOCK" || return 1
  end_line="$(grep -nxF "$(fs_block_end "$INCLUDES_BLOCK")" "$gc" | head -1 | cut -d: -f1)"
  user_line="$(grep -nE '^[[:space:]]*\[user\]' "$gc" | tail -1 | cut -d: -f1)"
  [ -n "$user_line" ] && [ -n "$end_line" ] && [ "$user_line" -gt "$end_line" ] || return 1
  fs_remove_block "$gc" "$INCLUDES_BLOCK" >/dev/null
  profiles_includes_text | fs_replace_block "$gc" "$INCLUDES_BLOCK" >/dev/null
  return 0
}

# profiles_gitconfig_text <short>. What ~/.gitconfig-<alias> should hold.
profiles_gitconfig_text() {
  local short="$1" pub
  pub="$(profiles_key "$short").pub"
  printf '[user]\n  name = %s\n  email = %s\n' "$(profiles_get "$short" name)" "$(profiles_get "$short" email)"
  if [ -f "$pub" ]; then
    printf '  signingkey = %s\n[gpg]\n  format = ssh\n[commit]\n  gpgsign = true\n[tag]\n  gpgsign = true\n' "$pub"
  fi
}

# profiles_identities_text. What ~/.gitidentities should hold.
profiles_identities_text() {
  local short
  for short in $(profiles_list); do
    printf '%s|%s|%s|%s|%s\n' "$(profiles_full "$short")" "$(profiles_get "$short" name)" \
      "$(profiles_get "$short" email)" "$(profiles_get "$short" host || printf 'github.com')" \
      "$(profiles_get "$short" username || true)"
  done
}

# profiles_set_block_key <full> <key>. Points one Host block's IdentityFile
# at a key, inside that block only.
profiles_set_block_key() {
  local full="$1" content
  content="$(awk -v want="$full" -v k="$(ident_tilde "$2")" '
    tolower($1) == "host" || tolower($1) == "match" {
      inside = 0
      if (tolower($1) == "host") for (i = 2; i <= NF; i++) if ($i == want) inside = 1
      print; next
    }
    inside && tolower($1) == "identityfile" { match($0, /^[[:space:]]*/); print substr($0, 1, RLENGTH) "IdentityFile " k; next }
    { print }
  ' "$SSH_CONFIG")"
  printf '%s\n' "$content" | fs_write "$SSH_CONFIG" 600
}

# profiles_sync [--quiet]. Makes every generated file match the profiles
# file. Writes only what differs, so a second run changes nothing.
profiles_sync() {
  local quiet=0 changed=0 short full key current expected def
  [ "${1:-}" = "--quiet" ] && quiet=1
  profiles_exists || return 0

  for short in $(profiles_list); do
    full="$(profiles_full "$short")"
    key="$(profiles_key "$short")"

    expected="$(profiles_gitconfig_text "$short")"
    current="$(cat "$HOME/.gitconfig-${short}" 2>/dev/null || true)"
    if [ "$current" != "$expected" ]; then
      printf '%s\n' "$expected" | fs_write "$HOME/.gitconfig-${short}" 644
      [ "$quiet" -eq 1 ] || ui_ok "Wrote ~/.gitconfig-${short}"
      changed=$((changed + 1))
    fi

    if ! ident_has_host_block "$full"; then
      ident_write_ssh_block "$full" "$(profiles_get "$short" host || printf 'github.com')" "$key" >/dev/null
      [ "$quiet" -eq 1 ] || ui_ok "Added Host ${full}"
      changed=$((changed + 1))
    elif [ "$(ident_profile_key "$full")" != "$key" ]; then
      profiles_set_block_key "$full" "$key"
      [ "$quiet" -eq 1 ] || ui_ok "Host ${full} now uses $(ident_tilde "$key")"
      changed=$((changed + 1))
    fi

    [ -f "${key}.pub" ] && ident_register_signer "$(profiles_get "$short" email)" "${key}.pub" >/dev/null 2>&1
  done

  expected="$(profiles_identities_text)"
  current="$(cat "$IDENTITIES_FILE" 2>/dev/null || true)"
  if [ "$current" != "$expected" ]; then
    printf '%s\n' "$expected" | fs_write "$IDENTITIES_FILE" 644
    [ "$quiet" -eq 1 ] || ui_ok "Wrote ~/.gitidentities"
    changed=$((changed + 1))
  fi

  if profiles_includes_text | fs_replace_block "$(ident_global_gitconfig)" "$INCLUDES_BLOCK"; then
    [ "$quiet" -eq 1 ] || ui_ok "Updated the includeIf rules in ~/.gitconfig"
    changed=$((changed + 1))
  fi

  def="$(profiles_default_get || true)"
  # A temporary `ipile git use` is not drift: leave it until --back.
  if [ -n "$def" ] && profiles_has "$def" && [ -z "$(state_get git_use_active 2>/dev/null || true)" ]; then
    full="$(profiles_full "$def")"
    key="$(profiles_key "$def")"
    local default_now
    default_now="$(ident_host_default_key "$(profiles_get "$def" host || printf 'github.com')" 2>/dev/null || true)"
    if [ "$(git config --global user.email 2>/dev/null || true)" != "$(profiles_get "$def" email)" ] \
      || { [ -f "$key" ] && [ "${default_now%|*}" != "$key" ]; }; then
      ident_set_default "$full" >/dev/null 2>&1
      [ "$quiet" -eq 1 ] || ui_ok "Default account is ${def}"
      changed=$((changed + 1))
    fi
  fi

  # Last, after the default: setting it on a machine with no [user] yet
  # appends one below the rules, which would override every profile.
  profiles_includes_last && changed=$((changed + 1))

  if [ "$quiet" -eq 0 ]; then
    [ "$changed" -eq 0 ] && ui_ok "Everything already matches ~/.config/ipile/profiles"
  fi
  return 0
}

# profiles_drift. Lists, one per line, every generated file that no longer
# matches the profiles file. Read only, for doctor.
profiles_drift() {
  local short full
  profiles_exists || return 0
  for short in $(profiles_list); do
    full="$(profiles_full "$short")"
    [ "$(cat "$HOME/.gitconfig-${short}" 2>/dev/null || true)" = "$(profiles_gitconfig_text "$short")" ] \
      || printf '~/.gitconfig-%s\n' "$short"
    if ! ident_has_host_block "$full"; then
      printf 'Host %s (missing)\n' "$full"
    elif [ "$(ident_profile_key "$full")" != "$(profiles_key "$short")" ]; then
      printf 'Host %s (different key)\n' "$full"
    fi
  done
  [ "$(cat "$IDENTITIES_FILE" 2>/dev/null || true)" = "$(profiles_identities_text)" ] \
    || printf '~/.gitidentities\n'
  [ "$(fs_block_get "$(ident_global_gitconfig)" "$INCLUDES_BLOCK" 2>/dev/null || true)" = "$(profiles_includes_text)" ] \
    || printf '~/.gitconfig includeIf rules\n'
}

# === Export and import

# profiles_export <out>. The profiles file plus each key's fingerprint as
# a comment, so the other machine can tell whether it has the right key.
# Never any private key material.
profiles_export() {
  local out="$1" short key info
  {
    printf '# ipile profiles, exported %s from %s\n' "$(date -u '+%Y-%m-%d')" "$(hostname 2>/dev/null || printf 'a machine')"
    printf '# Import on another machine with: ipile import <this file>\n'
    printf '# No private keys are in this file. Copy keys separately, or let\n'
    printf '# import generate new ones and register them.\n#\n'
    for short in $(profiles_list); do
      key="$(profiles_key "$short")"
      info="$(ident_key_info "$key" 2>/dev/null || printf '||')"
      printf '# %-12s %s  %s\n' "$short" "$(ident_tilde "$key")" "$(printf '%s' "$info" | cut -d'|' -f2)"
    done
    printf '\n'
    grep -v '^#' "$PROFILES_FILE"
  } >"$out"
}

# profiles_import <file>. Merges another machine's profiles in. A name
# that already exists is skipped unless you choose to replace it. Keys
# are not copied: each missing one is offered for generation,
# registration and a connection test, exactly as adding an account does.
profiles_import() {
  local src="$1" short full key existing
  if ! git config -f "$src" --get-regexp '^profile\..*\.name$' >/dev/null 2>&1; then
    ui_err "${src} has no profiles in it."
    return 1
  fi

  profiles_init
  local imported=""
  for short in $(git config -f "$src" --name-only --get-regexp '^profile\..*\.name$' | sed 's/^profile\.//; s/\.name$//'); do
    if ! valid_alias "$short"; then
      ui_warn "Skipping '${short}': not a valid alias."
      continue
    fi
    if profiles_has "$short"; then
      existing="$(profiles_get "$short" email)"
      ui_confirm "${short} already exists here (${existing}). Replace it with the imported one?" "n" || continue
      run git config -f "$PROFILES_FILE" --remove-section "profile.${short}"
    fi
    local k v
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      k="${line%% *}"
      v="${line#* }"
      k="${k#profile."${short}".}"
      if [ "$k" = "folder" ]; then
        profiles_add_folder "$short" "$v"
      else
        profiles_set "$short" "$k" "$v"
      fi
    done <<EOF
$(git config -f "$src" --get-regexp "^profile\\.${short//./\\.}\\.")
EOF
    imported="${imported} ${short}"
    ui_ok "Imported ${short}"
  done

  local def
  def="$(git config -f "$src" --get default.profile 2>/dev/null || true)"
  if [ -n "$def" ] && [ -z "$(profiles_default_get || true)" ]; then
    profiles_default_set "$def"
  fi

  for short in $imported; do
    full="$(profiles_full "$short")"
    key="$(profiles_key "$short")"
    if [ ! -f "$key" ]; then
      echo ""
      ui_warn "${short}: no key at $(ident_tilde "$key") on this machine."
      ui_info "Copy it over from the other machine, or generate a new one here."
      if ui_confirm "Generate a new key for ${short} now?" "y"; then
        ident_ensure_key "$key" "$(profiles_get "$short" email)" "$short" || continue
        local host username label
        host="$(profiles_get "$short" host || printf 'github.com')"
        username="$(profiles_get "$short" username || true)"
        label="$(hostname 2>/dev/null || printf 'this machine') ${short}"
        ident_write_ssh_block "$full" "$host" "$key"
        ident_add_to_agent "$key"
        if ! ident_gh_upload "${key}.pub" "$label"; then
          ident_manual_register "${key}.pub" "$host" "$username" "$label"
        fi
        ident_test_connection "$full" "${key}.pub" "$host" "$username" "$label" || true
      fi
    fi
  done

  profiles_sync
}
