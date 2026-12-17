#!/usr/bin/env bash
# Install the Grok Build command-line tool.
# https://grok.com/product/build documents this installer:
#   curl -fsSL https://grok.com/product/build/install.sh | bash
# The script is saved and then run, instead of being piped into a shell.
set -euo pipefail

INSTALL_URL="https://grok.com/product/build/install.sh"

die() {
  echo "$*" >&2
  exit 1
}

command -v curl >/dev/null 2>&1 || die "Missing required command: curl"

work="$(mktemp -d /var/tmp/grok-build-cli.XXXXXX)"
trap 'rm -rf "$work"' EXIT
script="${work}/install.sh"

echo "Downloading ${INSTALL_URL}"
curl --proto '=https' --tlsv1.2 -fsSL --retry 3 --retry-delay 2 -o "$script" "$INSTALL_URL"
head -n 1 "$script" | grep -q '^#!' || die "Download is not a shell script: ${INSTALL_URL}"

echo "Installing the Grok Build CLI."
bash "$script"
echo "Installed the Grok Build CLI."
