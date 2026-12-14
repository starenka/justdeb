#!/usr/bin/env bash
# Compiles GNU Emacs (Lucid toolkit, X11, native-comp) from source, amd64 only, into a deb:
#   stable -> emacs-lucid  latest release tarball from ftp.gnu.org (same name as Debian's package; pin this repo to win)
#   trunk  -> emacs-trunk  git master (GitHub mirror), versioned per ISO week so it is rebuilt weekly, not daily
# The build runs in a debian:testing container, so the debs link against testing's libs (and only install on testing:
# a soname transition in testing needs a COMPILE_REV bump in emacs-compile.sh to recompile, plus a DEB_REVISION bump).
# Compilation lives in emacs-compile.sh (cached in CI); this script only packages the staged tree, so packaging
# changes never recompile.
#
#   scripts/build-emacs.sh --version stable|trunk   print the deb version that would be built
#   scripts/build-emacs.sh stable|trunk [OUTDIR]    build into OUTDIR (default ./out); needs docker
set -euo pipefail

BASE_URL=https://ftp.gnu.org/gnu/emacs
TRUNK_CONFIGURE_AC=https://raw.githubusercontent.com/emacs-mirror/emacs/master/configure.ac
DEB_REVISION=4 # bump when packaging (not upstream) changes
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


flavor=${1:-}
debver=$(deb_version "$flavor")
cd "$(dirname "$0")/.."
out=$(realpath -m "${2:-out}")
mkdir -p "$out"
case $flavor in
  stable)
    name=emacs-lucid prio=50
    desc="GNU Emacs ${debver%-*}, upstream release built from source (Lucid toolkit)"
    provides=$'Provides: emacsen\nReplaces: emacs-common, emacs-gtk, emacs-nox' ;;
  trunk)
    name=emacs-trunk prio=30 provides=
    desc= ;; # needs the commit sha, filled in below
esac

# ---- compile (slow, docker): scripts/emacs-compile.sh in a debian:testing container -> stage.tar -------------------
# The staged tree is cached in $STAGE_CACHE per upstream version; CI caches that dir keyed on emacs-compile.sh's hash,
# so packaging-only changes (everything below) never recompile.
cache=$(realpath -m "${STAGE_CACHE:-.cache/emacs/$flavor}")
stage=$cache/stage-${debver%-*}.tar
if [[ ! -f $stage ]]; then
  rm -rf "$cache"; mkdir -p "$cache/work"
  docker run --rm -e "FLAVOR=$flavor" -e "DEBVER=$debver" -e "HOST_UID=$(id -u)" -e "HOST_GID=$(id -g)" \
    -v "$PWD/scripts/emacs-compile.sh:/emacs-compile.sh:ro" -v "$cache/work:/out" \
    debian:testing bash /emacs-compile.sh
  mv "$cache/work/stage.tar" "$stage"; rmdir "$cache/work"
fi

# ---- package (fast, no docker) ---------------------------------------------------------------------------------
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
tar -xf "$stage" -C "$root"
deps=$(<"$root/.meta/deps")
sha=$(<"$root/.meta/sha")
rm -rf "$root/.meta"
[[ -n $desc ]] || desc="GNU Emacs development snapshot (master @ $sha), built from source (Lucid toolkit)"

mkdir -p "$root/DEBIAN" "$root/usr/bin"
ln -s "/opt/$name/bin/emacs" "$root/usr/bin/$name"

# Desktop integration, mimicking Debian's emacs-common/emacs-gtk: systemd user unit, launchers, icons, appstream data
# live under /usr (real files, so dpkg's icon/desktop triggers see them). Only the stable flavor ships them: trunk
# would collide with it (and with Debian's emacs-*) on the same paths.
if [[ $flavor == stable ]]; then
  opt=$root/opt/$name
  install -d "$root/usr/lib/systemd/user" "$root/usr/share/applications" "$root/usr/share/metainfo"
  mv "$opt/lib/systemd/user/emacs.service" "$root/usr/lib/systemd/user/emacs.service"
  rmdir -p --ignore-fail-on-non-empty "$opt/lib/systemd/user"
  mv "$opt/share/icons" "$root/usr/share/icons"
  mv "$opt/share/metainfo/emacs.metainfo.xml" "$root/usr/share/metainfo/"
  rm -f "$root/usr/share/icons/hicolor/scalable/apps/emacs.ico" # Windows icon, not part of an icon theme
  # upstream's emacsclient.desktop hardcodes $DISPLAY and /opt; use Debian's (always a new GUI frame, go via alternatives)
  cat > "$root/usr/share/applications/emacsclient.desktop" <<'EOF'
[Desktop Entry]
Name=Emacs (Client)
GenericName=Text Editor
Comment=Edit text
MimeType=text/english;text/plain;text/x-makefile;text/x-c++hdr;text/x-c++src;text/x-chdr;text/x-csrc;text/x-java;text/x-moc;text/x-pascal;text/x-tcl;text/x-tex;application/x-shellscript;text/x-c;text/x-c++;x-scheme-handler/org-protocol;
Exec=/usr/bin/emacsclient --alternate-editor= --create-frame %F
Icon=emacs
Type=Application
Terminal=false
Categories=Development;TextEditor;
StartupNotify=true
StartupWMClass=Emacs
Keywords=emacsclient;
Actions=new-window;new-instance;

[Desktop Action new-window]
Name=New Window
Exec=/usr/bin/emacsclient --alternate-editor= --create-frame %F

[Desktop Action new-instance]
Name=New Instance
Exec=emacs %F
EOF
  # the rest: upstream's files, with /opt paths pointed at the alternatives
  for d in emacs emacs-mail emacsclient-mail; do
    sed -e "s|/opt/$name/bin/emacsclient|/usr/bin/emacsclient|g" -e 's|^Exec=emacsclient |Exec=/usr/bin/emacsclient |' \
      "$opt/share/applications/$d.desktop" > "$root/usr/share/applications/$d.desktop"
  done
  rm -rf "$opt/share/applications"
  # Debian compat, standing in for emacs-common's site-start.el. The package registers as emacsen-common flavor
  # "emacs-lucid" (see the maintainer scripts below), so add-on packages (dictionaries-common, elpa-*, ...) install
  # their Lisp into /usr/share/emacs-lucid/site-lisp; those that just drop files into /usr/share/emacs/site-lisp
  # (festival, figlet, ...) and the snippets in /etc/emacs/site-start.d are picked up too.
  install -d "$opt/share/emacs/site-lisp"
  # emacsen-common requires the flavor to ship these (its install script cd's into the first)
  install -d "$root/usr/share/$name/site-lisp" "$root/etc/$name/site-start.d"
  cat > "$opt/share/emacs/site-lisp/site-start.el" <<'EOF'
;;; site-start.el --- Debian add-on package integration  -*- lexical-binding: t -*-
(defconst debian-emacs-flavor 'emacs-lucid "The emacsen-common flavor this Emacs is registered as.")
(defvar flavor debian-emacs-flavor) ; read by some add-on snippets (latex-cjk)
(when (file-exists-p "/usr/share/emacsen-common/debian-startup.el")
  (load "/usr/share/emacsen-common/debian-startup" nil t)
  ;; Debian policy: /usr/local/share/<flavor>/site-lisp, then /usr/share/<flavor>/site-lisp; add-ons are inserted after
  ;; the /usr/local entry (this /opt build has none by default).
  (push "/usr/local/share/emacs-lucid/site-lisp" load-path)
  (debian-pkg-add-load-path-item "/usr/share/emacs/site-lisp")
  (debian-pkg-add-load-path-item "/usr/share/emacs-lucid/site-lisp")
  (apply #'debian-run-directories
         (seq-filter #'file-directory-p '("/etc/emacs-lucid/site-start.d" "/etc/emacs/site-start.d"))))
EOF
fi
stable_deps=; [[ $flavor == stable ]] && stable_deps=", emacsen-common (>= 3.0.0)"
cat > "$root/DEBIAN/control" <<EOF
Package: $name
Version: $debver
Architecture: amd64
Section: editors
Priority: optional
Maintainer: $MAINTAINER
Installed-Size: $(du -sk "$root/opt" | cut -f1)
Depends: $deps${stable_deps}
${provides}
Homepage: https://www.gnu.org/software/emacs/
Description: $desc
 Native-compiled (AOT), with tree-sitter, SQLite and dynamic modules.
 Installed under /opt/$name and registered with update-alternatives
 as emacs/emacsclient (priority $prio); also available as /usr/bin/$name.
 The stable flavor also ships the systemd user unit, launchers and icons under /usr.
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
if [[ $flavor == stable ]]; then # register with emacsen-common so Debian add-on packages install for this flavor
  cat > "$root/DEBIAN/preinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = install ] || [ "\$1" = upgrade ]; then
  /usr/lib/emacsen-common/emacs-install --preinst $name
fi
EOF
  sed -i '/^fi$/i\  /usr/lib/emacsen-common/emacs-install --postinst '"$name" "$root/DEBIAN/postinst"
  sed -i '/^fi$/i\  /usr/lib/emacsen-common/emacs-remove --prerm '"$name" "$root/DEBIAN/prerm"
  chmod 755 "$root/DEBIAN/preinst"
fi
chmod 755 "$root/DEBIAN/postinst" "$root/DEBIAN/prerm"
chmod -R go-w "$root" # the host umask may be group-writable; the deb must not be
dpkg-deb --root-owner-group -Zxz --build "$root" "$out/${name}_${debver}_amd64.deb" >/dev/null
echo "built ${name}_${debver}_amd64.deb"
