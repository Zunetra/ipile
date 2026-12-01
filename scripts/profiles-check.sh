#!/usr/bin/env bash
# The profiles file and everything generated from it: moving a machine
# over, sync, drift, export and import, and the includeIf rules checked by
# asking real git which identity a repository ends up with.
#
# Usage: scripts/profiles-check.sh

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
    core/state.sh core/identity.sh core/projects.sh core/profiles.sh; do
    # shellcheck source=/dev/null
    . "${IPILE_LIB}/${f}"
  done
  os_detect >/dev/null 2>&1
  IDENTITIES_FILE="$HOME/.gitidentities"
  SSH_CONFIG="$HOME/.ssh/config"
  PROFILES_DIR="$HOME/.config/ipile"
  PROFILES_FILE="${PROFILES_DIR}/profiles"
  touch "$SSH_CONFIG" "$IDENTITIES_FILE"
}

mkkey() { ssh-keygen -q -t ed25519 -N "" -C "$2" -f "$HOME/.ssh/$1"; }

# old_style_profile <alias> <name> <email> <username>. A profile the way
# ipile wrote it before the profiles file existed.
old_style_profile() {
  mkkey "id_ed25519_$1" "$3"
  printf '\nHost github-%s\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/id_ed25519_%s\n  IdentitiesOnly yes\n' "$1" "$1" >>"$SSH_CONFIG"
  printf '[user]\n  name = %s\n  email = %s\n' "$2" "$3" >"$HOME/.gitconfig-$1"
  printf 'github-%s|%s|%s|github.com|%s\n' "$1" "$2" "$3" "$4" >>"$IDENTITIES_FILE"
}

# email_in <repo>. The email git would commit with there.
email_in() { git -C "$1" config user.email; }

echo "Moving an existing machine over"
new_home move
old_style_profile work "Me Work" me@work.dev mework
old_style_profile personal "Me Personal" me@personal.dev mepersonal
git config --global user.name "Me Personal"
git config --global user.email me@personal.dev

printf 'y\n' | profiles_ensure >/dev/null 2>&1
check "the profiles file was written" test -f "$PROFILES_FILE"
check "it lists both accounts" test "$(profiles_list | sort | tr '\n' ' ')" = "personal work "
check "it recorded the key path" test "$(profiles_get work key)" = "~/.ssh/id_ed25519_work"
check "it recorded the username" test "$(profiles_get work username)" = "mework"
check "the default came from the global email" test "$(profiles_default_get)" = "personal"
check "the file is private" test "$(fs_mode_of "$PROFILES_FILE")" = "600"

echo "Declining keeps the old way"
new_home decline
old_style_profile work "Me Work" me@work.dev mework
printf 'n\n' | profiles_ensure >/dev/null 2>&1
check "no file is written when declined" test ! -e "$PROFILES_FILE"

echo "Sync"
new_home sync
old_style_profile work "Me Work" me@work.dev mework
git config --global user.name "Me Work"
git config --global user.email me@work.dev
printf 'y\n' | profiles_ensure >/dev/null 2>&1
profiles_sync --quiet >/dev/null 2>&1
check "a second sync finds nothing to change" bash -c "out=\$(HOME='$HOME' IPILE_LIB='$IPILE_LIB' IPILE_VAR='$IPILE_VAR' NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1 bash -c '
  for f in core/ui.sh core/validate.sh core/fs.sh core/os.sh core/state.sh core/identity.sh core/profiles.sh; do . \"\$IPILE_LIB/\$f\"; done
  IDENTITIES_FILE=\$HOME/.gitidentities; SSH_CONFIG=\$HOME/.ssh/config; os_detect >/dev/null
  profiles_sync'); grep -q 'Everything already matches' <<<\"\$out\""
check "nothing has drifted" test -z "$(profiles_drift)"

# A hand edit to a generated file is drift, and sync puts it back.
printf '[user]\n  name = Someone Else\n  email = wrong@example.com\n' >"$HOME/.gitconfig-work"
check "a hand edit to a generated file shows as drift" grep -q "gitconfig-work" <<<"$(profiles_drift)"
profiles_sync --quiet >/dev/null 2>&1
check "sync puts it back" test "$(git config -f "$HOME/.gitconfig-work" user.email)" = "me@work.dev"

# A hand edit to the profiles file is applied by sync.
mkkey id_ed25519_job me@work.dev
git config -f "$PROFILES_FILE" profile.work.key "~/.ssh/id_ed25519_job"
profiles_sync --quiet >/dev/null 2>&1
check "a new key in the profiles file reaches the Host block" \
  test "$(ident_profile_key github-work)" = "$HOME/.ssh/id_ed25519_job"
check "and the profile's signing key" \
  test "$(git config -f "$HOME/.gitconfig-work" user.signingkey)" = "$HOME/.ssh/id_ed25519_job.pub"

echo "Identity by remote and by folder, asked of real git"
new_home rules
old_style_profile work "Me Work" me@work.dev mework
old_style_profile personal "Me Personal" me@personal.dev mepersonal
git config --global user.name "Me Personal"
git config --global user.email me@personal.dev
printf 'y\n' | profiles_ensure >/dev/null 2>&1
mkdir -p "$HOME/Projects/work"
profiles_add_folder work "~/Projects/work" >/dev/null 2>&1
profiles_sync --quiet >/dev/null 2>&1

git init -q "$HOME/Projects/plain"
check "a repo with no rule uses the global default" test "$(email_in "$HOME/Projects/plain")" = "me@personal.dev"

git init -q "$HOME/Projects/work/api"
check "a repo inside the work folder commits as work" test "$(email_in "$HOME/Projects/work/api")" = "me@work.dev"

if profiles_git_supports_hasconfig; then
  git init -q "$HOME/Projects/cloned"
  git -C "$HOME/Projects/cloned" remote add origin github-work:acme/api.git
  check "a repo whose remote uses github-work commits as work" test "$(email_in "$HOME/Projects/cloned")" = "me@work.dev"
  git init -q "$HOME/Projects/sshurl"
  git -C "$HOME/Projects/sshurl" remote add origin ssh://git@github-work/acme/api.git
  check "so does an ssh:// remote through the alias" test "$(email_in "$HOME/Projects/sshurl")" = "me@work.dev"
else
  pass "git older than 2.36: remote rules skipped, as designed"
fi

# git config --global user.name, run when there is no [user] section yet,
# appends one below everything, which would beat the rules. Sync moves the
# rules back below it.
git config --global --remove-section user
git config --global user.name "Me Personal"
git config --global user.email me@personal.dev
check "a [user] section appended below the rules is detected" profiles_includes_last
check "and the folder rule wins again afterwards" test "$(email_in "$HOME/Projects/work/api")" = "me@work.dev"

check "the pre-commit hook sees the rule chose the identity" \
  bash -c "cd '$HOME/Projects/work/api' && git config --show-origin --get user.email | cut -f1 | grep -q '/.gitconfig-work'"

echo "A fresh machine, where sync itself sets the default"
new_home fresh
mkkey id_ed25519_personal me@personal.dev
mkkey id_ed25519_work me@work.dev
mkdir -p "$HOME/.config/ipile" "$HOME/Projects/work"
{
  printf '[profile "personal"]\n\tname = Me Personal\n\temail = me@personal.dev\n'
  printf '\thost = github.com\n\tkey = ~/.ssh/id_ed25519_personal\n'
  printf '[profile "work"]\n\tname = Me Work\n\temail = me@work.dev\n'
  printf '\thost = github.com\n\tkey = ~/.ssh/id_ed25519_work\n\tfolder = ~/Projects/work\n'
  printf '[default]\n\tprofile = personal\n'
} >"$HOME/.config/ipile/profiles"
profiles_sync --quiet >/dev/null 2>&1
git init -q "$HOME/Projects/work/api"
check "setting the default during sync does not override the folder rule" \
  test "$(email_in "$HOME/Projects/work/api")" = "me@work.dev"
git init -q "$HOME/Projects/other"
check "and the default applies everywhere else" test "$(email_in "$HOME/Projects/other")" = "me@personal.dev"

echo "A machine whose global config is the XDG file"
new_home xdg
unset GIT_CONFIG_GLOBAL
mkdir -p "$XDG_CONFIG_HOME/git"
printf '[user]\n\tname = Me Work\n\temail = me@work.dev\n' >"$XDG_CONFIG_HOME/git/config"
old_style_profile work "Me Work" me@work.dev mework
printf 'y\n' | profiles_ensure >/dev/null 2>&1
profiles_sync --quiet >/dev/null 2>&1
check "the rules went into the XDG file git actually uses" grep -qF "# >>> ipile identities >>>" "$XDG_CONFIG_HOME/git/config"
check "no ~/.gitconfig was created" test ! -e "$HOME/.gitconfig"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"

echo "Export and import"
new_home exporter
old_style_profile work "Me Work" me@work.dev mework
git config --global user.email me@work.dev
printf 'y\n' | profiles_ensure >/dev/null 2>&1
profiles_add_folder work "~/Projects/work" >/dev/null 2>&1
profiles_export "${WORK}/export.ini"
check "the export has the account" grep -q '^\[profile "work"\]' "${WORK}/export.ini"
check "the export lists the key fingerprint" grep -q "SHA256:" "${WORK}/export.ini"
check "the export holds no private key" bash -c "! grep -q 'PRIVATE KEY' '${WORK}/export.ini'"

new_home importer
mkdir -p "$HOME/Projects/work"
# The key was copied across, so nothing needs generating.
cp "${WORK}/exporter/.ssh/id_ed25519_work" "${WORK}/exporter/.ssh/id_ed25519_work.pub" "$HOME/.ssh/"
profiles_import "${WORK}/export.ini" >/dev/null 2>&1 </dev/null
check "import recreated the account" test "$(profiles_get work email)" = "me@work.dev"
check "import kept the folder" test "$(profiles_get_all work folder)" = "~/Projects/work"
check "import wrote the Host block" ident_has_host_block github-work
check "import wrote the identity map" grep -q "^github-work|Me Work|me@work.dev|" "$IDENTITIES_FILE"
check "the imported profile is complete" test "$(ident_probe github-work)" = "ICSK"
git init -q "$HOME/Projects/work/site"
check "and the folder rule works on the new machine" test "$(email_in "$HOME/Projects/work/site")" = "me@work.dev"

echo ""
if [ "$FAILS" -gt 0 ]; then
  echo "profiles: ${FAILS} check(s) failed"
  exit 1
fi
echo "profiles: every check passed"
