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

# Install boot loader
root_uuid=$(blkid "$PART2" -o value -s UUID)

if [ "$ENCRYPTED" = "y" ]; then
	my_params="cryptdevice=UUID=$root_uuid:root root=\/dev\/mapper\/root"
fi

sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT.*$/GRUB_CMDLINE_LINUX_DEFAULT=\"$my_params\"/g" /etc/default/grub
[ "$ENCRYPTED" = "y" ] && sed -i '/GRUB_ENABLE_CRYPTODISK=y/s/^#//g' /etc/default/grub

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

# Enable sudo for wheel group
sed -i 's/^#\s*\(%wheel\s\+ALL=(ALL:ALL)\s\+ALL\)/\1/' /etc/sudoers 2>/dev/null || true
sed -i 's/^#\s*\(%wheel\s\+ALL=(ALL)\s\+ALL\)/\1/' /etc/sudoers 2>/dev/null || true

# Init services
if [ "$MY_INIT" = "openrc" ]; then
	sed -i '/rc_need="localmount"/s/^#//g' /etc/conf.d/swap
	rc-update add connmand default
elif [ "$MY_INIT" = "dinit" ]; then
	mkdir -p /etc/dinit.d/boot.d
	ln -sf /etc/dinit.d/connmand /etc/dinit.d/boot.d/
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

# Graphical desktop setup (dinit + turnstile + labwc + noctalia)
if [ "$INSTALL_DESKTOP" = "y" ] && [ "$MY_USERNAME" ]; then
	USER_HOME=$(eval echo "~$MY_USERNAME")
	USER_UID=$(id -u "$MY_USERNAME")

	# Enable passwordless sudo temporarily for yay / AUR building
	echo "$MY_USERNAME ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/99-installer
	chmod 440 /etc/sudoers.d/99-installer

	# Free a console for ly in dinit config
	for cconf in /etc/dinit.d/config/console.conf /etc/dinit.c/config/console.conf; do
		if [ -f "$cconf" ]; then
			sed -i 's|ACTIVE_CONSOLES=.*|ACTIVE_CONSOLES="/dev/tty[2-6]"|' "$cconf"
		fi
	done

	# Configure PAM for turnstile
	for pam_file in /etc/pam.d/ly /etc/pam.d/ly-autologin; do
		if [ -f "$pam_file" ]; then
			if ! grep -q "pam_turnstile.so" "$pam_file"; then
				echo "session    optional     pam_turnstile.so" >> "$pam_file"
			fi
		fi
	done

	# Enable required system services for dinit
	mkdir -p /etc/dinit.d/boot.d
	for srv in elogind turnstiled ly bluetoothd dbus; do
		if [ -e "/etc/dinit.d/$srv" ]; then
			ln -sf "/etc/dinit.d/$srv" /etc/dinit.d/boot.d/
		fi
	done

	# Ensure user boot directory exists
	mkdir -p /usr/lib/dinit.d/user/boot.d

	# Install system-wide configs from files/
	if [ -d /root/files/ly ]; then
		mkdir -p /etc/ly/custom-sessions
		cp -f /root/files/ly/config.ini /etc/ly/config.ini 2>/dev/null || true
		cp -f /root/files/ly/setup.sh /etc/ly/setup.sh 2>/dev/null || true
		chmod +x /etc/ly/setup.sh 2>/dev/null || true
		cp -f /root/files/ly/custom-sessions/labwc.desktop /etc/ly/custom-sessions/labwc.desktop 2>/dev/null || true
	fi

	if [ -d /root/files/turnstile ]; then
		mkdir -p /etc/turnstile
		cp -f /root/files/turnstile/turnstiled.conf /etc/turnstile/turnstiled.conf 2>/dev/null || true
	fi

	# Install user dinit services and environment
	mkdir -p "$USER_HOME/.config/dinit.d/boot.d"
	if [ -d /root/files/dinit.d ]; then
		cp -f /root/files/dinit.d/boot "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/environment "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/gnome-keyring "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/noctalia "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/pipewire "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/pipewire-pulse "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/wayland-ready "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/wayland-ready.sh "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		chmod +x "$USER_HOME/.config/dinit.d/wayland-ready.sh" 2>/dev/null || true
		cp -f /root/files/dinit.d/wireplumber "$USER_HOME/.config/dinit.d/" 2>/dev/null || true
		cp -f /root/files/dinit.d/wlr-randr "$USER_HOME/.config/dinit.d/" 2>/dev/null || true

		for usrv in gnome-keyring noctalia pipewire pipewire-pulse wayland-ready wireplumber wlr-randr; do
			ln -sf "../$usrv" "$USER_HOME/.config/dinit.d/boot.d/$usrv"
		done

		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/dinit.d/environment" 2>/dev/null || true
		sed -i "s|/run/user/1000|/run/user/$USER_UID|g" "$USER_HOME/.config/dinit.d/environment" 2>/dev/null || true
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/dinit.d/gnome-keyring" 2>/dev/null || true
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/dinit.d/noctalia" 2>/dev/null || true
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/dinit.d/wayland-ready" 2>/dev/null || true
	fi

	# Install labwc configuration
	mkdir -p "$USER_HOME/.config/labwc"
	if [ -d /root/files/labwc ]; then
		cp -f /root/files/labwc/* "$USER_HOME/.config/labwc/" 2>/dev/null || true
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/labwc/rc.xml" 2>/dev/null || true
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/labwc/environment" 2>/dev/null || true
	fi

	# Install noctalia configuration
	mkdir -p "$USER_HOME/.config/noctalia"
	if [ -d /root/files/noctalia ]; then
		cp -f /root/files/noctalia/* "$USER_HOME/.config/noctalia/" 2>/dev/null || true
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.config/noctalia/config.toml" 2>/dev/null || true
	fi
	mkdir -p "$USER_HOME/Pictures/Wallpapers"

	# Install lock-suspend script
	mkdir -p "$USER_HOME/.local/bin"
	if [ -f /root/files/lock-suspend ]; then
		cp -f /root/files/lock-suspend "$USER_HOME/.local/bin/lock-suspend"
		sed -i "s|/home/user|$USER_HOME|g" "$USER_HOME/.local/bin/lock-suspend" 2>/dev/null || true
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

	# Build parallelism from available RAM: roughly one job per 2 GB, so
	# meson/ninja cannot OOM-kill the build on small machines.
	mem_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
	case "$mem_kb" in ''|*[!0-9]*) mem_kb=2048 ;; esac
	# mem_kb is in kB; 1 GB = 1048576 kB, so one job per 2 GB = / 2097152.
	jobs=$((mem_kb / 2097152))
	if [ "$jobs" -lt 1 ]; then
		jobs=1
	fi
	nproc_jobs=$(nproc 2>/dev/null)
	case "$nproc_jobs" in ''|*[!0-9]*) nproc_jobs=1 ;; esac
	if [ "$jobs" -gt "$nproc_jobs" ]; then
		jobs=$nproc_jobs
	fi

	# Best-effort zram swap for the build; never fatal if unavailable.
	if command -v zramctl >/dev/null 2>&1; then
		modprobe zram 2>/dev/null || true
		zdev=$(zramctl --find --size 1G 2>/dev/null || true)
		if [ -n "$zdev" ]; then
			mkswap "$zdev" >/dev/null 2>&1 || true
			swapon "$zdev" 2>/dev/null || true
		fi
	fi

	# mold links with far lower peak memory than GNU ld.
	if ! command -v mold >/dev/null 2>&1; then
		pacman -S --noconfirm --needed mold >/dev/null 2>&1 || true
	fi

	printf "\n==> Installing noctalia-git from AUR (jobs=%s)...\n" "$jobs"
	cat > /tmp/build-noctalia.sh <<'EOF'
#!/bin/sh
set -e
jobs="$1"
cd /tmp
rm -rf noctalia-git
git clone https://aur.archlinux.org/noctalia-git.git
cd noctalia-git

export MAKEFLAGS="-j${jobs}"

# meson/ninja ignores MAKEFLAGS, so pass the job count explicitly.
sed -i "s|meson compile -C build-release|meson compile -C build-release -j${jobs}|" PKGBUILD

# makepkg resets LDFLAGS from makepkg.conf, so pass an extended copy of it
# instead of exporting LDFLAGS here (that would be silently discarded).
extra=
if command -v mold >/dev/null 2>&1 && [ -r /etc/makepkg.conf ]; then
	cp /etc/makepkg.conf /tmp/makepkg-mold.conf
	printf '\nLDFLAGS="$LDFLAGS -fuse-ld=mold"\n' >>/tmp/makepkg-mold.conf
	extra="--config /tmp/makepkg-mold.conf"
fi

makepkg -si --noconfirm $extra
cd /tmp
rm -rf noctalia-git
EOF
	chmod 755 /tmp/build-noctalia.sh
	if ! su - "$MY_USERNAME" -c "/tmp/build-noctalia.sh $jobs"; then
		printf "Warning: failed to build noctalia-git from the AUR.\n"
		printf "You can build it manually: yay -S noctalia-git\n"
	fi
	rm -f /tmp/build-noctalia.sh /tmp/makepkg-mold.conf

	# Remove temporary NOPASSWD sudoer
	rm -f /etc/sudoers.d/99-installer
fi
