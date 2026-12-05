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

pkgs="base base-devel aria2 $MY_INIT elogind-$MY_INIT grub networkmanager networkmanager-$MY_INIT"

# --- Weak-connection resilience (live ISO side) -------------------------
# Fast DNS on the live system (only if not a symlink managed by NM)
if [ -f /etc/resolv.conf ] && [ ! -L /etc/resolv.conf ]; then
	grep -q '1.1.1.1' /etc/resolv.conf ||
		printf '\nnameserver 1.1.1.1\nnameserver 8.8.8.8\n' >>/etc/resolv.conf
fi

# pacman: never abort on slow downloads, download packages one by one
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

# aria2 XferCommand: resumable downloads with retries
pacman -S --noconfirm aria2 >/dev/null 2>&1 || true
if command -v aria2c >/dev/null 2>&1; then
	pacman_opt XferCommand 'XferCommand = /usr/bin/aria2c --allow-overwrite=true --continue=true --file-allocation=none --log-level=error --max-tries=10 --retry-wait=3 --max-connection-per-server=2 --max-file-not-found=5 --min-split-size=5M --no-conf --remote-time=true --summary-interval=60 --timeout=30 --dir=/ --out %o %u'
fi

# Nearest mirrors first, then rank the candidate list by response time
cp -f /etc/pacman.d/mirrorlist /etc/pacman.d/mirrorlist.iso
{
	printf 'Server = https://mirror2.artixlinux.org/$repo/os/$arch\n'
	printf 'Server = https://mirror3.artixlinux.org/repos/$repo/os/$arch\n'
	printf 'Server = https://ftp.sh.cvut.cz/artix-linux/$repo/os/$arch\n'
	printf 'Server = https://artix.sakamoto.pl/$repo/os/$arch\n'
	printf 'Server = https://mirror.netcologne.de/artix-linux/$repo/os/$arch\n'
	printf 'Server = https://ftp.halifax.rwth-aachen.de/artixlinux/$repo/os/$arch\n'
	# already-active servers from the ISO list only (no mass-uncomment:
	# rankmirrors would test every mirror and stall on a slow link)
	grep '^Server' /etc/pacman.d/mirrorlist.iso || true
} >/etc/pacman.d/mirrorlist
if command -v rankmirrors >/dev/null 2>&1; then
	timeout 90 rankmirrors -n 5 /etc/pacman.d/mirrorlist >/tmp/ml 2>/dev/null &&
		grep -q '^Server' /tmp/ml && mv /tmp/ml /etc/pacman.d/mirrorlist
fi

# basestrap resumes from /mnt cache, so retries are cheap
retry() {
	n=0
	until "$@"; do
		n=$((n + 1))
		[ "$n" -ge 3 ] && return 1
		printf 'Command failed (attempt %d/3), retrying in 5s: %s\n' "$n" "$*"
		sleep 5
	done
}
# -------------------------------------------------------------------------
[ "$BOOT_MODE" = "uefi" ] && pkgs="$pkgs efibootmgr"
[ "$MY_FS" = "btrfs" ] && pkgs="$pkgs btrfs-progs"
[ "$ENCRYPTED" = "y" ] && pkgs="$pkgs cryptsetup cryptsetup-$MY_INIT"

if [ "$INSTALL_DESKTOP" = "y" ]; then
	# Session / compositor
	pkgs="$pkgs turnstile turnstile-dinit elogind elogind-dinit"
	pkgs="$pkgs sway xorg-xwayland foot wl-clipboard noctalia"
	pkgs="$pkgs pipewire pipewire-pulse wireplumber pipewire-dinit wireplumber-dinit"
	pkgs="$pkgs xdg-desktop-portal-wlr xdg-desktop-portal-gtk"
	pkgs="$pkgs dbus dbus-dinit dbus-dinit-user"

	# Hardware / power
	pkgs="$pkgs bluez bluez-utils bluez-dinit brightnessctl playerctl"
	pkgs="$pkgs mesa"
	case "$GPU" in
	amd)
		pkgs="$pkgs vulkan-radeon"
		;;
	intel)
		pkgs="$pkgs vulkan-intel intel-media-driver"
		;;
	amd-intel)
		pkgs="$pkgs vulkan-radeon vulkan-intel intel-media-driver"
		;;
	nvidia)
		if [ "$NVIDIA_MOD" = "closed" ]; then
			pkgs="$pkgs nvidia-580xx-dkms nvidia-580xx-utils egl-wayland"
		else
			pkgs="$pkgs nvidia-open-dkms nvidia-utils egl-wayland"
		fi
		;;
	esac

	# Desktop shell / GUI tools
	pkgs="$pkgs polkit polkit-gnome gnome-keyring grim slurp"
	pkgs="$pkgs pavucontrol network-manager-applet nm-connection-editor"
	pkgs="$pkgs thunar thunar-volman thunar-archive-plugin file-roller gvfs"
	pkgs="$pkgs imv mousepad firefox nwg-look qt5ct qt6ct"

	# System tweaks / services from the optimization guide
	pkgs="$pkgs ananicy ananicy-dinit colord colord-dinit backlight-dinit"
	pkgs="$pkgs profile-sync-daemon rsync"

	# Base tools: doas instead of sudo, SSH for remote access, AUR support
	pkgs="$pkgs artix-archlinux-support git curl opendoas openssh openssh-dinit"
	pkgs="$pkgs ttf-dejavu ttf-jetbrains-mono-nerd noto-fonts-emoji"
fi

# Partition disk
if [ "$BOOT_MODE" = "uefi" ]; then
	# GPT with an EFI system partition
	printf "label: gpt\n,550M,U\n,,\n" | sfdisk "$MY_DISK"
else
	# MBR (dos) with a 550M boot partition; the gap before the first
	# partition is used by GRUB to embed its core image
	printf "label: dos\n,550M,c\n,,\n" | sfdisk "$MY_DISK"
fi

# Format and mount partitions
if [ "$ENCRYPTED" = "y" ]; then
	yes "$CRYPTPASS" | cryptsetup -q luksFormat "$PART2"
	yes "$CRYPTPASS" | cryptsetup open "$PART2" root
fi

mkfs.fat -F 32 "$PART1"

if [ "$MY_FS" = "ext4" ]; then
	yes | mkfs.ext4 "$MY_ROOT"
	mount "$MY_ROOT" /mnt

	# Create swapfile
	mkdir /mnt/swap
	fallocate -l "$SWAP_SIZE"G /mnt/swap/swapfile
	chmod 600 /mnt/swap/swapfile
	mkswap /mnt/swap/swapfile
elif [ "$MY_FS" = "btrfs" ]; then
	mkfs.btrfs -f "$MY_ROOT"

	# Create subvolumes
	mount "$MY_ROOT" /mnt
	btrfs subvolume create /mnt/root
	btrfs subvolume create /mnt/home
	btrfs subvolume create /mnt/swap
	umount -R /mnt

	# Mount subvolumes
	mount -t btrfs -o compress=zstd,subvol=root "$MY_ROOT" /mnt
	mkdir /mnt/home
	mkdir /mnt/swap
	mount -t btrfs -o compress=zstd,subvol=home "$MY_ROOT" /mnt/home
	mount -t btrfs -o noatime,nodatacow,subvol=swap "$MY_ROOT" /mnt/swap

	# Create swapfile
	btrfs filesystem mkswapfile -s "$SWAP_SIZE"G /mnt/swap/swapfile
fi

swapon /mnt/swap/swapfile

mkdir /mnt/boot
mount "$PART1" /mnt/boot

case $(grep vendor /proc/cpuinfo) in
*"Intel"*)
	pkgs="$pkgs intel-ucode"
	;;
*"Amd"*)
	pkgs="$pkgs amd-ucode"
	;;
esac

unset --
IFS=" "
for pkg in $pkgs; do
	set -- "$@" "$pkg"
done

# Install base system and kernel
retry basestrap /mnt "$@"
retry basestrap /mnt linux linux-firmware linux-headers mkinitcpio
fstabgen -U /mnt >/mnt/etc/fstab
