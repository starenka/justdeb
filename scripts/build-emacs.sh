#!/usr/bin/env bash
# Compiles GNU Emacs (Lucid toolkit, X11, native-comp) from source, amd64 only, into a deb:
#   stable -> emacs-lucid  latest release tarball from ftp.gnu.org (same name as Debian's package; pin this repo to win)
#   trunk  -> emacs-trunk  git master (GitHub mirror), versioned per ISO week so it is rebuilt weekly, not daily
# The build runs in a debian:testing container, so the debs link against testing's libs (and only install on testing:
# a soname transition in testing needs a DEB_REVISION bump to rebuild).
#
#   scripts/build-emacs.sh --version stable|trunk   print the deb version that would be built
#   scripts/build-emacs.sh stable|trunk [OUTDIR]    build into OUTDIR (default ./out); needs docker
set -euo pipefail

BASE_URL=https://ftp.gnu.org/gnu/emacs
TRUNK_REPO=https://github.com/emacs-mirror/emacs.git
TRUNK_CONFIGURE_AC=https://raw.githubusercontent.com/emacs-mirror/emacs/master/configure.ac
DEB_REVISION=1 # bump when packaging (not upstream) changes
# Debian maintainer field; set MAINTAINER in the environment to override
MAINTAINER=${MAINTAINER:-APT mirror <apt-mirror@localhost>}

latest_release() {
  curl -fsSL "$BASE_URL/" | grep -oE 'emacs-[0-9]+\.[0-9]+(\.[0-9]+)?\.tar\.xz' |
    sed -E 's/^emacs-//; s/\.tar\.xz$//' | sort -uV | tail -n1
}

trunk_base() {
  curl -fsSL "$TRUNK_CONFIGURE_AC" | sed -n 's/^AC_INIT(\[GNU Emacs\], *\[\([^]]*\)\].*/\1/p' | head -n1
}

# deb_version FLAVOR
deb_version() {
  local v
  case $1 in
    stable) v=$(latest_release) ;;
    trunk) v=$(trunk_base)+git$(date -u +%Gw%V) ;;
    *) echo "usage: $0 [--version] stable|trunk [OUTDIR]" >&2; exit 2 ;;
  esac
  [[ -n ${v%%+*} ]] || { echo "could not determine $1 version" >&2; exit 1; }
  echo "$v-$DEB_REVISION"
}

if [[ ${1:-} == --version ]]; then deb_version "${2:-}"; exit 0; fi

# ---- host side: hand over to a trixie container --------------------------------------------------------------
if [[ -z ${IN_CONTAINER:-} ]]; then
  flavor=${1:-}
  debver=$(deb_version "$flavor")
  cd "$(dirname "$0")/.."
  out=$(realpath -m "${2:-out}")
  mkdir -p "$out"
  docker run --rm -e IN_CONTAINER=1 -e "FLAVOR=$flavor" -e "DEBVER=$debver" -e "MAINTAINER=$MAINTAINER" \
    -e "HOST_UID=$(id -u)" -e "HOST_GID=$(id -g)" \
    -v "$PWD/scripts/build-emacs.sh:/build-emacs.sh:ro" -v "$out:/out" \
    debian:testing bash /build-emacs.sh
  exit 0
fi

# ---- container side -------------------------------------------------------------------------------------------
export DEBIAN_FRONTEND=noninteractive
case $FLAVOR in
  stable) name=emacs-lucid prio=50 ;;
  trunk) name=emacs-trunk prio=30 ;;
esac
upstream=${DEBVER%-*}
upstream=${upstream%%+*} # release number, or trunk's base version

sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources
apt-get update -qq
apt-get install -y -qq --no-install-recommends build-essential curl ca-certificates gpgv xz-utils dpkg-dev texinfo \
  git autoconf automake >/dev/null
# build-dep of Debian's own emacs covers the long tail of -dev packages; add what newer emacs may need on top
apt-get build-dep -y -qq emacs >/dev/null
apt-get install -y -qq --no-install-recommends libxaw7-dev libtree-sitter-dev libsqlite3-dev \
  "libgccjit-$(gcc -dumpversion | cut -d. -f1)-dev" >/dev/null

mkdir -p /build && cd /build
if [[ $FLAVOR == stable ]]; then
  curl -fsSLO "$BASE_URL/emacs-$upstream.tar.xz"
  curl -fsSLO "$BASE_URL/emacs-$upstream.tar.xz.sig"
  curl -fsSLO https://ftp.gnu.org/gnu/gnu-keyring.gpg
  gpgv --keyring ./gnu-keyring.gpg "emacs-$upstream.tar.xz.sig" "emacs-$upstream.tar.xz"
  tar -xf "emacs-$upstream.tar.xz"
  src=/build/emacs-$upstream
  desc="GNU Emacs $upstream, upstream release built from source (Lucid toolkit)"
  provides="Provides: emacsen"
else
  git clone -q --depth 1 "$TRUNK_REPO" emacs-trunk
  src=/build/emacs-trunk
  sha=$(git -C "$src" rev-parse --short=12 HEAD)
  (cd "$src" && ./autogen.sh >/dev/null 2>&1)
  desc="GNU Emacs development snapshot (master @ $sha), built from source (Lucid toolkit)"
  provides=
fi

mkdir -p /build/obj && cd /build/obj
"$src/configure" --prefix="/opt/$name" --with-x --with-x-toolkit=lucid \
  --with-native-compilation=aot --with-tree-sitter --with-sqlite3 --with-modules --with-gnutls \
  --without-pop --with-file-notification=inotify CFLAGS='-O2 -pipe'
make -j"$(nproc)" >/dev/null
root=/build/stage
make install-strip DESTDIR="$root" >/dev/null

# dpkg-shlibdeps wants a debian/control; give it a throwaway one
mkdir -p /build/shl/debian && printf 'Source: x\n\nPackage: x\nArchitecture: any\n' > /build/shl/debian/control
elfs=()
while IFS= read -r f; do elfs+=("-e$f"); done < <(find "$root/opt/$name" -type f -perm -u+x -exec sh -c \
  'for f; do head -c4 "$f" | grep -q "^.ELF" && echo "$f"; done' _ {} +)
deps=$(cd /build/shl && dpkg-shlibdeps -O "${elfs[@]}" 2>/dev/null | sed 's/^shlibs:Depends=//')

mkdir -p "$root/DEBIAN" "$root/usr/bin"
ln -s "/opt/$name/bin/emacs" "$root/usr/bin/$name"
cat > "$root/DEBIAN/control" <<EOF
Package: $name
Version: $DEBVER
Architecture: amd64
Section: editors
Priority: optional
Maintainer: $MAINTAINER
Installed-Size: $(du -sk "$root/opt" | cut -f1)
Depends: $deps
${provides}
Homepage: https://www.gnu.org/software/emacs/
Description: $desc
 Native-compiled (AOT), with tree-sitter, SQLite and dynamic modules.
 Installed under /opt/$name and registered with update-alternatives
 as emacs/emacsclient (priority $prio); also available as /usr/bin/$name.
EOF
sed -i '/^$/d' "$root/DEBIAN/control" # drop the empty line left by an unused Provides
cat > "$root/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = configure ]; then
  update-alternatives --install /usr/bin/emacs emacs /opt/$name/bin/emacs $prio \\
    --slave /usr/bin/emacsclient emacsclient /opt/$name/bin/emacsclient
fi
EOF
cat > "$root/DEBIAN/prerm" <<EOF
#!/bin/sh
set -e
if [ "\$1" = remove ] || [ "\$1" = deconfigure ]; then
  update-alternatives --remove emacs /opt/$name/bin/emacs
fi
EOF
chmod 755 "$root/DEBIAN/postinst" "$root/DEBIAN/prerm"
dpkg-deb --root-owner-group -Zxz --build "$root" "/out/${name}_${DEBVER}_amd64.deb" >/dev/null
chown "$HOST_UID:$HOST_GID" "/out/${name}_${DEBVER}_amd64.deb"
echo "built ${name}_${DEBVER}_amd64.deb"
