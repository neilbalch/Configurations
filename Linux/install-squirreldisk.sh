#!/usr/bin/env bash
# Install the latest SquirrelDisk AppImage for this architecture.
# https://github.com/adileo/squirreldisk/releases
# The desktop Linux asset is SquirrelDisk-x86_64.AppImage. An aarch64
# AppImage uses the same name with aarch64 when that release publishes one.
set -euo pipefail

INSTALL_DIR="${HOME}/.local/opt/SquirrelDisk"
BIN_DIR="${HOME}/.local/bin"
DESKTOP_DIR="${HOME}/.local/share/applications"
API_URL="https://api.github.com/repos/adileo/squirreldisk/releases/latest"

die() {
  echo "$*" >&2
  exit 1
}

command -v curl >/dev/null 2>&1 || die "Missing required command: curl"
command -v dpkg >/dev/null 2>&1 || die "This installer needs dpkg."

arch="$(dpkg --print-architecture)"
case "$arch" in
  amd64) asset="SquirrelDisk-x86_64.AppImage" ;;
  arm64) asset="SquirrelDisk-aarch64.AppImage" ;;
  *) die "Unsupported dpkg architecture: ${arch}" ;;
esac

workdir="$(mktemp -d /var/tmp/squirreldisk.XXXXXX)"
trap 'rm -rf "$workdir"' EXIT

echo "Looking up the latest SquirrelDisk release."
curl --proto '=https' --tlsv1.2 -fsSL \
  -H "Accept: application/vnd.github+json" \
  -H "User-Agent: squirreldisk-installer" \
  -o "${workdir}/release.json" \
  "$API_URL"

tag="$(sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' "${workdir}/release.json" | head -n 1)"
[[ -n "$tag" ]] || die "Could not read the latest SquirrelDisk release."

url="$(grep -o "https://github.com/adileo/squirreldisk/releases/download/${tag}/${asset}" "${workdir}/release.json" | head -n 1 || true)"
[[ -n "$url" ]] || die "The ${tag} release has no ${asset}."

appimage="${workdir}/${asset}"
echo "Downloading ${url}"
curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 -o "$appimage" "$url"

# Type 2 AppImages store the AI\x02 magic in the ELF header at byte 8.
magic="$(od -An -t x1 -N 3 -j 8 "$appimage" | tr -d ' \n')"
[[ "$magic" == "414902" ]] || die "Download is not an AppImage: ${appimage}"

# Type 2 AppImages mount through libfuse2. fusermount3 is not enough.
if ! command -v fusermount >/dev/null 2>&1; then
  echo "Installing libfuse2t64 so the AppImage can mount."
  if [[ "$(id -u)" -eq 0 ]]; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y libfuse2t64
  else
    sudo -v
    sudo apt-get update
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y libfuse2t64
  fi
fi

mkdir -p "$INSTALL_DIR" "$BIN_DIR" "$DESKTOP_DIR"
# mv replaces the directory entry while a running copy keeps the old inode.
cp -a "$appimage" "${INSTALL_DIR}/SquirrelDisk.AppImage.new"
chmod 755 "${INSTALL_DIR}/SquirrelDisk.AppImage.new"
mv -f "${INSTALL_DIR}/SquirrelDisk.AppImage.new" "${INSTALL_DIR}/SquirrelDisk.AppImage"
ln -sfn "${INSTALL_DIR}/SquirrelDisk.AppImage" "${BIN_DIR}/squirreldisk"

icon="${INSTALL_DIR}/squirreldisk.png"
icon_field="drive-harddisk"
if curl --proto '=https' --tlsv1.2 -fsSL --retry 3 --retry-delay 2 \
  -o "$icon" \
  "https://raw.githubusercontent.com/adileo/squirreldisk/${tag}/assets/icon/icon-256.png"; then
  icon_field="$icon"
else
  rm -f "$icon"
fi

# .desktop file is what KDE scans to populate the menu and KRunner.
# Exec points at the AppImage so its own updater replaces this file.
cat > "${DESKTOP_DIR}/squirreldisk.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=SquirrelDisk
Comment=See what's using your disk space and clean it up
Exec=${INSTALL_DIR}/SquirrelDisk.AppImage
Icon=${icon_field}
Terminal=false
Categories=Utility;System;FileTools;
EOF
chmod +x "${DESKTOP_DIR}/squirreldisk.desktop"

# Plasma 6 uses kbuildsycoca6; older Plasma 5 used kbuildsycoca5.
command -v kbuildsycoca6 >/dev/null && kbuildsycoca6 --noincremental &>/dev/null || true
command -v kbuildsycoca5 >/dev/null && kbuildsycoca5 --noincremental &>/dev/null || true

echo "Installed SquirrelDisk ${tag}."
echo "Launch it from the menu or with squirreldisk."
