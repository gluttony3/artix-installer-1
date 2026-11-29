# artix-installer

![](https://img.shields.io/badge/OS-Artix%20Linux-blue?logo=Artix+Linux)

A simple, powerful installer for Artix Linux with support for both UEFI and Legacy BIOS, OpenRC / dinit init systems, and an optional fully configured modern Wayland desktop environment (**labwc + Noctalia v5 + PipeWire + Ly + turnstile**).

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
  - **Display Manager**: `ly` (TUI display manager) with Turnstile PAM integration and custom labwc session.
  - **Compositor**: `labwc` (lightweight Wayland stacking compositor with Openbox config compatibility).
  - **Desktop Shell**: **Noctalia v5** (native C++ Wayland desktop shell, bar, app launcher, control center, notifications, and OSD).
  - **Audio**: `PipeWire` + `WirePlumber` + `pipewire-pulse` managed as user services.
  - **Portals**: `xdg-desktop-portal-wlr` and `xdg-desktop-portal-gtk`.
  - **AUR Integration**: Automatically sets up `yay-bin`; the desktop shell `noctalia-git` is built from the AUR with RAM-aware build parallelism (about one job per 2 GB, `MAKEFLAGS` + an explicit `-j` for meson/ninja, optional `zram` swap and `mold` linker), falling back to a manual `yay -S noctalia-git` hint on failure.
  - **Pre-configured Keybinds & IPC**: Audio volume/mute, media control, app launcher, session menu, night light, screenshots, and lock/suspend.

---

## Architecture & Desktop Setup

### Service Management (dinit + turnstile)
User services are managed by user-level `dinit` via `turnstile`. The dependency chain:
```
dbus → gnome-keyring, pipewire → wireplumber + pipewire-pulse
dbus + wayland-ready → noctalia
wayland-ready → wlr-randr
```

- **System services**: `dinitctl list`
- **User services**: `dinitctl --user list`
- **User service logs**: `dinitctl --user catlog <service>`

### Key Configuration Files
| Path | Purpose |
|------|---------|
| `~/.config/dinit.d/` | User dinit service definitions (`boot`, `environment`, `noctalia`, `pipewire`, etc.) |
| `~/.config/dinit.d/environment` | User service environment variables (`HOME`, `XDG_RUNTIME_DIR`, `WAYLAND_DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`) |
| `~/.config/labwc/rc.xml` | labwc keybinds, theme, window rules |
| `~/.config/labwc/environment` | Session environment variables |
| `~/.config/noctalia/config.toml` | Noctalia v5 configuration |
| `/etc/ly/config.ini` | Ly display manager configuration |
| `/etc/ly/custom-sessions/labwc.desktop` | Ly custom Wayland session for labwc (`dbus-run-session labwc`) |
| `/etc/pam.d/ly`, `/etc/pam.d/ly-autologin` | PAM session configuration including `pam_turnstile.so` |
| `/etc/turnstile/turnstiled.conf` | Turnstile session configuration (`manage_rundir = yes`) |
| `/etc/dinit.d/config/console.conf` | Console configuration (`ACTIVE_CONSOLES="/dev/tty[2-6]"`) freeing tty1 for `ly` |

### Keybinds (Labwc + Noctalia)
| Shortcut | Action |
|----------|--------|
| `Super + Return` | Open Terminal (`kgx` / `foot`) |
| `Super + Space` | Toggle App Launcher (`noctalia msg panel-toggle launcher`) |
| `Super + Shift + W` | Toggle Session Menu (`noctalia msg panel-toggle session`) |
| `Super + W` | Close active window |
| `Super + Up` / `Super + Down` | Toggle Maximize |
| `Print` | Interactive area screenshot (`noctalia msg screenshot-region`) |
| `Shift + Print` | Fullscreen screenshot (`noctalia msg screenshot-fullscreen`) |
| `XF86AudioRaiseVolume` | Volume Up +5% (`noctalia msg volume-up`) |
| `XF86AudioLowerVolume` | Volume Down -5% (`noctalia msg volume-down`) |
| `XF86AudioMute` | Mute/unmute volume (`noctalia msg volume-mute`) |
| `XF86PowerOff` | Mute audio and lock+suspend (`~/.local/bin/lock-suspend`) |
| `Super + N` | Toggle Night Light (`noctalia msg nightlight-toggle`) |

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
2. **Graphical desktop**: Select `y` to install the complete Labwc + Noctalia desktop environment (sets init to `dinit`).
3. **Target disk**: Choose your installation disk (e.g. `/dev/nvme0n1`, `/dev/sda`).
4. **Swap size**: Partition / swapfile size in GiB (default `4`).
5. **Filesystem**: `ext4` or `btrfs`.
6. **Encryption**: `y` for LUKS or `n`.
7. **Timezone**: e.g. `Europe/Kyiv`, `America/New_York`.
8. **Hostname**: Choose system hostname.
9. **Desktop user & passwords**: Set desktop username, user password, and root password.

### 5. Reboot
Once completed, remove the live installation media and reboot:
```bash
reboot
```
In the `ly` display manager, select the `labwc` session, enter your user credentials, and enjoy your new Artix Linux desktop!

---

## Troubleshooting

- **Wayland socket missing / black screen on VMs without 3D acceleration**:
  Add `WLR_RENDERER=pixman` to `~/.config/labwc/environment`.
- **User dinit service status**:
  Run `dinitctl --user list` or view logs with `dinitctl --user catlog <service>`.
- **Bluetooth**:
  Start service with `sudo dinitctl start bluetoothd` and manage devices with `bluetoothctl`.
