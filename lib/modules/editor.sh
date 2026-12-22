#!/usr/bin/env bash
# Neovim, vim, and what LazyVim needs. Sourced by the registry.
#
# Neovim comes from the official release, pinned in the manifest with a
# SHA256 per archive: distro packages lag years behind what LazyVim needs.
# The config comes from your config repo when you have one; without it a
# LazyVim starter is offered.

MODULE_TITLE="Editor"
MODULE_EMOJI="📝"
MODULE_DESC="Neovim ${IPILE_NVIM_VERSION}, vim, ripgrep, fd, your nvim config"
MODULE_NEEDS=""

NVIM_OPT_DIR="$HOME/.local/opt"

describe() {
  cat <<TXT
  Installs a current Neovim and the tools it leans on.

    - Neovim ${IPILE_NVIM_VERSION} from the official release, checksum verified,
      into ~/.local/opt with nvim linked on your PATH (Homebrew on macOS)
    - vim, ripgrep and fd from your package manager
    - Your ~/.config/nvim from your config repo when it has one, or the
      LazyVim starter if you want it, or nothing
TXT
}

# editor_nvim_version. The installed version, v0.12.6 style, or nothing.
# Even --version makes nvim create its log file, which a dry run must not.
editor_nvim_version() {
  command -v nvim >/dev/null 2>&1 || return 1
  NVIM_LOG_FILE=/dev/null nvim --version 2>/dev/null | sed -n '1s/^NVIM \(v[0-9.]*\).*/\1/p'
}

detect() {
  local have=0 total=3
  [ -n "$(editor_nvim_version)" ] && have=$((have + 1))
  command -v vim >/dev/null 2>&1 && have=$((have + 1))
  command -v rg >/dev/null 2>&1 && have=$((have + 1))
  [ "$have" -eq 0 ] && return 1
  [ "$have" -eq "$total" ] && version_newer "$IPILE_NVIM_VERSION" "$(editor_nvim_version)" && return 2
  [ "$have" -eq "$total" ] && return 0
  return 2
}

# editor_archive. The release archive name and its pinned checksum for
# this machine, as "<name> <sha256>".
editor_archive() {
  local os arch
  case "$(uname -s)" in
    Linux) os=linux ;;
    Darwin) os=macos ;;
    *) return 1 ;;
  esac
  case "$(uname -m)" in
    x86_64 | amd64) arch=x86_64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) return 1 ;;
  esac
  local var
  var="IPILE_NVIM_SHA256_$(printf '%s_%s' "$os" "$arch" | tr '[:lower:]' '[:upper:]')"
  printf 'nvim-%s-%s.tar.gz %s' "$os" "$arch" "${!var}"
}

editor_install_nvim() {
  local have want="$IPILE_NVIM_VERSION" spec name sum tmp actual dest
  have="$(editor_nvim_version || true)"
  if [ -n "$have" ] && ! version_newer "$want" "$have"; then
    ui_ok "Neovim ${have} is installed"
    return 0
  fi

  if [ "$(uname -s)" = "Darwin" ] && command -v brew >/dev/null 2>&1; then
    run brew install neovim
    return
  fi

  spec="$(editor_archive)" || {
    ui_warn "No official Neovim build for this machine. Installing from your package manager."
    os_pm_install neovim
    return
  }
  name="${spec% *}"
  sum="${spec#* }"
  dest="${NVIM_OPT_DIR}/nvim-${want}"

  if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
    ui_dry "download ${name} ${want}, check sha256 ${sum:0:12}..., unpack to $(ident_tilde "$dest")"
    ui_dry "link ~/.local/bin/nvim -> $(ident_tilde "$dest")/bin/nvim"
    return 0
  fi

  tmp="$(mktemp -d)"
  ui_info "Downloading Neovim ${want}."
  curl -fsSL "https://github.com/neovim/neovim/releases/download/${want}/${name}" -o "${tmp}/${name}" || {
    rm -rf "$tmp"
    ui_err "The download failed."
    return 1
  }
  if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum "${tmp}/${name}" | awk '{print $1}')"
  else
    actual="$(shasum -a 256 "${tmp}/${name}" | awk '{print $1}')"
  fi
  if [ "$actual" != "$sum" ]; then
    rm -rf "$tmp"
    ui_err "CHECKSUM MISMATCH for ${name}. Nothing was installed."
    ui_err "  expected ${sum}"
    ui_err "  actual   ${actual}"
    return 1
  fi
  ui_ok "Checksum verified"

  mkdir -p "$dest" "$HOME/.local/bin"
  tar -xzf "${tmp}/${name}" -C "$dest" --strip-components=1
  rm -rf "$tmp"
  ln -sfn "${dest}/bin/nvim" "$HOME/.local/bin/nvim"
  ui_ok "Neovim ${want} at ~/.local/bin/nvim"
}

editor_install_tools() {
  local missing=""
  command -v vim >/dev/null 2>&1 || missing="${missing} vim"
  command -v rg >/dev/null 2>&1 || missing="${missing} ripgrep"
  if ! command -v fd >/dev/null 2>&1 && ! command -v fdfind >/dev/null 2>&1; then
    # Debian and Ubuntu call the package fd-find, and the binary fdfind.
    case "$IPILE_PM" in
      apt) missing="${missing} fd-find" ;;
      *) missing="${missing} fd" ;;
    esac
  fi
  if [ -n "$missing" ]; then
    ui_info "Installing${missing}."
    # shellcheck disable=SC2086
    os_pm_install $missing || ui_warn "Some of${missing} did not install."
  fi
  if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then
    run ln -sfn "$(command -v fdfind)" "$HOME/.local/bin/fd"
    ui_ok "fd linked to fdfind"
  fi
}

# editor_config. ~/.config/nvim from the config repo is already in place
# by now (config-files runs first). Without one, offer LazyVim's starter.
editor_config() {
  if [ -e "$HOME/.config/nvim" ]; then
    if [ -L "$HOME/.config/nvim" ]; then
      ui_ok "~/.config/nvim comes from your config repo"
    else
      ui_ok "~/.config/nvim already exists, left as it is"
    fi
    return 0
  fi
  ui_confirm "No Neovim config yet. Set up the LazyVim starter?" "y" || return 0
  run git clone --quiet --depth 1 https://github.com/LazyVim/starter "$HOME/.config/nvim" || {
    ui_warn "Could not fetch the LazyVim starter."
    return 0
  }
  run rm -rf "$HOME/.config/nvim/.git"
  ui_ok "LazyVim starter in ~/.config/nvim. Plugins install on the first nvim start."
}

apply() {
  editor_install_tools
  editor_install_nvim || return 1
  shellfile_path_block
  editor_config
  return 0
}

verify() {
  local v
  v="$(editor_nvim_version || true)"
  [ -n "$v" ] || {
    ui_err "nvim is not on PATH."
    return 1
  }
  if version_newer "$IPILE_NVIM_VERSION" "$v"; then
    ui_err "Neovim ${v} is older than ${IPILE_NVIM_VERSION}."
    return 1
  fi
  return 0
}
