# Kernel notes for samsung-lt01

No kernel patches yet. This port uses the stock pmaports kernel package
`linux-postmarketos-exynos4` (mainline, currently 7.1.1), with the
appended device tree `exynos4212-tab3-wifi8` selected by the wifi
kernel variant (`deviceinfo_dtb_wifi` in the pmaports device package).
The APQ8064-style per-device kernel APKBUILD in
`devices/samsung-jflte/` is the pattern to follow if a patched kernel
fork ever becomes necessary here.

Checked from the running system (2026-12-07):

- `CONFIG_EFI_PARTITION=y`, `CONFIG_BLK_DEV_LOOP=m`,
  `CONFIG_EXT4_FS=m` in the shipped kernel config.
- Loop partition scanning creates the DOS/MBR (PIT) partitions of the
  whole eMMC correctly, but did not create GPT partitions from a loop
  device backed by /dev/mmcblk0p21 while the backup GPT header sat at
  the end of the 1.1 GB image inside the 12 GB USERDATA slice.
  Relocating the backup header to the last sector of USERDATA makes
  `losetup --partscan` create `loopXp1` (pmOS_boot) and `loopXp2`
  (pmOS_root), which is what the install steps in `../install.json` do.
- The initramfs also lacks `/lib/mdev/persistent-storage`, so
  `/dev/disk/by-partuuid` symlinks are never created. Stage 1 boot
  relies on its label fallback (`blkid --label pmOS_root`) once the
  loop partitions exist.
- Samsung's s-boot replaces the kernel command line, so
  `pmos_boot_uuid`/`pmos_root_uuid` from the boot image never reach
  `parse_cmdline`.

When a fix is needed here, add numbered patches (`0001-...patch`) and
a `config-additions` file in this folder, following
`devices/lenovo-lxf-p5100/kernel/`, plus an `APKBUILD` modelled on
`devices/samsung-jflte/kernel/APKBUILD` pointing at the exynos4
mainline tree and commit in `device.json` notes.

WiFi bring-up notes: the SDIO card on mmc2 is detected, `brcmfmac`
loads `brcmfmca4334-sdio.samsung,t310.bin/.txt` and `wlan0` appears.
Association has not been tested yet.
