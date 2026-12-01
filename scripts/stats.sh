#!/usr/bin/env bash
# Download counts per release and per file, from the GitHub API. The only
# usage number ipile has: it ships no telemetry and never will, since a
# tool that handles SSH keys should not phone home.
#
# Usage: scripts/stats.sh [owner/repo]

set -euo pipefail

REPO="${1:-Zunetra/ipile}"

command -v gh >/dev/null 2>&1 || {
  echo "Needs the gh CLI."
  exit 1
}

gh api --paginate "repos/${REPO}/releases" --jq '
  .[] | "\(.tag_name)\t\(.published_at[0:10])\t" +
    ([.assets[] | "\(.name)=\(.download_count)"] | join("  "))
' | while IFS="$(printf '\t')" read -r tag date assets; do
  total=0
  for a in $assets; do total=$((total + ${a##*=})); done
  printf '%-10s %s  %6d downloads   %s\n' "$tag" "$date" "$total" "$assets"
done

echo ""
echo "installer.sh counts are installs and reinstalls. ipile.tar.gz also counts"
echo "every 'ipile update'. Neither identifies anyone."
