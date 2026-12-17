#!/usr/bin/env bash
# Install the latest Grok Build desktop app for this architecture.
# https://grok.com/product/build links to the download list. The first Linux
# .deb there is the current GUI release (the Cursor desktop app).
set -euo pipefail

PRODUCT_PAGE="https://grok.com/product/build"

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
  amd64) deb_platform="linux-x64-deb" ;;
  arm64) deb_platform="linux-arm64-deb" ;;
  *) die "Unsupported dpkg architecture: ${arch}" ;;
esac

if [[ "$(id -u)" -ne 0 ]]; then
  sudo -v
fi

echo "Finding the Grok Build download page on ${PRODUCT_PAGE}"
product_html="$(curl --proto '=https' --tlsv1.2 -fsSL -A 'Mozilla/5.0' "$PRODUCT_PAGE")"
download_path="$(printf '%s\n' "$product_html" | grep -oE 'href="[^"]*product/download[^"]*"' | head -1 || true)"
download_path="${download_path#href=\"}"
download_path="${download_path%\"}"
[[ -n "$download_path" ]] || die "Could not find the download link on ${PRODUCT_PAGE}"
case "$download_path" in
  https://*) download_page="$download_path" ;;
  /*) download_page="https://grok.com${download_path}" ;;
  *) download_page="https://grok.com/${download_path}" ;;
esac
download_page="${download_page%%#*}"

echo "Finding the Grok Build desktop package on ${download_page}"
download_html="$(curl --proto '=https' --tlsv1.2 -fsSL -A 'Mozilla/5.0' "$download_page")"
deb_url="$(printf '%s\n' "$download_html" | grep -oE \
  "https://api2\\.cursor\\.sh/updates/download/[^\"' ]+/${deb_platform}/cursor/[0-9.]+" || true)"
deb_url="${deb_url%%$'\n'*}"
[[ -n "$deb_url" ]] || die "Could not find a Grok Build .deb for ${arch} on ${download_page}"

workdir="$(mktemp -d /var/tmp/grok-build.XXXXXX)"
trap 'rm -rf "$workdir"' EXIT
deb="${workdir}/grok-build_${arch}.deb"
echo "Downloading ${deb_url}"
curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 -o "$deb" "$deb_url"
[[ "$(head -c 8 "$deb")" == '!<arch>' ]] || die "Download is not a Debian package: ${deb}"

echo "Installing Grok Build."
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "$deb"
echo "Installed Grok Build."
