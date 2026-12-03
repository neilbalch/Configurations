#!/usr/bin/env bash
# Install Autodesk Fusion 360 with Lolig4's Linux installer from Codeberg:
# https://codeberg.org/Lolig4/Autodesk-Fusion-360-on-Linux
#
# The upstream script is downloaded once and moved into
# ~/.local/share/Autodesk-Unofficial/bin. The install then uses the
# recommended runner, a patched Wine build, instead of replacing the
# distribution Wine packages:
#   --install fusion --fusion-wine
#
# Each run of that install creates a new prefix (fusion-1, fusion-2, ...).
# Fusion updates itself inside the prefix, so this script stops when a
# fusion prefix is already present. --force adds another prefix beside it.
#
# --uninstall runs these two commands, in this order. The first asks which
# prefix to remove. The second deletes the installer, every prefix, and the
# downloaded runners, including when the first command is cancelled:
#   "$HOME/.local/share/Autodesk-Unofficial/bin/autodesk_fusion_installer_x86-64.sh" --uninstall fusion
#   rm -rf ~/.local/share/Autodesk-Unofficial

set -euo pipefail

installer_url="https://codeberg.org/Lolig4/Autodesk-Fusion-360-on-Linux/raw/branch/main/files/setup/autodesk_fusion_installer_x86-64.sh"
install_root="${HOME}/.local/share/Autodesk-Unofficial"
installer="${install_root}/bin/autodesk_fusion_installer_x86-64.sh"

force=false
uninstall=false
work=""

usage() {
    cat <<'EOF'
Usage: install-fusion-360.sh [--force] [--uninstall]

  Downloads Lolig4's Autodesk Fusion installer and runs the recommended
  --install fusion --fusion-wine command. Does nothing when a Fusion
  prefix already exists.

  --force       Install another prefix beside the one already present
  --uninstall   Run the Lolig4 uninstaller, then delete ~/.local/share/Autodesk-Unofficial
EOF
}

cleanup() {
    if [[ -n "$work" && -d "$work" ]]; then
        rm -rf "$work"
    fi
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
    case "$1" in
        --force) force=true ;;
        --uninstall) uninstall=true ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[!] Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
    shift
done

if [[ "$(uname -m)" != "x86_64" ]]; then
    echo "[!] Lolig4's Fusion installer is x86-64 only." >&2
    exit 1
fi

if [[ "$uninstall" == true && "$force" == true ]]; then
    echo "[!] Use either --uninstall or --force." >&2
    exit 1
fi

if [[ "$uninstall" == true ]]; then
    echo "=== Autodesk Fusion 360 uninstall ==="
    if [[ -x "$installer" ]]; then
        echo "[*] Running the Lolig4 uninstaller. Answer its prompts."
        "$installer" --uninstall fusion || true
    elif [[ ! -d "$install_root" ]]; then
        echo "[✓] Nothing to remove at ${install_root}."
        exit 0
    else
        echo "[*] The installer script is not there. Removing what is left."
    fi
    echo "[*] Removing ${install_root}"
    rm -rf "$install_root"
    echo "[✓] Removed ${install_root}."
    exit 0
fi

echo "=== Autodesk Fusion 360 install ==="

existing=""
shopt -s nullglob
for prefix in "$install_root"/wineprefixes/fusion-* "$install_root"/protonprefixes/fusion-*; do
    [[ -d "$prefix" ]] || continue
    existing="$prefix"
    break
done
shopt -u nullglob

if [[ -n "$existing" && "$force" != true ]]; then
    echo "[✓] Fusion is already installed in ${existing}."
    echo "    The app updates itself inside that prefix. Use --force to add another one."
    exit 0
fi

if [[ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
    echo "[!] The Fusion installer opens windows. Run this from a desktop session." >&2
    exit 1
fi

# The upstream script exits immediately when mokutil is missing.
if ! command -v curl >/dev/null || ! command -v mokutil >/dev/null; then
    echo "[*] Installing curl and mokutil..."
    sudo apt update
    sudo apt install -y curl ca-certificates mokutil
fi

work=$(mktemp -d /var/tmp/fusion-360.XXXXXX)
downloaded="$work/autodesk_fusion_installer_x86-64.sh"

echo "[*] Downloading the Lolig4 installer..."
curl -fL -o "$downloaded" "$installer_url"
chmod +x "$downloaded"

echo "[*] Installing the script into ${install_root}/bin"
"$downloaded" --move

if [[ ! -x "$installer" ]]; then
    echo "[!] The installer was not moved to ${installer}." >&2
    exit 1
fi

echo "[*] Running the Fusion installer. Answer any prompts it opens."
"$installer" --install fusion --fusion-wine

echo "[✓] Autodesk Fusion installer finished."
echo "    Launch it from the menu, or run ${install_root}/bin/autodesk_fusion_launcher.sh fusion"
