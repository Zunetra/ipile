#!/usr/bin/env bash
# Your config repo: dotfiles kept in git, placed into $HOME by ipile.
# Sourced, never executed. Kept bash 3.2 safe.
#
#   ~/.config/ipile/profiles
#   [config]
#       repo = https://github.com/you/config-files.git
#       folder = Config            the only folder fetched and placed
#       path = ~/Projects/config-files
#       mode = link                or copy
#
# The folder mirrors $HOME: Config/.config/nvim lands at ~/.config/nvim.
# Linking is the default, so editing ~/.config/nvim edits the repo copy,
# ready to commit and push.
#
# Two files are never linked, because ipile writes into them: git's global
# config (identity, signing, includeIf rules) and ~/.ssh/config (the
# default block). Linked, ipile's writes would land in your public repo.
# They get an include that reads the repo's copy instead.
#
# Every path placed is recorded in ~/.config/ipile/linked, which is what
# `ipile config status` checks and what uninstall turns back into files.

CF_LINKED_FILE="${PROFILES_DIR:-$HOME/.config/ipile}/linked"
CF_BLOCK="config-files"

cf_get() {
  [ -f "$PROFILES_FILE" ] || return 1
  git config -f "$PROFILES_FILE" --get "config.${1}" 2>/dev/null
}

cf_set() {
  profiles_init
  fs_backup "$PROFILES_FILE"
  run git config -f "$PROFILES_FILE" "config.${1}" "$2"
}

cf_expand() {
  case "$1" in
    '~') printf '%s' "$HOME" ;;
    '~/'*) printf '%s/%s' "$HOME" "${1#\~/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

cf_configured() { [ -n "$(cf_get repo || true)" ]; }
cf_root() { cf_expand "$(cf_get path || printf '%s' "$HOME/config-files")"; }
cf_folder() { cf_get folder || printf 'Config'; }
cf_src() { printf '%s/%s' "$(cf_root)" "$(cf_folder)"; }
cf_mode() { cf_get mode || printf 'link'; }

# cf_special <relative-path>. Files ipile includes rather than places.
cf_special() {
  case "$1" in
    .config/git/config) printf 'git' ;;
    .ssh/config) printf 'ssh' ;;
    *) return 1 ;;
  esac
}

# cf_holds_special <relative-dir>. True when a never-linked file sits
# somewhere below this folder. Such a folder is always walked into: linked
# whole, ~/.config/git would make git's own config a link into the repo,
# which is the leak the include exists to prevent.
cf_holds_special() {
  case "$1" in
    .config | .config/git | .ssh) return 0 ;;
  esac
  return 1
}

# === Fetching

# cf_clone. Uses the clone at the configured path when there is one, or
# fetches only the configured folder: a partial clone downloads file
# contents for that folder alone, so the rest of the repo never arrives.
cf_clone() {
  local repo root folder
  repo="$(cf_get repo)"
  root="$(cf_root)"
  folder="$(cf_folder)"

  if [ -d "${root}/.git" ]; then
    ui_ok "Using your clone at $(ident_tilde "$root")"
    [ -d "${root}/${folder}" ] || {
      ui_err "$(ident_tilde "$root") has no ${folder}/ folder."
      return 1
    }
    return 0
  fi
  if [ -e "$root" ]; then
    ui_err "$(ident_tilde "$root") exists and is not a git clone. Choose another path."
    return 1
  fi

  ui_info "Fetching only ${folder}/ from ${repo}"
  fs_mkdir "$(dirname "$root")" 755
  run git clone --quiet --filter=blob:none --no-checkout --sparse "$repo" "$root" || {
    ui_err "Could not clone ${repo}."
    return 1
  }
  run git -C "$root" sparse-checkout set "$folder" || return 1
  run git -C "$root" checkout --quiet || return 1
  ui_ok "Fetched ${folder}/ into $(ident_tilde "$root")"
}

# === Planning
#
# cf_plan prints one line per action, "<kind>|<relative-path>":
#   link      place it (nothing there, or a file ipile will back up)
#   ok        already a link to the repo copy
#   include   git or ssh config, read through an include
#   conflict  a folder in the repo where a file sits at home, or the
#             other way round; left alone
# A folder in the repo is placed whole when nothing is at home, and
# walked into when a real folder already exists there, so nothing in that
# folder that is not in the repo is ever replaced.

cf_plan() {
  cf_plan_dir "$(cf_src)" ""
}

cf_plan_dir() {
  local src="$1" rel="$2" entry name r dst
  for entry in "$src"/* "$src"/.[!.]* "$src"/..?*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    name="${entry##*/}"
    [ "$name" = ".git" ] && continue
    r="${rel:+${rel}/}${name}"
    dst="${HOME}/${r}"

    if cf_special "$r" >/dev/null; then
      printf 'include|%s\n' "$r"
    elif [ -L "$dst" ] && [ "$(readlink "$dst")" = "$entry" ]; then
      printf 'ok|%s\n' "$r"
    elif [ -d "$entry" ] && cf_holds_special "$r"; then
      cf_plan_dir "$entry" "$r"
    elif [ -d "$entry" ] && [ -d "$dst" ] && [ ! -L "$dst" ]; then
      cf_plan_dir "$entry" "$r"
    elif [ -d "$entry" ] && [ -e "$dst" ] && [ ! -d "$dst" ]; then
      printf 'conflict|%s\n' "$r"
    elif [ ! -d "$entry" ] && [ -d "$dst" ] && [ ! -L "$dst" ]; then
      printf 'conflict|%s\n' "$r"
    else
      printf 'link|%s\n' "$r"
    fi
  done
}

# === Placing

# cf_backup_any <path>. fs_backup for a file, and a full copy for a
# folder, into this run's backup directory.
cf_backup_any() {
  local target="$1" dir flat
  [ -e "$target" ] || [ -L "$target" ] || return 0
  if [ ! -d "$target" ] || [ -L "$target" ]; then
    fs_backup "$target"
    return 0
  fi
  dir="$(fs_backup_dir)"
  flat="$(printf '%s' "${target#"$HOME"/}" | tr '/' '_')"
  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "backup ${target}/ -> ${dir}/${flat}/"
    return 0
  fi
  mkdir -p "$dir"
  cp -a "$target" "${dir}/${flat}"
  printf '%s/\n' "$target" >>"${dir}/MANIFEST"
}

# cf_record <relative-path>. Remembers a placed path, once.
cf_record() {
  [ "${IPILE_DRY_RUN:-0}" = "1" ] && return 0
  mkdir -p "$(dirname "$CF_LINKED_FILE")"
  touch "$CF_LINKED_FILE"
  grep -qxF "$1" "$CF_LINKED_FILE" || printf '%s\n' "$1" >>"$CF_LINKED_FILE"
}

# cf_place <relative-path>. Backs up whatever is at home, then links or
# copies the repo's copy into place.
cf_place() {
  local r="$1" src dst
  src="$(cf_src)/${r}"
  dst="${HOME}/${r}"
  # A backup must exist before anything is removed. If it fails, stop.
  cf_backup_any "$dst" || {
    ui_err "Could not back up $(ident_tilde "$dst"). Left it alone."
    return 1
  }
  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "$(cf_mode) $(ident_tilde "$dst") -> $(ident_tilde "$src")"
    return 0
  fi
  mkdir -p "$(dirname "$dst")"
  rm -rf -- "$dst"
  if [ "$(cf_mode)" = "copy" ]; then
    cp -a "$src" "$dst"
  else
    ln -s "$src" "$dst"
  fi
  cf_record "$r"
}

# cf_include_git. The global git config reads the repo's copy through an
# [include], so ipile's own writes stay out of the repo.
cf_include_git() {
  local src gc
  src="$(cf_src)/.config/git/config"
  gc="$(ident_global_gitconfig)"
  if [ -L "$gc" ]; then
    ui_warn "$(ident_tilde "$gc") is a link. ipile will not write through it."
    ui_info "Replace it with a real file, then run: ipile config apply"
    return 1
  fi
  printf '[include]\n\tpath = %s\n' "$(ident_tilde "$src")" \
    | fs_replace_block "$gc" "$CF_BLOCK" >/dev/null \
    && ui_ok "$(ident_tilde "$gc") now includes your repo's git config"
  # The includeIf rules have to stay last, below any [user] or include.
  command -v profiles_includes_last >/dev/null 2>&1 && profiles_includes_last >/dev/null 2>&1
  return 0
}

# cf_include_ssh. ~/.ssh/config reads the repo's copy through Include,
# placed at the very top: anywhere below a Host line, Include only
# applies inside that Host.
cf_include_ssh() {
  local src begin end line rest
  src="$(cf_src)/.ssh/config"
  begin="$(fs_block_begin "$CF_BLOCK")"
  end="$(fs_block_end "$CF_BLOCK")"
  line="Include $(ident_tilde "$src")"
  [ -f "$SSH_CONFIG" ] && grep -qxF "$line" "$SSH_CONFIG" && return 0

  rest=""
  if [ -f "$SSH_CONFIG" ]; then
    rest="$(awk -v b="$begin" -v e="$end" '
      $0 == b { skip = 1; next }
      $0 == e { skip = 0; next }
      !skip { print }
    ' "$SSH_CONFIG")"
  fi
  {
    printf '%s\n%s\n%s\n' "$begin" "$line" "$end"
    [ -n "$rest" ] && printf '\n%s\n' "$rest"
  } | fs_write "$SSH_CONFIG" 600
  ui_ok "~/.ssh/config now includes your repo's ssh config"
}

# cf_apply. Shows the plan, asks once, places everything.
cf_apply() {
  local plan kind r n_link=0 n_replace=0 n_ok=0
  [ -d "$(cf_src)" ] || {
    ui_err "$(ident_tilde "$(cf_src)") does not exist. Run: ipile config-files"
    return 1
  }
  plan="$(cf_plan)"

  echo ""
  echo -e "  ${BOLD}From $(ident_tilde "$(cf_src)")${NC}"
  echo ""
  while IFS='|' read -r kind r; do
    [ -n "$kind" ] || continue
    case "$kind" in
      ok) n_ok=$((n_ok + 1)) ;;
      link)
        n_link=$((n_link + 1))
        if [ -e "${HOME}/${r}" ] || [ -L "${HOME}/${r}" ]; then
          n_replace=$((n_replace + 1))
          printf "  %b~%b  %s  %b(existing one backed up first)%b\n" "$YELLOW" "$NC" "~/${r}" "$DIM" "$NC"
        else
          printf "  %b+%b  %s\n" "$THEME_GREEN" "$NC" "~/${r}"
        fi
        ;;
      include) printf "  %b<%b  %s  %b(read through an include, never linked)%b\n" "$CYAN" "$NC" "~/${r}" "$DIM" "$NC" ;;
      conflict) printf "  %b!%b  %s  %b(a file where the repo has a folder, or the reverse: left alone)%b\n" "$RED" "$NC" "~/${r}" "$DIM" "$NC" ;;
    esac
  done <<EOF
$plan
EOF
  echo ""
  ui_info "${n_link} to $(cf_mode), ${n_replace} of them replacing what is there now, ${n_ok} already in place."

  if [ "$n_link" -gt 0 ]; then
    ui_confirm "Place them?" "y" || {
      ui_skip "Nothing was placed."
      return 0
    }
  fi

  while IFS='|' read -r kind r; do
    case "$kind" in
      link) cf_place "$r" || return 1 ;;
      ok) cf_record "$r" ;;
      include)
        case "$(cf_special "$r")" in
          git) cf_include_git ;;
          ssh) cf_include_ssh ;;
        esac
        ;;
    esac
  done <<EOF
$plan
EOF
  [ "$n_link" -gt 0 ] && ui_ok "Placed ${n_link} from your config repo"
  return 0
}

# === Status

# cf_status. Read only: what is in place, what drifted, and what in the
# repo is not committed or pushed yet.
cf_status() {
  local r dst src n_ok=0 n_bad=0 branch ahead dirty
  echo ""
  echo -e "  ${BOLD}Config repo${NC}  ${DIM}$(ident_tilde "$(cf_root)")${NC}"
  echo ""
  if [ -f "$CF_LINKED_FILE" ]; then
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      dst="${HOME}/${r}"
      src="$(cf_src)/${r}"
      if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
        n_ok=$((n_ok + 1))
      elif [ "$(cf_mode)" = "copy" ] && [ -e "$dst" ]; then
        n_ok=$((n_ok + 1))
      elif [ -e "$dst" ]; then
        n_bad=$((n_bad + 1))
        printf "  %b!%b  ~/%s  %bis no longer the repo's copy%b\n" "$YELLOW" "$NC" "$r" "$DIM" "$NC"
      else
        n_bad=$((n_bad + 1))
        printf "  %b!%b  ~/%s  %bis missing%b\n" "$YELLOW" "$NC" "$r" "$DIM" "$NC"
      fi
    done <"$CF_LINKED_FILE"
  fi
  printf "  %b✓%b  %s in place\n" "$THEME_GREEN" "$NC" "$n_ok"
  [ "$n_bad" -gt 0 ] && ui_info "Put them back with: ipile config apply"

  if [ -d "$(cf_root)/.git" ]; then
    branch="$(git -C "$(cf_root)" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    dirty="$(git -C "$(cf_root)" status --porcelain 2>/dev/null | grep -c . || true)"
    ahead="$(git -C "$(cf_root)" rev-list --count '@{upstream}..HEAD' 2>/dev/null || printf '0')"
    echo ""
    printf "     branch %s, %s file(s) changed, %s commit(s) not pushed\n" "${branch:-?}" "$dirty" "$ahead"
    [ "$dirty" -gt 0 ] && ui_info "Commit them in $(ident_tilde "$(cf_root)") so your other machines get them."
  fi
  echo ""
  return 0
}

# cf_pull. Brings the repo up to date, then places anything new.
cf_pull() {
  [ -d "$(cf_root)/.git" ] || {
    ui_err "No clone at $(ident_tilde "$(cf_root)"). Run: ipile config-files"
    return 1
  }
  run git -C "$(cf_root)" pull --ff-only || {
    ui_err "Could not fast-forward. Resolve it in $(ident_tilde "$(cf_root)") first."
    return 1
  }
  cf_apply
}

# cf_unlink_all. Turns every link ipile placed back into a real copy, so
# removing ipile, or the repo, never leaves broken links behind.
cf_unlink_all() {
  local r dst target n=0
  [ -f "$CF_LINKED_FILE" ] || return 0
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    dst="${HOME}/${r}"
    [ -L "$dst" ] || continue
    target="$(readlink "$dst")"
    [ -e "$target" ] || continue
    if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
      ui_dry "replace the link ~/${r} with a copy of $(ident_tilde "$target")"
      continue
    fi
    rm -f -- "$dst"
    cp -a "$target" "$dst"
    n=$((n + 1))
  done <"$CF_LINKED_FILE"
  [ "${IPILE_DRY_RUN:-0}" = "1" ] || rm -f "$CF_LINKED_FILE"
  [ "$n" -gt 0 ] && ui_ok "Turned ${n} link(s) back into real files"
  return 0
}
