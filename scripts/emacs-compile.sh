#!/usr/bin/env bash
# Container side of build-emacs.sh: compiles Emacs (Lucid, X11, native-comp) and writes the staged install tree
# (DESTDIR, prefix /opt/<name>) plus build metadata to /out/stage.tar. Runs inside debian:testing.
# CI caches the result keyed on this file's hash, so touch this file only when the *compilation* changes; packaging
# (control file, desktop files, units, ...) lives in build-emacs.sh. After a library soname transition in testing,
# edit this file (bump COMPILE_REV) to force a recompile.
COMPILE_REV=1
BASE_URL=https://ftp.gnu.org/gnu/emacs
TRUNK_REPO=https://github.com/emacs-mirror/emacs.git
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
case $FLAVOR in
  stable) name=emacs-lucid ;;
  trunk) name=emacs-trunk ;;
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
else
  git clone -q --depth 1 "$TRUNK_REPO" emacs-trunk
  src=/build/emacs-trunk
  sha=$(git -C "$src" rev-parse --short=12 HEAD)
  (cd "$src" && ./autogen.sh >/dev/null 2>&1)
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

# build metadata consumed by build-emacs.sh when packaging
mkdir -p "$root/.meta"
echo "$deps" > "$root/.meta/deps"
echo "${sha:-}" > "$root/.meta/sha"
tar -C "$root" -cf /out/stage.tar .
chown "$HOST_UID:$HOST_GID" /out/stage.tar
echo "compiled $name $DEBVER (compile rev $COMPILE_REV)"
