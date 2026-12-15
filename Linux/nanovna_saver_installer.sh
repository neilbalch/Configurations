#!/usr/bin/env bash
set -euo pipefail

# NanoVNA Saver publishes a desktop Linux zip with one executable, nanovna-saver.
# https://nanorfe.com/nanovna-saver.html still links v0.6.2
# (NanoVNASaver.linux_modern.zip). Newer builds are on GitHub, and the newest
# tag sometimes ships only Windows and Raspberry Pi assets, so this walks
# recent releases for NanoVNASaver.linux.zip or NanoVNASaver.linux_modern.zip
# and installs the newest one that answers --version.

INSTALL_DIR="$HOME/.local/opt/NanoVNASaver"
BIN_DIR="$HOME/.local/bin"
DESKTOP_DIR="$HOME/.local/share/applications"
ICON_NAME="NanoVNASaver_48x48.png"
API_URL="https://api.github.com/repos/NanoVNA-Saver/nanovna-saver/releases?per_page=20"
TMP_DIR=$(mktemp -d)

cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

echo "Looking up the latest NanoVNA Saver Linux build..."
curl -fsSL \
  -H "Accept: application/vnd.github+json" \
  -H "User-Agent: nanovna-saver-installer" \
  -o "$TMP_DIR/releases.json" \
  "$API_URL"

# One candidate per release, newest first. linux.zip is the name used from
# v0.6.8 onward. linux_modern.zip is the name on the NanoRFE page.
mapfile -t candidates < <(python3 - "$TMP_DIR/releases.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    releases = json.load(handle)

if isinstance(releases, dict):
    message = releases.get("message", "GitHub API returned an error")
    sys.exit(message)

wanted = ("NanoVNASaver.linux.zip", "NanoVNASaver.linux_modern.zip")
found = False
for release in releases:
    by_name = {
        asset["name"]: asset["browser_download_url"]
        for asset in release.get("assets", [])
    }
    for name in wanted:
        if name in by_name:
            print(f"{release['tag_name']}\t{name}\t{by_name[name]}")
            found = True
            break

if not found:
    sys.exit("No desktop Linux zip found in the recent GitHub releases")
PY
)

# v0.7.2's Linux zip is missing NanoVNASaver.Charts.TDR and exits on startup.
# Keep going until a build answers --version.
binary=""
tag=""
version=""
for line in "${candidates[@]}"; do
  IFS=$'\t' read -r tag asset url <<< "$line"
  echo "Downloading ${tag} (${asset})..."
  rm -rf "$TMP_DIR/extract"
  curl -fL --retry 3 -o "$TMP_DIR/asset.zip" "$url"

  echo "Extracting..."
  unzip -q "$TMP_DIR/asset.zip" -d "$TMP_DIR/extract"
  candidate=$(find "$TMP_DIR/extract" -type f -name 'nanovna-saver' -print -quit)
  if [[ -z $candidate ]]; then
    echo "${tag} did not contain nanovna-saver." >&2
    continue
  fi
  magic=$(od -An -t x1 -N 4 "$candidate" | tr -d ' \n')
  if [[ $magic != 7f454c46 ]]; then
    echo "${tag} is not an ELF executable." >&2
    continue
  fi
  if version=$("$candidate" --version 2>"$TMP_DIR/start.err"); then
    binary=$candidate
    break
  fi
  echo "${tag} does not start. Trying the next Linux build."
  tail -n 3 "$TMP_DIR/start.err" >&2 || true
done

if [[ -z $binary ]]; then
  echo "No working desktop Linux build found." >&2
  exit 1
fi

mkdir -p "$INSTALL_DIR" "$BIN_DIR" "$DESKTOP_DIR"
install -m 755 "$binary" "$INSTALL_DIR/nanovna-saver"
ln -sfn "$INSTALL_DIR/nanovna-saver" "$BIN_DIR/nanovna-saver"

icon="$INSTALL_DIR/$ICON_NAME"
if curl -fsSL -o "$icon" \
  "https://raw.githubusercontent.com/NanoVNA-Saver/nanovna-saver/${tag}/${ICON_NAME}"; then
  icon_field=$icon
else
  rm -f "$icon"
  icon_field="applications-electronics"
fi

# .desktop file is what KDE scans to populate the menu and KRunner
cat > "$DESKTOP_DIR/nanovna-saver.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=NanoVNA Saver
Comment=Tool for reading, displaying and saving data from the NanoVNA
Exec=$BIN_DIR/nanovna-saver
Icon=$icon_field
Terminal=false
Categories=Electronics;Education;Science;
Keywords=radio;frequency;analysis;
StartupNotify=true
StartupWMClass=nanovna-saver
EOF

chmod +x "$DESKTOP_DIR/nanovna-saver.desktop"

# Rebuild KDE's application cache so the new .desktop file is noticed immediately
# (Plasma 6 uses kbuildsycoca6; older Plasma 5 used kbuildsycoca5)
command -v kbuildsycoca6 >/dev/null && kbuildsycoca6 --noincremental &>/dev/null || true
command -v kbuildsycoca5 >/dev/null && kbuildsycoca5 --noincremental &>/dev/null || true

echo "Done. ${version} is now available in your menu and PATH."

if ! id -nG | grep -qw dialout; then
  echo "Serial access to the NanoVNA usually needs the dialout group:"
  echo "  sudo usermod -aG dialout \"$USER\""
  echo "Log out and back in after that."
fi
