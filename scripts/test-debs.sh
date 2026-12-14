#!/usr/bin/env bash
# Installs the built .debs in a clean container and runs each binary.
# Usage: scripts/test-debs.sh [ARCH] [IMAGE]   (defaults: host arch, debian:testing)
set -euo pipefail
cd "$(dirname "$0")/.."

arch=${1:-$(dpkg --print-architecture)}
image=${2:-debian:testing}

compgen -G "out/*_${arch}.deb" >/dev/null || { echo "no out/*_${arch}.deb; run 'just build'" >&2; exit 1; }

docker run --rm --platform "linux/$arch" -v "$PWD/out:/debs:ro" "$image" bash -euo pipefail -c '
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq /debs/*_'"$arch"'.deb /debs/*_all.deb >/dev/null
  fail=0
  cmds=("uv --version" "uvx --version" "bun --version" "bunx --version" "lazygit --version"
        "lazydocker --version" "lazyjira --version" "just --version" "ruff --version" "deno --version" "prek --version" "nicotine --version"
        "mitmproxy --version" "mitmdump --version" "mitmweb --version")
  if [ '"$arch"' = amd64 ]; then
    cmds+=("emacs --version" "emacsclient --version" "emacs-lucid --version"           "emacs --batch --eval=(princ(native-comp-available-p))"
          "test -f /usr/lib/systemd/user/emacs.service" "test -f /usr/share/applications/emacsclient.desktop"
          "test -f /usr/share/icons/hicolor/scalable/apps/emacs.svg")
  fi
  for cmd in "${cmds[@]}"; do
    if out=$($cmd 2>&1 | head -n1); then printf "ok    %-22s %s\n" "$cmd" "$out"
    else printf "FAIL  %-22s %s\n" "$cmd" "$out"; fail=1; fi
  done
  exit $fail
'
