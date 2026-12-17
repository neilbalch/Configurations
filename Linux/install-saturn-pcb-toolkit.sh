#!/usr/bin/env bash
# Install Saturn PCB Toolkit from the MSI on
# https://saturnpcb.com/thank-you-pcb-toolkit/
#
# That page hosts the files. Downloading it skips the site's request form,
# so this script never sends a name, email, or phone number. The EXE next
# to the MSI is an Advanced Installer bootstrapper and is not used. The
# MSI is installed with msiexec /qn.
#
# Ubuntu's Wine draws this toolkit's dark skin with blank field names.
# Proton Experimental's Wine draws that skin. Theme index 1 is charcoal.
# Index 2 is the default high-res charcoal skin and drops those names.
# The white strips behind the names are Wine's ButtonFace (245,245,245).
# The same dark colors have to be written to both
# HKCU\Control Panel\Colors and the ThemeManager copy of that key.
# Set the theme only while the toolkit is not running: a clean exit
# writes Toolkit_Theme back out.
#
# wineboot does not create the prefix directory. mkdir does that first.
# Leave the prefix 64-bit. The toolkit is a 32-bit program, and Wine runs
# it in wow64 mode. Do not install wine32 and do not set WINEARCH=win32.

set -euo pipefail

thank_you_url="https://saturnpcb.com/thank-you-pcb-toolkit/"
prefix="${HOME}/.local/share/wineprefixes/saturn-pcb"
launcher="${prefix}/launch-toolkit.sh"

force=false
work=""

usage() {
    cat <<'EOF'
Usage: install-saturn-pcb-toolkit.sh [--force]

  Downloads the Saturn PCB Toolkit MSI from the thank-you page and installs
  it with Proton Experimental. Does nothing when a toolkit prefix is already
  present. The thank-you page is the download; the script does not submit
  the site's name, email, or phone form.

  --force       Download and install again over the existing prefix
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
        -h|--help) usage; exit 0 ;;
        *) echo "[!] Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
    shift
done

if [[ "$(uname -m)" != "x86_64" ]]; then
    echo "[!] Proton Experimental's Wine prefix for this toolkit is x86-64." >&2
    exit 1
fi

installed_exe=""
search_root="${prefix}/drive_c/Program Files (x86)/Saturn PCB Design"
if [[ -d "$search_root" ]]; then
    installed_exe="$(find "$search_root" -type f -name 'PCB Toolkit V*.exe' -print -quit 2>/dev/null || true)"
fi

if [[ -n "$installed_exe" && "$force" != true ]]; then
    echo "[✓] Saturn PCB Toolkit is already installed."
    echo "    ${installed_exe}"
    echo "    Use --force to install it again."
    exit 0
fi

find_proton() {
    local candidate
    local candidates=(
        "${HOME}/.local/share/Steam/steamapps/common/Proton - Experimental/files"
        "${HOME}/.steam/steam/steamapps/common/Proton - Experimental/files"
        "${HOME}/.steam/root/steamapps/common/Proton - Experimental/files"
    )
    for candidate in "${candidates[@]}"; do
        if [[ -x "${candidate}/bin/wine" && -x "${candidate}/bin/wineserver" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

proton_root="$(find_proton || true)"
if [[ -z "$proton_root" ]]; then
    echo "[!] Proton Experimental is required. Its Wine paints the charcoal skin." >&2
    echo "    Install Proton Experimental in Steam, then run this again." >&2
    exit 1
fi

toolkit_running() {
    command -v pgrep >/dev/null || return 1
    pgrep -f 'PCB Toolkit V.*\.exe' >/dev/null 2>&1
}

if toolkit_running; then
    echo "[!] PCB Toolkit is running. Close it, then run this again." >&2
    echo "    A clean exit writes the theme back, so the install will not stop it for you." >&2
    exit 1
fi

if ! command -v curl >/dev/null; then
    echo "[*] Installing curl..."
    sudo apt update
    sudo apt install -y curl ca-certificates
fi

echo "=== Saturn PCB Toolkit install ==="
echo "[*] Reading the MSI link from ${thank_you_url}"
page="$(curl -fsSL "$thank_you_url")"
msi_url="$(grep -m 1 -oE 'https?://[^"[:space:]<>]+Setup_MSI\.msi' <<<"$page" || true)"
if [[ -z "$msi_url" ]]; then
    rel="$(grep -m 1 -oE '/wp-content/[^"[:space:]<>]+Setup_MSI\.msi' <<<"$page" || true)"
    if [[ -n "$rel" ]]; then
        msi_url="https://saturnpcb.com${rel}"
    fi
fi
if [[ -z "$msi_url" ]]; then
    echo "[!] ${thank_you_url} has no MSI link." >&2
    echo "    The script only downloads the MSI published on that page." >&2
    exit 1
fi

msi_name="${msi_url##*/}"
if [[ "$msi_name" =~ ^Saturn_PCB_Toolkit_V([0-9]+([.][0-9]+)*)_Setup_MSI\.msi$ ]]; then
    version="${BASH_REMATCH[1]}"
else
    echo "[!] The thank-you page linked ${msi_name}, which is not the toolkit MSI." >&2
    exit 1
fi

product="Saturn PCB Toolkit V${version}"
exe_name="PCB Toolkit V${version}.exe"
install_rel="Program Files (x86)/Saturn PCB Design/${product}"
exe_path="${prefix}/drive_c/${install_rel}/${exe_name}"

work="$(mktemp -d /tmp/saturn-pcb.XXXXXX)"
msi_path="${work}/${msi_name}"

echo "[*] Downloading ${msi_name}"
echo "    ${msi_url}"
curl -fL --retry 3 -o "$msi_path" "$msi_url"

# wineboot does not create this directory. Without it, wine fails with
# "chdir: No such file or directory".
mkdir -p "$prefix"

proton_run() {
    env \
        WINEPREFIX="$prefix" \
        LD_LIBRARY_PATH="${proton_root}/lib:${proton_root}/lib/i386-linux-gnu:${proton_root}/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        WINEDLLPATH="${proton_root}/lib/wine" \
        WINEDEBUG=-all \
        "$@"
}

wine="${proton_root}/bin/wine"
wineserver="${proton_root}/bin/wineserver"

echo "[*] Creating the Wine prefix with Proton Experimental"
proton_run "$wine" wineboot -u

echo "[*] Installing ${product}"
rc=0
proton_run "$wine" msiexec /i "$msi_path" /qn || rc=$?
if [[ "$rc" -ne 0 && "$rc" -ne 3010 ]]; then
    echo "[!] msiexec exited ${rc}." >&2
    exit 1
fi

if [[ ! -f "$exe_path" ]]; then
    echo "[!] The installer finished without ${exe_path}." >&2
    exit 1
fi

# The MSI can start the toolkit. Stop it before it exits on its own.
# A normal exit saves Toolkit_Theme, which puts the high-res skin back.
if toolkit_running; then
    echo "[*] Stopping the toolkit the installer started."
    pkill -9 -f 'PCB Toolkit V.*\.exe' || true
    sleep 1
fi

cat > "$launcher" <<EOF
#!/bin/bash
# Ubuntu's Wine cannot paint this toolkit's dark skin. Proton's Wine can.
PW="${proton_root}"
export WINEPREFIX="${prefix}"
export LD_LIBRARY_PATH="\$PW/lib:\$PW/lib/i386-linux-gnu:\$PW/lib/x86_64-linux-gnu\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export WINEDLLPATH="\$PW/lib/wine"
export WINEDEBUG=-all
exec "\$PW/bin/wine" "\$WINEPREFIX/drive_c/${install_rel}/${exe_name}" "\$@"
EOF
chmod +x "$launcher"

reg_sz() {
    proton_run "$wine" reg add "$1" /v "$2" /t REG_SZ /d "$3" /f >/dev/null
}

echo "[*] Setting the charcoal theme and dark control colors"
# Index 1 is charcoal. Index 2 is the default and drops the field names.
reg_sz 'HKCU\Software\Saturn PCB Design, Inc.\PCB Toolkit' Toolkit_Theme 1

color_keys=(
    'HKCU\Control Panel\Colors'
    'HKCU\Software\Microsoft\Windows\CurrentVersion\ThemeManager\Control Panel\Colors'
)
for key in "${color_keys[@]}"; do
    reg_sz "$key" AppWorkSpace "32 32 32"
    reg_sz "$key" ButtonAlternateFace "48 48 48"
    reg_sz "$key" ButtonDkShadow "24 24 24"
    reg_sz "$key" ButtonFace "62 62 62"
    reg_sz "$key" ButtonHilight "96 96 96"
    reg_sz "$key" ButtonLight "80 80 80"
    reg_sz "$key" ButtonShadow "40 40 40"
    reg_sz "$key" ButtonText "220 220 220"
    reg_sz "$key" GrayText "160 160 160"
    reg_sz "$key" InfoText "230 230 230"
    reg_sz "$key" InfoWindow "45 45 45"
    reg_sz "$key" Window "45 45 45"
    reg_sz "$key" WindowFrame "90 90 90"
    reg_sz "$key" WindowText "230 230 230"
done

desktop_menu="${HOME}/.local/share/applications/wine/Programs/${product}/${exe_name%.exe}.desktop"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    [[ -f "$desktop_menu" ]] && break
    sleep 1
done

patch_desktop() {
    local file="$1"
    local tmp
    local found_wm=false
    [[ -f "$file" ]] || return 0
    tmp="$(mktemp)"
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            Exec=*) printf 'Exec=%s\n' "$launcher" ;;
            StartupWMClass=*)
                printf 'StartupWMClass=steam_proton\n'
                found_wm=true
                ;;
            *) printf '%s\n' "$line" ;;
        esac
    done < "$file" > "$tmp"
    if [[ "$found_wm" == false ]]; then
        printf 'StartupWMClass=steam_proton\n' >> "$tmp"
    fi
    mv "$tmp" "$file"
    chmod +x "$file"
}

patched=false
patch_desktop "$desktop_menu" && patched=true

desktop_dir="${HOME}/Desktop"
if command -v xdg-user-dir >/dev/null; then
    desktop_dir="$(xdg-user-dir DESKTOP 2>/dev/null || printf '%s\n' "${HOME}/Desktop")"
fi
shopt -s nullglob
for desktop_file in \
    "${HOME}/Desktop/${exe_name%.exe}.desktop" \
    "${desktop_dir}/${exe_name%.exe}.desktop"
do
    patch_desktop "$desktop_file"
    patched=true
done
shopt -u nullglob

if [[ ! -f "$desktop_menu" ]]; then
    desktop_menu="${HOME}/.local/share/applications/saturn-pcb-toolkit.desktop"
    mkdir -p "${HOME}/.local/share/applications"
    {
        printf '%s\n' '[Desktop Entry]'
        printf 'Name=%s\n' "$product"
        printf 'Exec=%s\n' "$launcher"
        printf 'Type=Application\n'
        printf 'StartupNotify=true\n'
        printf 'Terminal=false\n'
        printf 'Path=%s\n' "${prefix}/dosdevices/c:/${install_rel}/"
        printf 'StartupWMClass=steam_proton\n'
        printf 'Categories=Development;Engineering;\n'
    } > "$desktop_menu"
    chmod +x "$desktop_menu"
    patched=true
fi

proton_run "$wineserver" -k || true

if [[ "$patched" == true ]]; then
    command -v kbuildsycoca6 >/dev/null && kbuildsycoca6 --noincremental &>/dev/null || true
    command -v kbuildsycoca5 >/dev/null && kbuildsycoca5 --noincremental &>/dev/null || true
fi

echo "[✓] ${product} is installed."
echo "    Launcher: ${launcher}"
echo "    Menu entry: ${desktop_menu}"
