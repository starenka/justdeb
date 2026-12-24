#!/usr/bin/env bash
# Compares upstream versions with what the published repo serves.
# Prints "changed=true" or "changed=false" (suitable for $GITHUB_OUTPUT).
# Any failure to read the published repo counts as changed.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

URL=${1:-https://starenka.github.io/justdeb}

want=$(scripts/build-debs.sh --versions) || { echo "changed=true"; exit 0; }

for arch in amd64 arm64; do
  # emacs is amd64-only
  want_arch=$want
  [[ $arch == amd64 ]] || want_arch=$(grep -v '^emacs-' <<<"$want")
  have=$(curl -fsSL "$URL/dists/stable/main/binary-$arch/Packages" 2>/dev/null |
    awk '/^Package:/{p=$2} /^Version:/{print p, $2}' | sort)
  if [[ $have != "$want_arch" ]]; then
    echo "published $arch differs from upstream:" >&2
    diff <(echo "$have") <(echo "$want_arch") >&2 || true
    echo "changed=true"; exit 0
  fi
done
echo "changed=false"
