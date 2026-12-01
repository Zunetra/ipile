#!/usr/bin/env bash
# Git identity profiles: discovery, reconciliation, key registration.
#
# THE HOOK LIST LIVES HERE
#
# Every client-side hook ipile installs, in one place, because both the
# git-hooks module and doctor need it and a list written twice is a list
# that drifts. doctor once checked eight of these while the module
# installed sixteen, and reported all green.
#
# Excluded on purpose: reference-transaction and post-index-change, which
# fire hundreds of times per fetch; the server-side hooks, which never run
# on a developer's machine; and fsmonitor-watchman, which core.fsmonitor
# selects rather than the hooks directory.
IPILE_GIT_HOOKS="pre-commit pre-push commit-msg prepare-commit-msg post-commit post-merge post-checkout pre-rebase post-rewrite pre-merge-commit applypatch-msg pre-applypatch post-applypatch pre-auto-gc push-to-checkout sendemail-validate"
#
# THE FOUR SOURCES OF TRUTH
#
# A fully configured profile exists in four independent places:
#
#   1. ~/.gitidentities            one line, read by the hooks and helpers
#   2. ~/.gitconfig-<alias>        name, email, signing key
#   3. ~/.ssh/config               a Host block mapping the alias to a host
#   4. the keypair itself, wherever the Host block's IdentityFile points
#      (~/.ssh/id_ed25519_<alias> for keys ipile generated, but an adopted
#      key keeps whatever name it already had)
#
# They drift. A profile listed in ~/.gitidentities whose key was deleted,
# a Host block pointing at nothing, a keypair nobody references. The old
# script only globbed ~/.gitconfig-* and so could not see any of that.
# ident_scan looks at all four and reports per profile.
#
# THE IDENTITY FILE FORMAT
#
#   github-work|Moses Bamtefa|moses@work.com|github.com|mosesbam
#
# Fields 4 and 5 (host, username) are new and optional. Everything that
# reads this file uses cut -f1..3, so a file written by an older version
# still works and hooks written by an older version still parse ours.

IDENTITIES_FILE="$HOME/.gitidentities"
SSH_CONFIG="$HOME/.ssh/config"

# ident_global_gitconfig. The file git treats as the global config, which
# is not always ~/.gitconfig: git uses $XDG_CONFIG_HOME/git/config when
# ~/.gitconfig does not exist, and GIT_CONFIG_GLOBAL overrides both.
# Writing ~/.gitconfig into existence on such a machine would quietly move
# where every later `git config --global` lands.
ident_global_gitconfig() {
  local xdg="${XDG_CONFIG_HOME:-$HOME/.config}/git/config"
  if [ -n "${GIT_CONFIG_GLOBAL:-}" ]; then
    printf '%s' "$GIT_CONFIG_GLOBAL"
  elif [ -f "$HOME/.gitconfig" ]; then
    printf '%s' "$HOME/.gitconfig"
  elif [ -f "$xdg" ]; then
    printf '%s' "$xdg"
  else
    printf '%s' "$HOME/.gitconfig"
  fi
}

ident_init() {
  fs_mkdir "$HOME/.ssh" 700
  if [ "${IPILE_DRY_RUN:-0}" != "1" ]; then
    touch "$SSH_CONFIG"
    chmod 600 "$SSH_CONFIG"
    touch "$IDENTITIES_FILE"
  fi
}

# === Naming
#
# ident_host_label <host>. The prefix used for the SSH alias. The three
# common hosts keep their short names so "github-work" stays "github-work"
# for anyone upgrading. Anything else becomes its dashed domain, which is
# ugly but unambiguous and cannot collide.
ident_host_label() {
  case "$1" in
    github.com) printf 'github' ;;
    gitlab.com) printf 'gitlab' ;;
    bitbucket.org) printf 'bitbucket' ;;
    *) printf '%s' "$(printf '%s' "$1" | tr '.' '-')" ;;
  esac
}

ident_full_alias() {
  local host="$1"
  local alias="$2"
  printf '%s-%s' "$(ident_host_label "$host")" "$alias"
}

# ident_key_path <short-alias>. Where ipile puts a key it generates. Only a
# naming convention: to find the key a profile actually uses, ask
# ident_profile_key, which reads the Host block.
ident_key_path() {
  printf '%s/.ssh/id_ed25519_%s' "$HOME" "$1"
}

# === SSH key resolution
#
# ssh -G prints the configuration ssh would really use for a name, with
# Include, Host * and Match already applied, which no hand-written parser
# of ~/.ssh/config gets right. -F because ssh reads its config from the
# passwd home directory, not $HOME. It prints ~ unexpanded, and a path may
# contain spaces, so the whole rest of the line is the path.

# ident_ssh_keys_for <host-or-alias>. Every IdentityFile ssh would try for
# that name, expanded, one per line.
ident_ssh_keys_for() {
  command -v ssh >/dev/null 2>&1 || return 1
  local cfg="$SSH_CONFIG" pw_home
  [ -f "$cfg" ] || cfg=/dev/null
  # Linux ssh prints ~ as written; Apple's ssh expands it from the passwd
  # entry. That home is not $HOME under sudo -E or in a sandbox, so both
  # spellings are mapped to $HOME.
  pw_home="$(eval "printf '%s' ~$(id -un 2>/dev/null)" 2>/dev/null || true)"
  ssh -G -F "$cfg" "$1" </dev/null 2>/dev/null \
    | sed -n 's/^identityfile //p' \
    | sed "s|^~/|${HOME}/|" \
    | if [ -n "$pw_home" ] && [ "$pw_home" != "$HOME" ]; then
      sed "s|^${pw_home}/|${HOME}/|"
    else
      cat
    fi
}

# ident_ssh_key_is_builtin <path>. True for the file names ssh tries when
# nothing names a key, which is how an explicit choice is told apart from
# ssh falling back to its defaults.
# Matched by file name inside a .ssh folder, not by full path: ssh spells
# the home part differently per platform (Linux keeps ~, Apple's ssh does
# not), and a full-path match took the fallback list for an explicit
# choice on macOS.
IDENT_SSH_BUILTIN_KEYS="id_rsa id_ecdsa id_ecdsa_sk id_ed25519 id_ed25519_sk id_xmss id_dsa"

ident_ssh_key_is_builtin() {
  local dir="${1%/*}" name="${1##*/}" n
  case "$dir" in */.ssh) ;; *) return 1 ;; esac
  for n in $IDENT_SSH_BUILTIN_KEYS; do
    [ "$name" = "$n" ] && return 0
  done
  return 1
}

# ident_ssh_key_explicit <name>. The key a Host block names for it, or a
# non-zero exit when ssh would fall back to its built-in list.
ident_ssh_key_explicit() {
  local keys first count builtin=0 line
  keys="$(ident_ssh_keys_for "$1")" || return 1
  [ -n "$keys" ] || return 1
  first="$(printf '%s\n' "$keys" | head -1)"
  count="$(printf '%s\n' "$keys" | grep -c .)"

  # The built-in list is several names, all from the fixed set. A single
  # line is an explicit choice even if it happens to be ~/.ssh/id_rsa.
  if [ "$count" -gt 1 ]; then
    builtin=1
    while IFS= read -r line; do
      ident_ssh_key_is_builtin "$line" || builtin=0
    done <<EOF
$keys
EOF
  fi
  [ "$builtin" -eq 1 ] && return 1
  printf '%s' "$first"
}

# ident_host_default_key <host>. The key a plain git@<host> remote uses:
# printed as "<path>|explicit" when a Host block names it, or
# "<path>|implicit" for the first built-in file that exists. Nothing when
# ssh has no key at all for that host. ssh also offers ssh-agent keys
# first unless IdentitiesOnly is set, which is why ipile's own default
# block sets it.
ident_host_default_key() {
  local host="$1" k
  if k="$(ident_ssh_key_explicit "$host")"; then
    printf '%s|explicit' "$k"
    return 0
  fi
  # The fallback is ssh's fixed list, in ssh's order, looked up in $HOME
  # directly rather than through ssh's spelling of the path.
  for k in $IDENT_SSH_BUILTIN_KEYS; do
    if [ -f "$HOME/.ssh/${k}" ]; then
      printf '%s|implicit' "$HOME/.ssh/${k}"
      return 0
    fi
  done
  return 1
}

# ident_known_hosts. github.com plus every host a profile is on, one per
# line. What the default checks and the key table look at: ssh's fallback
# applies to every host, but a host nobody here uses is noise.
ident_known_hosts() {
  {
    printf 'github.com\n'
    local full
    for full in $(ident_all_full_aliases); do
      ident_host "$full"
      printf '\n'
    done
  } | grep -v '^$' | awk '!seen[$0]++'
}

# ident_has_host_block <name>. True when some Host line lists exactly this
# name. A plain substring match would let 'Host github-workplace' satisfy
# a check for github-work.
ident_has_host_block() {
  [ -f "$SSH_CONFIG" ] || return 1
  awk -v want="$1" '
    tolower($1) == "host" { for (i = 2; i <= NF; i++) if ($i == want) found = 1 }
    END { exit found ? 0 : 1 }
  ' "$SSH_CONFIG"
}

# ident_host_names. Every concrete name on a Host line, wildcards and
# negations left out.
ident_host_names() {
  [ -f "$SSH_CONFIG" ] || return 0
  awk 'tolower($1) == "host" { for (i = 2; i <= NF; i++) if ($i !~ /[*?!]/) print $i }' \
    "$SSH_CONFIG" | sort -u
}

# ident_remove_host_block <name>. Deletes the Host block that names
# exactly this host, up to the next Host or Match line, with the blank
# line before it. A Host line listing other names too is left alone.
ident_remove_host_block() {
  local name="$1" content
  ident_has_host_block "$name" || return 1
  content="$(awk -v want="$name" '
    tolower($1) == "host" || tolower($1) == "match" {
      skip = (tolower($1) == "host" && NF == 2 && $2 == want)
      if (skip) { held = 0; next }
    }
    skip { next }
    { if (held) print ""; held = 0 }
    /^[[:space:]]*$/ { held = 1; next }
    { print }
  ' "$SSH_CONFIG")"
  printf '%s\n' "$content" | fs_write "$SSH_CONFIG" 600
}

# ident_profile_key <full-alias>. The private key a profile really uses:
# the IdentityFile its Host block names, falling back to the generated
# naming convention when there is no block yet.
ident_profile_key() {
  local full="$1" k
  if ident_has_host_block "$full" && k="$(ident_ssh_key_explicit "$full")" && [ -n "$k" ]; then
    printf '%s' "$k"
    return 0
  fi
  ident_key_path "$(ident_short_alias "$full")"
}

# ident_list_keys. Every private key in ~/.ssh with its .pub beside it,
# any name, any type, one path per line.
ident_list_keys() {
  local pub
  for pub in "$HOME"/.ssh/*.pub; do
    [ -f "$pub" ] || continue
    [ -f "${pub%.pub}" ] || continue
    printf '%s\n' "${pub%.pub}"
  done
}

# ident_key_users <key>. Every Host name whose explicit IdentityFile is
# this key, one per line.
ident_key_users() {
  local key="$1" h k
  for h in $(ident_host_names); do
    k="$(ident_ssh_key_explicit "$h" 2>/dev/null)" || continue
    [ "$k" = "$key" ] && printf '%s\n' "$h"
  done
}

# ident_key_profile <key>. The profile whose Host block uses this key, or
# nothing.
ident_key_profile() {
  local key="$1" full
  for full in $(ident_all_full_aliases); do
    ident_has_host_block "$full" || continue
    [ "$(ident_profile_key "$full")" = "$key" ] && {
      printf '%s' "$full"
      return 0
    }
  done
  return 1
}

# ident_key_info <key>. "type|fingerprint|comment" from ssh-keygen, so the
# caller never parses its output format itself.
ident_key_info() {
  local out bits fp rest type comment
  out="$(ssh-keygen -lf "${1}.pub" 2>/dev/null)" || return 1
  bits="${out%% *}"
  rest="${out#* }"
  fp="${rest%% *}"
  rest="${rest#* }"
  type="${rest##*(}"
  type="$(printf '%s' "${type%)}" | tr '[:upper:]' '[:lower:]')"
  comment="${rest% (*}"
  [ "$comment" = "$rest" ] && comment=""
  [ "$comment" = "no comment" ] && comment=""
  : "$bits"
  printf '%s|%s|%s' "$type" "$fp" "$comment"
}

# ident_key_in_agent <fingerprint>. True when ssh-agent holds that key.
ident_key_in_agent() {
  ssh-add -l 2>/dev/null | grep -qF "$1"
}

# === The key table
#
# ident_print_keys [--test]. Every key in ~/.ssh with what uses it, then
# which key each common host falls back to, then any Host block naming a
# key that is not on disk. Read only. --test also connects through each
# profile's alias and prints the account that answers, which is the only
# way to know a key is registered where you think it is.
ident_print_keys() {
  local test=0
  [ "${1:-}" = "--test" ] && test=1

  local key info type fp comment users profile agent n=0 host d full
  echo ""
  echo -e "  ${BOLD}SSH keys in ~/.ssh${NC}"
  echo ""

  while IFS= read -r key; do
    [ -n "$key" ] || continue
    n=$((n + 1))
    info="$(ident_key_info "$key" 2>/dev/null || printf '||')"
    type="$(printf '%s' "$info" | cut -d'|' -f1)"
    fp="$(printf '%s' "$info" | cut -d'|' -f2)"
    comment="$(printf '%s' "$info" | cut -d'|' -f3)"

    users="$(ident_key_users "$key" | tr '\n' ' ' | sed 's/ $//')"
    for host in $(ident_known_hosts); do
      d="$(ident_host_default_key "$host" 2>/dev/null)" || continue
      if [ "${d%|*}" = "$key" ] && [ "${d#*|}" = "implicit" ]; then
        users="${users:+${users} }${host} (implicit)"
      fi
    done
    profile="$(ident_key_profile "$key" 2>/dev/null || true)"
    agent="no"
    [ -n "$fp" ] && ident_key_in_agent "$fp" && agent="yes"

    if [ -n "$users" ]; then
      printf "  %b✓%b  %s  %b%s%b\n" "$THEME_GREEN" "$NC" "$(ident_tilde "$key")" "$DIM" "${type:-unknown}${comment:+, ${comment}}" "$NC"
    else
      printf "  %b·%b  %s  %b%s%b\n" "$DIM" "$NC" "$(ident_tilde "$key")" "$DIM" "${type:-unknown}${comment:+, ${comment}}" "$NC"
    fi
    printf "     %bused by:%b %s   %bprofile:%b %s   %bin agent:%b %s\n" \
      "$DIM" "$NC" "${users:-nothing}" "$DIM" "$NC" "${profile:-none}" "$DIM" "$NC" "$agent"
  done <<EOF
$(ident_list_keys)
EOF
  [ "$n" -gt 0 ] || ui_info "No keys yet. Add an account with: ipile git accounts"

  echo ""
  echo -e "  ${BOLD}Defaults${NC}  ${DIM}the key a plain git@<host> remote uses${NC}"
  echo ""
  for host in $(ident_known_hosts); do
    d="$(ident_host_default_key "$host" 2>/dev/null)" || {
      printf "     %-14s %bno key%b\n" "$host" "$DIM" "$NC"
      continue
    }
    profile="$(ident_key_profile "${d%|*}" 2>/dev/null || true)"
    printf "     %-14s %s  %b%s%s%b\n" "$host" "$(ident_tilde "${d%|*}")" "$DIM" "${d#*|}" "${profile:+, ${profile}}" "$NC"
  done

  local missing=""
  for host in $(ident_host_names); do
    key="$(ident_ssh_key_explicit "$host" 2>/dev/null)" || continue
    [ -f "$key" ] || missing="${missing}     Host ${host} -> $(ident_tilde "$key")
"
  done
  if [ -n "$missing" ]; then
    echo ""
    ui_warn "Host blocks pointing at a key that is not on disk:"
    printf '%s' "$missing"
  fi

  if [ "$test" -eq 1 ]; then
    echo ""
    echo -e "  ${BOLD}Who each alias logs in as${NC}"
    echo ""
    local result who seen=""
    for full in $(ident_all_full_aliases); do
      ident_has_host_block "$full" || continue
      result="$(ssh -F "$SSH_CONFIG" -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
        -o ConnectTimeout=10 -T "git@${full}" </dev/null 2>&1 || true)"
      who="$(printf '%s' "$result" | sed -n 's/^Hi \([^!]*\)!.*/\1/p; s/^Welcome to GitLab, @\([^!]*\)!.*/\1/p' | head -1)"
      if [ -n "$who" ]; then
        printf "     %-24s %s\n" "$full" "$who"
        case " $seen " in
          *" ${who} "*) ui_warn "More than one alias logs in as ${who}: two Host blocks share a key, or one key is on both accounts." ;;
        esac
        seen="${seen} ${who}"
      else
        printf "     %-24s %bcould not log in%b\n" "$full" "$YELLOW" "$NC"
      fi
      local gh_status
      gh_status="$(ident_gh_key_status "$full")"
      case "$gh_status" in
        ok) printf "     %-24s %b%s%b\n" "" "$DIM" "$(ident_gh_status_line "$gh_status" "$(ident_username "$full" 2>/dev/null)")" "$NC" ;;
        unchecked:*) printf "     %-24s %b%s%b\n" "" "$DIM" "$(ident_gh_status_line "$gh_status" "")" "$NC" ;;
        *) printf "     %-24s %b%s%b\n" "" "$YELLOW" "$(ident_gh_status_line "$gh_status" "$(ident_username "$full" 2>/dev/null)")" "$NC" ;;
      esac
    done
  else
    echo ""
    ui_info "Check which account each alias logs in as: ipile git keys --test"
  fi
  echo ""
}

# === Checking keys against GitHub
#
# ssh -T proves a key logs in somewhere. It cannot say whether the key is
# also a signing key, which is the usual reason commits show as
# unverified, or whether it landed on the wrong one of your accounts. The
# GitHub API can, through gh, using the login whose username matches the
# profile. gh keeps the tokens; one is handed to a single gh api call and
# never stored.

# ident_gh_users. Every account gh is signed in to on github.com.
ident_gh_users() {
  command -v gh >/dev/null 2>&1 || return 0
  gh auth status --hostname github.com 2>&1 \
    | sed -n 's/.*Logged in to github\.com account \([^ ]*\).*/\1/p'
}

# ident_gh_keys <user> <auth|signing>. That account's public keys, one
# "type base64" per line. Exit 2 when the token lacks the scope to read
# them, 1 when gh cannot ask as that user at all.
ident_gh_keys() {
  local user="$1" kind="$2" token endpoint out
  token="$(gh auth token --hostname github.com --user "$user" 2>/dev/null)" || return 1
  [ -n "$token" ] || return 1
  endpoint="user/keys"
  [ "$kind" = "signing" ] && endpoint="user/ssh_signing_keys"
  out="$(GH_TOKEN="$token" gh api --paginate "$endpoint" --jq '.[].key' 2>&1)" || {
    case "$out" in
      *"404"* | *"403"* | *"scope"* | *"Not Found"*) return 2 ;;
    esac
    return 1
  }
  printf '%s\n' "$out" | awk 'NF >= 2 { print $1 " " $2 }'
}

# ident_gh_key_status <full-alias>. One of:
#   ok                     on the profile's account, both kinds
#   missing-signing        authenticates, but commits will show unverified
#   missing-auth           signs, but cannot push
#   missing                on neither list
#   elsewhere:<user>       not on this account, but on another of yours
#   unchecked:<reason>     could not look, and why
ident_gh_key_status() {
  local full="$1" host username key pub auth signing other auth_rc=0 signing_rc=0
  host="$(ident_host "$full")"
  [ "$host" = "github.com" ] || {
    printf 'unchecked:only github.com is checked'
    return 0
  }
  command -v gh >/dev/null 2>&1 || {
    printf 'unchecked:gh is not installed'
    return 0
  }
  username="$(ident_username "$full" 2>/dev/null || true)"
  [ -n "$username" ] || {
    printf 'unchecked:no GitHub username recorded for %s' "$full"
    return 0
  }
  key="$(ident_profile_key "$full")"
  [ -f "${key}.pub" ] || {
    printf 'unchecked:no public key at %s.pub' "$(ident_tilde "$key")"
    return 0
  }
  pub="$(awk '{ print $1 " " $2; exit }' "${key}.pub")"

  auth="$(ident_gh_keys "$username" auth)" || auth_rc=$?
  if [ "$auth_rc" -eq 1 ]; then
    printf 'unchecked:gh is not signed in as %s (gh auth login)' "$username"
    return 0
  fi
  signing="$(ident_gh_keys "$username" signing)" || signing_rc=$?

  local has_auth=0 has_signing=0
  printf '%s\n' "$auth" | grep -qxF "$pub" && has_auth=1
  printf '%s\n' "$signing" | grep -qxF "$pub" && has_signing=1

  if [ "$has_auth" -eq 1 ] && [ "$signing_rc" -ne 0 ]; then
    printf 'unchecked:authenticates; to check signing run gh auth refresh -h github.com -s read:ssh_signing_key'
    return 0
  fi
  if [ "$has_auth" -eq 1 ] && [ "$has_signing" -eq 1 ]; then
    printf 'ok'
    return 0
  fi
  if [ "$has_auth" -eq 1 ]; then
    printf 'missing-signing'
    return 0
  fi
  if [ "$has_signing" -eq 1 ]; then
    printf 'missing-auth'
    return 0
  fi

  for other in $(ident_gh_users); do
    [ "$other" = "$username" ] && continue
    if ident_gh_keys "$other" auth 2>/dev/null | grep -qxF "$pub"; then
      printf 'elsewhere:%s' "$other"
      return 0
    fi
  done
  printf 'missing'
}

# ident_gh_add_key <full-alias> <auth|signing>. Adds the profile's public
# key to its GitHub account through gh, as that account's login.
ident_gh_add_key() {
  local full="$1" kind="$2" username key token type label
  username="$(ident_username "$full" 2>/dev/null || true)"
  key="$(ident_profile_key "$full")"
  [ -n "$username" ] && [ -f "${key}.pub" ] || {
    ui_err "${full} needs a username and a public key first. Run: ipile git accounts"
    return 1
  }
  token="$(gh auth token --hostname github.com --user "$username" 2>/dev/null)" || token=""
  if [ -z "$token" ]; then
    ui_err "gh is not signed in as ${username}. Run: gh auth login"
    return 1
  fi
  type="authentication"
  [ "$kind" = "signing" ] && type="signing"
  label="$(hostname 2>/dev/null || printf 'this machine') $(ident_short_alias "$full")"
  [ "$kind" = "signing" ] && label="${label} (signing)"

  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "gh ssh-key add $(ident_tilde "${key}.pub") --type ${type} (as ${username})"
    return 0
  fi
  if GH_TOKEN="$token" gh ssh-key add "${key}.pub" --title "$label" --type "$type" >/dev/null 2>&1; then
    ui_ok "Added $(ident_tilde "${key}.pub") to ${username} as an ${type} key"
    return 0
  fi
  ui_err "GitHub refused it. The token may lack the scope."
  ui_info "Run: gh auth refresh -h github.com -s admin:public_key,admin:ssh_signing_key"
  return 1
}

# ident_gh_status_line <status> <username>. The sentence for a status.
ident_gh_status_line() {
  case "$1" in
    ok) printf 'on %s as both an authentication and a signing key' "$2" ;;
    missing-signing) printf 'NOT a signing key on %s, so commits show as unverified' "$2" ;;
    missing-auth) printf 'a signing key on %s, but NOT an authentication key, so pushes fail' "$2" ;;
    missing) printf 'NOT on %s at all' "$2" ;;
    elsewhere:*) printf 'NOT on %s, but on your other account %s' "$2" "${1#elsewhere:}" ;;
    unchecked:*) printf 'not checked: %s' "${1#unchecked:}" ;;
  esac
}

# ident_tilde <path>. ~ for $HOME, for display and for config files, which
# then survive a home directory being renamed.
ident_tilde() {
  case "$1" in
    "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# ident_short_alias <full-alias>. Strips the host prefix back off.
ident_short_alias() {
  printf '%s' "${1#*-}"
}

# === Reading

ident_line() {
  local full="$1"
  [ -f "$IDENTITIES_FILE" ] || return 1
  grep "^${full}|" "$IDENTITIES_FILE" 2>/dev/null | head -1
}

ident_field() {
  local full="$1"
  local n="$2"
  local line
  line="$(ident_line "$full")" || return 1
  [ -n "$line" ] || return 1
  printf '%s' "$line" | cut -d'|' -f"$n"
}

ident_name() { ident_field "$1" 2; }
ident_email() { ident_field "$1" 3; }

ident_host() {
  local h
  h="$(ident_field "$1" 4)" || h=""
  [ -n "$h" ] && printf '%s' "$h" || printf 'github.com'
}

ident_username() { ident_field "$1" 5; }

# ident_all_full_aliases. Every profile named anywhere, deduplicated.
# The union matters: a profile that exists only as an orphan key or only
# as a Host block still needs to show up in the report.
ident_all_full_aliases() {
  {
    if [ -f "$IDENTITIES_FILE" ]; then
      cut -d'|' -f1 "$IDENTITIES_FILE" 2>/dev/null | grep -v '^$' || true
    fi

    local f alias
    for f in "$HOME"/.gitconfig-*; do
      [ -f "$f" ] || continue
      alias="${f##*/.gitconfig-}"
      # A bare gitconfig carries no host, so assume the historical default.
      printf 'github-%s\n' "$alias"
    done

    if [ -f "$SSH_CONFIG" ]; then
      grep -E '^[[:space:]]*Host[[:space:]]+' "$SSH_CONFIG" 2>/dev/null \
        | awk '{print $2}' \
        | grep -E '^(github|gitlab|bitbucket|[a-z0-9-]+)-.+' || true
    fi
  } | sort -u | grep -v '^$'
}

# === Reconciliation
#
# ident_probe <full-alias>. Prints a four-character presence map:
#   I = in ~/.gitidentities   C = has ~/.gitconfig-<alias>
#   S = has an ssh Host block K = has a keypair
# A missing source prints a dot in its slot.
ident_probe() {
  local full="$1"
  local short
  short="$(ident_short_alias "$full")"
  local out=""

  ident_line "$full" >/dev/null 2>&1 && out="${out}I" || out="${out}."
  [ -f "$HOME/.gitconfig-${short}" ] && out="${out}C" || out="${out}."
  ident_has_host_block "$full" && out="${out}S" || out="${out}."
  [ -f "$(ident_profile_key "$full").pub" ] && out="${out}K" || out="${out}."

  printf '%s' "$out"
}

ident_is_complete() {
  [ "$(ident_probe "$1")" = "ICSK" ]
}

# ident_explain_probe <probe>. Turns the map into the sentence a user can
# act on. Silent when the profile is complete.
ident_explain_probe() {
  local p="$1"
  local missing=""
  case "$p" in *.*) ;; *) return 0 ;; esac

  [ "${p:0:1}" = "." ] && missing="${missing}, not in ~/.gitidentities"
  [ "${p:1:1}" = "." ] && missing="${missing}, no ~/.gitconfig file"
  [ "${p:2:1}" = "." ] && missing="${missing}, no SSH config block"
  [ "${p:3:1}" = "." ] && missing="${missing}, no SSH key on disk"
  printf '%s' "${missing#, }"
}

# ident_scan. The table printed before anything is asked. Returns the
# number of profiles found via IDENT_SCAN_COUNT and how many are broken
# via IDENT_SCAN_BROKEN.
ident_scan() {
  IDENT_SCAN_COUNT=0
  IDENT_SCAN_BROKEN=0

  local full probe name email why
  local found=""

  for full in $(ident_all_full_aliases); do
    found="yes"
    IDENT_SCAN_COUNT=$((IDENT_SCAN_COUNT + 1))
    probe="$(ident_probe "$full")"
    name="$(ident_name "$full" 2>/dev/null || true)"
    email="$(ident_email "$full" 2>/dev/null || true)"

    if [ -z "$name" ] && [ -f "$HOME/.gitconfig-$(ident_short_alias "$full")" ]; then
      name="$(git config -f "$HOME/.gitconfig-$(ident_short_alias "$full")" user.name 2>/dev/null || true)"
      email="$(git config -f "$HOME/.gitconfig-$(ident_short_alias "$full")" user.email 2>/dev/null || true)"
    fi

    if [ "$probe" = "ICSK" ]; then
      printf "  %b✓%b  %-22s %s %b<%s>%b\n" \
        "$THEME_GREEN" "$NC" "$full" "${name:-unknown}" "$DIM" "${email:-unknown}" "$NC"
    else
      IDENT_SCAN_BROKEN=$((IDENT_SCAN_BROKEN + 1))
      why="$(ident_explain_probe "$probe")"
      printf "  %b!%b  %-22s %s %b<%s>%b\n" \
        "$YELLOW" "$NC" "$full" "${name:-unknown}" "$DIM" "${email:-unknown}" "$NC"
      printf "     %b%s%b\n" "$DIM" "$why" "$NC"
    fi
  done

  [ -n "$found" ] || return 1
  return 0
}

# === Writing a profile

# ident_write_ssh_block <full-alias> <host> <key-path>
ident_write_ssh_block() {
  local full="$1"
  local host="$2"
  local key="$3"

  if ident_has_host_block "$full"; then
    ui_info "SSH config already has a block for ${full}. Left alone."
    return 0
  fi

  # IdentitiesOnly, because with several keys loaded ssh-agent offers them
  # in its own order, and the host accepts whichever one it recognises
  # first. That is how a push lands on the wrong account with no error.
  # Rewritten whole rather than through fs_append_once: its substring
  # marker would refuse 'Host github-work' when 'Host github-workplace'
  # exists, and the exact check above has already ruled out a duplicate.
  # Read in full before writing: piping the file into a write of itself
  # races the truncate and can empty it.
  local existing=""
  [ -f "$SSH_CONFIG" ] && existing="$(cat "$SSH_CONFIG")"
  {
    [ -n "$existing" ] && printf '%s\n' "$existing"
    printf '\nHost %s\n  HostName %s\n  User git\n  IdentityFile %s\n  IdentitiesOnly yes\n' \
      "$full" "$host" "$(ident_tilde "$key")"
  } | fs_write "$SSH_CONFIG" 600
  ui_ok "SSH config block added: Host ${full}"
}

# === The default account
#
# Two halves, and the old code only did the first. The global git name,
# email and signing key decide who a commit says it is from. The key ssh
# uses for a plain git@github.com remote decides which account receives
# the push. Changing one without the other commits as one account and
# pushes as another.
#
# The ssh half is a block ipile owns, fenced by markers so it can be found
# and replaced. It goes at the top of ~/.ssh/config: ssh collects every
# IdentityFile from every matching block in file order, so the first one
# is tried first, and IdentitiesOnly stops agent keys jumping the queue.

ident_default_marker_begin() { printf '# >>> ipile default %s >>>' "$1"; }
ident_default_marker_end() { printf '# <<< ipile default %s <<<' "$1"; }

# ident_has_user_host_block <host>. True when a Host block for the bare
# host exists outside ipile's markers, which ipile never edits.
ident_has_user_host_block() {
  local host="$1"
  [ -f "$SSH_CONFIG" ] || return 1
  awk -v want="$host" -v b="$(ident_default_marker_begin "$host")" -v e="$(ident_default_marker_end "$host")" '
    $0 == b { inside = 1; next }
    $0 == e { inside = 0; next }
    !inside && tolower($1) == "host" { for (i = 2; i <= NF; i++) if ($i == want) found = 1 }
    END { exit found ? 0 : 1 }
  ' "$SSH_CONFIG"
}

# ident_write_default_block <host> <key>. Replaces ipile's block for that
# host, or adds it, at the top of ~/.ssh/config.
ident_write_default_block() {
  local host="$1" key="$2" begin end rest
  begin="$(ident_default_marker_begin "$host")"
  end="$(ident_default_marker_end "$host")"

  rest=""
  if [ -f "$SSH_CONFIG" ]; then
    rest="$(awk -v b="$begin" -v e="$end" '
      $0 == b { skip = 1; next }
      $0 == e { skip = 0; next }
      skip { next }
      !started && /^[[:space:]]*$/ { next }
      { started = 1; print }
    ' "$SSH_CONFIG")"
  fi

  {
    printf '%s\n' "$begin"
    printf '# Managed by ipile: the key a plain git@%s remote uses.\n' "$host"
    printf '# Change it with: ipile git default\n'
    printf 'Host %s\n  HostName %s\n  User git\n  IdentityFile %s\n  IdentitiesOnly yes\n' \
      "$host" "$host" "$(ident_tilde "$key")"
    printf '%s\n' "$end"
    [ -n "$rest" ] && printf '\n%s\n' "$rest"
  } | fs_write "$SSH_CONFIG" 600
}

# ident_set_default <full-alias>. Makes one profile the default for both
# halves: who commits say they are from, and which key plain remotes use.
# ident_apply_identity <full-alias> [verb]. Both halves for one profile:
# the global identity commits are labelled with, and the key a plain
# git@<host> remote pushes with. Records nothing about it being the
# default; ident_set_default and ident_use decide that.
ident_apply_identity() {
  local full="$1" verb="${2:-default to}" short name email host key pub
  short="$(ident_short_alias "$full")"
  name="$(ident_name "$full" 2>/dev/null || true)"
  email="$(ident_email "$full" 2>/dev/null || true)"
  if [ -z "$name" ] && [ -f "$HOME/.gitconfig-${short}" ]; then
    name="$(git config -f "$HOME/.gitconfig-${short}" user.name 2>/dev/null || true)"
    email="$(git config -f "$HOME/.gitconfig-${short}" user.email 2>/dev/null || true)"
  fi
  if [ -z "$name" ] || [ -z "$email" ]; then
    ui_err "${full} has no name or email. Repair it first with: ipile git accounts"
    return 1
  fi

  host="$(ident_host "$full")"
  key="$(ident_profile_key "$full")"
  pub="${key}.pub"

  run git config --global user.name "$name"
  run git config --global user.email "$email"
  if [ -f "$pub" ]; then
    run git config --global gpg.format ssh
    run git config --global user.signingkey "$pub"
    run git config --global commit.gpgsign true
    run git config --global tag.gpgsign true
    ident_register_signer "$email" "$pub"
  fi
  ui_ok "Commits ${verb}: ${name} <${email}>"

  if [ ! -f "$key" ]; then
    ui_warn "${full} has no key on disk, so git@${host} was left as it is."
    return 0
  fi

  if ident_has_user_host_block "$host"; then
    ui_warn "~/.ssh/config already has your own 'Host ${host}' block. ipile leaves it alone."
    ui_info "ipile's block goes above it, so its key is tried first."
  fi
  ident_write_default_block "$host" "$key"
  ui_ok "Plain git@${host} remotes now push with $(ident_tilde "$key")  (${full})"
}

# ident_set_default <full-alias>. Makes one profile the default for both
# halves, and records it, so a later sync keeps it.
ident_set_default() {
  local full="$1" short
  short="$(ident_short_alias "$full")"
  ident_apply_identity "$full" "default to" || return 1

  if command -v profiles_exists >/dev/null 2>&1 && profiles_exists \
    && profiles_has "$short" && [ "$(profiles_default_get || true)" != "$short" ]; then
    profiles_default_set "$short"
  fi
  # Choosing a default ends any temporary `ipile git use`.
  state_set git_use_active "" 2>/dev/null || true
}

# === Switching for now, without changing the default
#
# `ipile git use work` is "I am doing work for the next hour": both halves
# switch, but the recorded default does not, and `ipile git use --back`
# returns to it. The profile in use is kept in state, which is also what
# stops a sync from switching it straight back.

# ident_current_profile. The profile whose email is the global one now.
ident_current_profile() {
  local email full
  email="$(git config --global user.email 2>/dev/null || true)"
  [ -n "$email" ] || return 1
  for full in $(ident_all_full_aliases); do
    [ "$(ident_email "$full" 2>/dev/null || true)" = "$email" ] && {
      printf '%s' "$full"
      return 0
    }
  done
  return 1
}

# ident_default_full. The recorded default profile, as its full alias.
ident_default_full() {
  local def
  if command -v profiles_exists >/dev/null 2>&1 && profiles_exists; then
    def="$(profiles_default_get || true)"
    [ -n "$def" ] && profiles_has "$def" && {
      profiles_full "$def"
      return 0
    }
  fi
  def="$(state_get git_use_previous 2>/dev/null || true)"
  [ -n "$def" ] && {
    printf '%s' "$def"
    return 0
  }
  return 1
}

# ident_use <full-alias>. Switches both halves to a profile for now.
ident_use() {
  local full="$1" current
  current="$(ident_current_profile || true)"
  # The first switch remembers where it started, for --back on a machine
  # with no recorded default.
  if [ -z "$(state_get git_use_active 2>/dev/null || true)" ] && [ -n "$current" ]; then
    state_set git_use_previous "$current"
  fi
  ident_apply_identity "$full" "now use" || return 1
  if [ "$full" = "$(ident_default_full || true)" ]; then
    state_set git_use_active ""
  else
    state_set git_use_active "$full"
    ui_info "Your default is unchanged. Go back with: ipile git use --back"
  fi
}

# ident_use_back. Returns both halves to the default.
ident_use_back() {
  local def
  def="$(ident_default_full)" || {
    ui_err "No default recorded to go back to. Choose one with: ipile git default"
    return 1
  }
  ident_apply_identity "$def" "are back to" || return 1
  state_set git_use_active ""
}

# ident_pick_use. Menu over every profile, marking the one in use and the
# default.
ident_pick_use() {
  local full name email label current def choice
  current="$(ident_current_profile || true)"
  def="$(ident_default_full || true)"
  local use_labels=()
  local use_aliases=()
  for full in $(ident_all_full_aliases); do
    name="$(ident_name "$full" 2>/dev/null || true)"
    email="$(ident_email "$full" 2>/dev/null || true)"
    [ -n "$name" ] || continue
    label="${name} <${email}>  (${full})"
    [ "$full" = "$current" ] && label="${label}  in use"
    [ "$full" = "$def" ] && label="${label}  default"
    use_labels+=("$label")
    use_aliases+=("$full")
  done
  if [ "${#use_aliases[@]}" -eq 0 ]; then
    ui_warn "No profiles to switch between. Add one with: ipile git accounts"
    return 1
  fi
  echo ""
  echo -e "  ${BOLD}Use which account for now?${NC}"
  echo -e "  ${DIM}Your default stays as it is. Go back with: ipile git use --back${NC}"
  echo ""
  ui_menu choice "${use_labels[@]}" || return 1
  ident_use "${use_aliases[$((choice - 1))]}"
}

# ident_default_profile <host>. The profile whose key plain git@<host>
# uses, or nothing when that key belongs to no profile.
ident_default_profile() {
  local d
  d="$(ident_host_default_key "$1")" || return 1
  ident_key_profile "${d%|*}"
}

# ident_pick_default. Menu over every complete enough profile, then
# ident_set_default on the choice. Shared by git-accounts and
# 'ipile git default'.
ident_pick_default() {
  local full name email labels="" count=0 choice current

  current="$(git config --global user.email 2>/dev/null || true)"
  local menu_labels=()
  local menu_aliases=()
  for full in $(ident_all_full_aliases); do
    name="$(ident_name "$full" 2>/dev/null || true)"
    email="$(ident_email "$full" 2>/dev/null || true)"
    [ -n "$name" ] || continue
    count=$((count + 1))
    labels="${name} <${email}>  (${full})"
    [ "$email" = "$current" ] && labels="${labels}  current"
    menu_labels+=("$labels")
    menu_aliases+=("$full")
  done

  if [ "$count" -eq 0 ]; then
    ui_warn "No profiles to choose from. Add one with: ipile git accounts"
    return 1
  fi

  echo ""
  ui_rule
  echo -e "  ${BOLD}Which account is the default?${NC}"
  echo -e "  ${DIM}Used for commits in repositories with no identity of their own,${NC}"
  echo -e "  ${DIM}and for pushes to plain git@github.com remotes.${NC}"
  ui_rule
  echo ""

  ui_menu choice "${menu_labels[@]}" || return 1
  ident_set_default "${menu_aliases[$((choice - 1))]}"
}

# ident_write_gitconfig <short-alias> <name> <email> <pub-key>
ident_write_gitconfig() {
  local short="$1"
  local name="$2"
  local email="$3"
  local pub="$4"

  {
    printf '[user]\n  name = %s\n  email = %s\n' "$name" "$email"
    if [ -f "$pub" ] || [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
      printf '  signingkey = %s\n[gpg]\n  format = ssh\n[commit]\n  gpgsign = true\n[tag]\n  gpgsign = true\n' "$pub"
    fi
  } | fs_write "$HOME/.gitconfig-${short}" 644

  ui_ok "Profile config written: ~/.gitconfig-${short}"
}

# ident_write_map_line <full-alias> <name> <email> <host> <username>
ident_write_map_line() {
  local full="$1"
  printf '%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "$5" \
    | fs_append_once "$IDENTITIES_FILE" "${full}|" \
    && ui_ok "Identity map updated." || true
}

# === allowed_signers
#
# Signing and verifying are separate settings. Without this file git signs
# correctly and then reports "No signature" on verify, which reads as a
# signing failure and sends people chasing a problem they do not have.
# The old git-multiple-accounts.sh never wrote it, so a multi-account
# machine always had this bug. Every path that enables signing calls this.
ident_register_signer() {
  local email="$1"
  local pub="$2"
  local file="$HOME/.ssh/allowed_signers"

  [ -f "$pub" ] || return 0

  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "register ${email} in ~/.ssh/allowed_signers"
    return 0
  fi

  touch "$file"
  chmod 600 "$file"
  local line
  line="$(printf '%s %s' "$email" "$(cat "$pub")")"
  if ! grep -qxF "$line" "$file" 2>/dev/null; then
    fs_backup "$file"
    printf '%s\n' "$line" >>"$file"
  fi
  run git config --global gpg.ssh.allowedSignersFile "$file"
}

# === Key generation

# ident_ensure_key <key-path> <email> <label>
# Never clobbers silently. An existing key is reused unless the user says
# otherwise, and the prompt defaults to reusing it.
ident_ensure_key() {
  local key="$1"
  local email="$2"
  local label="$3"
  local pub="${key}.pub"

  if [ -f "$pub" ]; then
    ui_warn "A key already exists at ${key}"
    if ui_confirm "Regenerate it? This destroys the existing key and any access it has." "n"; then
      fs_backup "$key"
      fs_backup "$pub"
      run ssh-keygen -t ed25519 -C "$email" -f "$key" -N "" -q
      ui_ok "New key generated for ${label}."
    else
      ui_info "Reusing the existing key at ${key}"
    fi
    return 0
  fi

  local passphrase=""
  # An empty passphrase is the convenient default and was the only option
  # before. Offering the choice is what makes the tool usable by anyone
  # whose policy forbids unencrypted private keys.
  if ui_confirm "Protect this key with a passphrase?" "n"; then
    ui_info "ssh-keygen will prompt for it twice."
    run ssh-keygen -t ed25519 -C "$email" -f "$key" -q
  else
    run ssh-keygen -t ed25519 -C "$email" -f "$key" -N "$passphrase" -q
  fi
  ui_ok "Key generated at ${key}"
}

ident_add_to_agent() {
  local key="$1"
  if ! ssh-add -l >/dev/null 2>&1; then
    eval "$(ssh-agent -s)" >/dev/null 2>&1 || true
  fi
  run ssh-add "$key" >/dev/null 2>&1 || ui_warn "Could not add the key to ssh-agent. Not fatal."

  if os_is_wsl; then
    ui_warn "On WSL the ssh-agent does not survive a terminal restart."
    ui_info "Add 'eval \$(ssh-agent -s) && ssh-add ${key}' to your shell rc if pushes stop working."
  fi
}

# === Registering the key with the host

ident_print_key() {
  local pub="$1"
  echo ""
  ui_rule
  echo -e "${CYAN}"
  cat "$pub" 2>/dev/null || ui_dry "print ${pub}"
  echo -e "${NC}"
  ui_rule
  echo ""
}

ident_keys_url() {
  case "$1" in
    github.com) printf 'https://github.com/settings/keys' ;;
    gitlab.com) printf 'https://gitlab.com/-/user_settings/ssh_keys' ;;
    bitbucket.org) printf 'https://bitbucket.org/account/settings/ssh-keys/' ;;
    *) printf 'https://%s (your account SSH key settings)' "$1" ;;
  esac
}

# ident_gh_upload <pub> <label>. Uses the gh CLI when it is authenticated,
# which turns a six step copy and paste into one call. Returns non-zero
# whenever the manual path is still needed, so the caller always has a
# fallback.
ident_gh_upload() {
  local pub="$1"
  local label="$2"

  command -v gh >/dev/null 2>&1 || return 1
  gh auth status >/dev/null 2>&1 || return 1

  ui_info "The gh CLI is authenticated. It can register this key for you."
  ui_confirm "Upload the key with gh instead of pasting it by hand?" "y" || return 1

  local ok=0
  run gh ssh-key add "$pub" --title "$label" --type authentication || ok=1
  run gh ssh-key add "$pub" --title "${label} (signing)" --type signing || ok=1

  if [ "$ok" -eq 0 ]; then
    ui_ok "Key registered as both an authentication key and a signing key."
    return 0
  fi

  ui_warn "gh could not add the key. Falling back to the manual steps."
  return 1
}

# ident_manual_register <pub> <host> <username> <label>
# Both registrations are spelled out. A key added only as an
# authentication key authenticates fine and then fails to sign, which is
# the single most common way this setup ends up half working.
ident_manual_register() {
  local pub="$1"
  local host="$2"
  local username="$3"
  local label="$4"

  ident_print_key "$pub"

  echo -e "  ${BOLD}Add this key to ${host}${username:+ as ${username}}, twice:${NC}"
  echo ""
  echo -e "    ${YELLOW}1.${NC}  Open  ${BOLD}$(ident_keys_url "$host")${NC}"
  echo -e "    ${YELLOW}2.${NC}  Add it once with type ${BOLD}Authentication Key${NC}, title ${DIM}${label}${NC}"
  echo -e "    ${YELLOW}3.${NC}  Add the same key again with type ${BOLD}Signing Key${NC}, title ${DIM}${label} (signing)${NC}"
  echo ""
  echo -e "  ${DIM}Authentication lets you push. Signing is what makes commits show as verified."
  echo -e "  Adding only the first is the usual reason signing silently fails.${NC}"
  echo ""

  ui_type_word "done" "Type 'done' when both are added:"
}

# === Connection test with retry
#
# The old script warned once and moved on, leaving a half configured
# profile with no signal that anything was left to do. This loops until it
# passes or the user explicitly gives up.
#
# ident_test_connection <full-alias> <pub> <host> <username> <label>
# Returns 0 if verified, 1 if the user chose to move on unverified.
ident_test_connection() {
  local full="$1"
  local pub="$2"
  local host="$3"
  local username="$4"
  local label="$5"

  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "ssh -T git@${full}"
    return 0
  fi

  local result choice
  while true; do
    ui_info "Testing the SSH connection for ${full}..."
    result="$(ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -T "git@${full}" 2>&1 || true)"
    echo -e "  ${DIM}${result}${NC}"

    if printf '%s' "$result" | grep -qE "successfully authenticated|Welcome to GitLab|logged in as"; then
      ui_ok "Connection verified for ${full}."
      return 0
    fi

    if [ "${IPILE_ASSUME_YES:-0}" = "1" ]; then
      ui_warn "Could not verify ${full}. Continuing because this is a non-interactive run."
      return 1
    fi

    echo ""
    ui_warn "Could not verify ${full}."
    echo ""
    ui_menu choice \
      "I have added the key now, test again" \
      "Show me the public key again" \
      "Show me the registration steps again" \
      "Regenerate the keypair and start this profile over" \
      "Continue without verifying, I will fix it later" || return 1

    case "$choice" in
      1) echo "" ;;
      2) ident_print_key "$pub" ;;
      3) ident_manual_register "$pub" "$host" "$username" "$label" ;;
      4)
        local key="${pub%.pub}"
        fs_backup "$key"
        fs_backup "$pub"
        run ssh-keygen -t ed25519 -C "$username" -f "$key" -N "" -q
        ui_ok "New key generated."
        ident_add_to_agent "$key"
        ident_manual_register "$pub" "$host" "$username" "$label"
        ;;
      5)
        ui_warn "Moving on. Test it yourself later with: ssh -T git@${full}"
        return 1
        ;;
    esac
  done
}
