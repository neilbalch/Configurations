# !/bin/bash

# ------------------------------------------------------------------------------
# Default Flags and Settings
# ------------------------------------------------------------------------------
# Clone git repo or just fetch relevant files
clone_repo=true
# Set which package categories to install
install_desktop=false       # Packages for Desktop Linux
install_utilities=false     # CLI utilities
install_programming=false   # Programming tools
install_fpga=false          # FPGA programming tools
install_rpi=false           # Raspberry Pi config tools
install_install_deps=true   # Install dependencies for other packages
install_bento4=false        # Install bento4's MP4 and DASH/HLS/CMAF tools
install_superposition=false # Install the Unigine Superposition GPU benchmark

# Thread count for Make builds
# Consider only using 1/2 threads on Raspberry Pi to prevent >1G RAM usage from
# hitting the swapfile and TANKING build performance
build_threads=$(nproc)
# OSS CAD Suite build date
oss_build="2024-09-04"
# ------------------------------------------------------------------------------
# Package Lists
# ------------------------------------------------------------------------------
# TODO: add GPU driver installs? (Nvidia/AMD/Intel)
# TODO: add desktop tools (Resolve)
# TODO: Fusion 360? https://github.com/cryinkfly/Autodesk-Fusion-360-for-Linux
apt_desktop="blender filezilla firefox gh gimp inkscape kdenlive \
             keepassxc kicad obs-studio openvpn prusa-slicer pulseview \
             octave qbittorrent rpi-imager vlc"
# devscripts included *only* for `annotate-output` lol
# https://unix.stackexchange.com/a/186570/75035
apt_utilities="bmon btop devscripts ffmpeg fio flatpak gnome-system-monitor \
               gparted htop iotop iperf3 screenfetch pv qdirstat rsync screen \
               smartmontools tmux unattended-upgrades vim x11-apps xcowsay \
               openssh-server zoxide"
apt_programming="ant cmake git make openjdk-17-jre-headless openocd \
                 stlink-tools"
apt_teamviewer="libminizip1"
apt_sdrpp="g++ make cmake libfftw3-dev libglfw3-dev libzstd-dev libvolk-dev \
           zstd libhackrf-dev libairspy-dev librtaudio-dev libiio-dev \
           libairspyhf-dev libad9361-dev librtlsdr-dev"
apt_openhantek="g++ make cmake fakeroot qttools5-dev libfftw3-dev binutils-dev \
                libusb-1.0-0-dev libqt5opengl5-dev mesa-common-dev \
                libgl1-mesa-dev libgles2-mesa-dev rpm \
                qt6-base-dev qt6-base-dev-tools qt6-tools-dev \
                qt6-tools-dev-tools libgl-dev libgl1-mesa-dev"
apt_fpga="cmake libboost-dev libboost-filesystem-dev libboost-thread-dev \
          libboost-program-options-dev libboost-iostreams-dev libboost-dev \
          libeigen3-dev python3-apycula"
apt_rpi="proot qemu-user qemu-utils"
# https://benchmark.unigine.com/superposition
# The Linux build bundles Qt 5.9 and still needs the host X11/GL libraries.
apt_superposition="wget libdbus-1-3 libfontconfig1 libfreetype6 libgl1 libegl1 \
                   libglib2.0-0 libice6 libpng16-16 libsm6 libx11-6 libxcb1 \
                   libxext6 libxi6 libxinerama1 libxkbcommon0 libxrandr2 \
                   libxrender1 zlib1g"
# Required by:    Bazel,  Global Python Packages,
apt_install_deps="golang pipx python3 python3-pip"

# https://flathub.org
# TODO: Any of these important? https://flathub.org/apps/category/System/1
flatpak_desktop="com.discordapp.Discord com.hunterwittenborn.Celeste \
                 com.spotify.Client org.gpxsee.GPXSee \
                 io.github.brunofin.Cohesion io.github.nokse22.Exhibit \
                 io.github.pwr_solaar.solaar io.github.shiftey.Desktop \
                 org.onlyoffice.desktopeditors org.stellarium.Stellarium"

# https://github.com/yt-dlp/yt-dlp
# https://github.com/dlenski/python-vipaccess
pip_packages=("black" "pyserial" "yt-dlp" "python-vipaccess")
# OSS Gowin bitstream tools: https://github.com/YosysHQ/apicula
pip_fpga=("fusesoc" "apycula")
# ------------------------------------------------------------------------------

install_openrocket() {
  local install_dir="$HOME/.local/share/OpenRocket"
  local executable="$install_dir/OpenRocket"

  if [ -f "$executable" ] || command -v openrocket &> /dev/null; then
    echo "OpenRocket is already installed."
    return 0
  fi

  local arch=$(uname -m)
  local arch_pattern
  case "$arch" in
    x86_64)  arch_pattern="x86_64|amd64" ;;
    aarch64) arch_pattern="aarch64|arm64" ;;
    *)       arch_pattern="$arch" ;;
  esac

  local url
  url=$(curl -s https://api.github.com/repos/openrocket/openrocket/releases/latest \
    | jq -r ".assets[] | select(.name | test(\"Linux.*($arch_pattern)\"; \"i\")) | .browser_download_url")

  local installer_name
  installer_name=$(basename "$url")

  echo "Downloading OpenRocket"
  wget -q --show-progress "$url" -O "$installer_name"
  chmod +x "$installer_name"
  echo "Installing OpenRocket"
  ./"$installer_name" -q -console
  rm "$installer_name"
}

# https://github.com/LTCAshraven/nrsc5-studio
# The release asset is nrsc5-studio_<version>_<arch>.deb. apt installs its
# shared-library dependencies and the recommended RTL-SDR / SoapySDR packages.
install_nrsc5_studio() {
  local deb_arch
  case "$(uname -m)" in
    x86_64) deb_arch="amd64" ;;
    aarch64) deb_arch="arm64" ;;
    *)
      echo "NRSC5 Studio has no .deb for $(uname -m)." >&2
      return 1
      ;;
  esac

  local api url
  api=$(mktemp)
  curl -fsSL \
    -H "Accept: application/vnd.github+json" \
    -H "User-Agent: system-setup" \
    -o "$api" \
    https://api.github.com/repos/LTCAshraven/nrsc5-studio/releases/latest
  url=$(grep -o "https://github.com/LTCAshraven/nrsc5-studio/releases/download/[^\"]*_${deb_arch}\\.deb" "$api" | head -n 1 || true)
  rm -f "$api"

  if [ -z "$url" ]; then
    echo "No NRSC5 Studio ${deb_arch} .deb in the latest GitHub release." >&2
    return 1
  fi

  local asset deb_version installed
  asset=$(basename "$url")
  deb_version=${asset#nrsc5-studio_}
  deb_version=${deb_version%_${deb_arch}.deb}
  installed=$(dpkg-query -W -f='${Version}' nrsc5-studio 2>/dev/null || true)
  if [ -n "$installed" ] && [ -n "$deb_version" ] \
     && dpkg --compare-versions "$installed" ge "$deb_version"; then
    echo "NRSC5 Studio ${installed} is already installed."
    return 0
  fi

  local tmp
  tmp=$(mktemp -d)
  echo "Downloading NRSC5 Studio ${deb_version}"
  wget -q --show-progress "$url" -O "$tmp/$asset"
  echo "Installing NRSC5 Studio"
  sudo apt-get update
  sudo apt-get install -y "$tmp/$asset"
  rm -rf "$tmp"

  if ! id -nG "$USER" | grep -qw plugdev; then
    echo "RTL-SDR access needs the plugdev group:"
    echo "  sudo usermod -aG plugdev $USER"
    echo "Log out and back in after that."
  fi
}

install_albert_palette() {
  echo "=== Setting up Albert Command Palette ==="

  # 1. Add OBS Repository and GPG Key dynamically based on Ubuntu release
  local ubuntu_ver
  ubuntu_ver=$(lsb_release -rs)

  echo "Adding Albert APT repository for Ubuntu ${ubuntu_ver}..."
  curl -fsSL "https://download.opensuse.org/repositories/home:/manuelschneid3r/xUbuntu_${ubuntu_ver}/Release.key" \
    | gpg --dearmor \
    | sudo tee /etc/apt/trusted.gpg.d/home_manuelschneid3r.gpg > /dev/null

  echo "deb http://download.opensuse.org/repositories/home:/manuelschneid3r/xUbuntu_${ubuntu_ver}/ /" \
    | sudo tee /etc/apt/sources.list.d/home:manuelschneid3r.list

  # 2. Update indices and install packages (including Qalculate CLI engine)
  echo "Installing Albert & Qalculate dependencies..."
  sudo apt-get update
  sudo apt-get install -y albert qalc libqalculate-dev

  # 3. Stop running instance to avoid config file write race conditions
  systemctl --user stop albert.service 2>/dev/null || true
  killall albert 2>/dev/null || true

  # 4. Pre-configure enabled plugins in albert.conf
  echo "Configuring default enabled plugins..."
  local config_dir="$HOME/.config/albert"
  mkdir -p "$config_dir"

  # Function to safely inject/update key-values in INI sections
  configure_albert_ini() {
    local conf_file="$1"

    # Write or update General/plugins section for active plugins
    if grep -q "^\[plugins\]" "$conf_file" 2>/dev/null; then
      sed -i '/^\[plugins\]/,/^\[/ s/^enabled=.*/enabled=applications, bluetooth, calculator, clipboard, commandline, datetime, files, ssh, timer, websearch/' "$conf_file"
    else
      cat << 'INI' >> "$conf_file"

[General]
plugins=applications, bluetooth, calculator, clipboard, commandline, datetime, files, ssh, timer, websearch

[plugins]
enabled=applications, bluetooth, calculator, clipboard, commandline, datetime, files, ssh, timer, websearch

[applications]
enabled=true

[bluetooth]
enabled=true

[calculator]
enabled=true

[clipboard]
enabled=true

[commandline]
enabled=true

[datetime]
enabled=true

[files]
enabled=true

[ssh]
enabled=true

[timer]
enabled=true

[websearch]
enabled=true
INI
    fi
  }

  configure_albert_ini "$config_dir/albert.conf"
  configure_albert_ini "$HOME/.config/albert.conf"

  # 5. Create systemd user service directory and unit
  local service_dir="$HOME/.config/systemd/user"
  mkdir -p "$service_dir"

  echo "Configuring systemd user service..."
  cat << 'EOF' > "$service_dir/albert.service"
[Unit]
Description=Albert Command Palette Daemon
Documentation=man:albert(1)
After=graphical-session.target
PartOf=graphical-session.target

[Service]
Type=simple
ExecStart=/usr/bin/albert
Restart=on-failure
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOF

  # 6. Reload user systemd daemon and start service
  echo "Enabling Albert background daemon..."
  systemctl --user daemon-reload
  systemctl --user enable --now albert.service

  echo "=== Albert Installation Complete ==="
}

configure_albert_shortcut() {
  echo "=== Configuring KDE Keyboard Shortcut for Albert ==="

  local shortcut="Alt+Space"
  local config_file="$HOME/.config/kglobalshortcutsrc"

  # Detect kwriteconfig version (Plasma 6 vs Plasma 5)
  local kwrite_cmd="kwriteconfig6"
  if ! command -v "$kwrite_cmd" &> /dev/null; then
    kwrite_cmd="kwriteconfig5"
  fi

  if ! command -v "$kwrite_cmd" &> /dev/null; then
    echo "Warning: kwriteconfig utility not found. Please set the shortcut manually in KDE System Settings."
    return 1
  fi

  # 1. Clear conflicting KRunner shortcut if it uses Alt+Space
  echo "Checking for shortcut conflicts..."
  "$kwrite_cmd" --file "$config_file" --group "krunner" --key "_launch" "none,Alt+Space,KRunner"

  # 2. Add Albert toggle entry to kglobalshortcutsrc
  echo "Setting $shortcut to trigger 'albert toggle'..."
  "$kwrite_cmd" --file "$config_file" --group "org.kde.customshortcuts.o1" --key "albert_toggle" "$shortcut,,Toggle Albert"

  # 3. Register a custom command in KDE Commands config
  local custom_shortcuts_cfg="$HOME/.config/khotkeysrc"

  # Register shortcut live via kglobalaccel D-Bus interface so it applies instantly
  if command -v gdbus &> /dev/null; then
    echo "Registering shortcut live via D-Bus..."
    gdbus call --session \
      --dest org.kde.kglobalaccel \
      --object-path /kglobalaccel \
      --method org.kde.KGlobalAccel.setShortcutKeys \
      "['customshortcuts', 'albert_toggle', 'Custom Shortcuts', 'Toggle Albert']" \
      "[([$((0x08000000 | 0x20)), 0, 0, 0],)]" 4 &> /dev/null || true
  fi

  # 4. Trigger KWin/kglobalaccel config reload
  if command -v qdbus &> /dev/null; then
    qdbus org.kde.KWin /KWin org.kde.KWin.reconfigure &> /dev/null || true
  fi

  echo "=== Shortcut Configuration Complete ==="
  echo "Shortcut registered: [$shortcut] -> 'albert toggle'"
}

# Steps the menu can run on their own. The flag path calls them in the
# same order, and under the same conditions, as these blocks did inline.

prepare_keepassxc() {
  # https://keepassxc.org/download/#linux
  # Upstream builds are newer than the Ubuntu archive package.
  # Ubuntu's keepassxc-full and keepassxc-minimal declare an unversioned
  # Replaces: keepassxc, so dpkg skips the PPA package's binaries while either
  # split package is installed. Remove them, then reinstall so the files unpack.
    sudo add-apt-repository -y ppa:phoerious/keepassxc
    if dpkg-query -W -f='${Status}' keepassxc-full 2>/dev/null | grep -q 'install ok installed' \
       || dpkg-query -W -f='${Status}' keepassxc-minimal 2>/dev/null | grep -q 'install ok installed'; then
      sudo apt remove -y keepassxc-full keepassxc-minimal
      sudo apt install -y --reinstall keepassxc
    fi
}

apt_full_upgrade() {
  sudo apt update
  sudo apt full-upgrade -y
}

install_flatpaks() {
    flatpak remote-add --user --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
  flatpak install -y "$@"
}

setup_github_cli_repo() {
    # https://github.com/cli/cli/blob/trunk/docs/install_linux.md
    (type -p wget >/dev/null || (sudo apt update && sudo apt-get install wget -y)) \
    && sudo mkdir -p -m 755 /etc/apt/keyrings \
    && wget -qO- https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null \
    && sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list > /dev/null
}

install_steam() {
    # Install Steam
    if ! command -v steam > /dev/null 2>&1; then
      wget https://cdn.akamai.steamstatic.com/client/installer/steam.deb
      sudo dpkg --add-architecture i386
      sudo apt update
      sudo apt install -y ./steam.deb
      rm steam.deb
    fi
}

install_albert() {
  # Run the installer function
  install_albert_palette
  # Run the shortcut configuration
  configure_albert_shortcut
}

configure_firefox_chrome() {
    # Add Firefox's userChrome.css and enable it
    # Determine absolute source path relative to script location
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    SOURCE_CSS="$(cd "$SCRIPT_DIR/../Firefox" 2>/dev/null && pwd)/userChrome.css"

    if [ ! -f "$SOURCE_CSS" ]; then
      echo "Warning: Skipping Firefox setup. Could not find source CSS at: $SCRIPT_DIR/../Firefox/userChrome.css"
    else
      SNAP_FF_DIR="$HOME/snap/firefox/common/.mozilla/firefox"

      # Match any profile directory matching *.default or *.default*
      PROFILE_DIR=$(find "$SNAP_FF_DIR" -maxdepth 1 -type d -name "*.default*" 2>/dev/null | head -n 1)

      if [ -z "$PROFILE_DIR" ] || [ ! -d "$PROFILE_DIR" ]; then
        echo "Warning: Skipping Firefox setup. Snap user profile directory not found under $SNAP_FF_DIR."
      else
        echo "Configuring Firefox profile at: $PROFILE_DIR"

        # Create chrome directory
        mkdir -p "$PROFILE_DIR/chrome"

        # Copy source userChrome.css
        cp "$SOURCE_CSS" "$PROFILE_DIR/chrome/userChrome.css"

        # Function to safely append a user_pref if it doesn't already exist in user.js
        set_user_pref() {
          local pref="$1"
          local val="$2"
          local line="user_pref(\"$pref\", $val);"

          if ! grep -q "user_pref(\"$pref\"," "$PROFILE_DIR/user.js" 2>/dev/null; then
            echo "$line" >> "$PROFILE_DIR/user.js"
            echo "Added preference: $pref"
          fi
        }

        # Apply all required Firefox preferences safely
        # Enable CSS customization
        set_user_pref "toolkit.legacyUserProfileCustomizations.stylesheets" "true"
        # Enable the menu bar, since the CSS hides the tab bar that usually 
        # contains the window control buttons
        set_user_pref "ui.menu.autohide" "false"
        # Enable CSS edits to the sidebar feature
        set_user_pref "sidebar.revamp" "false"
        # Disable native sidebar header
        set_user_pref "sidebar.visibility" '"hide-header"'
      fi
    fi
}

allow_ufw_ssh() {
    sudo ufw allow ssh
}

install_pipx_packages() {
  # https://stackoverflow.com/a/8880625/3339274
  local i
  for i in "$@"; do
    # :rolling_eyes: https://stackoverflow.com/a/75722775/3339274
    pipx install "$i"
  done
}

install_rust() {
    # Rustup is not in apt, only in snap 🤮
    # https://rust-lang.github.io/rustup/installation/other.html
    curl --proto '=https' --tlsv1.3 https://sh.rustup.rs -sSf | sh -s -- -y

    # Source environment in current script execution context
    [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

    # Check if rustc is still not available on PATH after installation
    if ! command -v rustc > /dev/null 2>&1; then
      # Ensure Cargo bin dir is added to ~/.bashrc if not already present
      if ! grep -q '\$HOME/\.cargo/bin' "$HOME/.bashrc" && ! grep -q "$HOME/.cargo/bin" "$HOME/.bashrc"; then
        printf '\n# Init Rust environment\nexpxort PATH="$HOME/.cargo/bin:$PATH"\n[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"\n' >> "$HOME/.bashrc"
      fi
    fi
}

install_vscode() {
    if ! which code > /dev/null; then
      # Install VSCode, per official guidance
      echo "code code/add-microsoft-repo boolean true" | sudo debconf-set-selections
      sudo apt install wget gpg && wget -qO- https://packages.microsoft.com/keys/microsoft.asc | sudo gpg --dearmor -o /usr/share/keyrings/microsoft.gpg
      wget "https://go.microsoft.com/fwlink/?LinkID=760868" -O vscode.deb
      sudo apt install -y ./vscode.deb
      rm vscode.deb
    fi
}

install_bazelisk() {
    # Install Bazel through Bazelisk, then use `bazelisk ...` instead of `bazel ...`
    # https://bazel.build/versions/6.4.0/install/bazelisk
    # https://github.com/bazelbuild/bazelisk?tab=readme-ov-file#requirements
    go install github.com/bazelbuild/bazelisk@latest
}

install_wsl_usbipd() {
    # If WSL2, then do the legwork to enable usbipd
    # https://github.com/dorssel/usbipd-win/wiki/WSL-support
  if ! { uname -a | grep "WSL2" > /dev/null || uname -a | grep "Microsoft" > /dev/null; }; then
    echo "Skipping usbipd: this is not WSL."
    return 0
  fi
      echo "Installing WSL2 usbipd tools..."
      sudo apt install linux-tools-virtual hwdata
      sudo update-alternatives --install /usr/local/bin/usbip usbip `ls /usr/lib/linux-tools/*/usbip | tail -n1` 20
}

install_oss_cad_suite() {
    # fusesoc init # Deprecated at some point?

    # Install OSS CAD Suite: https://github.com/YosysHQ/oss-cad-suite-build
    # The suite's programs are wrappers. They find their libraries from the
    # path used to start them, so they only work as /opt/oss-cad-suite/bin/*.
    # Symlinks in /usr/local/bin make them look in /usr/local/lib and hide
    # system commands such as lsusb. The directory is appended to PATH below.
    if [ ! -x /opt/oss-cad-suite/bin/yosys ]; then
      # Download the right binary!
      # https://stackoverflow.com/a/23909383/3339274
      if uname -m | grep "x86_64" > /dev/null; then
        echo "Installing x86 oss-cad-suite..."
        wget -O oss-cad-suite.tgz "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/${oss_build}/oss-cad-suite-linux-x64-$(date -d ${oss_build} +'%Y%m%d').tgz"
      elif uname -m | grep "aarch64" > /dev/null; then
        echo "Installing aarch64 oss-cad-suite..."
        wget -O oss-cad-suite.tgz "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/${oss_build}/oss-cad-suite-linux-arm64-$(date -d ${oss_build} +'%Y%m%d').tgz"
      fi

      sudo mkdir -p /opt/oss-cad-suite
      # https://superuser.com/a/1601085/342885
      pv oss-cad-suite.tgz | sudo tar -xz -C /opt/oss-cad-suite --strip-components=1
      rm oss-cad-suite.tgz
    else
      echo "Skipping OSS Cad Suite install, it already exists!"
    fi

    # Append the real suite directory. /usr/bin stays ahead of the suite
    # copies of lsusb, dot, and openocd. Do not add py3bin: it contains
    # python3 and pip3 for the suite's private interpreter.
    sudo tee /etc/profile.d/oss-cad-suite.sh >/dev/null << 'EOF'
# OSS CAD Suite wrappers only work when started from this directory.
if [ -d /opt/oss-cad-suite/bin ]; then
  case ":$PATH:" in
    *:/opt/oss-cad-suite/bin:*) ;;
    *) PATH="$PATH:/opt/oss-cad-suite/bin" ;;
  esac
  export PATH
fi
EOF
    if ! grep -q '/opt/oss-cad-suite/bin' "$HOME/.bashrc" 2>/dev/null; then
      printf '\n# OSS CAD Suite. See /etc/profile.d/oss-cad-suite.sh\nif [ -d /opt/oss-cad-suite/bin ]; then\n  case ":$PATH:" in\n    *:/opt/oss-cad-suite/bin:*) ;;\n    *) PATH="$PATH:/opt/oss-cad-suite/bin" ;;\n  esac\n  export PATH\nfi\n' >> "$HOME/.bashrc"
    fi
    mkdir -p "$HOME/.config/environment.d"
    if [ ! -f "$HOME/.config/environment.d/oss-cad-suite.conf" ]; then
      printf 'PATH="$PATH:/opt/oss-cad-suite/bin"\n' > "$HOME/.config/environment.d/oss-cad-suite.conf"
    fi

    # PAM gives this PATH to the graphical session. Append only.
    if ! grep -q '/opt/oss-cad-suite/bin' /etc/environment; then
      sudo sed -i 's|^PATH="\(.*\)"|PATH="\1:/opt/oss-cad-suite/bin"|' /etc/environment
    fi

    # sudo ignores the caller PATH. Keep the Ubuntu secure_path and add the
    # suite at the end. This file does not replace anything in /usr/bin.
    sudo tee /etc/sudoers.d/oss-cad-suite >/dev/null << 'EOF'
Defaults	secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin:/opt/oss-cad-suite/bin"
EOF
    sudo chmod 440 /etc/sudoers.d/oss-cad-suite
    if ! sudo visudo -cf /etc/sudoers; then
      echo "sudoers check failed; removing /etc/sudoers.d/oss-cad-suite"
      sudo rm -f /etc/sudoers.d/oss-cad-suite
    fi
}

install_nextpnr_gowin() {
    if ! [ -x /opt/oss-cad-suite/bin/nextpnr-himbaechel ] && ! which nextpnr-himbaechel > /dev/null; then
      # Nextpnr expects an updated version of Apycula that doesn't come by 
      # default
      pip3 install --upgrade --break-system-packages apycula

      # Install nextpnr-gowin (not yet packaged with OSS CAD Suite)
      git clone https://github.com/YosysHQ/nextpnr
      mkdir -p nextpnr/build
      cd nextpnr/build
      # Current versions of Apycula don't ship with files for the newer "GW5A"
      # product series. Exclude it for now
      cmake .. -DARCH="himbaechel" -DHIMBAECHEL_UARCH="gowin" -DHIMBAECHEL_GOWIN_DEVICES="GW1N-9;GW2A-18"
      make -j${build_threads}
      sudo make install
      cd ../..
      rm -rf nextpnr
    else
      echo "Skipping nextpnr-himbaechel install, it already exists!"
    fi
}

install_teamviewer() {
  if which teamviewer > /dev/null; then
    return 0
  fi
    # Teamviewer install
    if uname -m | grep "x86_64" > /dev/null; then
      echo "Installing x86 Teamviewer..."
      wget -O teamviewer.deb "https://download.teamviewer.com/download/linux/teamviewer_amd64.deb"
    elif uname -m | grep "aarch64" > /dev/null; then
      echo "Installing aarch64 Teamviewer..."
      wget -O teamviewer.deb "https://download.teamviewer.com/download/linux/teamviewer_arm64.deb"
    fi

    sudo dpkg -i teamviewer.deb
    rm teamviewer.deb
}

install_sdrpp() {
  if which sdrpp > /dev/null; then
    return 0
  fi
    # Install SDR++
    # https://github.com/AlexandreRouma/SDRPlusPlus?tab=readme-ov-file#building-on-linux--bsd
    git clone https://github.com/AlexandreRouma/SDRPlusPlus
    mkdir -p SDRPlusPlus/build
    cd SDRPlusPlus/build
    cmake ..
    make -j${build_threads}
    sudo make install
    cd ../..
    rm -rf SDRPlusPlus
}

install_openhantek() {
  if which OpenHantek > /dev/null; then
    return 0
  fi
    # Install OpenHantek
    # https://github.com/OpenHantek/OpenHantek6022
    git clone https://github.com/OpenHantek/OpenHantek6022
    mkdir OpenHantek6022/build
    cd OpenHantek6022/build
    cmake ..
    make -j${build_threads}
    sudo make install
    cd ../..
    rm -rf OpenHantek6022
}

ensure_ssh_key() {
  # Generate SSH keys
  if [ ! -d ~/.ssh ]; then
    mkdir ~/.ssh
    ssh-keygen -f ~/.ssh/id_rsa -N ""
  fi
}

add_serial_groups() {
echo "Adding current user to dialout group"
sudo usermod -aG dialout,tty $USER
}

# ------------------------------------------------------------------------------
# apt and flatpak installs
# ------------------------------------------------------------------------------
apt_and_flatpak() {
  apt_packages="" # Filled in later
  # https://en.wikibooks.org/wiki/Bash_Shell_Scripting/Conditional_Expressions
  [ $install_desktop = true ] && apt_packages="${apt_packages} ${apt_desktop} ${apt_teamviewer}"
  [ $install_utilities = true ] && apt_packages="${apt_packages} ${apt_utilities}"
  [ $install_programming = true ] && apt_packages="${apt_packages} ${apt_programming} ${apt_sdrpp} ${apt_openhantek}"
  [ $install_fpga = true ] && apt_packages="${apt_packages} ${apt_fpga}"
  [ $install_rpi = true ] && apt_packages="${apt_packages} ${apt_rpi}"
  [ $install_install_deps = true ] && apt_packages="${apt_packages} ${apt_install_deps}"
  [ $install_superposition = true ] && [ "$(uname -m)" = "x86_64" ] && apt_packages="${apt_packages} ${apt_superposition}"
  # https://linuxsimply.com/bash-scripting-tutorial/array/array-operations/array-append
  [ $install_fpga = true ] && pip_packages=(${pip_packages[@]} ${pip_fpga[@]})

  if [ "$install_desktop" = true ]; then
    prepare_keepassxc
  fi

  apt_full_upgrade
  sudo apt install -y $apt_packages

  if [ $install_desktop ]; then
    install_flatpaks $flatpak_desktop
    setup_github_cli_repo
    install_steam
    install_albert
    install_openrocket

    if [ "$install_desktop" = true ]; then
      install_nrsc5_studio
    fi

    configure_firefox_chrome
  fi

  if [ $install_utilities ]; then
    allow_ufw_ssh
  fi

  install_pipx_packages "${pip_packages[@]}"

  if [ "$install_programming" ]; then
    install_rust
    install_vscode
  fi
}

# ------------------------------------------------------------------------------
# Platform-specific installations
# ------------------------------------------------------------------------------
platform() {
  if uname -m | grep "x86_64" > /dev/null; then
    echo "Installing x86 apps..."
    install_bazelisk

    if uname -a | grep "WSL2" > /dev/null || uname -a | grep "Microsoft" > /dev/null; then
      install_wsl_usbipd
    fi
  elif uname -m | grep "aarch64" > /dev/null; then
    echo "Installing aarch64 apps..."
    install_bazelisk
  fi
}

# ------------------------------------------------------------------------------
# Tools init
# ------------------------------------------------------------------------------
tools() {
  # FPGAs?
  if [ $install_fpga ]; then
    echo "Installing OSS FPGA toolchain"
    install_oss_cad_suite
    install_nextpnr_gowin
  fi

  if [ $install_desktop ] && ! which teamviewer > /dev/null; then
    install_teamviewer
  fi

  if [ $install_programming ] && ! which sdrpp > /dev/null; then
    install_sdrpp
  fi

  if [ $install_programming ] && ! which OpenHantek > /dev/null; then
    install_openhantek
  fi

  ensure_ssh_key
}


# ------------------------------------------------------------------------------
# Apply customizations from @neilbalch/Configurations repo
# ------------------------------------------------------------------------------
configurations() {
  if [ $clone_repo = true ]; then
    if [ ! -d ~/Configurations ]; then
      git clone https://github.com/neilbalch/Configurations.git ~/Configurations
    fi

    # Apply dotfiles
    cp ~/Configurations/Linux/.sshConfig ~/.ssh/config
    cp ~/Configurations/Linux/.bashrc ~/
    cp ~/Configurations/Linux/.vimrc ~/
    mkdir -p $HOME/.cache/vim/swapfiles
    mkdir -p /root
    sudo cp ~/Configurations/Linux/.vimrc /root/
    sudo mkdir -p /root/.cache/vim/swapfiles
    cp ~/Configurations/Linux/.gitconfig ~/

    # Install vscode extensions
    cp ~/Configurations/VSCode/extensions_list.txt .
    python3 ~/Configurations/VSCode/extension_installer.py
    rm extensions_list.txt
  else
    # Apply dotfiles
    wget https://raw.githubusercontent.com/neilbalch/Configurations/master/Linux/.sshConfig -O ~/.ssh/config
    wget https://raw.githubusercontent.com/neilbalch/Configurations/master/Linux/.bashrc -O ~/.bashrc
    wget https://raw.githubusercontent.com/neilbalch/Configurations/master/Linux/.vimrc -O ~/.vimrc
    mkdir -p $HOME/.cache/vim/swapfiles
    mkdir -p /root
    sudo wget https://raw.githubusercontent.com/neilbalch/Configurations/master/Linux/.vimrc -O /root/.vimrc
    sudo mkdir -p /root/.cache/vim/swapfiles
    wget https://raw.githubusercontent.com/neilbalch/Configurations/master/Linux/.gitconfig -O ~/.gitconfig

    # Install vscode extensions
    wget https://raw.githubusercontent.com/neilbalch/Configurations/master/VSCode/extension_installer.py
    wget https://raw.githubusercontent.com/neilbalch/Configurations/master/VSCode/extensions_list.txt
    ./extension_installer.py
    rm extension_installer.py extensions_list.txt
  fi
}

# https://benchmark.unigine.com/superposition
# Basic edition, personal use. Linux build is x86_64 only.
superposition() {
  if [ "$install_superposition" != true ]; then
    return 0
  fi

  if [ "$(uname -m)" != "x86_64" ]; then
    echo "Skipping Unigine Superposition: the Linux build is x86_64 only."
    return 0
  fi

  local install_dir="/opt/unigine-superposition"
  if [ -x "$install_dir/bin/launcher" ]; then
    echo "Unigine Superposition is already installed."
    return 0
  fi

  # /var/tmp stays on disk. /tmp is often a tmpfs too small for this 1.5 GB installer.
  local tmp installer
  tmp=$(mktemp -d /var/tmp/unigine-superposition.XXXXXX)
  installer="$tmp/Unigine_Superposition-1.1.run"

  echo "Downloading Unigine Superposition 1.1"
  if ! wget -q --show-progress "https://assets.unigine.com/d/Unigine_Superposition-1.1.run" -O "$installer"; then
    echo "Failed to download Unigine Superposition." >&2
    rm -rf "$tmp"
    return 1
  fi
  chmod +x "$installer"

  echo "Extracting Unigine Superposition to $install_dir"
  # --noexec skips postinstall.sh, which only writes a desktop file into $HOME
  # and then deletes the bundled icons. Makeself also extracts with umask 077.
  if ! sudo "$installer" --nox11 --noexec --target "$install_dir"; then
    echo "Failed to extract Unigine Superposition." >&2
    rm -rf "$tmp"
    return 1
  fi
  rm -rf "$tmp"

  sudo chmod -R a+rX "$install_dir"
  sudo find "$install_dir" -type f \( \
    -name launcher -o -name superposition -o -name superposition_cli -o -name Superposition \
  \) -exec chmod a+x {} +

  # Vendor launcher expects to be started from its bin directory.
  sudo tee /usr/local/bin/unigine-superposition > /dev/null << 'EOF'
#!/bin/sh
cd /opt/unigine-superposition/bin || exit 1
exec ./launcher "$@"
EOF
  sudo chmod a+x /usr/local/bin/unigine-superposition

  sudo tee /usr/share/applications/unigine-superposition.desktop > /dev/null << 'EOF'
[Desktop Entry]
Version=1.1
Type=Application
Name=Superposition Benchmark
GenericName=A GPU Stress test tool from the UNIGINE
Comment=Extreme performance and stability test for PC hardware
Exec=/opt/unigine-superposition/bin/launcher
Path=/opt/unigine-superposition/bin
Icon=/opt/unigine-superposition/icons/superposition_icon_256.png
Terminal=false
Categories=Launcher;Benchmark;
StartupNotify=false
EOF

  echo "Unigine Superposition installed. Launch it with unigine-superposition."
}

bento4() {
  if [ $install_bento4 ] && ! which mp4info > /dev/null; then
    # TODO: Find a way to make this URL pull the latest version, and be
    # supported on non-x86_64 platforms. Hopefully this doesn't involve
    # building from source!
    # https://github.com/axiomatic-systems/Bento4#cmakemake
    wget https://www.bok.net/Bento4/binaries/Bento4-SDK-1-6-0-641.x86_64-unknown-linux.zip -O BENTO4-TEMP.zip
    unzip BENTO4-TEMP.zip
    sudo cp Bento4-SDK-1-6-0-641.x86_64-unknown-linux/bin/* /usr/local/bin/
    rm -rf Bento4-SDK-1-6-0-641.x86_64-unknown-linux
    rm BENTO4-TEMP.zip
  fi
}

# Debug mode: https://stackoverflow.com/a/36273740/3339274
# set -x

# ------------------------------------------------------------------------------
# Parse CLI args
# ------------------------------------------------------------------------------
# https://linuxconfig.org/bash-script-flags-usage-with-arguments-examples
# The menu sources this file for the functions and package lists.
# Stop before getopts so sourcing does not install anything.
if [ "${SETUP_SOURCE_ONLY:-}" = 1 ]; then
  return 0
fi

while getopts 'Cn:dupfrDbs' OPTION; do
  case "$OPTION" in
    C) clone_repo=false;;
    n) build_threads=$OPTARG;;
    d) install_desktop=true;;
    u) install_utilities=true;;
    p) install_programming=true;;
    f) install_fpga=true;;
    r) install_rpi=true;;
    D) install_install_deps=false;;
    b) install_bento4=true;;
    s) install_superposition=true;;
    ?)
      echo -e "$(basename $0) [-C] [-n] [-d] [-u] [-p] [-f] [-r] [-D] [b] [-s]" >&2
      echo -e "-C\tDON'T clone the @neilbalch/Configurations repository to $HOME" >&2
      echo -e "-n\tSet number of make build threads (defaults to $(nproc))" >&2
      echo -e "-d\tInstall packages for Desktop Linux" >&2
      echo -e "-u\tInstall CLI utilities" >&2
      echo -e "-p\tInstall programming tools" >&2
      echo -e "-f\tInstall FPGA programming tools" >&2
      echo -e "-r\tInstall Raspberry Pi config tools" >&2
      echo -e "-D\tDON'T install dependencies for other packages (why?)" >&2
      echo -e "-b\tInstall Bento4's MP4 and DASH/HLS/CMAF tools" >&2
      echo -e "-s\tInstall the Unigine Superposition GPU benchmark" >&2
      exit 1
      ;;
  esac
done
shift "$(($OPTIND -1))"

# Make sure the current user can use serial ports.
# newgrp replaces this shell, so it stays on the direct path and out of the function the menu calls.
add_serial_groups
newgrp dialout

# Invoke all the things
apt_and_flatpak
platform
tools
configurations
bento4
superposition

# Just for fun :)
screenfetch

