#!/usr/bin/env bash
# Install Claude Desktop from Anthropic's apt repository.
# This is the desktop app, not the Claude Code command-line tool.
# https://claude.com/docs/desktop/install
set -euo pipefail

KEY_URL="https://downloads.claude.ai/claude-desktop/key.asc"
KEY_PATH="/usr/share/keyrings/claude-desktop-archive-keyring.asc"
LIST_PATH="/etc/apt/sources.list.d/claude-desktop.list"
EXPECTED_FPR="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE"
SOURCE_LINE="deb [arch=amd64,arm64 signed-by=${KEY_PATH}] https://downloads.claude.ai/claude-desktop/apt/stable stable main"

die() {
  echo "$*" >&2
  exit 1
}

as_root() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  else
    sudo "$@"
  fi
}

command -v curl >/dev/null 2>&1 || die "Missing required command: curl"
command -v gpg >/dev/null 2>&1 || die "Missing required command: gpg"
command -v apt-get >/dev/null 2>&1 || die "This installer needs apt."
command -v dpkg >/dev/null 2>&1 || die "This installer needs dpkg."

arch="$(dpkg --print-architecture)"
case "$arch" in
  amd64|arm64) ;;
  *) die "Unsupported dpkg architecture: ${arch}" ;;
esac

if [[ "$(id -u)" -ne 0 ]]; then
  sudo -v
fi

work="$(mktemp -d /var/tmp/claude-desktop.XXXXXX)"
trap 'rm -rf "$work"' EXIT
key="${work}/claude-desktop-archive-keyring.asc"

echo "Downloading the Claude Desktop signing key."
curl --proto '=https' --tlsv1.2 -fsSL --retry 3 --retry-delay 2 -o "$key" "$KEY_URL"
fpr="$(gpg --show-keys --with-colons "$key" | awk -F: '/^fpr:/ {print $10; exit}')"
[[ "$fpr" == "$EXPECTED_FPR" ]] || die "Claude Desktop key fingerprint is ${fpr}, expected ${EXPECTED_FPR}"

echo "Adding the Claude Desktop apt repository."
as_root install -m 644 "$key" "$KEY_PATH"
printf '%s\n' "$SOURCE_LINE" | as_root tee "$LIST_PATH" >/dev/null
as_root apt-get update
echo "Installing claude-desktop."
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y claude-desktop
echo "Installed Claude Desktop."
