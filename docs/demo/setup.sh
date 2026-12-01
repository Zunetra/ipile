# Sourced by demo.tape before recording starts, out of shot. Builds a
# throwaway machine: a fake HOME with two made-up accounts and their keys,
# and ipile installed into it from this checkout. Nothing real appears in
# the recording, and nothing outside /tmp/ipile-demo is touched.

REPO="$(pwd)"
DEMO="/tmp/ipile-demo"
rm -rf "$DEMO"
mkdir -p "$DEMO/home/.ssh" "$DEMO/release"
chmod 700 "$DEMO/home/.ssh"

export HOME="$DEMO/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
unset SSH_AUTH_SOCK

(cd "$REPO" && IPILE_BASE_URL="file://$DEMO/release" bash build-and-install.sh >/dev/null 2>&1)
cp "$REPO"/ipile.tar.gz "$REPO"/SHA256SUMS "$REPO"/version.txt "$REPO"/installer.sh "$DEMO/release/"
export IPILE_BASE_URL="file://$DEMO/release"
sh "$DEMO/release/installer.sh" >/dev/null 2>&1
export PATH="$HOME/.local/bin:$PATH"

for a in personal work; do
  ssh-keygen -q -t ed25519 -N "" -C "jane@${a}.example" -f "$HOME/.ssh/id_ed25519_${a}"
done
mkdir -p "$HOME/.config/ipile" "$HOME/Projects/work"
cat >"$HOME/.config/ipile/profiles" <<'EOF'
[profile "personal"]
	name = Jane Doe
	email = jane@personal.example
	host = github.com
	username = janedoe
	key = ~/.ssh/id_ed25519_personal
[profile "work"]
	name = Jane Doe
	email = jane@work.example
	host = github.com
	username = jane-at-work
	key = ~/.ssh/id_ed25519_work
	folder = ~/Projects/work
[default]
	profile = personal
EOF
ipile git sync >/dev/null 2>&1
git init -q "$HOME/Projects/work/api"
cd "$HOME" || return
PS1='\[\e[35m\]~\[\e[0m\] $ '
