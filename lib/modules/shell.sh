#!/usr/bin/env bash
# zsh, the login shell, and ipile's shell file. Sourced by the registry.
#
# Defaults (history, completion, a prompt with the git branch) are only
# written for a shell whose rc file ipile owns. An rc file that is a link
# into your config repo is yours: ipile adds nothing to it, and its own
# defaults would only fight the prompt and history you already chose.

MODULE_TITLE="Shell"
MODULE_EMOJI="🐚"
MODULE_DESC="zsh as your login shell, history, completion, a git-aware prompt"
MODULE_NEEDS=""

describe() {
  cat <<'TXT'
  Sets up zsh and the shell file every other module writes into.

    - Installs zsh if it is missing
    - Offers to make zsh your login shell (chsh asks for your password)
    - Writes ~/.config/ipile/shell.zsh and shell.bash, which hold the PATH
      for each tool ipile installs, so every tool works in both shells
    - Makes ~/.zshrc and ~/.bashrc load them with one line
    - Adds history, completion and a git-aware prompt, but only to an rc
      file ipile owns. One that comes from your config repo is left as
      you wrote it
TXT
}

shell_is_zsh_login() {
  case "$(os_login_shell)" in */zsh) return 0 ;; esac
  return 1
}

detect() {
  local have=0 total=3 rc ok=1
  command -v zsh >/dev/null 2>&1 && have=$((have + 1))
  shell_is_zsh_login && have=$((have + 1))
  for rc in $(fs_shell_rcs 2>/dev/null); do
    shellfile_rc_loads "$rc" || ok=0
  done
  [ "$ok" -eq 1 ] && [ -n "$(fs_shell_rcs 2>/dev/null)" ] && have=$((have + 1))
  [ "$have" -eq 0 ] && return 1
  [ "$have" -eq "$total" ] && return 0
  return 2
}

# The defaults, as written into ipile's shell file. Generic on purpose:
# anything personal belongs in your own rc file.
shell_zsh_defaults() {
  cat <<'ZSH'
HISTFILE="${HISTFILE:-$HOME/.zsh_history}"
HISTSIZE=50000
SAVEHIST=50000
setopt EXTENDED_HISTORY INC_APPEND_HISTORY SHARE_HISTORY HIST_IGNORE_DUPS HIST_IGNORE_SPACE
setopt AUTO_CD AUTO_PUSHD PUSHD_IGNORE_DUPS INTERACTIVE_COMMENTS NO_BEEP

mkdir -p "${XDG_CACHE_HOME:-$HOME/.cache}/zsh"
autoload -Uz compinit && compinit -d "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump"
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'

bindkey -e
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey '^[[A' up-line-or-beginning-search
bindkey '^[[B' down-line-or-beginning-search

autoload -Uz vcs_info
zstyle ':vcs_info:git:*' formats ' %F{magenta}(%b)%f'
zstyle ':vcs_info:git:*' actionformats ' %F{magenta}(%b|%a)%f'
precmd_functions+=(vcs_info)
setopt PROMPT_SUBST
PROMPT='%F{green}%n@%m%f %F{blue}%~%f${vcs_info_msg_0_} %# '
ZSH
}

shell_bash_defaults() {
  cat <<'BASH'
HISTSIZE=50000
HISTFILESIZE=50000
HISTCONTROL=ignoreboth
shopt -s histappend checkwinsize

__ipile_git_branch() {
  local b
  b="$(git symbolic-ref --short HEAD 2>/dev/null)" || return 0
  printf ' (%s)' "$b"
}
PS1='\[\e[32m\]\u@\h\[\e[0m\] \[\e[34m\]\w\[\e[35m\]$(__ipile_git_branch)\[\e[0m\] \$ '
BASH
}

apply() {
  if ! command -v zsh >/dev/null 2>&1; then
    ui_info "Installing zsh."
    os_pm_install zsh || {
      ui_err "Could not install zsh."
      return 1
    }
  fi

  shellfile_path_block
  shellfile_hook_all

  # Defaults only where ipile owns the rc file.
  if [ -L "$HOME/.zshrc" ]; then
    ui_info "~/.zshrc comes from your config repo, so ipile adds no zsh defaults."
    fs_remove_block "$(shellfile_path zsh)" defaults >/dev/null 2>&1 || true
  else
    shell_zsh_defaults | shellfile_set zsh defaults >/dev/null || true
    ui_ok "zsh history, completion and a git-aware prompt are on"
  fi
  if [ -L "$HOME/.bashrc" ]; then
    ui_info "~/.bashrc comes from your config repo, so ipile adds no bash defaults."
  else
    shell_bash_defaults | shellfile_set bash defaults >/dev/null || true
  fi

  shell_offer_chsh
  return 0
}

# shell_offer_chsh. The login shell is a choice, so it is asked, but the
# default is yes. chsh asks for your password itself, which a run under
# --yes has no way to answer, so that case only says how.
shell_offer_chsh() {
  local zsh_path
  shell_is_zsh_login && {
    ui_ok "zsh is already your login shell"
    return 0
  }
  zsh_path="$(command -v zsh)"
  if ! grep -qxF "$zsh_path" /etc/shells 2>/dev/null; then
    ui_warn "${zsh_path} is not listed in /etc/shells, so chsh would refuse it."
    ui_info "Add it with: echo ${zsh_path} | sudo tee -a /etc/shells"
    return 0
  fi
  if [ "${IPILE_ASSUME_YES:-0}" = "1" ]; then
    ui_info "Make zsh your login shell with: chsh -s ${zsh_path}"
    return 0
  fi
  ui_confirm "Make zsh your login shell?" "y" || return 0
  ui_info "chsh will ask for your password."
  if run chsh -s "$zsh_path"; then
    ui_ok "zsh is your login shell from your next login."
  else
    ui_warn "chsh did not change it. Run it yourself: chsh -s ${zsh_path}"
  fi
}

verify() {
  command -v zsh >/dev/null 2>&1 || {
    ui_err "zsh is not installed."
    return 1
  }
  local rc
  for rc in $(fs_shell_rcs 2>/dev/null); do
    shellfile_rc_loads "$rc" || {
      ui_err "$(ident_tilde "$rc") does not load ~/.config/ipile/shell.$(shellfile_rc_shell "$rc")"
      return 1
    }
  done
  return 0
}
