#!/usr/bin/env bash
# Usage: package.sh <bundle_dir> <out_dir> <version> <name_suffix>
# Produces BragiMint-<suffix>.{tar.gz,deb,AppImage} in <out_dir>.
set -euo pipefail
BUNDLE="$(realpath "$1")"; OUT="$(mkdir -p "$2" && realpath "$2")"; VERSION="$3"; SUFFIX="$4"
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(realpath "$HERE/../..")"
APP_ID=io.github.chuwuyo.bragimint
DESKTOP="$HERE/$APP_ID.desktop"
ICON256="$ROOT/assets/images/Logos/256.png"; ICON512="$ROOT/assets/images/Logos/512.png"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# tar.gz
mkdir -p "$WORK/tar/BragiMint"
cp -a "$BUNDLE/." "$WORK/tar/BragiMint/"
cp "$DESKTOP" "$WORK/tar/BragiMint/"; cp "$ICON512" "$WORK/tar/BragiMint/icon.png"
tar -C "$WORK/tar" -czf "$OUT/BragiMint-$SUFFIX.tar.gz" BragiMint

# deb
D="$WORK/deb"
mkdir -p "$D/DEBIAN" "$D/opt/bragimint" "$D/usr/bin" "$D/usr/share/applications" \
  "$D/usr/share/icons/hicolor/256x256/apps" "$D/usr/share/icons/hicolor/512x512/apps"
cp -a "$BUNDLE/." "$D/opt/bragimint/"
ln -s /opt/bragimint/bragimint "$D/usr/bin/bragimint"
cp "$DESKTOP" "$D/usr/share/applications/$APP_ID.desktop"
cp "$ICON256" "$D/usr/share/icons/hicolor/256x256/apps/$APP_ID.png"
cp "$ICON512" "$D/usr/share/icons/hicolor/512x512/apps/$APP_ID.png"
cat > "$D/DEBIAN/control" <<EOF
Package: bragimint
Version: $VERSION
Section: sound
Priority: optional
Architecture: amd64
Maintainer: ChuwuYo <noreply@github.com>
Installed-Size: $(du -sk "$D/opt" "$D/usr" | awk '{s+=$1} END {print s}')
Depends: libgtk-3-0, libblkid1, liblzma5, libfontconfig1, xdg-utils
Recommends: ffmpeg, xdg-desktop-portal, xdg-desktop-portal-gtk | xdg-desktop-portal-kde | xdg-desktop-portal-gnome, fontconfig, libc-gconv-modules-extra
Description: Audio metadata, lyrics and transcoding toolbox
 BragiMint edits audio tags, matches lyrics and converts audio files.
EOF
dpkg-deb --build --root-owner-group "$D" "$OUT/BragiMint-$SUFFIX.deb" >/dev/null

# AppImage
A="$WORK/AppDir"
mkdir -p "$A/usr/bin"
cp -a "$BUNDLE/." "$A/usr/bin/"
cp "$DESKTOP" "$A/$APP_ID.desktop"; cp "$ICON512" "$A/$APP_ID.png"
ln -s "$APP_ID.png" "$A/.DirIcon"
printf '#!/bin/sh\nHERE="$(dirname "$(readlink -f "$0")")"\nexec "$HERE/usr/bin/bragimint" "$@"\n' > "$A/AppRun"
chmod +x "$A/AppRun"
APPIMAGETOOL_VERSION=1.9.1
APPIMAGETOOL_SHA256=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
TOOL="$WORK/appimagetool"
curl -fsSL -o "$TOOL" "https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_VERSION}/appimagetool-x86_64.AppImage"
echo "${APPIMAGETOOL_SHA256}  ${TOOL}" | sha256sum -c -
chmod +x "$TOOL"
ARCH=x86_64 "$TOOL" --appimage-extract-and-run "$A" "$OUT/BragiMint-$SUFFIX.AppImage" >/dev/null