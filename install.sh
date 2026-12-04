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

confirm_password() {
	stty -echo
	until [ "$pass1" = "$pass2" ] && [ "$pass2" ]; do
		printf "%s: " "$1" >&2 && read -r pass1 && printf "\n" >&2
		printf "confirm %s: " "$1" >&2 && read -r pass2 && printf "\n" >&2
	done
	stty echo
	echo "$pass2"
}

# Load keymap
until grep -q "^#*$LANGCODE\.UTF-8 UTF-8  $" /etc/locale.gen; do
	printf "Language (en_US, de_DE, etc.): " && read -r LANGCODE
	[ ! "$LANGCODE" ] && LANGCODE="en_US"
done
case "$LANGCODE" in
"en_GB")
	MY_KEYMAP="uk"
	;;
"en_US")
	MY_KEYMAP="us"
	;;
*)
	MY_KEYMAP=$(echo "$LANGCODE" | cut -c1-2)
	;;
esac
sudo loadkeys "$MY_KEYMAP"

# Check boot mode
if [ -d /sys/firmware/efi ]; then
	BOOT_MODE="uefi"
else
	BOOT_MODE="bios"
	printf "Not booted in UEFI mode. Continuing in Legacy BIOS mode.\n"
fi

# Graphical Desktop (Sway + Noctalia + PipeWire + dinit)
until [ "$INSTALL_DESKTOP" = "y" ] || [ "$INSTALL_DESKTOP" = "n" ]; do
	printf "Install graphical desktop (Sway + Noctalia + PipeWire, no display manager)? (Y/n): " && read -r INSTALL_DESKTOP
	[ ! "$INSTALL_DESKTOP" ] && INSTALL_DESKTOP="y"
	case "$INSTALL_DESKTOP" in
	[Yy]*) INSTALL_DESKTOP="y" ;;
	[Nn]*) INSTALL_DESKTOP="n" ;;
	*) INSTALL_DESKTOP="" ;;
	esac
done

if [ "$INSTALL_DESKTOP" = "y" ]; then
	MY_INIT="dinit"
	printf "Init system set to dinit (required for Sway + Noctalia desktop setup).\n"

	# GPU drivers
	until [ "$GPU" ]; do
		printf "\nGPU drivers (amd/intel/amd-intel/nvidia/none): " && read -r GPU
		case "$GPU" in
		amd | intel | amd-intel | nvidia | none) ;;
		*) GPU="" ;;
		esac
	done
	if [ "$GPU" = "nvidia" ]; then
		until [ "$NVIDIA_MOD" ]; do
			printf "NVIDIA kernel modules: open (Turing+/GTX 16xx+, nvidia-open-dkms) or closed (all GPUs, nvidia-580xx-dkms) [open]: " && read -r NVIDIA_MOD
			[ ! "$NVIDIA_MOD" ] && NVIDIA_MOD="open"
			case "$NVIDIA_MOD" in
			open | closed) ;;
			*) NVIDIA_MOD="" ;;
			esac
		done
	fi
else
	# Choose MY_INIT
	until [ "$MY_INIT" = "openrc" ] || [ "$MY_INIT" = "dinit" ]; do
		printf "Init system (dinit/openrc) [dinit]: " && read -r MY_INIT
		[ ! "$MY_INIT" ] && MY_INIT="dinit"
	done
fi

# Choose disk
until [ -b "$MY_DISK" ]; do
	echo
	sudo fdisk -l
	printf "\nWarning: the selected disk will be rewritten.\n"
	printf "\nDisk to install to (e.g. /dev/sda): " && read -r MY_DISK
done

PART1="$MY_DISK"1
PART2="$MY_DISK"2
case "$MY_DISK" in
*"nvme"* | *"mmcblk"*)
	PART1="$MY_DISK"p1
	PART2="$MY_DISK"p2
	;;
esac

# Swap size
until (echo "$SWAP_SIZE" | grep -Eq "^[0-9]+$") && [ "$SWAP_SIZE" -gt 0 ] && [ "$SWAP_SIZE" -lt 97 ]; do
	printf "Size of swap partition in GiB (4): " && read -r SWAP_SIZE
	[ ! "$SWAP_SIZE" ] && SWAP_SIZE=4
done

# Choose filesystem
until [ "$MY_FS" = "btrfs" ] || [ "$MY_FS" = "ext4" ]; do
	printf "Filesystem (btrfs/ext4): " && read -r MY_FS
	[ ! "$MY_FS" ] && MY_FS="btrfs"
done

# Encrypt or not
until [ "$ENCRYPTED" ]; do
	printf "Encrypt? (y/N): " && read -r ENCRYPTED
	[ ! "$ENCRYPTED" ] && ENCRYPTED="n"
done

if [ "$ENCRYPTED" = "y" ]; then
	MY_ROOT="/dev/mapper/root"
	CRYPTPASS=$(confirm_password "encryption password")
else
	MY_ROOT=$PART2
	[ "$MY_FS" = "ext4" ] && MY_ROOT=$PART2
fi

# Timezone
until [ -f /usr/share/zoneinfo/"$REGION_CITY" ]; do
	printf "Region/City (e.g. 'America/Denver'): " && read -r REGION_CITY
	[ ! "$REGION_CITY" ] && REGION_CITY="America/Denver"
done

# Host
until [ "$MY_HOSTNAME" ]; do
	printf "Hostname: " && read -r MY_HOSTNAME
done

# Users
if [ "$INSTALL_DESKTOP" = "y" ]; then
	until [ "$MY_USERNAME" ]; do
		printf "Username for desktop user (e.g. artix): " && read -r MY_USERNAME
		if ! echo "$MY_USERNAME" | grep -Eq '^[a-z_][a-z0-9_-]*$'; then
			printf "Invalid username. Must start with a lowercase letter or underscore, and contain only a-z, 0-9, -, _\n"
			MY_USERNAME=""
		fi
	done
	USER_PASSWORD=$(confirm_password "password for user $MY_USERNAME")
else
	until [ "$CREATE_USER" = "y" ] || [ "$CREATE_USER" = "n" ]; do
		printf "Create a regular user? (Y/n): " && read -r CREATE_USER
		[ ! "$CREATE_USER" ] && CREATE_USER="y"
		case "$CREATE_USER" in
		[Yy]*) CREATE_USER="y" ;;
		[Nn]*) CREATE_USER="n" ;;
		*) CREATE_USER="" ;;
		esac
	done
	if [ "$CREATE_USER" = "y" ]; then
		until [ "$MY_USERNAME" ]; do
			printf "Username: " && read -r MY_USERNAME
			if ! echo "$MY_USERNAME" | grep -Eq '^[a-z_][a-z0-9_-]*$'; then
				printf "Invalid username.\n"
				MY_USERNAME=""
			fi
		done
		USER_PASSWORD=$(confirm_password "password for user $MY_USERNAME")
	fi
fi

ROOT_PASSWORD=$(confirm_password "root password")

printf "\nDone with configuration. Installing...\n\n"

# Install
sudo MY_INIT="$MY_INIT" MY_DISK="$MY_DISK" PART1="$PART1" PART2="$PART2" \
	SWAP_SIZE="$SWAP_SIZE" MY_FS="$MY_FS" ENCRYPTED="$ENCRYPTED" MY_ROOT="$MY_ROOT" \
	BOOT_MODE="$BOOT_MODE" CRYPTPASS="$CRYPTPASS" INSTALL_DESKTOP="$INSTALL_DESKTOP" \
	GPU="$GPU" NVIDIA_MOD="$NVIDIA_MOD" \
	./src/installer.sh

# Chroot
sudo cp -r src /mnt/root/ &&
sudo cp -r files /mnt/root/ &&
	sudo MY_INIT="$MY_INIT" MY_DISK="$MY_DISK" PART2="$PART2" MY_FS="$MY_FS" ENCRYPTED="$ENCRYPTED" \
		BOOT_MODE="$BOOT_MODE" \
		REGION_CITY="$REGION_CITY" MY_HOSTNAME="$MY_HOSTNAME" CRYPTPASS="$CRYPTPASS" \
		ROOT_PASSWORD="$ROOT_PASSWORD" LANGCODE="$LANGCODE" MY_KEYMAP="$MY_KEYMAP" \
		INSTALL_DESKTOP="$INSTALL_DESKTOP" MY_USERNAME="$MY_USERNAME" USER_PASSWORD="$USER_PASSWORD" \
		GPU="$GPU" NVIDIA_MOD="$NVIDIA_MOD" \
		artix-chroot /mnt sh -ec './root/src/iamchroot.sh; rm -rf /root/src /root/files; exit' &&
	printf '\nDone! You may now reboot into your new system.\n'
