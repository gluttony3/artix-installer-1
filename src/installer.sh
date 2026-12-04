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

pkgs="base base-devel $MY_INIT elogind-$MY_INIT grub networkmanager networkmanager-$MY_INIT"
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
basestrap /mnt "$@"
basestrap /mnt linux linux-firmware linux-headers mkinitcpio
fstabgen -U /mnt >/mnt/etc/fstab
