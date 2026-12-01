#!/usr/bin/env bash
# Builds ipile_<version>_all.deb from the tarball build-and-install.sh made.
#
# Layout: everything under /usr/share/ipile, with /usr/bin/ipile pointing
# at the dispatcher. The dispatcher follows that symlink back to
# /usr/share/ipile, and because only root can write there it keeps its
# state in ~/.local/state/ipile. A .packaged file tells `ipile update` to
# point at apt rather than replace files apt owns.
#
# Usage: packaging/build-deb.sh   (run build-and-install.sh first)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARBALL="${ROOT}/ipile.tar.gz"
VERSION="$(tr -d '[:space:]' <"${ROOT}/version.txt")"
DEB_VERSION="${VERSION#v}"
OUT="${ROOT}/ipile_${DEB_VERSION}_all.deb"

[ -f "$TARBALL" ] || {
  echo "No ipile.tar.gz. Run build-and-install.sh first."
  exit 1
}
command -v dpkg-deb >/dev/null 2>&1 || {
  echo "dpkg-deb is not installed."
  exit 1
}

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "${STAGE}/usr/share/ipile" "${STAGE}/usr/bin" "${STAGE}/DEBIAN"
tar -xzf "$TARBALL" -C "${STAGE}/usr/share/ipile"
printf 'apt\n' >"${STAGE}/usr/share/ipile/.packaged"
ln -s ../share/ipile/bin/ipile "${STAGE}/usr/bin/ipile"

cat >"${STAGE}/DEBIAN/control" <<EOF
Package: ipile
Version: ${DEB_VERSION}
Section: devel
Priority: optional
Architecture: all
Depends: bash (>= 3.2), git, curl, openssh-client
Recommends: gh
Maintainer: Zunetra <noreply@github.com>
Homepage: https://github.com/Zunetra/ipile
Description: Machine bootstrap and git completion
 Toolchains, git identities, SSH keys, commit signing that verifies,
 hooks that chain to your repositories' own, and global editor configs.
 Every step is skippable, safe to re-run, and backed up before it writes.
EOF

dpkg-deb --build --root-owner-group "$STAGE" "$OUT" >/dev/null
echo "Built ${OUT}"
