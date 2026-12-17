#!/usr/bin/env bash
# First install of the ChatGPT desktop .deb for this machine.
# ChatGPT publishes a stable latest package from https://chatgpt.com/download/.
set -euo pipefail

CHATGPT_LATEST="https://persistent.oaistatic.com/codex-app-prod/linux/deb/latest"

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

workdir="$(mktemp -d /var/tmp/chatgpt.XXXXXX)"
trap 'rm -rf "$workdir"' EXIT

chatgpt_deb="${workdir}/chatgpt_${arch}.deb"
chatgpt_url="${CHATGPT_LATEST}/chatgpt_${arch}.deb"
echo "Downloading ${chatgpt_url}"
curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 -o "$chatgpt_deb" "$chatgpt_url"
[[ "$(head -c 8 "$chatgpt_deb")" == '!<arch>' ]] || die "Download is not a Debian package: ${chatgpt_deb}"

echo "Installing ChatGPT."
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "$chatgpt_deb"
echo "Installed ChatGPT."
