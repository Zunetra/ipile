#!/usr/bin/env bash

MODULE_TITLE="Ubuntu Desktop Repair"
MODULE_EMOJI="🧰"
MODULE_DESC="Repair or reinstall the Ubuntu desktop, never snapd or Firefox"
MODULE_NEEDS=""

UPGRADE_UBUNTU_BIN="$HOME/.local/bin/upgrade-ubuntu"

describe() {
  cat <<'TXT'
  Installs upgrade-ubuntu, a helper for the Ubuntu desktop package set.

    - Shows how many packages are fully installed and which are not
    - Offers to finish an interrupted install (needs sudo), only when
      something is actually broken
    - Leaves the big steps to you: upgrade-ubuntu --download, then
      --install, which reinstall the desktop and the HWE kernel

  Opinionated on purpose: snapd and Firefox are never installed, snapd is
  blocked from coming back once you run --download, and your existing
  config files are always kept. Ubuntu only; skipped everywhere else.
TXT
}

ubuntu_is_target() {
  [ "$IPILE_OS" = "linux" ] && [ "$IPILE_PM" = "apt" ] || return 1
  [ "$(. "${UPGRADE_UBUNTU_OS_RELEASE:-/etc/os-release}" 2>/dev/null && printf '%s' "${ID:-}")" = "ubuntu" ]
}

ubuntu_broken_packages() {
  command -v dpkg >/dev/null 2>&1 || return 0
  dpkg -l 2>/dev/null | awk 'NR>5 && $1!="ii" && $1!="rc" && $1!="ic"{print $2}'
}

detect() {
  ubuntu_is_target || return 0
  fs_assets_match "bin/upgrade-ubuntu" "$UPGRADE_UBUNTU_BIN" || return 1
  [ -z "$(ubuntu_broken_packages)" ] || return 2
  return 0
}

apply() {
  if ! ubuntu_is_target; then
    ui_skip "Not Ubuntu, nothing to do."
    return 0
  fi

  fs_install_asset "bin/upgrade-ubuntu" "$UPGRADE_UBUNTU_BIN" 755 || return 1
  ui_ok "upgrade-ubuntu installed to ${UPGRADE_UBUNTU_BIN}"

  bash "${IPILE_LIB}/assets/bin/upgrade-ubuntu" --status

  if [ -n "$(ubuntu_broken_packages)" ]; then
    # --yes skips prompts about running, never about changing system packages, matching cleanup's delete rule.
    if [ "${IPILE_DRY_RUN:-0}" = "1" ]; then
      ui_dry "upgrade-ubuntu --repair"
    elif [ "${IPILE_ASSUME_YES:-0}" = "1" ]; then
      ui_warn "Not repairing under --yes."
      ui_info "Run by hand: upgrade-ubuntu --repair"
    elif ui_confirm "Finish setting those packages up now? (needs sudo)" "n"; then
      bash "${IPILE_LIB}/assets/bin/upgrade-ubuntu" --repair
    fi
  fi

  ui_info "To reinstall the desktop set: upgrade-ubuntu --download, then upgrade-ubuntu --install"
  return 0
}

verify() {
  ubuntu_is_target || return 0
  fs_assets_match "bin/upgrade-ubuntu" "$UPGRADE_UBUNTU_BIN"
}
