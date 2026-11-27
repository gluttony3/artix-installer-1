# artix-installer

![](https://img.shields.io/badge/OS-Artix%20Linux-blue?logo=Artix+Linux)

A simple installer for Artix Linux. Supports OpenRC and dinit.

Supports both UEFI and legacy BIOS (MBR) boots. The boot mode is detected
automatically from `/sys/firmware/efi`:

* **UEFI**: GPT partition table with a 550M EFI system partition mounted
  at `/boot`, GRUB installed with `--target=x86_64-efi`.
* **Legacy BIOS**: MBR (dos) partition table with a 550M boot partition
  mounted at `/boot`. The 1 MiB gap before the first partition is used by
  GRUB to embed its `core.img`, and the boot code is written to the MBR
  with `--target=i386-pc`.

## Usage

1. Boot into the Artix live disk (the login and password are both `artix`).
2. Connect to the internet. Ethernet is setup automatically, and wifi is done with something like:
```
sudo rfkill unblock wifi
sudo ip link set wlan0 up
connmanctl
```
In Connman, use: `agent on`, `scan wifi`, `services`, `connect wifi_NAME`, `quit`

3. Acquire the install scripts:
```
git clone https://github.com/gluttony3/artix-installer-1.git
cd artix-installer-1
```
4. Run `./install.sh`.
5. When everything finishes, `poweroff`, remove the installation media, and boot into Artix. Post-installation networking is done with Connman.

### Preinstallation

* ISO downloads can be found at [artixlinux.org](https://artixlinux.org/download.php)
* ISO files can be burned to drives with `dd` or something like Etcher.
* `sudo dd bs=4M if=/path/to/artix.iso of=/dev/sd[drive letter] status=progress`
* A better method these days is to use [Ventoy](https://www.ventoy.net/en/index.html).
