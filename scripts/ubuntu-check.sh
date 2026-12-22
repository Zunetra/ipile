#!/usr/bin/env bash
# Every sudo, apt-get and dpkg call goes to logging stand-ins, so nothing here can touch the real system.
#
# Usage: scripts/ubuntu-check.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
UPGRADE="${ROOT}/lib/assets/bin/upgrade-ubuntu"

FAILS=0
pass() { printf '  ok    %s\n' "$1"; }
fail() {
  printf '  FAIL  %s\n' "$1"
  FAILS=$((FAILS + 1))
}
check() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "$label"; else fail "$label"; fi
}

export HOME="${WORK}/home"
mkdir -p "$HOME"
export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export IPILE_HOME="$ROOT" IPILE_LIB="${ROOT}/lib" IPILE_VAR="${HOME}/.ipile-var"
export IPILE_RUN_ID="test" IPILE_DRY_RUN=0 IPILE_ASSUME_YES=0 NO_COLOR=1
case "$(git config --global --show-origin --list 2>/dev/null | cut -f1 | sort -u | tr '\n' ' ')" in
  "" | "file:$HOME/"*) ;;
  *)
    echo "Refusing to run: git's global config is outside the sandbox."
    exit 2
    ;;
esac

# === Stand-ins for sudo, apt-get and dpkg

FAKE="${WORK}/bin"
LOG="${WORK}/calls.log"
ROWS="${WORK}/dpkg-rows"
mkdir -p "$FAKE"
export FAKE_LOG="$LOG" FAKE_ROWS="$ROWS"

cat >"$FAKE/sudo" <<'SH'
#!/usr/bin/env bash
[ "$1" = "-v" ] && exit "${FAKE_SUDO_V:-0}"
echo "sudo $*" >>"$FAKE_LOG"
[ "$1 $2" = "apt-get check" ] && exit "${FAKE_APT_CHECK:-0}"
exit 0
SH
cat >"$FAKE/apt-get" <<'SH'
#!/usr/bin/env bash
echo "apt-get $*" >>"$FAKE_LOG"
echo "0 upgraded, 3 newly installed, 0 to remove and 0 not upgraded."
SH
cat >"$FAKE/dpkg" <<'SH'
#!/usr/bin/env bash
[ "$1" = "-l" ] || exit 0
printf 'h1\nh2\nh3\nh4\nh5\n'
if [ "$#" -gt 1 ]; then
  grep -E "^[a-zA-Z]{2} +$2 " "$FAKE_ROWS"
else
  cat "$FAKE_ROWS"
fi
SH
chmod +x "$FAKE"/*
export PATH="$FAKE:$PATH"

healthy() { printf 'ii  bash  5.2  amd64  shell\nic  cursor  1.0  amd64  editor\n' >"$ROWS"; }
broken() { printf 'ii  bash  5.2  amd64  shell\niU  gnome-shell  46  amd64  desktop\n' >"$ROWS"; }

UBUNTU="${WORK}/os-ubuntu"
printf 'ID=ubuntu\nVERSION_ID=24.04\n' >"$UBUNTU"
printf 'ID=fedora\nVERSION_ID=40\n' >"${WORK}/os-fedora"
export UPGRADE_UBUNTU_OS_RELEASE="$UBUNTU"
healthy

# run_upgrade <args...>. Fresh call log, output kept in ${WORK}/out.
run_upgrade() {
  : >"$LOG"
  bash "$UPGRADE" "$@" >"${WORK}/out" 2>&1
}

echo "upgrade-ubuntu: flags and guards"
run_upgrade --help
check "--help succeeds" test $? -eq 0
run_upgrade --nope
check "an unknown flag fails" test $? -eq 1
UPGRADE_UBUNTU_OS_RELEASE="${WORK}/os-fedora" run_upgrade --install
check "it refuses on a machine that is not Ubuntu" test $? -eq 1
check "and runs nothing there" test ! -s "$LOG"

echo "upgrade-ubuntu: the plan changes nothing"
run_upgrade
check "the plan succeeds" test $? -eq 0
check "it simulates the desktop set, the HWE kernel, and excludes snapd and Firefox" \
  grep -q "^apt-get -s install ubuntu-desktop-minimal linux-generic-hwe-24.04 snapd- firefox-$" "$LOG"
check "no sudo call" bash -c "! grep -q '^sudo' '$LOG'"
run_upgrade --minimal
check "--minimal skips recommended packages" grep -q "^apt-get -s install --no-install-recommends " "$LOG"

echo "upgrade-ubuntu: install and repair"
FAKE_SUDO_V=1 run_upgrade --install
check "a failed sudo exits non-zero" test $? -eq 1
check "and installs nothing" bash -c "! grep -q 'apt-get install' '$LOG'"
run_upgrade --install
check "a healthy system installs straight away" grep -q "^sudo apt-get install -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold ubuntu-desktop-minimal" "$LOG"
check "without a fix-broken step" bash -c "! grep -q 'apt-get -f install' '$LOG'"
FAKE_APT_CHECK=100 run_upgrade --install
check "broken dependencies are fixed before installing" \
  test "$(grep -nE 'apt-get -f install|apt-get install -y' "$LOG" | head -1 | grep -c 'apt-get -f install')" -eq 1
run_upgrade --repair
check "repair configures, then fixes dependencies, keeping config files" \
  test "$(grep -c -e '^sudo dpkg --force-confdef --force-confold --configure -a$' -e '^sudo apt-get -f install' "$LOG")" -eq 2

echo "upgrade-ubuntu: status"
broken
run_upgrade --status
check "it names what is not set up" grep -q "iU  gnome-shell" "${WORK}/out"
check "status calls no sudo" test ! -s "$LOG"
healthy
run_upgrade --status
check "leftover config is called harmless, not broken" grep -q "harmless): cursor" "${WORK}/out"
check "and the system counts as fully installed" grep -q "everything is fully installed" "${WORK}/out"

# === The module

for f in manifest.sh core/ui.sh core/validate.sh core/fs.sh core/os.sh core/state.sh; do
  # shellcheck source=/dev/null
  . "${IPILE_LIB}/${f}"
done
os_detect >/dev/null 2>&1
# shellcheck source=/dev/null
. "${IPILE_LIB}/modules/ubuntu.sh"
DEST="$HOME/.local/bin/upgrade-ubuntu"

echo "The ubuntu module elsewhere"
IPILE_OS=linux IPILE_PM=dnf detect
check "it counts as done on another distro" test $? -eq 0
IPILE_OS=linux IPILE_PM=dnf apply >"${WORK}/mod.out" 2>&1
check "and installs nothing there" test ! -e "$DEST"
IPILE_OS=mac IPILE_PM=brew verify
check "verify passes on macOS without it" test $? -eq 0

echo "The ubuntu module on Ubuntu"
export IPILE_OS=linux IPILE_PM=apt
detect
check "missing until installed" test $? -eq 1
IPILE_DRY_RUN=1 apply >/dev/null 2>&1
check "a dry run writes nothing" test ! -e "$DEST"
broken
: >"$LOG"
IPILE_ASSUME_YES=1 apply >"${WORK}/mod.out" 2>&1
check "it installs the shipped script" cmp -s "$UPGRADE" "$DEST"
check "it never repairs under --yes" bash -c "! grep -q '^sudo' '$LOG'"
check "and says how to repair by hand" grep -q "upgrade-ubuntu --repair" "${WORK}/mod.out"
detect
check "broken packages make it partial" test $? -eq 2
healthy
detect
check "a healthy system makes it installed" test $? -eq 0
check "verify agrees" verify

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "ubuntu: ${FAILS} check(s) failed"
  exit 1
fi
echo "ubuntu: every check passed"
