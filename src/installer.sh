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

pkgs="base base-devel $MY_INIT elogind-$MY_INIT grub dhcpcd wpa_supplicant connman-$MY_INIT"
[ "$BOOT_MODE" = "uefi" ] && pkgs="$pkgs efibootmgr"
[ "$MY_FS" = "btrfs" ] && pkgs="$pkgs btrfs-progs"
[ "$ENCRYPTED" = "y" ] && pkgs="$pkgs cryptsetup cryptsetup-$MY_INIT"

if [ "$INSTALL_DESKTOP" = "y" ]; then
	pkgs="$pkgs turnstile turnstile-dinit elogind elogind-dinit"
	pkgs="$pkgs labwc wlroots0.20"
	pkgs="$pkgs pipewire pipewire-pulse wireplumber pipewire-dinit wireplumber-dinit"
	pkgs="$pkgs xdg-desktop-portal-wlr xdg-desktop-portal-gtk"
	pkgs="$pkgs grim slurp wlsunset bluez bluez-utils bluez-dinit gnome-keyring"
	pkgs="$pkgs ly ly-dinit seatd dbus dbus-dinit inotify-tools wlr-randr"
	pkgs="$pkgs brightnessctl playerctl polkit-gnome gnome-console foot"
	pkgs="$pkgs ttf-dejavu ttf-cascadia-code-nerd"
	pkgs="$pkgs artix-archlinux-support git sudo"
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
