# Samsung Galaxy Tab 3 8.0 WiFi (samsung-lt01)

Status: `port`. Plain postmarketOS (Nura) boots to a login prompt and SSH
over USB on this tablet (verified 2026-12-07, including a normal reboot).
Cheip OS packaging is in progress in the maintainer's fork; there is no
release build for this device yet.

| | |
|---|---|
| Model | SM-T310 (WiFi only; not SM-T311/T315) |
| Chip | Samsung Exynos 4212 Dual, Cortex-A9 (smdk4x12) |
| GPU | Mali-400MP4 (`/dev/dri/renderD128`) |
| RAM | 1.5 GB nominal, about 1 GB usable in mainline |
| Screen | 800x1280 panel (`lcdtype=2049` in the stock cmdline) |
| Storage | 16 GB eMMC, BOOT slice is only 8 MiB |
| WiFi/BT | BCM4334 SDIO on mmc2, firmware `brcmfmac4334-sdio.samsung,t310.*` |
| Touch | MELFAS MMS114 (`event1`) |

## What works

Display, touchscreen, USB networking and SSH, battery and charging
(max17050 fuel gauge + max77693 charger), GPU render node, sound card
TAB3 with UCM from the pmaports device package, Bluetooth hci0 with the
BCM4334 patch file, sensors behind `/sys/bus/iio`, backlight.

WiFi works (scan, association, DHCP, internet). The BCM4334 firmware
must not run the 4-way handshake: with FWSUP offload enabled,
wpa_supplicant 2.11+ waits forever for a port-authorized event that
upstream brcmfmac never sends and every network looks like a wrong
password. `files/brcmfmac-lt01.conf` disables FWSUP+SAE offload
(`feature_disable=0x82000`, same fix as samsung-jflte).
Bluetooth pairs and connects (tested with earphones).

## Known issues

- **Inner partitions**: the combined boot+root disk image lives inside
  USERDATA. On kernel 7.1.1 the kernel does not create the inner loop
  partitions from its GPT unless the backup GPT header sits at the very
  end of USERDATA. The install steps therefore relocate the backup
  table (see `install.json`). The initramfs also lacks
  `/lib/mdev/persistent-storage`, so `/dev/disk/by-partuuid` symlinks
  never appear; the boot script's fallback to label search is what
  finds the partitions once the kernel creates them. A proper fix
  belongs in the initramfs/kernel, see `kernel/README.md`.
- **Bootloader command line**: s-boot passes its own cmdline and drops
  the `pmos_boot_uuid`/`pmos_root_uuid` values from the boot image, so
  boot relies on the label fallback above.
- **Root image copy bug**: pmbootstrap's image assembly loses the
  `/usr/bin`, `/bin`, `/dev`, `/home`, `/opt`, `/root`, `/srv` and
  `/tmp` entries from the root filesystem on current edge. The build
  used for this port rebuilds both inner filesystems with
  `mkfs.ext4 -d` from the assembled rootfs tree instead
  (`rebuild-image.sh` in this folder).
- **Root resize**: the automatic resize at first boot did not run in
  testing. Grow the root manually after first login:

  ```sh
  sudo parted -s /dev/loop0 resizepart 2 100%
  sudo partprobe /dev/loop0
  sudo resize2fs /dev/loop0p2
  ```

- **USB gadget switch**: binding a new gadget at boot (what stock
  cheip-usb does) wedges the dwc2 endpoints on this controller:
  enumeration works, bulk data dies. The lt01 build reuses the
  initramfs gadget (g1) instead (`files/cheip-usb-lt01`) and a small
  watchdog (`files/lt01-usbnet`) keeps 172.16.42.1 and DHCP on the
  gadget interface whatever name it receives.
- **Shell renderer**: the linuxkms-*-mdp backends write Lumia MSM MDP
  registers. This device uses the generic software KMS renderer
  (`files/shell.env`); the Lima GPU UI path is not used.
- **Camera**: mainline exposes only s5p codec/2D nodes, no capture
  sensor. Deep sleep is untested.
- **Plymouth** segfaults on this kernel during boot. Console login and
  SSH are unaffected.
- **nftables** is not in the kernel config, so the pmOS firewall stays
  off.
- Camera and suspend do not work yet. GPS is not supported by the
  mainline driver yet.

## Install

By hand, from TWRP over ADB, exactly as `install.json` describes:

1. Boot TWRP (Volume Up + Home + Power). Save the EFS slice first:
   `adb shell dd if=/dev/block/platform/dw_mmc/by-name/EFS of=/tmp/efs.img`
   and `adb pull /tmp/efs.img .`
2. `adb push boot.img /tmp/`, then write it to BOOT with `dd`
   (`bs=4096 conv=fsync`, then `sync`). It must stay under 8 MiB.
3. Decompress the release asset first (`xz -dk samsung-lt01-raw.img.xz`),
   then stream the system image to USERDATA:
   `cat samsung-lt01-raw.img | adb shell -T "dd of=/dev/block/platform/dw_mmc/by-name/USERDATA bs=4M conv=fsync"`,
   then `sync`. Byte counts must match the file sizes exactly.
4. Write the GPT pieces: `backup33.bin` at sector 25026527, then
   `head1024.bin` with `count=2`, both `bs=512 conv=fsync`, then `sync`.
5. Reboot to the system. Log in over USB SSH as user `cheip` with the
   test password from the release notes (console login needs a keyboard).

There is no fastboot and no lk2nd on this device. The documented
alternative to TWRP is Download mode with Heimdall
(`pmbootstrap flasher flash_kernel`, then
`pmbootstrap flasher flash_rootfs --partition USERDATA`), followed by
the same GPT relocation writes from the rescue shell or TWRP.

## Builds

Unofficial test builds are made by `.github/workflows/build-samsung-lt01.yml`
in the maintainer's fork. That workflow cross-builds the Cheip shell,
builds a postmarketOS image with the `cheip` UI for this device,
rebuilds the inner filesystems with `rebuild-image.sh`, relocates the
GPT backup table, and publishes the boot image, raw system image and
GPT pieces as a prerelease. Until the fork has its own signing key
secret, packages are signed with a throwaway key generated in the
build, so over-the-air updates from these builds are not yet possible.
