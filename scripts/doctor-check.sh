#!/usr/bin/env bash
# ipile doctor --fix against a real install in a sandbox HOME with three
# planted problems: a hand edit to a generated file, a stale helper block,
# and an email missing from allowed_signers.
#
# Usage: scripts/doctor-check.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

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
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
# Every git write must land in the sandbox, XDG file included.
export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export NO_COLOR=1
unset SSH_AUTH_SOCK IPILE_VAR IPILE_LIB IPILE_HOME
case "$(git config --global --show-origin --list 2>/dev/null | cut -f1 | sort -u | tr '\n' ' ')" in
  "" | "file:$HOME/"*) ;;
  *)
    echo "Refusing to run: git's global config is outside the sandbox."
    exit 2
    ;;
esac

REL="${WORK}/release"
mkdir -p "$REL"
(cd "$ROOT" && IPILE_BASE_URL="file://${REL}" bash build-and-install.sh >/dev/null 2>&1)
cp "${ROOT}/ipile.tar.gz" "${ROOT}/SHA256SUMS" "${ROOT}/version.txt" "${ROOT}/installer.sh" "$REL/"
(cd "$ROOT" && bash build-and-install.sh >/dev/null 2>&1)
printf 'export EDITOR=vim\n' >"$HOME/.bashrc"
IPILE_BASE_URL="file://${REL}" sh "${REL}/installer.sh" >/dev/null 2>&1
# Only system tools: with the real rust and node on PATH, doctor would see
# half-set-up modules and --fix would rebuild them for real.
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
export IPILE_BASE_URL="file://${REL}"
# Out of the repo, whose packageManager pin would make pnpm download.
cd "$HOME" || exit 1
ipile status >/dev/null 2>&1

# A complete account, kept in the profiles file.
ssh-keygen -q -t ed25519 -N "" -C me@work.dev -f "$HOME/.ssh/id_ed25519_work"
printf 'Host github-work\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_work\n  IdentitiesOnly yes\n' >"$HOME/.ssh/config"
mkdir -p "$HOME/.config/ipile"
cat >"$HOME/.config/ipile/profiles" <<'EOF'
[profile "work"]
	name = Me Work
	email = me@work.dev
	host = github.com
	username = mework
	key = ~/.ssh/id_ed25519_work
[default]
	profile = work
EOF
git config --global user.name "Me Work"
git config --global user.email me@work.dev
git config --global gpg.format ssh
git config --global user.signingkey "$HOME/.ssh/id_ed25519_work.pub"
git config --global commit.gpgsign true
ipile git sync >/dev/null 2>&1

# Problem 1: a hand edit to a generated file.
printf '[user]\n  name = Wrong\n  email = wrong@example.com\n' >"$HOME/.gitconfig-work"
# Problem 2: allowed_signers that does not list the email.
printf 'someone@else.dev %s\n' "$(cat "$HOME/.ssh/id_ed25519_work.pub")" >"$HOME/.ssh/allowed_signers"
git config --global gpg.ssh.allowedSignersFile "$HOME/.ssh/allowed_signers"
# Problem 3: a helper block from an older ipile.
{
  printf '\n# >>> ipile shell helpers >>>\ngclone() { echo old; }\n# <<< ipile shell helpers <<<\n'
} >>"$HOME/.bashrc"

echo "Reporting"
out="$(ipile doctor 2>&1)"
check "it reports the hand edit" grep -q "Out of step with ~/.config/ipile/profiles" <<<"$out"
check "it reports the missing email" grep -q "Your email is not in allowed_signers" <<<"$out"
check "it reports the stale helpers" grep -q "are from an older ipile" <<<"$out"
check "it says how many can be fixed" grep -qE "[0-9]+ of these can be fixed for you: ipile doctor --fix" <<<"$out"
before="$(sed -n 's/.* \([0-9][0-9]*\) problem(s) found\./\1/p' <<<"$out" | head -1)"

echo "Dry run"
snapshot() { find "$HOME" -type f -not -path '*/var/*' -exec cksum {} + 2>/dev/null | sort; }
snap="$(snapshot)"
ipile doctor --fix --yes --dry-run >/dev/null 2>&1
check "--fix --dry-run changes no file" test "$(snapshot)" = "$snap"

echo "Fixing"
out="$(ipile doctor --fix --yes 2>&1)"
check "it checked again and showed before and after" grep -q "Before fixing: ${before}\. Now:" <<<"$out"
after="$(sed -n 's/.*Before fixing: [0-9]*\. Now: \([0-9]*\)\./\1/p' <<<"$out" | tail -1)"
check "fewer problems than before (${before} -> ${after:-?})" test "${after:-99}" -lt "${before:-0}"
check "the generated file matches the profiles file again" \
  test "$(git config -f "$HOME/.gitconfig-work" user.email)" = "me@work.dev"
check "allowed_signers now lists the email" grep -q "^me@work.dev " "$HOME/.ssh/allowed_signers"
check "the helper block is current" bash -c "source '$HOME/.bashrc' && type gclone | grep -q 'Clone as which identity?'"
after_out="$(ipile doctor 2>&1)"
check "none of the three problems is reported now" bash -c \
  "! grep -qE 'Out of step|not in allowed_signers|from an older ipile' <<<\"\$1\"" _ "$after_out"
check "the user's own rc line survived" grep -qxF "export EDITOR=vim" "$HOME/.bashrc"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "doctor: ${FAILS} check(s) failed"
  exit 1
fi
echo "doctor: every check passed"
