#!/usr/bin/env bash
# Exercises the git account code against a throwaway HOME with real keys:
# adopting a key that is already on disk, renaming a profile everywhere,
# switching the default for both commits and pushes, and the key table.
# Prompts are answered on stdin, so this runs unattended in CI.
#
# Usage: scripts/ident-check.sh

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

# Every git write in here must land in the sandbox. git reads
# $XDG_CONFIG_HOME/git/config as the global config when ~/.gitconfig is
# missing, so HOME alone is not enough: an earlier version of these tests
# wrote into a real user's config that way.
isolate_git() {
  export XDG_CONFIG_HOME="$HOME/.config" GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
  case "$(git config --global --show-origin --list 2>/dev/null | cut -f1 | sort -u | tr '\n' ' ')" in
    "" | "file:$HOME/"*) ;;
    *)
      echo "Refusing to run: git's global config is outside the sandbox."
      exit 2
      ;;
  esac
}

# new_home <name>. A fresh HOME with ipile's libraries sourced into this
# shell, the same set bin/ipile sources.
new_home() {
  export HOME="${WORK}/$1"
  mkdir -p "$HOME/.ssh" "$HOME/Projects"
  chmod 700 "$HOME/.ssh"
  isolate_git
  export IPILE_HOME="$ROOT" IPILE_LIB="${ROOT}/lib" IPILE_VAR="${HOME}/.ipile-var"
  export IPILE_RUN_ID="test" IPILE_DRY_RUN=0 IPILE_ASSUME_YES=0 NO_COLOR=1
  export GIT_CONFIG_NOSYSTEM=1
  unset SSH_AUTH_SOCK
  local f
  for f in manifest.sh core/ui.sh core/validate.sh core/fs.sh core/os.sh \
    core/state.sh core/identity.sh core/projects.sh modules/git-accounts.sh; do
    # shellcheck source=/dev/null
    . "${IPILE_LIB}/${f}"
  done
  os_detect >/dev/null 2>&1
  IDENTITIES_FILE="$HOME/.gitidentities"
  SSH_CONFIG="$HOME/.ssh/config"
  touch "$SSH_CONFIG" "$IDENTITIES_FILE"
}

mkkey() { ssh-keygen -q -t ed25519 -N "" -C "$2" -f "$HOME/.ssh/$1"; }
count() { grep -cF "$1" "$2" 2>/dev/null || true; }

echo "Folding an existing ~/.ssh/id_ed25519 into a profile"
new_home fold
mkkey id_ed25519 me@personal.dev
git config --global user.name "Me Personal"
git config --global user.email me@personal.dev

check "the existing key is the implicit github.com default" \
  test "$(ident_host_default_key github.com)" = "$HOME/.ssh/id_ed25519|implicit"

# Turn it into a profile, alias personal, reuse key 1, keep its name.
printf 'y\npersonal\n1\nn\n' | accounts_fold_orphan >/dev/null 2>&1
check "the Host block points at the existing key" grep -q "IdentityFile ~/.ssh/id_ed25519$" "$SSH_CONFIG"
check "no new key was generated" test ! -e "$HOME/.ssh/id_ed25519_personal"
check "the profile reads the key from its Host block" \
  test "$(ident_profile_key github-personal)" = "$HOME/.ssh/id_ed25519"
check "the profile is complete" test "$(ident_probe github-personal)" = "ICSK"
check "new Host blocks set IdentitiesOnly" grep -q "IdentitiesOnly yes" "$SSH_CONFIG"
check "the helpers find the adopted key" bash -c \
  ". '${IPILE_LIB}/assets/shell/gitidentity.sh'; [ \"\$(_ipile_key_for github-personal)\" = '$HOME/.ssh/id_ed25519' ]"

echo "An ssh that spells paths the macOS way"
mkdir -p "${WORK}/macssh"
cat >"${WORK}/macssh/ssh" <<'FAKE'
#!/bin/sh
# Prints the fallback list with an absolute home that is not $HOME, the
# way Apple's ssh expands it from the passwd entry.
for n in id_rsa id_ecdsa id_ecdsa_sk id_ed25519 id_ed25519_sk id_xmss id_dsa; do
  echo "identityfile /Users/runner/.ssh/${n}"
done
FAKE
chmod +x "${WORK}/macssh/ssh"
check "the fallback list is still recognised" \
  bash -c "PATH='${WORK}/macssh':\$PATH; $(declare -f ident_ssh_keys_for ident_ssh_key_explicit ident_ssh_key_is_builtin); IDENT_SSH_BUILTIN_KEYS='$IDENT_SSH_BUILTIN_KEYS'; SSH_CONFIG='$SSH_CONFIG'; ! ident_ssh_key_explicit github.com"
check "and the implicit key is found in \$HOME" \
  bash -c "PATH='${WORK}/macssh':\$PATH; $(declare -f ident_ssh_keys_for ident_ssh_key_explicit ident_ssh_key_is_builtin ident_host_default_key); IDENT_SSH_BUILTIN_KEYS='$IDENT_SSH_BUILTIN_KEYS'; SSH_CONFIG='$SSH_CONFIG'; [ \"\$(ident_host_default_key github.com)\" = '$HOME/.ssh/id_ed25519|implicit' ]"

echo "Exact Host matching"
printf '\nHost github-workplace\n  HostName github.com\n' >>"$SSH_CONFIG"
check "github-workplace does not count as github-work" bash -c "! (HOME='$HOME'; SSH_CONFIG='$SSH_CONFIG'; . '${IPILE_LIB}/core/identity.sh'; ident_has_host_block github-work)"
check "github-workplace itself is found" ident_has_host_block github-workplace

echo "Listing keys"
mkkey id_custom spare@key.dev
check "every key is listed" test "$(ident_list_keys | grep -c .)" -eq 2
check "the spare key belongs to no profile" bash -c "! (HOME='$HOME'; SSH_CONFIG='$SSH_CONFIG'; IDENTITIES_FILE='$IDENTITIES_FILE'; . '${IPILE_LIB}/core/fs.sh'; . '${IPILE_LIB}/core/identity.sh'; ident_key_profile '$HOME/.ssh/id_custom')"
check "key info reads type and comment" bash -c \
  "HOME='$HOME'; . '${IPILE_LIB}/core/identity.sh'; ident_key_info '$HOME/.ssh/id_custom' | grep -q '^ed25519|SHA256:.*|spare@key.dev$'"

echo "Switching the default"
mkkey id_ed25519_work me@work.dev
printf '\nHost github-work\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_work\n  IdentitiesOnly yes\n' >>"$SSH_CONFIG"
printf '[user]\n  name = Me Work\n  email = me@work.dev\n  signingkey = %s\n' "$HOME/.ssh/id_ed25519_work.pub" >"$HOME/.gitconfig-work"
printf 'github-work|Me Work|me@work.dev|github.com|mework\n' >>"$IDENTITIES_FILE"

ident_set_default github-personal >/dev/null 2>&1
ident_set_default github-personal >/dev/null 2>&1
check "running it twice leaves one default block" \
  test "$(count '# >>> ipile default github.com >>>' "$SSH_CONFIG")" -eq 1
check "the default block is at the top of the file" \
  test "$(head -1 "$SSH_CONFIG")" = "# >>> ipile default github.com >>>"
check "github.com now uses the personal key explicitly" \
  test "$(ident_host_default_key github.com)" = "$HOME/.ssh/id_ed25519|explicit"

ident_set_default github-work >/dev/null 2>&1
check "switching replaces the block rather than adding one" \
  test "$(count '# >>> ipile default github.com >>>' "$SSH_CONFIG")" -eq 1
check "github.com now pushes with the work key" \
  test "$(ident_host_default_key github.com)" = "$HOME/.ssh/id_ed25519_work|explicit"
check "commits now default to the work email" test "$(git config --global user.email)" = "me@work.dev"
check "the signing key followed" test "$(git config --global user.signingkey)" = "$HOME/.ssh/id_ed25519_work.pub"
check "the default profile is work" test "$(ident_default_profile github.com)" = "github-work"
check "the other Host blocks survived" grep -q "^Host github-personal$" "$SSH_CONFIG"
check "no doubled blank lines around the default block" \
  awk 'prev == "" && $0 == "" { bad = 1 } { prev = $0 } END { exit bad }' "$SSH_CONFIG"

echo "Renaming a profile everywhere"
state_set projects_root "$HOME/Projects"
git init -q "$HOME/Projects/api"
git -C "$HOME/Projects/api" remote add origin github-work:acme/api.git
git -C "$HOME/Projects/api" config --local user.signingkey "$HOME/.ssh/id_ed25519_work.pub"

printf 'job\ny\n' | accounts_rename github-work >/dev/null 2>&1
check "the key file moved" test -f "$HOME/.ssh/id_ed25519_job" -a ! -e "$HOME/.ssh/id_ed25519_work"
check "the Host line was renamed" grep -q "^Host github-job$" "$SSH_CONFIG"
check "github-workplace was left alone" grep -q "^Host github-workplace$" "$SSH_CONFIG"
check "no IdentityFile still names the old key" bash -c "! grep -q 'id_ed25519_work' '$SSH_CONFIG'"
check "the default block follows the new key name" \
  test "$(ident_host_default_key github.com)" = "$HOME/.ssh/id_ed25519_job|explicit"
check "the profile config moved and signs with the new key" \
  test "$(git config -f "$HOME/.gitconfig-job" user.signingkey)" = "$HOME/.ssh/id_ed25519_job.pub"
check "the identity map line was renamed" grep -q "^github-job|Me Work|" "$IDENTITIES_FILE"
check "the global signing key followed" test "$(git config --global user.signingkey)" = "$HOME/.ssh/id_ed25519_job.pub"
check "the repo remote now uses the new alias" \
  test "$(git -C "$HOME/Projects/api" remote get-url origin)" = "github-job:acme/api.git"
check "the repo signing key now uses the new path" \
  test "$(git -C "$HOME/Projects/api" config --local user.signingkey)" = "$HOME/.ssh/id_ed25519_job.pub"
check "the renamed profile is complete" test "$(ident_probe github-job)" = "ICSK"

echo "Renaming the key plain github.com relies on"
new_home adopt
mkkey id_ed25519 me@personal.dev
git config --global user.name "Me Personal"
git config --global user.email me@personal.dev

# Same fold, but this time rename the key to match the alias.
printf 'y\npersonal\n1\ny\n' | accounts_fold_orphan >/dev/null 2>&1
check "the key was renamed to match the alias" \
  test -f "$HOME/.ssh/id_ed25519_personal" -a ! -e "$HOME/.ssh/id_ed25519"
check "plain github.com still finds it, now explicitly" \
  test "$(ident_host_default_key github.com)" = "$HOME/.ssh/id_ed25519_personal|explicit"
check "the profile points at the renamed key" \
  test "$(ident_profile_key github-personal)" = "$HOME/.ssh/id_ed25519_personal"
check "only hosts in use were pinned, not gitlab or bitbucket" \
  test "$(count '# >>> ipile default' "$SSH_CONFIG")" -eq 1

echo "The key table command"
out="$(HOME="$HOME" "${ROOT}/bin/ipile" git keys 2>"${WORK}/keys.err")"
check "ipile git keys writes nothing to stderr" test ! -s "${WORK}/keys.err"
check "ipile git keys lists the key" grep -q "id_ed25519_personal" <<<"$out"
check "ipile git keys names the github.com default" grep -q "github.com.*explicit, github-personal" <<<"$out"

echo "Switching accounts for now with ipile git use"
new_home use
# shellcheck source=/dev/null
. "${IPILE_LIB}/core/profiles.sh"
PROFILES_DIR="$HOME/.config/ipile"
PROFILES_FILE="${PROFILES_DIR}/profiles"
for a in personal work; do
  mkkey "id_ed25519_${a}" "me@${a}.dev"
  printf '\nHost github-%s\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_%s\n' "$a" "$a" >>"$SSH_CONFIG"
  printf '[user]\n  name = Me %s\n  email = me@%s.dev\n' "$a" "$a" >"$HOME/.gitconfig-${a}"
  printf 'github-%s|Me %s|me@%s.dev|github.com|me%s\n' "$a" "$a" "$a" "$a" >>"$IDENTITIES_FILE"
done
git config --global user.email me@personal.dev
printf 'y\n' | profiles_ensure >/dev/null 2>&1
ident_set_default github-personal >/dev/null 2>&1

ident_use github-work >/dev/null 2>&1
check "use switches the commit identity" test "$(git config --global user.email)" = "me@work.dev"
check "use switches the push key" test "$(ident_host_default_key github.com)" = "$HOME/.ssh/id_ed25519_work|explicit"
check "the saved default does not change" test "$(profiles_default_get)" = "personal"
check "the switch is remembered" test "$(state_get git_use_active)" = "github-work"
profiles_sync --quiet >/dev/null 2>&1
check "sync does not undo the switch" test "$(git config --global user.email)" = "me@work.dev"

ident_use_back >/dev/null 2>&1
check "--back returns the commit identity" test "$(git config --global user.email)" = "me@personal.dev"
check "--back returns the push key" test "$(ident_host_default_key github.com)" = "$HOME/.ssh/id_ed25519_personal|explicit"
check "--back clears the switch" test -z "$(state_get git_use_active)"

ident_use github-personal >/dev/null 2>&1
check "using the default itself is not a switch" test -z "$(state_get git_use_active)"

ident_use github-work >/dev/null 2>&1
ident_set_default github-work >/dev/null 2>&1
check "choosing a new default ends the switch" test -z "$(state_get git_use_active)"
check "and records the new default" test "$(profiles_default_get)" = "work"

echo "ipile git use with no profiles file"
new_home use-nofile
# The profiles code is still loaded from the last section; point it at
# this sandbox, which has no profiles file.
PROFILES_DIR="$HOME/.config/ipile"
PROFILES_FILE="${PROFILES_DIR}/profiles"
for a in personal work; do
  mkkey "id_ed25519_${a}" "me@${a}.dev"
  printf '\nHost github-%s\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_%s\n' "$a" "$a" >>"$SSH_CONFIG"
  printf 'github-%s|Me %s|me@%s.dev|github.com|me%s\n' "$a" "$a" "$a" "$a" >>"$IDENTITIES_FILE"
done
git config --global user.email me@personal.dev
ident_use github-work >/dev/null 2>&1
check "it remembers where it started" test "$(state_get git_use_previous)" = "github-personal"
ident_use_back >/dev/null 2>&1
check "--back returns there" test "$(git config --global user.email)" = "me@personal.dev"

echo "Checking keys against GitHub, with a stand-in gh"
new_home gh
mkkey id_ed25519_work me@work.dev
mkkey id_ed25519_side me@side.dev
printf 'Host github-work\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_work\n' >"$SSH_CONFIG"
printf 'Host github-side\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_side\n' >>"$SSH_CONFIG"
printf 'github-work|Me Work|me@work.dev|github.com|mework\ngithub-side|Me Side|me@side.dev|github.com|meside\n' >"$IDENTITIES_FILE"
work_pub="$(awk '{print $1" "$2}' "$HOME/.ssh/id_ed25519_work.pub")"
side_pub="$(awk '{print $1" "$2}' "$HOME/.ssh/id_ed25519_side.pub")"

# fake_gh <scenario>. A gh that answers from fixed lists. Tokens are the
# username, so the API calls know which account is asking.
fake_gh() {
  mkdir -p "${WORK}/bin"
  cat >"${WORK}/bin/gh" <<FAKE
#!/usr/bin/env bash
case "\$1 \$2" in
  "auth status") printf '  ✓ Logged in to github.com account mework (keyring)\\n  ✓ Logged in to github.com account other (keyring)\\n' ;;
  "auth token")
    for a in "\$@"; do prev="\${cur:-}"; cur="\$a"; [ "\$prev" = "--user" ] && user="\$a"; done
    case "\$user" in mework | other) printf 'tok-%s\\n' "\$user" ;; *) exit 1 ;; esac ;;
  "api --paginate")
    who="\${GH_TOKEN#tok-}"
    case "$1:\$who:\$3" in
      *:mework:user/keys) printf '%s\\n' "\$(cat "${WORK}/gh-\$who-auth" 2>/dev/null)" ;;
      *:mework:user/ssh_signing_keys)
        [ -f '${WORK}/gh-noscope' ] && { echo "HTTP 404: Not Found" >&2; exit 1; }
        printf '%s\\n' "\$(cat "${WORK}/gh-\$who-signing" 2>/dev/null)" ;;
      *:other:user/keys) printf '%s\\n' "\$(cat '${WORK}/gh-other-auth' 2>/dev/null)" ;;
      *) printf '\\n' ;;
    esac ;;
esac
FAKE
  chmod +x "${WORK}/bin/gh"
}
fake_gh x
export PATH="${WORK}/bin:$PATH"
status() { ident_gh_key_status "$1"; }

printf '%s\n' "$work_pub" >"${WORK}/gh-mework-auth"
printf '%s\n' "$work_pub" >"${WORK}/gh-mework-signing"
check "a key on the account both ways is ok" test "$(status github-work)" = "ok"

: >"${WORK}/gh-mework-signing"
check "a key that only authenticates is reported as not signing" test "$(status github-work)" = "missing-signing"

touch "${WORK}/gh-noscope"
check "a token that cannot read signing keys says how to fix it" grep -q "read:ssh_signing_key" <<<"$(status github-work)"
rm -f "${WORK}/gh-noscope"

: >"${WORK}/gh-mework-auth"
printf '%s\n' "$work_pub" >"${WORK}/gh-other-auth"
check "a key on another of your accounts names that account" test "$(status github-work)" = "elsewhere:other"

: >"${WORK}/gh-other-auth"
check "a key on no account is missing" test "$(status github-work)" = "missing"

check "a profile gh is not signed in as is left unchecked, with the fix" \
  grep -q "not signed in as meside" <<<"$(status github-side)"
: "$side_pub"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "ident: ${FAILS} check(s) failed"
  exit 1
fi
echo "ident: every account check passed"
