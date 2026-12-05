#!/bin/sh -e
#
# A simple installer for Artix Linux
#
# Copyright (c) 2022 Maxwell Anderson
#
# This file is part of artix-installer.
#
# artix-installer is free software: you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# artix-installer is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
# General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with artix-installer. If not, see <https://www.gnu.org/licenses/>.

# Boring stuff you should probably do
ln -sf /usr/share/zoneinfo/"$REGION_CITY" /etc/localtime
hwclock --systohc

# Localization
printf "%s.UTF-8 UTF-8\n" "$LANGCODE" >>/etc/locale.gen
locale-gen
printf "LANG=%s.UTF-8\n" "$LANGCODE" >/etc/locale.conf
printf "KEYMAP=%s\n" "$MY_KEYMAP" >/etc/vconsole.conf

# Host stuff
printf '%s\n' "$MY_HOSTNAME" >/etc/hostname
[ "$MY_INIT" = "openrc" ] && printf 'hostname="%s"\n' "$MY_HOSTNAME" >/etc/conf.d/hostname
printf "\n127.0.0.1\tlocalhost\n::1\t\tlocalhost\n127.0.1.1\t%s.localdomain\t%s\n" "$MY_HOSTNAME" "$MY_HOSTNAME" >/etc/hosts

# Enable the [universe] repository
if ! grep -q '^\[universe\]' /etc/pacman.conf; then
	printf '\n[universe]\nServer = https://universe.artixlinux.org/$arch\n' >>/etc/pacman.conf
	pacman -Sy --noconfirm
fi

# Weak-connection resilience on the target: no download timeout, one
# package at a time, aria2 XferCommand (resumable, retries)
pacman_opt() { # $1=key $2=full line
	if grep -q "^#$1" /etc/pacman.conf; then
		sed -i "s|^#$1.*|$2|" /etc/pacman.conf
	elif grep -q "^$1" /etc/pacman.conf; then
		sed -i "s|^$1.*|$2|" /etc/pacman.conf
	else
		sed -i "/^\[options\]/a $2" /etc/pacman.conf
	fi
}
pacman_opt DisableDownloadTimeout 'DisableDownloadTimeout'
pacman_opt ParallelDownloads 'ParallelDownloads = 1'
if command -v aria2c >/dev/null 2>&1; then
	pacman_opt XferCommand 'XferCommand = /usr/bin/aria2c --allow-overwrite=true --continue=true --file-allocation=none --log-level=error --max-tries=10 --retry-wait=3 --max-connection-per-server=2 --max-file-not-found=5 --min-split-size=5M --no-conf --remote-time=true --summary-interval=60 --timeout=30 --dir=/ --out %o %u'
fi

# Fast public DNS (NM on the target would overwrite resolv.conf, so pin it)
mkdir -p /etc/NetworkManager/conf.d
printf '[main]\ndns=none\n' >/etc/NetworkManager/conf.d/90-dns-none.conf
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' >/etc/resolv.conf

# fstab: mount with noatime, disable fsck (dump/pass = 0), tmpfs on /tmp
if [ -f /etc/fstab ]; then
	awk 'BEGIN { OFS = "\t" }
		/^#/ || NF < 6 { print; next }
		$3 == "swap" { $5 = 0; $6 = 0; print; next }
		{
			opts = $4
			if (opts !~ /(^|,)noatime(,|$)/) {
				gsub(/relatime/, "noatime", opts)
				if (opts !~ /(^|,)noatime(,|$)/) opts = opts ",noatime"
			}
			$4 = opts
			$5 = 0
			$6 = 0
			print
		}' /etc/fstab >/etc/fstab.tmp
	mv /etc/fstab.tmp /etc/fstab
	grep -q '^tmpfs[[:space:]]*/tmp' /etc/fstab ||
		printf 'tmpfs\t/tmp\ttmpfs\tdefaults,nosuid\t0\t0\n' >>/etc/fstab
fi

# No Artix banner on the console
rm -f /etc/issue

# Watchdog off (nowatchdog on the cmdline + blacklist the Intel watchdog)
printf 'blacklist iTCO_wdt\n' >/etc/modprobe.d/nowatchdog.conf

# Install boot loader
root_uuid=$(blkid "$PART2" -o value -s UUID)

# Quiet boot + tuned kernel parameters (from the optimization guide)
my_params="loglevel=0 console=tty2 udev.log_level=0 vt.global_cursor_default=0 mitigations=off nowatchdog"
my_params="$my_params msr.allow_writes=on pcie_aspm=force module.sig_unenforce intel_idle.max_cstate=1"
my_params="$my_params cryptomgr.notests initcall_debug intel_iommu=igfx_off no_timer_check"
my_params="$my_params noreplace-smp page_alloc.shuffle=1 rcupdate.rcu_expedited=1 tsc=reliable"
[ "$ENCRYPTED" = "y" ] && my_params="$my_params cryptdevice=UUID=$root_uuid:root root=/dev/mapper/root"
[ "$GPU" = "nvidia" ] && my_params="$my_params nvidia_drm.modeset=1"

if grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub; then
	sed -i "s|^GRUB_CMDLINE_LINUX_DEFAULT=.*$|GRUB_CMDLINE_LINUX_DEFAULT=\"$my_params\"|" /etc/default/grub
else
	printf 'GRUB_CMDLINE_LINUX_DEFAULT="%s"\n' "$my_params" >>/etc/default/grub
fi
[ "$ENCRYPTED" = "y" ] && sed -i '/GRUB_ENABLE_CRYPTODISK=y/s/^#//g' /etc/default/grub

# Fast boot: no timeout, no submenu, no recovery entries, no OS prober
grub_set() {
	if grep -q "^#\?$1=" /etc/default/grub; then
		sed -i "s|^#\?$1=.*$|$1=$2|" /etc/default/grub
	else
		printf '%s=%s\n' "$1" "$2" >>/etc/default/grub
	fi
}
grub_set GRUB_TIMEOUT 0
grub_set GRUB_DISABLE_OS_PROBER true
grub_set GRUB_DISABLE_RECOVERY true
grub_set GRUB_DISABLE_SUBMENU true

if [ "$BOOT_MODE" = "uefi" ]; then
	grub-install --target=x86_64-efi --efi-directory=/boot --recheck
	grub-install --target=x86_64-efi --efi-directory=/boot --removable --recheck
else
	# Legacy BIOS: install the boot code to the MBR of the disk and
	# embed core.img in the gap before the first partition
	grub-install --target=i386-pc --recheck "$MY_DISK"
fi
grub-mkconfig -o /boot/grub/grub.cfg

# Root user
echo "root:$ROOT_PASSWORD" | chpasswd

# Init services: NetworkManager instead of connman/dhcpcd/wpa_supplicant
if [ "$MY_INIT" = "openrc" ]; then
	sed -i '/rc_need="localmount"/s/^#//g' /etc/conf.d/swap
	rc-update add NetworkManager default
elif [ "$MY_INIT" = "dinit" ]; then
	mkdir -p /etc/dinit.d/boot.d
	if [ -e /etc/dinit.d/NetworkManager ]; then
		ln -sf /etc/dinit.d/NetworkManager /etc/dinit.d/boot.d/
	fi
fi

# Configure mkinitcpio
[ "$MY_FS" = "btrfs" ] && sed -i 's/BINARIES=()/BINARIES=(\/usr\/bin\/btrfs)/g' /etc/mkinitcpio.conf
if [ "$ENCRYPTED" = "y" ]; then
	sed -i 's/^HOOKS.*$/HOOKS=(base udev autodetect keyboard keymap modconf block encrypt filesystems fsck)/g' /etc/mkinitcpio.conf
else
	sed -i 's/^HOOKS.*$/HOOKS=(base udev autodetect keyboard keymap modconf block filesystems fsck)/g' /etc/mkinitcpio.conf
fi

mkinitcpio -P

# Setup user account if requested
if [ "$MY_USERNAME" ]; then
	getent group seat >/dev/null 2>&1 || groupadd -r seat 2>/dev/null || true
	useradd -m -G wheel,video,audio,input,storage -s /bin/bash "$MY_USERNAME" 2>/dev/null || true
	gpasswd -a "$MY_USERNAME" seat 2>/dev/null || true
	echo "$MY_USERNAME:$USER_PASSWORD" | chpasswd
fi

# Graphical desktop setup (dinit + turnstile + sway + noctalia)
if [ "$INSTALL_DESKTOP" = "y" ] && [ "$MY_USERNAME" ]; then
	USER_HOME=$(eval echo "~$MY_USERNAME")
	USER_UID=$(id -u "$MY_USERNAME")

	# doas replaces sudo on the target system. The temporary passwordless
	# rule lets makepkg/yay elevate during setup; the final wheel rule is
	# written at the end of this section.
	printf 'permit nopass keepenv :%s\n' "$MY_USERNAME" >/etc/doas.conf
	chmod 600 /etc/doas.conf
	if [ -f /etc/makepkg.conf ]; then
		sed -i 's/^#\?PACMAN_AUTH=.*/PACMAN_AUTH=(doas)/' /etc/makepkg.conf
		grep -q '^PACMAN_AUTH=' /etc/makepkg.conf || printf 'PACMAN_AUTH=(doas)\n' >>/etc/makepkg.conf
	fi

	# Configure PAM for turnstile (session tracking for TTY logins)
	if ! grep -q 'pam_turnstile.so' /etc/pam.d/system-login 2>/dev/null; then
		printf 'session    optional     pam_turnstile.so\n' >>/etc/pam.d/system-login
	fi

	if [ -d /root/files/turnstile ]; then
		mkdir -p /etc/turnstile
		cp -f /root/files/turnstile/turnstiled.conf /etc/turnstile/turnstiled.conf
	fi

	# polkit: no authentication window for the wheel group
	if [ -f /root/files/polkit/49-nopasswd_global.rules ]; then
		mkdir -p /etc/polkit-1/rules.d
		cp -f /root/files/polkit/49-nopasswd_global.rules /etc/polkit-1/rules.d/
	fi

	# Enable required system services for dinit
	mkdir -p /etc/dinit.d/boot.d
	for srv in elogind turnstiled dbus bluetoothd NetworkManager sshd colord ananicy backlight; do
		if [ -e "/etc/dinit.d/$srv" ]; then
			ln -sf "/etc/dinit.d/$srv" /etc/dinit.d/boot.d/
		fi
	done
	# Services replaced by NetworkManager must stay disabled
	for srv in connmand dhcpcd wpa_supplicant; do
		rm -f "/etc/dinit.d/boot.d/$srv"
	done

	# User dinit services and environment
	mkdir -p "$USER_HOME/.config/dinit.d/boot.d"
	if [ -d /root/files/dinit.d ]; then
		for f in boot environment gnome-keyring pipewire pipewire-pulse wireplumber psd psd.sh; do
			cp -f "/root/files/dinit.d/$f" "$USER_HOME/.config/dinit.d/"
		done
		chmod +x "$USER_HOME/.config/dinit.d/psd.sh"

		for usrv in gnome-keyring pipewire pipewire-pulse wireplumber psd; do
			ln -sf "../$usrv" "$USER_HOME/.config/dinit.d/boot.d/$usrv"
		done

		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/dinit.d/environment"
		sed -i "s|/run/user/1000|/run/user/$USER_UID|g" "$USER_HOME/.config/dinit.d/environment"
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/dinit.d/gnome-keyring"
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/dinit.d/psd"
	fi

	# Install sway configuration
	mkdir -p "$USER_HOME/.config/sway"
	if [ -f /root/files/sway/config ]; then
		cp -f /root/files/sway/config "$USER_HOME/.config/sway/config"
	fi
	# nwg-displays include targets: created empty because sway fails on
	# include of a missing file; nwg-displays fills them in later.
	: >"$USER_HOME/.config/sway/outputs"
	: >"$USER_HOME/.config/sway/workspaces"

	# Launch sway from TTY1 (no display manager). Uses the turnstile
	# session bus when available, otherwise a private dbus-run-session.
	sway_flags=""
	[ "$GPU" = "nvidia" ] && sway_flags="--unsupported-gpu"
	cat >"$USER_HOME/.bash_profile" <<EOF
# Start sway on login to tty1.
# The interactive-shell check (case \$-) keeps scripted login shells
# (for example su - user -c during installation) from launching sway.
case \$- in
*i*)
	if [ -z "\$WAYLAND_DISPLAY" ] && [ "\$(tty)" = "/dev/tty1" ]; then
		export XDG_SESSION_TYPE=wayland
		export XDG_CURRENT_DESKTOP=sway
		export XDG_SESSION_DESKTOP=sway
		export MOZ_ENABLE_WAYLAND=1
		export QT_QPA_PLATFORM=wayland
		export GDK_BACKEND=wayland
		export ELECTRON_OZONE_PLATFORM_HINT=auto
		_bus="\${XDG_RUNTIME_DIR:-/run/user/\$(id -u)}/bus"
		if [ -z "\$DBUS_SESSION_BUS_ADDRESS" ]; then
			# give the turnstile user dbus service a moment to create the socket
			_i=0
			while [ ! -S "\$_bus" ] && [ "\$_i" -lt 30 ]; do
				sleep 0.1
				_i=\$(( _i + 1 ))
			done
		fi
		if [ -n "\$DBUS_SESSION_BUS_ADDRESS" ] || [ -S "\$_bus" ]; then
			export DBUS_SESSION_BUS_ADDRESS="\${DBUS_SESSION_BUS_ADDRESS:-unix:path=\$_bus}"
			exec sway $sway_flags
		else
			exec dbus-run-session sway $sway_flags
		fi
	fi
	# Interactive login on another terminal (SSH, tty2..): normal shell
	if [ -f "\$HOME/.bashrc" ]; then
		. "\$HOME/.bashrc"
	fi
	;;
esac
EOF

	# Install noctalia configuration
	mkdir -p "$USER_HOME/.config/noctalia"
	if [ -d /root/files/noctalia ]; then
		cp -f /root/files/noctalia/* "$USER_HOME/.config/noctalia/"
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/noctalia/config.toml"
	fi
	mkdir -p "$USER_HOME/Pictures/Wallpapers"

	# Install lock-suspend script
	mkdir -p "$USER_HOME/.local/bin"
	if [ -f /root/files/lock-suspend ]; then
		cp -f /root/files/lock-suspend "$USER_HOME/.local/bin/lock-suspend"
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.local/bin/lock-suspend"
		chmod +x "$USER_HOME/.local/bin/lock-suspend"
	fi

	# Fix ownership of user files
	chown -R "$MY_USERNAME:$MY_USERNAME" "$USER_HOME"

	# Build and install yay-bin as regular user
	printf "\n==> Installing yay-bin from AUR...\n"
	su - "$MY_USERNAME" -c '
		set -e
		cd /tmp
		rm -rf yay-bin
		git clone https://aur.archlinux.org/yay-bin.git
		cd yay-bin
		makepkg -si --noconfirm
		cd /tmp && rm -rf yay-bin
	' || printf "Warning: failed to build yay-bin automatically.\n"

	# yay auto-detects PACMAN_AUTH/doas; save the preference explicitly too
	su - "$MY_USERNAME" -c 'yay --sudo doas --sudoflags -- --save' ||
		printf "Warning: could not save yay doas config; run: yay --sudo doas --sudoflags -- --save\n"

	# nwg-displays: try [universe] first, fall back to the Arch PKGBUILD
	printf "\n==> Installing nwg-displays...\n"
	if ! pacman -S --noconfirm --needed nwg-displays; then
		printf "nwg-displays not in the repos, building from the Arch PKGBUILD...\n"
		su - "$MY_USERNAME" -c '
			set -e
			cd /tmp
			rm -rf nwg-displays-build
			mkdir nwg-displays-build
			cd nwg-displays-build
			curl -fsSL -o PKGBUILD "https://gitlab.archlinux.org/archlinux/packaging/packages/nwg-displays/-/raw/main/PKGBUILD"
			makepkg -si --noconfirm
			cd /tmp
			rm -rf nwg-displays-build
		' || printf "Warning: failed to build nwg-displays; fetch the Arch PKGBUILD and run makepkg -si.\n"
	fi

	# swaysettings-git (GUI for sway settings) from AUR.
	# Artix has no systemd: meson.build's dependency('systemd') fails even
	# though it only locates the systemd user unit dir and services/
	# meson.build already falls back when the dependency is missing. Patch
	# the PKGBUILD to make it optional instead of dropping the package.
	printf "\n==> Installing swaysettings-git from AUR...\n"
	# sassc is required by data/style but missing from the AUR makedepends
	pacman -S --noconfirm sassc || true
	printf "s/dep_systemd = dependency('systemd')/dep_systemd = dependency('systemd', required: false)/\n" \
		>/tmp/fix-systemd.sed
	cat >/tmp/build-swaysettings.sh <<'BUILDSWAY'
#!/bin/bash
set -e
cd /tmp
rm -rf swaysettings-git
yay -G swaysettings-git
cd swaysettings-git
# Patch inside build(): prepare() may run "git pull" and undo the change.
if grep -q 'arch-meson build' PKGBUILD; then
	sed -i '/arch-meson build/i\  sed -i -f /tmp/fix-systemd.sed meson.build' PKGBUILD
else
	printf 'Warning: swaysettings-git PKGBUILD changed; build may fail.\n'
fi
makepkg -si --noconfirm
cd /tmp
rm -rf swaysettings-git
BUILDSWAY
	chmod +x /tmp/build-swaysettings.sh
	su - "$MY_USERNAME" -c /tmp/build-swaysettings.sh ||
		printf "Warning: failed to build swaysettings-git; run: yay -S swaysettings-git\n"
	rm -f /tmp/build-swaysettings.sh /tmp/fix-systemd.sed

	# Final doas configuration: wheel group, password required
	printf 'permit keepenv :wheel\n' >/etc/doas.conf
	chmod 600 /etc/doas.conf

	# sudo is not used on this system
	pacman -Rsn --noconfirm sudo >/dev/null 2>&1 || true
fi
