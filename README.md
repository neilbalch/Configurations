# Configurations

Personal configs, firmware, and install scripts. Each section is a top-level directory.

## 3D Printing

### Cura

Ender 3 profiles.

- `Ender 3 PETG.curaprofile` — PETG
- `Ender 3 PLA.curaprofile` — PLA
- `Ender 3 TPU.curaprofile` — TPU

### Ender 3 Marlin 1.1.x — Melzi Mainboard

Customized [Marlin](http://www.marlinfw.org) 1.1 tree for the stock Melzi board.

### Ender 3 Marlin 2.x.x — SKR Mini E3 Mainboard

Customized [Marlin](http://www.marlinfw.org) 2.0.0 for the SKR Mini E3 v1.2 with a BLTouch.

Drop these into `Marlin/` in a Marlin tree: `_Bootscreen.h`, `_Statusscreen.h`, `Configuration.h`, `Configuration_adv.h`, `pins_BTT_SKR_MINI_E3.h`. Also apply the [EEPROM emulation fix](https://github.com/MarlinFirmware/Marlin/issues/15254#issuecomment-535755449). Setup notes: [Reddit SKR E3 Mini guide](https://www.reddit.com/r/ender3/comments/dojh3v/guide_for_those_upgrading_to_an_skr_e3_mini_v12/), [Teaching Tech on v1.2](https://www.youtube.com/watch?v=ikHhzOIlHPg), [Teaching Tech on v1.0](https://www.youtube.com/watch?v=-XUQKQnUNig) (applies to both board revisions).

- `firmware-bltouch-for-z-homing.bin` — Bigtreetech build with BLTouch
- `firmware-printer-stock.bin` — Bigtreetech build that shipped with the board
- `firmware-self-compiled-bltouch.bin` — Build from the configs in this folder
- `SKR-MINI-E3-V1.2-test.gcode` — Test file that came with the board

### OctoPrint

- `octoprint-backup-yyyymmdd-hhmmss.zip` — OctoPrint configuration backups
- `RPi-Fan-Control.py` — Runs a fan on BOARD pin 7, through a BJT, when the CPU is at least 60C
- `RPi-Fan-Control.service` — systemd unit for that script (`/etc/systemd/system`, enable to start at boot)

### SuperSlicer

- `SuperSlicer_config_bundle.ini` — [SuperSlicer](https://github.com/supermerill/SuperSlicer) config bundle

## Adobe

- `Workspaces/CS6.xml` — Premiere Pro CS6 workspace
- `AdobeBloatALL.cmd` — Deletes `.pek`, `.xmp`, and `.cfa` files on a chosen drive
- `AdobeBloatSTD.cmd` — Clears the standard Adobe cache folders
- `After Effects Move Anchor Point/Move Anchor Point.jsx` — Moves the anchor point. `map_images/` holds the script's position icons

## Drones

- `Betaflight F405-CTR Dumps/` — Dated [Betaflight](https://betaflight.com/) CLI dumps for a [Matek F405-CTR](http://www.mateksys.com/?portfolio=f405-ctr)
- `MultiWii_Flip/` — [MultiWii](http://www.multiwii.com/wiki/?title=Main_Page) firmware customized for the [RTFQ Flip MWC](https://readytoflyquads.com/flip-mwc-flight-controller)

## Firefox

- `sidebery-data-YYYY.MM.DD-HH.MM.SS.json` — [Sidebery](https://addons.mozilla.org/en-US/firefox/addon/sidebery) backups
- `Tree Tabs CUSTOMIZED.tt_theme` — [Tree Tabs](https://addons.mozilla.org/en-US/firefox/addon/tree-tabs) theme
- `userChrome.css` — Hides the tab bar, sidebar header, and vertical sidebar icon strip. Copy into the profile's `chrome/` folder for Sidebery

## Games

- `FlightGear/Mad_Catz_FLY5_Stick.xml` — Mad Catz F.L.Y. 5 joystick map
- `WarThunder/MadKatz_FLY5_Air.blk` — Mad Catz F.L.Y. 5 map for aircraft
- `WoWs Modstation Config.txt` — World of Warships Modstation config

## Intellij Idea

- `settings.jar` — Exported IDE settings

## Linux

`setup.sh` is the menu. It calls `system_setup.sh` and the installers below.

### Menu and base setup

- `setup.sh` — Curses menu for the package groups and installers in this directory
- `system_setup.sh` — First-time package setup: desktop apps, CLI utilities, programming tools, FPGA and SDR tools, Bento4, and Unigine Superposition
- `debian-restart-network.sh` — Restarts NetworkManager. Used briefly in a Debian VirtualBox VM at FRC 971

### Dotfiles

- `.bashrc`
- `.gitconfig`
- `.sshConfig` — SSH client hosts
- `.vimrc` — Vim config without Vundle
- `.vimrc_w_vundle` — Same config with Vundle

### Raspberry Pi

Forked from [arpitjindal97/raspbian-recipes](https://github.com/arpitjindal97/raspbian-recipes). The script turns `eth0` into a bridge off the Pi's Wi-Fi. The unit goes in `/etc/systemd/system` and starts at boot once enabled.

- `Raspberry Pi Scripts/wifi-to-eth-route.sh`
- `Raspberry Pi Scripts/wifi-to-eth-route.service`

### Installers

| Script | What it installs |
| --- | --- |
| `aslain_wows_modpack.sh` | Latest classic [Aslain WoWS modpack](https://aslain.com/), launched in the Steam Wine/Proton prefix |
| `install-chatgpt.sh` | ChatGPT desktop `.deb` |
| `install-claude-desktop.sh` | [Claude Desktop](https://claude.com/docs/desktop/install) from Anthropic's apt repository |
| `install-davinci-resolve.sh` | Free [DaVinci Resolve](https://www.blackmagicdesign.com/products/davinciresolve) Linux build |
| `install-fusion-360.sh` | Autodesk Fusion 360 through [Lolig4's installer](https://codeberg.org/Lolig4/Autodesk-Fusion-360-on-Linux) |
| `install-grok-bot.sh` | Grok Bot desktop `.deb` |
| `install-grok-build.sh` | [Grok Build](https://grok.com/product/build) desktop `.deb` |
| `install-grok-build-cli.sh` | Grok Build command-line tool |
| `install-saturn-pcb-toolkit.sh` | Saturn PCB Toolkit under Proton Experimental |
| `nanovna_saver_installer.sh` | [NanoVNA Saver](https://github.com/NanoVNA-Saver/nanovna-saver) |
| `potato_alert_installer.sh` | [PotatoAlert](https://github.com/razaqq/PotatoAlert) |

### KDE Plasma widgets

- `install-desklamp.sh`, `desklamp.py` — Desk-corner Kasa bulb
- `install-kasa.sh`, `kasa.py` — Other Kasa devices on the network
- `install-gdrive-activity.sh`, `gdrive-activity.py`, `gdrive-activity.qml` — Panel widget of recent Google Drive uploads, downloads, and removals

### This machine

- `automount-nas.sh` — autofs mount of the home NAS over SMB
- `setup-gdrive-sync.sh` — rclone two-way sync of Google Drive to `~/GoogleDrive`
- `setup_fingerprint_reader.sh` — [ChipSailing CS9711](https://github.com/mmhfarooque/chipsailing-cs9711-fingerprint-linux) reader for fprintd
- `setup_resolve_pg.sh` — PostgreSQL library for DaVinci Resolve, with a daily backup on the NAS
- `create-okular-pdf-signing-cert.sh` — Self-signed PDF signing certificate, imported into NSS for Okular

## TI84 Plus CE Apps

Send these with [TI Connect CE](https://education.ti.com/en/products/computer-software/ti-connect-ce-sw). Each folder is one app, plus any libraries it needs.

- `2048/` — `CE2048.8xp`
- `Geometry Dash/` — `AGD.8XP`
- `Minesweeper/` — `MINES.8xp`
- `Symbolic Derivative Solver (from Y1 to Y2)/` — `DERIV.8xp`
- `Temporary Overclocker (for current on session)/` — `faster.8xp` and `fastest.8xp`. The speedup lasts until the calculator is turned off
- `Tetris/` — `tetrica.8xp`

## Visual Studio

- `VisualStudio2017-04292017.vssettings`
- `VisualStudio2017-11032018.vssettings`

## VSCode

- `keybindings.json` — Keybindings
- `settings.json` — User settings
- `snippets/cpp.json` — C++ snippets
- `Windows C++ Environments/` — MinGW workspace on Windows: `c_cpp_properties.json`, `launch.json`, `settings.json`, `tasks.json`
- `extension_installer.py` — Reinstalls the extension set in `extensions_list.txt`
- `extensions_list.txt` — Extensions used on every machine

## Windows

- `AudioService-Restart.cmd` — Restarts the Windows audio service
- `Ctrl+Backspace Support.ahk` — `Ctrl`+`Backspace` deletes the previous word in Explorer
- `Ctrl+Shift+QaW Remover.ahk` — Blocks `Ctrl`+`Shift`+`Q` and `Ctrl`+`Shift`+`W` in Chrome and Firefox
- `PowerToys_settings_133348304612340787.ptb` — PowerToys settings
- `RoboticsIPChanger.bat` — Switches the adapter address for the robot network
- `SMBShares.cmd` — Maps and unmaps the home-network SMB shares
- `Windows Terminal profiles.json` — Windows Terminal settings

### E-YOOSO X-7 Mouse

Macro-key setup for the [E-YOOSO X-7](https://smile.amazon.com/dp/B083NSD4CG).

- `2791Driverprogram.exe` — Vendor configuration utility
- `F23andF24.ahk` — Sends F23 and F24 so those keys can be recorded as macros. Start record mode in the utility, then run the script
- `SPCP199-Macro.bin` — Binary written by the utility

### SymWin

- `Launch SymWin.xml` — Task Scheduler task that starts [SymWin](https://www.github.com/mjvh80/SymWin) at logon
- `SymWin (Place in AppData → Local)/` — App folder for `%LocalAppData%`. `user.config` inside it holds the symbol key bindings
