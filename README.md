# artix-installer

![](https://img.shields.io/badge/OS-Artix%20Linux-blue?logo=Artix+Linux)

A simple, powerful installer for Artix Linux with support for both UEFI and Legacy BIOS, OpenRC / dinit init systems, and an optional fully configured modern Wayland desktop environment (**sway + Noctalia v5 + PipeWire**, launched straight from the TTY — **no display manager**, **doas instead of sudo**).

---

## Features

- **Boot Modes**:
  - **UEFI**: GPT partition table with a 550M EFI system partition mounted at `/boot`, GRUB installed with `--target=x86_64-efi`.
  - **Legacy BIOS**: MBR (dos) partition table with a 550M boot partition mounted at `/boot`, GRUB installed to the MBR with `--target=i386-pc`.
- **Init Systems**: `dinit` (recommended) or `openrc`.
- **Filesystems**: `ext4` or `btrfs` (with subvolumes `@root`, `@home`, `@swap`).
- **Disk Encryption**: Optional LUKS encryption with GRUB cryptodisk support.
- **Full Graphical Desktop Environment (Out-of-the-Box)**:
  - **Init & Session**: `dinit` system services with `turnstile` managing user services, `elogind` session tracking, `seat` group permissions.
  - **No display manager**: sway starts automatically on login to **tty1** (hybrid launch: turnstile session bus when available, otherwise `dbus-run-session`).
  - **Compositor**: `sway` (+ `xorg-xwayland` for X11 apps, Wayland backends forced by default).
  - **Desktop Shell**: **Noctalia v5** installed as a **binary from the Artix galaxy repo** (bar, app launcher, control center, notifications, lock screen, wallpaper).
  - **Audio**: `PipeWire` + `WirePlumber` + `pipewire-pulse` managed as user services.
  - **Privileges**: **`doas` (`opendoas`) only** — `/etc/doas.conf` for the wheel group, `PACMAN_AUTH=(doas)` for makepkg, yay configured to use doas. `sudo` is removed.
  - **polkit**: `polkit-gnome` agent with **no password prompts** for the wheel group (`/etc/polkit-1/rules.d/49-nopasswd_global.rules`).
  - **GPU**: installer asks for `amd` / `intel` / `amd-intel` / `nvidia` / `none`; for NVIDIA it asks open (`nvidia-open-dkms`, Turing+) or closed (`nvidia-580xx-dkms`, all GPUs) modules and adds `nvidia_drm.modeset=1`.
  - **Networking**: `NetworkManager` (+ `nm-applet`, `nm-connection-editor`); `dhcpcd`/`wpa_supplicant`/`connman` are not installed.
  - **Bluetooth**: `bluez` + `bluez-dinit`, `bluetoothd` enabled.
  - **GUI tools**: foot, thunar (+file-roller), Firefox, pavucontrol, imv, mousepad, nwg-look, **nwg-displays** (built from the Arch PKGBUILD or taken from `[universe]`), **swaysettings-git** (AUR), qt5ct/qt6ct.
  - **AUR Integration**: `yay-bin` is built automatically and configured for doas.
  - **Post-install optimizations**: quiet GRUB (`loglevel=0`, `GRUB_TIMEOUT=0`, no recovery/submenu), `mitigations=off nowatchdog` + `iTCO_wdt` blacklist, tuned kernel cmdline, `noatime` + fsck disabled in fstab, `tmpfs /tmp`, `[universe]` repo, `/etc/issue` removed, `colord`, `ananicy`, `backlight` and `profile-sync-daemon` services.

---

## Architecture & Desktop Setup

### Service Management (dinit + turnstile)
User services are managed by user-level `dinit` via `turnstile` (PAM module in `/etc/pam.d/system-login`). The dependency chain:
```
dbus → gnome-keyring, pipewire → wireplumber + pipewire-pulse
psd (profile-sync-daemon wrapper)
```
The system dbus session bus for user services comes from `dbus-dinit-user` (enabled automatically by the package).

- **System services**: `dinitctl list`
- **User services**: `dinitctl --user list`
- **User service logs**: `dinitctl --user catlog <service>`

### Session startup (no display manager)
On login to **tty1**, `~/.bash_profile` exports the Wayland environment and:
1. uses the turnstile/elogind session bus (`$XDG_RUNTIME_DIR/bus`) when it exists (waiting up to 3s for it), otherwise
2. falls back to `exec dbus-run-session sway`.

For NVIDIA, sway is started with `--unsupported-gpu`. sway then runs `exec noctalia` and the polkit-gnome agent from `~/.config/sway/config`.

### Key Configuration Files
| Path | Purpose |
|------|---------|
| `~/.config/sway/config` | sway keybinds, `us,ua` layout (Alt+Shift), `output eDP-1 scale 1.25`, noctalia autostart |
| `~/.bash_profile` | TTY1 → sway launch, Wayland environment, hybrid dbus handling |
| `~/.config/dinit.d/` | User dinit services (`boot`, `environment`, `gnome-keyring`, `pipewire*`, `wireplumber`, `psd`) |
| `~/.config/noctalia/config.toml` | Noctalia v5 configuration (wallpaper directory) |
| `~/.local/bin/lock-suspend` | Mute audio + `noctalia msg session lock-and-suspend` |
| `/etc/doas.conf` | doas policy: `permit keepenv :wheel` |
| `/etc/polkit-1/rules.d/49-nopasswd_global.rules` | No polkit password prompts for wheel |
| `/etc/turnstile/turnstiled.conf` | Turnstile (`backend = dinit`, `manage_rundir = no` — elogind owns `/run/user`) |
| `/etc/pam.d/system-login` | Contains `session optional pam_turnstile.so` |

### Keybinds (Super = Mod4)
| Shortcut | Action |
|----------|--------|
| `Super + T` / `Super + Return` | Terminal (`foot`) |
| `Super + D` | App launcher (`noctalia msg panel-toggle launcher`) |
| `Super + Q` | Close active window |
| `Super + C` | Reload sway config |
| `Super + 1…0` | Switch to workspace 1…10 (`Super + Shift + N` moves the window) |
| `Super + Space` | App launcher |
| `Super + S` | Noctalia control center |
| `Super + ,` | Noctalia settings |
| `Super + Shift + E` | Exit sway (confirmation nag) |
| `Print` / `Shift + Print` | Screenshot fullscreen / region |
| `XF86Audio*` / `XF86MonBrightness*` | Volume / brightness via Noctalia IPC |
| `Alt + Shift` | Switch keyboard layout (`us,ua`) |

---

## Installation Guide

### 1. Boot Live Media
Boot from the Artix live ISO (username: `artix`, password: `artix`).

### 2. Connect to Network
Ethernet connects automatically. For Wi-Fi:
```bash
sudo rfkill unblock wifi
sudo ip link set wlan0 up
connmanctl
# Inside connmanctl:
# agent on
# scan wifi
# services
# connect wifi_XXXXX
# quit
```

### 3. Clone and Run Installer
```bash
git clone https://github.com/gluttony3/artix-installer-1.git
cd artix-installer-1
./install.sh
```

### 4. Installer Prompts
1. **Language**: Choose your locale (e.g. `en_US`, `uk_UA`).
2. **Graphical desktop**: Select `y` to install the Sway + Noctalia desktop (sets init to `dinit`).
3. **GPU drivers**: `amd`, `intel`, `amd-intel`, `nvidia` or `none`.
4. **NVIDIA modules** (only for NVIDIA): `open` (`nvidia-open-dkms`) or `closed` (`nvidia-580xx-dkms`).
5. **Target disk**: Choose your installation disk (e.g. `/dev/nvme0n1`, `/dev/sda`).
6. **Swap size**: Partition / swapfile size in GiB (default `4`).
7. **Filesystem**: `ext4` or `btrfs`.
8. **Encryption**: `y` for LUKS or `n`.
9. **Timezone**: e.g. `Europe/Kyiv`, `America/New_York`.
10. **Hostname**: Choose system hostname.
11. **Desktop user & passwords**: Set desktop username, user password, and root password.

### 5. Reboot
Once completed, remove the live installation media and reboot:
```bash
reboot
```
Log in on **tty1** — sway and Noctalia start automatically. (SSH is installed and enabled by default for remote access.)

---

## Troubleshooting

- **Wayland socket missing / black screen on VMs without 3D acceleration**:
  Add `WLR_RENDERER=pixman` to the `exec` environment or run `WLR_RENDERER=pixman sway` from the TTY.
- **NVIDIA warning about unsupported GPU**:
  sway is started with `--unsupported-gpu` automatically when NVIDIA was selected during install.
- **User dinit service status**:
  Run `dinitctl --user list` or view logs with `dinitctl --user catlog <service>`.
- **No sound / no tray applet**:
  Check `dinitctl --user list` for `pipewire`, `pipewire-pulse`, `wireplumber`.
- **Bluetooth**:
  Start service with `doas dinitctl start bluetoothd` and manage devices with `bluetoothctl`.
- **AUR builds fail**:
  Ensure `/etc/doas.conf` contains `permit keepenv :wheel` and `/etc/makepkg.conf` has `PACMAN_AUTH=(doas)`.
- **polkit asks for a password**:
  The rule only applies to members of the `wheel` group — check `groups` for your user.
