#!/usr/bin/env bash
# Menu over system_setup.sh and the installers in this directory.
# Catalog, runner, and the curses menu live in this file. system_setup.sh and
# the installer scripts stay separate and are called from here.
# If Python 3 cannot import curses, this script offers to install python3.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

set +u
SETUP_SOURCE_ONLY=1
# shellcheck disable=SC1091
source "$HERE/system_setup.sh"
set -u

# Print the menu catalog as TSV:
# id, parent, kind, order, label, payload, description
# Package names come from system_setup.sh. A row whose parent is a package is
# a dependency: the menu hides it, and the runner installs it with that package.
print_catalog() {
  (
    set -euo pipefail
    set -f
    declare -A EMITTED=()

    emit() {
      local id=$1 parent=$2 kind=$3 order=$4 label=$5 payload=$6 description=$7
      if [[ -n ${EMITTED[$id]:-} ]]; then
        echo "duplicate feature id: $id" >&2
        exit 1
      fi
      EMITTED[$id]=1
      description=${description//$'\t'/ }
      description=${description//$'\n'/ }
      # Bash read collapses consecutive tabs, so empty fields are a single dash.
      [[ -z $parent ]] && parent="-"
      [[ -z $payload ]] && payload="-"
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$id" "$parent" "$kind" "$order" "$label" "$payload" "$description"
    }

    emit_one_apt() {
      local parent=$1 listname=$2 pkg=$3
      local id="apt-${parent}-${pkg}"
      local description="apt package (${listname})"
      case $pkg in
        keepassxc)
          description="Install keepassxc. Also adds the KeePassXC PPA and replaces Ubuntu's split packages."
          ;;
        gh)
          description="Install gh from the Ubuntu archive. Also adds the GitHub CLI apt repository afterwards."
          ;;
        golang)
          description="Go toolchain. Installed because Bazelisk uses go install."
          ;;
        pipx)
          description="pipx. Installed because this package is installed with pipx."
          ;;
        python3)
          description="Python 3. Installed because this item runs Python."
          ;;
        python3-pip)
          description="pip3. Installed because nextpnr installs a newer Apycula with pip3."
          ;;
      esac
      emit "$id" "$parent" apt 50 "$pkg" "$pkg" "$description"
    }

    # Attach every package in a list to one parent. Used for library packages and
    # the other packages a single installer needs.
    emit_apt() {
      local parent=$1 listname=$2 words=$3
      local -A seen=()
      local pkg
      for pkg in $words; do
        [[ -n ${seen[$pkg]:-} ]] && continue
        seen[$pkg]=1
        emit_one_apt "$parent" "$listname" "$pkg"
      done
    }

    emit_grouped_apt() {
      local listname=$1
      shift
      local -A seen=()
      local pkg group
      for pkg in "$@"; do
        [[ -n ${seen[$pkg]:-} ]] && continue
        seen[$pkg]=1
        group=${PKG_GROUP[$pkg]:-}
        if [[ -z $group ]]; then
          echo "No category for $listname package $pkg" >&2
          exit 1
        fi
        emit_one_apt "$group" "$listname" "$pkg"
      done
    }

    emit_pip() {
      local parent=$1 listname=$2
      shift 2
      local pkg
      for pkg in "$@"; do
        emit "pip-${parent}-${pkg}" "$parent" pipx 130 "$pkg" "$pkg" "pipx package (${listname})"
      done
    }

    emit_grouped_pip() {
      local listname=$1
      shift
      local pkg group
      for pkg in "$@"; do
        group=${PIP_GROUP[$pkg]:-}
        if [[ -z $group ]]; then
          echo "No category for $listname package $pkg" >&2
          exit 1
        fi
        emit "pip-${group}-${pkg}" "$group" pipx 130 "$pkg" "$pkg" "pipx package (${listname})"
      done
    }

    # Visible apt packages. Library packages are not in this map.
    declare -A PKG_GROUP=(
      [blender]=images
      [gimp]=images
      [inkscape]=images
      [kdenlive]=video
      [obs-studio]=video
      [vlc]=video
      [ffmpeg]=video
      [kicad]=cad
      [prusa-slicer]=cad
      [pulseview]=electronics
      [openocd]=electronics
      [stlink-tools]=electronics
      [firefox]=web
      [filezilla]=web
      [qbittorrent]=web
      [openvpn]=remote
      [keepassxc]=office
      [gh]=programming
      [octave]=programming
      [ant]=programming
      [cmake]=programming
      [git]=programming
      [make]=programming
      [openjdk-17-jre-headless]=programming
      [proot]=rpi
      [qemu-user]=rpi
      [qemu-utils]=rpi
      [rpi-imager]=rpi
      [bmon]=monitoring
      [btop]=monitoring
      [fio]=monitoring
      [gnome-system-monitor]=monitoring
      [htop]=monitoring
      [iotop]=monitoring
      [iperf3]=monitoring
      [screenfetch]=monitoring
      [gparted]=files
      [qdirstat]=files
      [rsync]=files
      [smartmontools]=files
      [devscripts]=terminal
      [pv]=terminal
      [screen]=terminal
      [tmux]=terminal
      [vim]=terminal
      [zoxide]=terminal
      [x11-apps]=extras
      [xcowsay]=extras
      [flatpak]=system
      [unattended-upgrades]=system
      [openssh-server]=system
    )

    declare -A PIP_GROUP=(
      [black]=programming
      [pyserial]=programming
      [python-vipaccess]=programming
      [yt-dlp]=web
      [fusesoc]=fpga
      [apycula]=fpga
    )

    declare -A FLATPAK_NAMES=(
      [com.discordapp.Discord]=Discord
      [com.hunterwittenborn.Celeste]=Celeste
      [com.spotify.Client]=Spotify
      [org.gpxsee.GPXSee]=GPXSee
      [io.github.brunofin.Cohesion]=Cohesion
      [io.github.nokse22.Exhibit]=Exhibit
      [io.github.pwr_solaar.solaar]=Solaar
      [io.github.shiftey.Desktop]="GitHub Desktop"
      [org.onlyoffice.desktopeditors]=ONLYOFFICE
      [org.stellarium.Stellarium]=Stellarium
    )

    declare -A FLATPAK_GROUP=(
      [com.discordapp.Discord]=remote
      [com.hunterwittenborn.Celeste]=files
      [com.spotify.Client]=video
      [org.gpxsee.GPXSee]=sky
      [io.github.brunofin.Cohesion]=office
      [io.github.nokse22.Exhibit]=images
      [io.github.pwr_solaar.solaar]=extras
      [io.github.shiftey.Desktop]=programming
      [org.onlyoffice.desktopeditors]=office
      [org.stellarium.Stellarium]=sky
    )

    declare -A FLATPAK_DESC=(
      [io.github.brunofin.Cohesion]="Unofficial Notion client from Flathub."
      [io.github.nokse22.Exhibit]="3D model viewer from Flathub."
      [com.hunterwittenborn.Celeste]="Syncthing client from Flathub."
    )

    # Category headers first, so the left pane stays in this order.
    emit images "" group 0 "Images and design" "" \
      "Image editors, vector drawing, and 3D modeling."
    emit video "" group 0 "Audio and video" "" \
      "Playback, recording, editing, and streaming."
    emit cad "" group 0 "CAD and making" "" \
      "Schematics, 3D printing, mechanical CAD, and model rockets."
    emit electronics "" group 0 Electronics "" \
      "Radios, instruments, embedded debug tools, and serial-port access. Build dependencies install with the program that needs them."
    emit games "" group 0 Games "" \
      "Steam and the World of Warships tools."
    emit web "" group 0 Web "" \
      "Browser, file transfer, and download tools."
    emit remote "" group 0 "Remote and chat" "" \
      "Chat, remote desktop, VPN, Grok Build, and the chat bots."
    emit office "" group 0 "Office and passwords" "" \
      "Documents, notes, and the password manager."
    emit sky "" group 0 "Maps and sky" "" \
      "GPS tracks and the planetarium."
    emit programming "" group 0 Programming "" \
      "Compilers, editors, and the programming languages."
    emit fpga "" group 0 FPGA "" \
      "OSS CAD Suite, nextpnr, and the Gowin tools. Library packages install with nextpnr."
    emit rpi "" group 0 "Raspberry Pi" "" \
      "Image writing, proot, and qemu. The Wi-Fi-to-Ethernet router scripts are not in this menu."
    emit monitoring "" group 0 Monitoring "" \
      "Process, disk, and network monitors."
    emit files "" group 0 "Files and disks" "" \
      "Disks, file copy, sync, and the NAS mount."
    emit terminal "" group 0 Terminal "" \
      "Shell tools, editors, and the shell configuration."
    emit extras "" group 0 "Desktop extras" "" \
      "Launcher, device tools, and the panel widgets."
    emit system "" group 0 System "" \
      "Flatpak, SSH, the fingerprint reader, WSL USB, and NetworkManager."
    emit bento4 "" call 250 Bento4 bento4 \
      "Install the Bento4 command line tools into /usr/local/bin."
    emit superposition "" call 260 "Unigine Superposition" superposition \
      "Install Superposition 1.1 for x86_64 under /opt/unigine-superposition. The libraries it needs are installed with it."

    emit_grouped_apt apt_desktop $apt_desktop
    emit_grouped_apt apt_utilities $apt_utilities
    emit_grouped_apt apt_programming $apt_programming
    emit_grouped_apt apt_rpi $apt_rpi
    emit_grouped_pip pip_packages "${pip_packages[@]}"
    emit_grouped_pip pip_fpga "${pip_fpga[@]}"

    app=""
    for app in $flatpak_desktop; do
      group=${FLATPAK_GROUP[$app]:-}
      if [[ -z $group ]]; then
        echo "No category for flatpak $app" >&2
        exit 1
      fi
      emit "flatpak-${app}" "$group" flatpak 60 "${FLATPAK_NAMES[$app]:-$app}" "$app" \
        "${FLATPAK_DESC[$app]:-Flatpak from Flathub}"
    done

    emit keepassxc-ppa apt-office-keepassxc call 20 "KeePassXC PPA" prepare_keepassxc \
      "Add the KeePassXC PPA and replace Ubuntu's split packages before keepassxc is installed."
    emit gh-repo apt-programming-gh call 70 "GitHub CLI repository" setup_github_cli_repo \
      "Add the GitHub CLI apt source after the gh package is installed. Matches system_setup.sh, which does not reinstall gh afterwards."

    emit steam games call 80 Steam install_steam \
      "Install the Steam .deb and enable the i386 architecture."
    emit albert extras call 90 Albert install_albert \
      "Install Albert, enable the default plugins, and bind Alt+Space."
    emit openrocket cad call 100 OpenRocket install_openrocket \
      "Download and install the latest OpenRocket release."
    emit firefox-chrome web call 110 "Firefox userChrome" configure_firefox_chrome \
      "Copy userChrome.css into the Snap Firefox profile when that profile exists."
    emit teamviewer remote call 200 TeamViewer install_teamviewer \
      "Install the TeamViewer .deb for this architecture. libminizip1 is installed with it."
    emit_apt teamviewer apt_teamviewer "$apt_teamviewer"
    emit nrsc5-studio electronics call 205 "NRSC5 Studio" install_nrsc5_studio \
      "Download the latest NRSC5 Studio .deb and install it."
    emit resolve video script 360 "DaVinci Resolve" install-davinci-resolve.sh \
      "Run the Resolve installer. It asks questions when it runs."
    emit resolve-pg video script 370 "Resolve project database" setup_resolve_pg.sh \
      "PostgreSQL for a Resolve project library, plus a backup script. Uses /mnt/nas-primary/Resolve Project Library."
    emit fusion360 cad script 380 "Fusion 360" install-fusion-360.sh \
      "Run install-fusion-360.sh. It stops when a Fusion prefix is already present."
    emit saturn-pcb cad script 385 "Saturn PCB Toolkit" install-saturn-pcb-toolkit.sh \
      "Download the Saturn PCB Toolkit MSI and install it with Proton Experimental. Skips the site's request form, and does nothing when the toolkit is already installed."
    emit chatgpt remote script 390 ChatGPT install-chatgpt.sh \
      "Download the latest ChatGPT desktop .deb and install it."
    emit grok-bot remote script 391 "Grok Bot" install-grok-bot.sh \
      "Download the latest Grok Bot desktop .deb from the bot download page and install it."
    emit claude-desktop remote script 394 "Claude Desktop" install-claude-desktop.sh \
      "Add Anthropic's apt repository and install the Claude desktop app. This is not the Claude Code command-line tool."
    emit grok-build remote script 392 "Grok Build" install-grok-build.sh \
      "Download the latest Grok Build desktop app from grok.com/product/build and install the Linux .deb."
    emit grok-build-cli remote script 393 "Grok Build CLI" install-grok-build-cli.sh \
      "Download the Grok Build command-line installer from grok.com/product/build and run it."
    emit potatoalert games script 400 PotatoAlert potato_alert_installer.sh \
      "Install PotatoAlert under ~/.local/opt."
    emit nanovna-saver electronics script 405 "NanoVNA Saver" nanovna_saver_installer.sh \
      "Download the newest desktop Linux build of NanoVNA Saver that starts, and install it under ~/.local/opt."
    emit wows games script 410 "World of Warships modpack" aslain_wows_modpack.sh \
      "Download Aslain's modpack and launch it in the Steam World of Warships prefix."
    emit desklamp extras script 340 "Desk lamp widget" install-desklamp.sh \
      "Install the Desk Lamp KDE widget for the Desk Corner bulb."
    emit kasa extras script 350 "Kasa widget" install-kasa.sh \
      "Install the Kasa KDE widget that lists devices on the LAN."
    emit gdrive-widget files script 330 "Google Drive activity widget" install-gdrive-activity.sh \
      "Panel widget that reads the audit log written by Google Drive sync."
    emit squirreldisk files script 315 SquirrelDisk install-squirreldisk.sh \
      "Download the latest SquirrelDisk AppImage and install it under ~/.local/opt."
    emit cpu-package-power monitoring script 415 "CPU package power" install-cpu-package-power.sh \
      "Build the Intel RAPL helper and System Monitor plugin. Adds a CPU Package Power sensor in watts."
    emit_apt cpu-package-power apt_install_deps "g++ cmake qt6-base-dev libkf6coreaddons-dev libksysguard-dev libsensors-dev ksystemstats"
    emit pdf-signing office script 420 "Okular PDF signing certificate" create-okular-pdf-signing-cert.sh \
      "Create a self-signed PDF signing certificate. Asks for a name and email when it runs."
    emit ufw-ssh system call 120 "Allow SSH in ufw" allow_ufw_ssh \
      "Allow OpenSSH through ufw."
    emit restart-network system script 900 "Restart NetworkManager" debian-restart-network.sh \
      "Restart NetworkManager."
    emit gdrive-sync files script 320 "Google Drive sync" setup-gdrive-sync.sh \
      "rclone bisync, with systemd user timers. Asks you to sign in to Google when it runs."
    emit nas files script 300 "NAS automount" automount-nas.sh \
      "autofs mount of //rpi4b-nas.local/NAS Primary. Asks for the SMB password when it runs."
    emit rust programming call 140 Rust install_rust \
      "Install rustup."
    emit vscode programming call 150 "VS Code" install_vscode \
      "Install the Microsoft VS Code .deb."
    emit bazelisk programming call 160 Bazelisk install_bazelisk \
      "Install Bazelisk with go install. The Go toolchain is installed with it."
    emit sdrpp electronics call 210 "SDR++" install_sdrpp \
      "Clone and build SDR++. Its build dependencies are installed with it."
    emit_apt sdrpp apt_sdrpp "$apt_sdrpp"
    emit openhantek electronics call 220 OpenHantek install_openhantek \
      "Clone and build OpenHantek 6022. Its build dependencies are installed with it."
    emit_apt openhantek apt_openhantek "$apt_openhantek"
    emit oss-cad fpga call 180 "OSS CAD Suite" install_oss_cad_suite \
      "Install OSS CAD Suite under /opt/oss-cad-suite and append it to PATH. Needs pv and wget. pv is in Terminal."
    emit nextpnr fpga call 190 "nextpnr-gowin" install_nextpnr_gowin \
      "Build nextpnr-himbaechel for Gowin GW1N-9 and GW2A-18. Its library packages are installed with it."
    emit_apt nextpnr apt_fpga "$apt_fpga"
    emit_apt superposition apt_superposition "$apt_superposition"

    emit dialout electronics call 45 "Serial port groups" add_serial_groups \
      "Add this user to the dialout and tty groups. Takes effect on the next login."
    emit ssh-key system call 230 "SSH key" ensure_ssh_key \
      "Create an empty-passphrase RSA key at ~/.ssh/id_rsa when ~/.ssh does not exist."
    emit dotfiles terminal call 240 Dotfiles configurations \
      "Clone neilbalch/Configurations and overwrite .bashrc, .vimrc, .gitconfig, and .ssh/config. Also installs that repo's VS Code extensions. Python 3 is installed with it."
    emit fingerprint system script 310 "CS9711 fingerprint reader" setup_fingerprint_reader.sh \
      "Build the CS9711 libfprint driver and install fprintd."
    emit wsl-usbipd system call 170 "WSL usbipd" install_wsl_usbipd \
      "Linux-side usbip tools. Skips itself when this machine is not WSL."

    # Toolchains are dependencies of the item that runs them. golang is Bazelisk.
    # pipx and python3 are each pipx package. python3-pip is nextpnr's pip3 install.
    # The other python3 rows are installers that invoke python3 themselves.
    for pkg in "${pip_packages[@]}" "${pip_fpga[@]}"; do
      group=${PIP_GROUP[$pkg]}
      emit_one_apt "pip-${group}-${pkg}" apt_install_deps pipx
      emit_one_apt "pip-${group}-${pkg}" apt_install_deps python3
    done
    emit_one_apt bazelisk apt_install_deps golang
    emit_one_apt nextpnr apt_install_deps python3
    emit_one_apt nextpnr apt_install_deps python3-pip
    for id in desklamp kasa gdrive-widget nanovna-saver dotfiles resolve; do
      emit_one_apt "$id" apt_install_deps python3
    done
  )
}

# Load the catalog into PARENT, KIND, ORDER, LABEL, PAYLOAD, DESC, KIDS, IDS, and TOPS.

load_catalog() {
  IDS=()
  TOPS=()
  declare -gA PARENT=() KIND=() ORDER=() LABEL=() PAYLOAD=() DESC=() KIDS=()
  local id parent kind order label payload description tsv
  tsv=$(print_catalog) || exit 1
  while IFS=$'\t' read -r id parent kind order label payload description || [[ -n ${id:-} ]]; do
    [[ -z ${id:-} || $id == \#* ]] && continue
    [[ $parent == "-" ]] && parent=""
    [[ $payload == "-" ]] && payload=""
    IDS+=("$id")
    PARENT[$id]=$parent
    KIND[$id]=$kind
    ORDER[$id]=$order
    LABEL[$id]=$label
    PAYLOAD[$id]=$payload
    DESC[$id]=$description
    if [[ -n $parent ]]; then
      KIDS[$parent]+="$id"$'\n'
    else
      TOPS+=("$id")
    fi
  done <<< "$tsv"
}

# Fills COLLECTED with selectable ids under $1.
# Selectable rows are packages and installers directly under a category.
# Children of a package are critical dependencies and are not menu rows.
collect_actionable() {
  COLLECTED=()
  _collect_actionable "$1"
}

_collect_actionable() {
  local id=$1 kid
  if [[ ${KIND[$id]} != group ]]; then
    COLLECTED+=("$id")
    return
  fi
  while IFS= read -r kid; do
    [[ -z $kid ]] && continue
    _collect_actionable "$kid"
  done <<< "${KIDS[$id]:-}"
}

# Run catalog ids. A category expands to its packages. A package also installs
# the dependencies nested under it. Every install starts with apt full-upgrade
# after repository setup that has to exist before apt update.
run_features() {
  mode=run
  while [[ $# -gt 0 ]]; do
    case $1 in
      --dry-run) mode=dry; shift ;;
      --check) mode=check; shift ;;
      --) shift; break ;;
      -*)
        echo "Unknown option: $1" >&2
        exit 1
        ;;
      *) break ;;
    esac
  done

  load_catalog

  check_catalog() {
    local id parent kind order payload missing=0
    if [[ ${#IDS[@]} -eq 0 ]]; then
      echo "Catalog is empty." >&2
      return 1
    fi
    for id in "${IDS[@]}"; do
      parent=${PARENT[$id]}
      kind=${KIND[$id]}
      order=${ORDER[$id]}
      payload=${PAYLOAD[$id]}
      if [[ -n $parent && -z ${KIND[$parent]:-} ]]; then
        echo "Missing parent $parent for $id" >&2
        missing=1
      elif [[ -n $parent && ${KIND[$parent]} != group && $kind == group ]]; then
        echo "Category $id cannot be nested under $parent" >&2
        missing=1
      fi
      case $kind in
        group|apt|flatpak|pipx|call|script) ;;
        *)
          echo "Unknown kind $kind for $id" >&2
          missing=1
          ;;
      esac
      if [[ $kind == group ]]; then
        collect_actionable "$id"
        if [[ ${#COLLECTED[@]} -lt 2 ]]; then
          echo "Category $id has ${#COLLECTED[@]} selectable item(s). A category needs at least two, otherwise the package is a top-level row." >&2
          missing=1
        fi
        continue
      fi
      if [[ $kind == apt && -n $parent && ${KIND[$parent]} == group ]]; then
        case $payload in
          lib*|*-dev|python3-apycula|golang|pipx|python3|python3-pip)
            echo "Library package $id is selectable. Attach it to the package that needs it." >&2
            missing=1
            ;;
        esac
      fi
      if [[ ! $order =~ ^[0-9]+$ || $order -eq 0 ]]; then
        echo "Feature $id needs a run order greater than 0" >&2
        missing=1
      fi
      if [[ $kind == call ]] && ! declare -F "$payload" >/dev/null; then
        echo "Missing function $payload for $id" >&2
        missing=1
      fi
      if [[ $kind == script && ! -f $HERE/$payload ]]; then
        echo "Missing script $payload for $id" >&2
        missing=1
      fi
    done
    if [[ $missing -ne 0 ]]; then
      return 1
    fi
    echo "Catalog OK: ${#IDS[@]} rows, ${#TOPS[@]} groups."
  }

  if [[ $mode == check ]]; then
    check_catalog
    exit
  fi

  if [[ $# -eq 0 ]]; then
    echo "No features given." >&2
    echo "Usage: setup.sh [--check | --dry-run | --run] ID..." >&2
    exit 1
  fi

  declare -A WANT=()
  # descend=1 walks the packages in a category. A package always pulls the
  # critical dependencies nested under it, whether or not descend is set.
  add_wanted() {
    local id=$1 descend=$2 kid
    if [[ -z ${KIND[$id]:-} ]]; then
      echo "Unknown feature: $id" >&2
      exit 1
    fi
    if [[ ${KIND[$id]} == group ]]; then
      if [[ $descend == 1 ]]; then
        while IFS= read -r kid; do
          [[ -z $kid ]] && continue
          add_wanted "$kid" 1
        done <<< "${KIDS[$id]:-}"
      fi
      return
    fi
    WANT[$id]=1
    while IFS= read -r kid; do
      [[ -z $kid ]] && continue
      add_wanted "$kid" 0
    done <<< "${KIDS[$id]:-}"
  }

  for arg in "$@"; do
    if [[ ${KIND[$arg]:-} == group ]]; then
      add_wanted "$arg" 1
    else
      add_wanted "$arg" 0
    fi
  done

  sorted_steps() {
    local i=0 id
    for id in "${IDS[@]}"; do
      if [[ -n ${WANT[$id]:-} ]]; then
        printf '%08d\t%08d\t%s\n' "${ORDER[$id]}" "$i" "$id"
      fi
      i=$((i + 1))
    done | sort -s -t $'\t' -k1,1n -k2,2n | cut -f3
  }

  mapfile -t STEPS < <(sorted_steps)
  if [[ ${#STEPS[@]} -eq 0 ]]; then
    echo "Nothing to run." >&2
    exit 1
  fi

  apt_names=()
  flatpak_names=()
  pip_names=()
  notes=()
  for id in "${STEPS[@]}"; do
    case ${KIND[$id]} in
      apt) apt_names+=("${PAYLOAD[$id]}") ;;
      flatpak) flatpak_names+=("${PAYLOAD[$id]}") ;;
      pipx) pip_names+=("${PAYLOAD[$id]}") ;;
    esac
  done

  dedupe() {
    local -n _src=$1
    local -a out=()
    local -A seen=()
    local x
    if [[ ${#_src[@]} -eq 0 ]]; then
      return 0
    fi
    for x in "${_src[@]}"; do
      if [[ -z ${seen[$x]:-} ]]; then
        seen[$x]=1
        out+=("$x")
      fi
    done
    _src=("${out[@]}")
  }

  has_pkg() {
    local needle=$1 x
    shift
    for x in "$@"; do
      [[ $x == "$needle" ]] && return 0
    done
    return 1
  }

  dedupe apt_names
  dedupe flatpak_names
  dedupe pip_names

  if [[ ${#flatpak_names[@]} -gt 0 ]]; then
    if [[ ${#apt_names[@]} -eq 0 ]] || ! has_pkg flatpak "${apt_names[@]}"; then
      apt_names+=(flatpak)
      notes+=("Also installing the flatpak package because Flatpak apps were selected.")
    fi
  fi
  notes+=("Full system upgrade runs before package installs.")

  for id in "${STEPS[@]}"; do
    parent=${PARENT[$id]:-}
    if [[ -n $parent && ${KIND[$parent]:-} != group ]]; then
      notes+=("Package dependencies are included and are not separate menu items.")
      break
    fi
  done

  apt_done=0
  flat_done=0
  pip_done=0

  ensure_apt() {
    if [[ $apt_done -eq 1 ]]; then
      return 0
    fi
    apt_done=1
    if [[ ${#apt_names[@]} -eq 0 ]]; then
      return 0
    fi
    echo
    echo "==> Install apt packages"
    if [[ $mode == dry ]]; then
      echo "    sudo apt update"
      echo "    sudo apt install -y ${apt_names[*]}"
      return 0
    fi
    sudo apt update
    sudo apt install -y "${apt_names[@]}"
  }

  run_call() {
    local fn=$1
    (
      set +u
      set +o pipefail
      set -e
      install_superposition=true
      install_bento4=true
      clone_repo=true
      if ! declare -F "$fn" >/dev/null; then
        echo "Unknown setup function: $fn" >&2
        exit 1
      fi
      "$fn"
    )
  }

  echo "Working directory: $PWD"
  echo "${#STEPS[@]} features."
  for note in "${notes[@]+"${notes[@]}"}"; do
    echo "$note"
  done
  if [[ $mode == dry ]]; then
    echo "Dry run. Nothing will be installed."
  else
    echo "Checking sudo. Some steps install packages."
    sudo -v
  fi

  # Repository setup ordered before the upgrade (the KeePassXC PPA) runs first.
  # The upgrade then runs before every package install.
  pre_steps=()
  post_steps=()
  for id in "${STEPS[@]}"; do
    if [[ ${ORDER[$id]} -lt 40 ]]; then
      pre_steps+=("$id")
    else
      post_steps+=("$id")
    fi
  done

  run_steps() {
    local id kind label payload
    for id in "$@"; do
      kind=${KIND[$id]}
      label=${LABEL[$id]}
      payload=${PAYLOAD[$id]}
      case $kind in
        apt)
          ensure_apt
          ;;
        flatpak)
          ensure_apt
          if [[ $flat_done -eq 0 ]]; then
            flat_done=1
            echo
            echo "==> Install Flatpaks"
            if [[ $mode == dry ]]; then
              echo "    install_flatpaks ${flatpak_names[*]}"
            elif ! install_flatpaks "${flatpak_names[@]}"; then
              echo "Failed: Install Flatpaks" >&2
              exit 1
            fi
          fi
          ;;
        pipx)
          ensure_apt
          if [[ $pip_done -eq 0 ]]; then
            pip_done=1
            echo
            echo "==> Install pipx packages"
            if [[ $mode == dry ]]; then
              echo "    install_pipx_packages ${pip_names[*]}"
            else
              hash -r
              if ! install_pipx_packages "${pip_names[@]}"; then
                echo "Failed: Install pipx packages" >&2
                exit 1
              fi
            fi
          fi
          ;;
        call)
          echo
          echo "==> $label"
          if [[ $mode == dry ]]; then
            echo "    $payload"
          elif ! run_call "$payload"; then
            echo "Failed: $label" >&2
            exit 1
          fi
          ;;
        script)
          echo
          echo "==> $label"
          if [[ $mode == dry ]]; then
            echo "    bash $HERE/$payload"
          elif ! bash "$HERE/$payload"; then
            echo "Failed: $label" >&2
            exit 1
          fi
          ;;
        *)
          echo "Unknown kind $kind for $id" >&2
          exit 1
          ;;
      esac
    done
  }

  if [[ ${#pre_steps[@]} -gt 0 ]]; then
    run_steps "${pre_steps[@]}"
  fi

  echo
  echo "==> Full system upgrade"
  if [[ $mode == dry ]]; then
    echo "    apt_full_upgrade"
  elif ! run_call apt_full_upgrade; then
    echo "Failed: Full system upgrade" >&2
    exit 1
  fi

  if [[ ${#post_steps[@]} -gt 0 ]]; then
    run_steps "${post_steps[@]}"
  fi

  if [[ $mode == dry ]]; then
    echo
    echo "Dry run finished."
  else
    echo
    echo "Finished."
  fi
}

usage() {
  cat <<EOF
Usage: setup.sh [--python | --catalog | --check | --dry-run ID... | --run ID... | --self-test]

  --python     open the menu (this is also the default)
  --catalog    print the feature list
  --check      check that every menu item points at a real function or script
  --dry-run    print what the runner would do for the given ids
  --run        run the named feature ids
  --self-test  check the menu against the catalog without opening it

A category id runs every item in that category.
A package id also installs its dependencies. Those dependencies are not menu items.
Every install starts with a full system upgrade before package installs.
With no arguments, opens the menu. If Python 3 cannot import curses, offers to
install the python3 package first.
EOF
}

python_menu_ready() {
  python3 -c 'import curses' >/dev/null 2>&1
}

ensure_python_menu() {
  if python_menu_ready; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    echo "The setup menu needs the python3 package, which includes curses." >&2
    echo "Install it, then run setup.sh again. --catalog, --check, --dry-run, and --run do not need Python." >&2
    exit 1
  fi
  echo "The setup menu needs the python3 package, which includes curses."
  read -r -p "Install it with apt? [Y/n] " ans
  ans=${ans,,}
  if [[ $ans == n || $ans == no ]]; then
    echo "Not installing Python. --catalog, --check, --dry-run, and --run still work." >&2
    exit 1
  fi
  sudo apt-get update
  sudo apt-get install -y python3
  if ! python_menu_ready; then
    echo "python3 is installed, but curses still did not import." >&2
    exit 1
  fi
}

run_python() {
  # The menu program must not be on stdin. python3 - would consume the
  # terminal, and curses would then have no keyboard input to scroll with.
  SETUP_DIR="$HERE" SETUP_SH="$HERE/setup.sh" python3 /dev/fd/3 "$@" 3<< 'END_SETUP_PYTHON'
"""Curses menu for the Linux setup catalog.

Open it with setup.sh. That script installs python3 when curses is missing.

Keys:
  Up/Down move     Left/Right switch pane
  Space            toggle the current category or item
  a / n            select all / clear the open category
  i                install        p preview        q quit

Only categories have selectable children. Critical dependencies of a package
are installed with that package and are not rows in the menu.
"""

from __future__ import annotations

import curses
import os
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(os.environ["SETUP_DIR"])
SETUP = os.environ["SETUP_SH"]

HELP = (
    "Up/Down move  Left/Right pane  Space toggle  "
    "a all  n none  i install  p preview  q quit"
)


@dataclass(frozen=True)
class Feature:
    id: str
    parent: str
    kind: str
    order: int
    label: str
    payload: str
    description: str


class Catalog:
    def __init__(self, features: list[Feature]) -> None:
        self.features = features
        self.by_id = {feature.id: feature for feature in features}
        self.children: dict[str, list[str]] = {}
        for feature in features:
            self.children.setdefault(feature.parent, []).append(feature.id)
        self.tops = [feature.id for feature in features if feature.parent == ""]

    def actionable_under(self, feature_id: str) -> list[str]:
        """Selectable ids under a category, or the one package when given a package.

        Children of a package are critical dependencies. They stay out of the menu.
        """
        feature = self.by_id[feature_id]
        if feature.kind != "group":
            return [feature_id]
        found: list[str] = []

        def walk(current: str) -> None:
            for child in self.children.get(current, []):
                if self.by_id[child].kind == "group":
                    walk(child)
                else:
                    found.append(child)

        walk(feature_id)
        return found

    def mark(self, selected: set[str], feature_id: str) -> str:
        ids = self.actionable_under(feature_id)
        if not ids:
            return "off"
        count = sum(1 for item in ids if item in selected)
        if count == 0:
            return "off"
        if count == len(ids):
            return "on"
        return "partial"

    def toggle(self, selected: set[str], feature_id: str) -> None:
        ids = self.actionable_under(feature_id)
        if not ids:
            return
        if all(item in selected for item in ids):
            selected.difference_update(ids)
        else:
            selected.update(ids)

    def set_under(self, selected: set[str], feature_id: str, on: bool) -> None:
        ids = self.actionable_under(feature_id)
        if on:
            selected.update(ids)
        else:
            selected.difference_update(ids)

    def rows_for(self, top_id: str) -> list[tuple[str, int]]:
        if self.by_id[top_id].kind != "group":
            return []
        rows: list[tuple[str, int]] = []

        def walk(current: str, depth: int) -> None:
            for child in self.children.get(current, []):
                if self.by_id[child].kind == "group":
                    walk(child, depth)
                else:
                    rows.append((child, depth))

        walk(top_id, 0)
        return rows


def load_catalog() -> Catalog:
    result = subprocess.run(
        ["bash", SETUP, "--catalog"],
        check=True,
        capture_output=True,
        text=True,
    )
    features: list[Feature] = []
    for line in result.stdout.splitlines():
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 7:
            raise SystemExit(f"Bad catalog line: {line!r}")
        feature_id, parent, kind, order, label, payload, description = parts
        if parent == "-":
            parent = ""
        if payload == "-":
            payload = ""
        features.append(
            Feature(
                feature_id,
                parent,
                kind,
                int(order),
                label,
                payload,
                description,
            )
        )
    return Catalog(features)


def box(state: str) -> str:
    return {"on": "[x]", "off": "[ ]", "partial": "[-]" }[state]


def selected_ids(catalog: Catalog, selected: set[str]) -> list[str]:
    return [
        feature.id
        for feature in catalog.features
        if feature.id in selected and feature.kind != "group"
    ]


def run_outside(stdscr: curses.window, action) -> None:
    curses.def_prog_mode()
    curses.endwin()
    try:
        action()
    finally:
        stdscr.refresh()
        curses.flushinp()
        curses.curs_set(0)


def confirm_and_run(catalog: Catalog, selected: set[str], dry: bool) -> None:
    ids = selected_ids(catalog, selected)
    print()
    if not ids:
        print("Nothing selected.")
        input("Press Enter to return to the menu.")
        return
    print(f"{len(ids)} features:")
    for feature_id in ids:
        print(f"  {catalog.by_id[feature_id].label}")
    print()
    if dry:
        subprocess.call(["bash", SETUP, "--dry-run", *ids])
        print()
        input("Press Enter to return to the menu.")
        return
    answer = input("Run these now? [y/N] ").strip().lower()
    if answer != "y":
        print("Cancelled.")
        input("Press Enter to return to the menu.")
        return
    subprocess.call(["bash", SETUP, "--run", *ids])
    print()
    input("Press Enter to return to the menu.")


def put(stdscr: curses.window, y: int, x: int, text: str, width: int, attr: int) -> None:
    if width <= 0:
        return
    shown = text[:width].ljust(width)
    try:
        stdscr.addnstr(y, x, shown, width, attr)
    except curses.error:
        pass


def draw(stdscr: curses.window, catalog: Catalog, selected: set[str], state: dict) -> None:
    stdscr.erase()
    rows, cols = stdscr.getmaxyx()
    if rows < 8 or cols < 40:
        put(stdscr, 0, 0, "Terminal is too small. q quits.", cols - 1, 0)
        stdscr.refresh()
        return

    has_color = state["color"]
    left_w = 34 if cols >= 70 else max(20, cols // 3)
    body_top = 2
    body_h = rows - 4
    right_x = left_w
    right_w = cols - right_x

    header_attr = curses.A_BOLD
    if has_color:
        header_attr |= curses.color_pair(1)
    count = len(selected_ids(catalog, selected))
    put(
        stdscr,
        0,
        0,
        f" Linux setup   {count} selected",
        cols - 1,
        header_attr,
    )
    left_title = "Menu" if state["pane"] == "left" else "menu"
    right_title = "Items" if state["pane"] == "right" else "items"
    put(stdscr, 1, 0, f" {left_title}", left_w, curses.A_BOLD if state["pane"] == "left" else 0)
    put(stdscr, 1, right_x, f" {right_title}", right_w - 1, curses.A_BOLD if state["pane"] == "right" else 0)

    tops = catalog.tops
    state["left_scroll"] = clamp(state["left_index"], state["left_scroll"], body_h)
    for row, feature_id in enumerate(tops):
        if row < state["left_scroll"] or row >= state["left_scroll"] + body_h:
            continue
        feature = catalog.by_id[feature_id]
        ids = catalog.actionable_under(feature_id)
        on = sum(1 for item in ids if item in selected)
        if feature.kind == "group":
            text = f" {box(catalog.mark(selected, feature_id))} {feature.label} {on}/{len(ids)}"
        else:
            text = f" {box(catalog.mark(selected, feature_id))} {feature.label}"
        attr = attr_for(has_color, catalog.mark(selected, feature_id), state["pane"] == "left" and row == state["left_index"])
        put(stdscr, body_top + row - state["left_scroll"], 0, text, left_w, attr)

    top_id = tops[state["left_index"]]
    rows_right = catalog.rows_for(top_id)
    state["right_rows"] = rows_right
    if rows_right:
        state["right_index"] = min(max(state["right_index"], 0), len(rows_right) - 1)
    else:
        state["right_index"] = 0
    state["right_scroll"] = clamp(state["right_index"], state["right_scroll"], body_h)
    for row, (feature_id, depth) in enumerate(rows_right):
        if row < state["right_scroll"] or row >= state["right_scroll"] + body_h:
            continue
        feature = catalog.by_id[feature_id]
        text = f"{'  ' * depth} {box(catalog.mark(selected, feature_id))} {feature.label}"
        attr = attr_for(
            has_color,
            catalog.mark(selected, feature_id),
            state["pane"] == "right" and row == state["right_index"],
        )
        put(stdscr, body_top + row - state["right_scroll"], right_x, text, right_w - 1, attr)
    if not rows_right:
        put(stdscr, body_top, right_x, " No separate options.", right_w - 1, 0)

    put(stdscr, rows - 2, 0, HELP, cols - 1, curses.A_DIM if not has_color else curses.color_pair(4))
    if state["pane"] == "left":
        focused = catalog.by_id[top_id]
    elif rows_right:
        focused = catalog.by_id[rows_right[state["right_index"]][0]]
    else:
        focused = catalog.by_id[top_id]
    put(stdscr, rows - 1, 0, focused.description, cols - 1, 0)
    stdscr.refresh()


def attr_for(has_color: bool, mark: str, current: bool) -> int:
    attr = curses.A_REVERSE if current else 0
    if has_color and not current:
        if mark == "on":
            attr |= curses.color_pair(2)
        elif mark == "partial":
            attr |= curses.color_pair(3)
    return attr


def clamp(cursor: int, scroll: int, height: int) -> int:
    if height < 1:
        return 0
    if cursor < scroll:
        return cursor
    if cursor >= scroll + height:
        return cursor - height + 1
    return scroll


def move(state: dict, key: int, body_h: int) -> None:
    pane = state["pane"]
    if pane == "left":
        last = max(0, len(state["tops"]) - 1)
        index_key = "left_index"
    else:
        last = max(0, len(state["right_rows"]) - 1)
        index_key = "right_index"
    index = state[index_key]
    if key in (curses.KEY_UP, ord("k")):
        index -= 1
    elif key in (curses.KEY_DOWN, ord("j")):
        index += 1
    elif key == curses.KEY_PPAGE:
        index -= max(1, body_h - 1)
    elif key == curses.KEY_NPAGE:
        index += max(1, body_h - 1)
    elif key == curses.KEY_HOME:
        index = 0
    elif key == curses.KEY_END:
        index = last
    state[index_key] = max(0, min(last, index))


def run(stdscr: curses.window) -> None:
    try:
        curses.curs_set(0)
    except curses.error:
        pass
    stdscr.keypad(True)
    has_color = False
    try:
        curses.start_color()
        curses.use_default_colors()
        curses.init_pair(1, curses.COLOR_CYAN, -1)
        curses.init_pair(2, curses.COLOR_GREEN, -1)
        curses.init_pair(3, curses.COLOR_YELLOW, -1)
        curses.init_pair(4, curses.COLOR_WHITE, -1)
        has_color = True
    except curses.error:
        has_color = False

    catalog = state_catalog(stdscr)
    selected: set[str] = set()
    state = {
        "color": has_color,
        "pane": "left",
        "left_index": 0,
        "left_scroll": 0,
        "right_index": 0,
        "right_scroll": 0,
        "right_rows": [],
        "tops": catalog.tops,
    }
    right_memory: dict[str, int] = {}
    open_top = ""

    while True:
        rows, _cols = stdscr.getmaxyx()
        body_h = max(1, rows - 4)
        top_id = catalog.tops[state["left_index"]]
        if top_id != open_top:
            state["right_index"] = right_memory.get(top_id, 0)
            state["right_scroll"] = 0
            open_top = top_id
        draw(stdscr, catalog, selected, state)
        right_memory[top_id] = state["right_index"]
        key = stdscr.getch()
        if key == curses.KEY_RESIZE:
            continue
        if key in (ord("q"), ord("Q")):
            return
        if key in (curses.KEY_LEFT, curses.KEY_RIGHT, 9, curses.KEY_BTAB):
            if key == curses.KEY_RIGHT or (key == 9 and state["pane"] == "left"):
                if state["right_rows"]:
                    state["pane"] = "right"
            elif key == curses.KEY_LEFT or key in (9, curses.KEY_BTAB):
                state["pane"] = "left"
            continue
        if key in (curses.KEY_UP, curses.KEY_DOWN, curses.KEY_PPAGE, curses.KEY_NPAGE,
                   curses.KEY_HOME, curses.KEY_END, ord("k"), ord("j")):
            move(state, key, body_h)
            continue
        if key == ord(" "):
            if state["pane"] == "left":
                catalog.toggle(selected, top_id)
            elif state["right_rows"]:
                feature_id = state["right_rows"][state["right_index"]][0]
                catalog.toggle(selected, feature_id)
            continue
        if key in (ord("a"), ord("A")):
            catalog.set_under(selected, top_id, True)
            continue
        if key in (ord("n"), ord("N")):
            catalog.set_under(selected, top_id, False)
            continue
        if key in (ord("i"), ord("I"), ord("p"), ord("P")):
            dry = key in (ord("p"), ord("P"))
            run_outside(stdscr, lambda: confirm_and_run(catalog, selected, dry))
            stdscr.clear()


def state_catalog(stdscr: curses.window) -> Catalog:
    try:
        return load_catalog()
    except (OSError, subprocess.CalledProcessError) as exc:
        curses.endwin()
        raise SystemExit(f"Could not read the catalog: {exc}") from exc


def self_test() -> int:
    catalog = load_catalog()
    ids = {feature.id for feature in catalog.features}
    if len(ids) != len(catalog.features):
        raise SystemExit("Duplicate catalog ids")
    for feature in catalog.features:
        if feature.parent and feature.parent not in catalog.by_id:
            raise SystemExit(f"Missing parent {feature.parent} for {feature.id}")
        if feature.kind == "script" and not (ROOT / feature.payload).is_file():
            raise SystemExit(f"Missing script {feature.payload}")
        if "wifi-to-eth" in feature.payload or feature.payload.endswith(".py") or feature.payload.endswith(".qml"):
            raise SystemExit(f"Helper listed as a feature: {feature.id}")

    required = [
        "images",
        "apt-images-blender",
        "apt-office-keepassxc",
        "keepassxc-ppa",
        "flatpak-com.discordapp.Discord",
        "teamviewer",
        "apt-teamviewer-libminizip1",
        "nrsc5-studio",
        "nanovna-saver",
        "squirreldisk",
        "cpu-package-power",
        "chatgpt",
        "grok-bot",
        "claude-desktop",
        "grok-build",
        "grok-build-cli",
        "saturn-pcb",
        "sdrpp",
        "superposition",
        "bento4",
        "fingerprint",
        "dotfiles",
        "gdrive-sync",
        "gdrive-widget",
        "apt-nextpnr-libboost-dev",
        "apt-nextpnr-python3-apycula",
    ]
    for feature_id in required:
        if feature_id not in catalog.by_id:
            raise SystemExit(f"Missing feature {feature_id}")
    if catalog.by_id["nrsc5-studio"].payload != "install_nrsc5_studio":
        raise SystemExit("NRSC5 Studio does not call install_nrsc5_studio")
    if catalog.by_id["nanovna-saver"].payload != "nanovna_saver_installer.sh":
        raise SystemExit("NanoVNA Saver does not point at nanovna_saver_installer.sh")
    squirreldisk = catalog.by_id["squirreldisk"]
    if squirreldisk.parent != "files" or squirreldisk.payload != "install-squirreldisk.sh":
        raise SystemExit("SquirrelDisk should be a Files and disks item that runs install-squirreldisk.sh")
    cpu_power = catalog.by_id["cpu-package-power"]
    if cpu_power.parent != "monitoring" or cpu_power.payload != "install-cpu-package-power.sh":
        raise SystemExit("CPU package power should be a Monitoring item that runs install-cpu-package-power.sh")
    chatgpt = catalog.by_id["chatgpt"]
    if chatgpt.parent != "remote" or chatgpt.payload != "install-chatgpt.sh":
        raise SystemExit("ChatGPT should be a Remote and chat item that runs install-chatgpt.sh")
    grok_bot = catalog.by_id["grok-bot"]
    if grok_bot.parent != "remote" or grok_bot.payload != "install-grok-bot.sh":
        raise SystemExit("Grok Bot should be a Remote and chat item that runs install-grok-bot.sh")
    claude_desktop = catalog.by_id["claude-desktop"]
    if claude_desktop.parent != "remote" or claude_desktop.payload != "install-claude-desktop.sh":
        raise SystemExit("Claude Desktop should be a Remote and chat item that runs install-claude-desktop.sh")
    if "chatgpt-grok" in catalog.by_id:
        raise SystemExit("ChatGPT and Grok Bot should be separate menu items")
    grok_build = catalog.by_id["grok-build"]
    if grok_build.parent != "remote" or grok_build.payload != "install-grok-build.sh":
        raise SystemExit("Grok Build should be a Remote and chat item that runs install-grok-build.sh")
    grok_cli = catalog.by_id["grok-build-cli"]
    if grok_cli.parent != "remote" or grok_cli.payload != "install-grok-build-cli.sh":
        raise SystemExit("Grok Build CLI should be a Remote and chat item that runs install-grok-build-cli.sh")
    saturn = catalog.by_id["saturn-pcb"]
    if saturn.parent != "cad" or saturn.payload != "install-saturn-pcb-toolkit.sh":
        raise SystemExit("Saturn PCB Toolkit should be a CAD item that runs install-saturn-pcb-toolkit.sh")
    for leaf in ("bento4", "superposition"):
        feature = catalog.by_id[leaf]
        if feature.kind == "group" or feature.parent:
            raise SystemExit(f"{leaf} should be a top-level package, not a category")
        if catalog.rows_for(leaf):
            raise SystemExit(f"{leaf} should not open a folder of children")

    visible = {feature_id for top in catalog.tops for feature_id, _depth in catalog.rows_for(top)}
    if any(item.startswith("apt-cpu-package-power-") for item in visible):
        raise SystemExit("CPU package power build dependencies are menu rows")
    for top in catalog.tops:
        rows = catalog.rows_for(top)
        if catalog.by_id[top].kind == "group" and len(rows) < 2:
            raise SystemExit(f"Category {top} has {len(rows)} selectable item(s)")
        for feature_id, depth in rows:
            parent = catalog.by_id[catalog.by_id[feature_id].parent]
            if parent.kind != "group":
                raise SystemExit(f"{feature_id} is selectable under {parent.id}")
            if depth != 0:
                raise SystemExit(f"{feature_id} is nested under a package")
            feature = catalog.by_id[feature_id]
            if feature.kind == "apt" and (
                feature.payload.startswith("lib")
                or feature.payload.endswith("-dev")
                or feature.payload in {"python3-apycula", "golang", "pipx", "python3", "python3-pip"}
            ):
                raise SystemExit(f"Library package {feature_id} is selectable")
    for gone in ("screenfetch-run", "full-upgrade", "deps", "base"):
        if gone in ids:
            raise SystemExit(f"{gone} is still a menu row")
    parents = {
        "dialout": "electronics",
        "ssh-key": "system",
        "dotfiles": "terminal",
        "fingerprint": "system",
        "wsl-usbipd": "system",
        "apt-bazelisk-golang": "bazelisk",
        "apt-nextpnr-python3-pip": "nextpnr",
        "apt-pip-programming-black-pipx": "pip-programming-black",
        "apt-nanovna-saver-python3": "nanovna-saver",
        "apt-dotfiles-python3": "dotfiles",
        "apt-resolve-python3": "resolve",
        "apt-desklamp-python3": "desklamp",
        "apt-kasa-python3": "kasa",
        "apt-gdrive-widget-python3": "gdrive-widget",
    }
    for feature_id, parent_id in parents.items():
        feature = catalog.by_id.get(feature_id)
        if feature is None or feature.parent != parent_id:
            raise SystemExit(f"{feature_id} should be installed with {parent_id}")
    if "apt-monitoring-screenfetch" not in visible:
        raise SystemExit("The screenfetch package should stay in Monitoring")
    for feature in catalog.features:
        if not feature.parent:
            continue
        parent = catalog.by_id[feature.parent]
        if parent.kind != "group" and feature.id in visible:
            raise SystemExit(f"Dependency {feature.id} is shown in the menu")
        if parent.kind != "group" and feature.kind == "group":
            raise SystemExit(f"Category {feature.id} is nested under {parent.id}")

    hidden = [
        "keepassxc-ppa",
        "gh-repo",
        "apt-teamviewer-libminizip1",
        "apt-sdrpp-g++",
        "apt-openhantek-fakeroot",
        "apt-superposition-libgl1",
        "apt-nextpnr-libboost-dev",
        "apt-nextpnr-libeigen3-dev",
        "apt-nextpnr-python3-apycula",
    ]
    for feature_id in hidden:
        if feature_id in visible:
            raise SystemExit(f"Dependency {feature_id} is a menu row")
        if feature_id not in catalog.by_id:
            raise SystemExit(f"Missing dependency {feature_id}")

    selected: set[str] = set()
    catalog.toggle(selected, "images")
    if "apt-images-blender" not in selected or "flatpak-io.github.nokse22.Exhibit" not in selected:
        raise SystemExit("Selecting Images and design did not select its packages")
    catalog.toggle(selected, "images")
    if selected:
        raise SystemExit("Second Images toggle should clear the group")
    catalog.toggle(selected, "images")
    catalog.toggle(selected, "apt-images-blender")
    if catalog.mark(selected, "images") != "partial":
        raise SystemExit("Images and design should be partial after unchecking blender")
    if "apt-images-blender" in selected:
        raise SystemExit("blender stayed selected")
    catalog.set_under(selected, "images", False)

    catalog.toggle(selected, "electronics")
    if "nrsc5-studio" not in selected or "nanovna-saver" not in selected or "sdrpp" not in selected or "dialout" not in selected:
        raise SystemExit("Selecting Electronics did not select its packages")
    if any(item.startswith("apt-sdrpp-") or item.startswith("apt-openhantek-") or item == "apt-nanovna-saver-python3" for item in selected):
        raise SystemExit("Selecting Electronics selected a library package")
    catalog.set_under(selected, "electronics", False)

    catalog.toggle(selected, "sdrpp")
    if selected != {"sdrpp"}:
        raise SystemExit(f"Selecting SDR++ should select only that row, got {sorted(selected)}")
    if catalog.rows_for("sdrpp"):
        raise SystemExit("SDR++ should not have selectable children")
    catalog.set_under(selected, "sdrpp", False)

    def dry(ids: list[str]) -> str:
        result = subprocess.run(
            ["bash", SETUP, "--dry-run", *ids],
            check=True,
            capture_output=True,
            text=True,
        )
        return result.stdout

    sdr = dry(["sdrpp"])
    if "install_sdrpp" not in sdr or "libfftw3-dev" not in sdr:
        raise SystemExit("SDR++ dry run did not include its build dependencies")
    if "fakeroot" in sdr:
        raise SystemExit("SDR++ dry run included OpenHantek dependencies")
    keepass = dry(["apt-office-keepassxc"])
    if "prepare_keepassxc" not in keepass or "keepassxc" not in keepass or "apt_full_upgrade" not in keepass:
        raise SystemExit("KeePassXC dry run did not include its PPA step and the system upgrade")
    if not (keepass.find("prepare_keepassxc") < keepass.find("apt_full_upgrade") < keepass.find("apt install -y")):
        raise SystemExit("KeePassXC should add its PPA, upgrade, then install")
    team = dry(["teamviewer"])
    if "libminizip1" not in team or "install_teamviewer" not in team:
        raise SystemExit("TeamViewer dry run did not include libminizip1")
    bench = dry(["superposition"])
    if "\n    superposition\n" not in bench or "libfontconfig1" not in bench:
        raise SystemExit("Superposition dry run did not include its libraries")
    if any(item.startswith("apt-superposition-") for item in visible):
        raise SystemExit("Superposition libraries are menu rows")
    studio = dry(["nrsc5-studio"])
    if "install_nrsc5_studio" not in studio:
        raise SystemExit("NRSC5 Studio dry run did not call its installer")
    nano = dry(["nanovna-saver"])
    if "nanovna_saver_installer.sh" not in nano or "python3" not in nano:
        raise SystemExit("NanoVNA Saver dry run did not call its installer with python3")
    package_power = dry(["cpu-package-power"])
    if "install-cpu-package-power.sh" not in package_power or "libksysguard-dev" not in package_power or "libsensors-dev" not in package_power:
        raise SystemExit("CPU package power dry run did not include its build dependencies")
    if package_power.find("apt_full_upgrade") > package_power.find("install-cpu-package-power.sh"):
        raise SystemExit("CPU package power upgraded after its installer")
    if nano.find("apt_full_upgrade") > nano.find("nanovna_saver_installer.sh"):
        raise SystemExit("NanoVNA Saver upgraded after its installer")
    electronics = dry(["electronics"])
    apt_lines = [line for line in electronics.splitlines() if "apt install -y" in line]
    if len(apt_lines) != 1 or apt_lines[0].split().count("g++") != 1:
        raise SystemExit(f"Electronics apt line did not dedupe g++: {apt_lines}")
    if "wifi-to-eth" in electronics:
        raise SystemExit("Electronics dry run mentioned the Wi-Fi router scripts")
    fpga = dry(["nextpnr"])
    if "libboost-dev" not in fpga or "libeigen3-dev" not in fpga or "python3-apycula" not in fpga or "python3-pip" not in fpga:
        raise SystemExit("nextpnr dry run did not include its library packages")
    if any(item.startswith("apt-nextpnr-") for item in visible):
        raise SystemExit("nextpnr library packages are menu rows")
    bazel = dry(["bazelisk"])
    if "golang" not in bazel or "install_bazelisk" not in bazel or "apt_full_upgrade" not in bazel:
        raise SystemExit("Bazelisk dry run did not install golang after the system upgrade")
    if not (bazel.find("apt_full_upgrade") < bazel.find("golang") < bazel.find("install_bazelisk")):
        raise SystemExit("Bazelisk should upgrade, install golang, then run go install")
    black = dry(["pip-programming-black"])
    black_apt = [line for line in black.splitlines() if "apt install -y" in line]
    if len(black_apt) != 1 or "pipx" not in black_apt[0] or "python3" not in black_apt[0]:
        raise SystemExit(f"black dry run did not install pipx and python3: {black_apt}")
    if "golang" in black_apt[0] or "python3-pip" in black_apt[0]:
        raise SystemExit(f"black dry run installed an unrelated toolchain: {black_apt}")
    bento = dry(["bento4"])
    if "apt_full_upgrade" not in bento or "\n    bento4\n" not in bento:
        raise SystemExit("Bento4 dry run did not upgrade before installing")
    if bento.find("apt_full_upgrade") > bento.find("\n    bento4\n") or "apt install" in bento:
        raise SystemExit("Bento4 dry run installed extra packages or upgraded too late")

    print(f"OK {len(catalog.features)} features in {len(catalog.tops)} groups.")
    return 0


def main() -> int:
    curses.wrapper(run)
    return 0


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--self-test":
        raise SystemExit(self_test())
    if len(sys.argv) > 1:
        print("Usage: setup.sh [--self-test]", file=sys.stderr)
        raise SystemExit(1)
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)

END_SETUP_PYTHON
}

open_menu() {
  if [[ ! -t 1 ]]; then
    echo "The setup menu needs a terminal." >&2
    exit 1
  fi
  ensure_python_menu
  run_python
}

case ${1:-} in
  --python|"")
    open_menu
    ;;
  --self-test)
    ensure_python_menu
    run_python --self-test
    ;;
  --catalog)
    print_catalog
    ;;
  --check)
    run_features --check
    ;;
  --dry-run)
    shift
    run_features --dry-run "$@"
    ;;
  --run)
    shift
    run_features "$@"
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
