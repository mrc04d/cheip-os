# Kernel notes for samsung-lt01

This port uses the stock pmaports kernel package
`linux-postmarketos-exynos4` (mainline, currently 7.1.1), with the
appended device tree `exynos4212-tab3-wifi8` selected by the wifi
kernel variant (`deviceinfo_dtb_wifi` in the pmaports device package),
plus the camera patches below applied to that package by the fork's
build workflow.

## Camera plan (verified 2026-12-08)

Sensors, identified from the stock boot log (../samsung-lt01-dump/logs/
dmesg.txt): ISX012 0-003d (rear, 5 MP) and SR130PC20 0-0020 (front,
1.3 MP, ChipID 0xC1). Both have an internal ISP and output YUV422
(UYVY). The S5K6A3/S5K4E5 names in the shared Tab 3 HAL are not the
sensors on this tablet.

Stock drivers (vendor kernel): isx012.c (4241 lines, board register
tables in isx012_regs_lt01.h), sr130pc20.c. No mainline driver exists
for either sensor.

Wiring from the stock board files:
- Front SR130PC20: CSI-D (csis_1), 1 lane, settle 6, reset GPJ1(0),
  standby GPM1(6), MCLK GPM2(2) on sclk_cam1, VTF 2.8 V + VTCAM 1.8 V.
- Rear ISX012: CSI-C (csis_0), 2 lanes, settle 12, reset GPL1(1),
  standby GPJ0(7), MCLK GPJ1(3) on sclk_cam0, 2.8 V camera rail plus
  CAM_IO 1.8 V.

The running 7.1.1 kernel already builds exynos4-is (FIMC, MIPI-CSIS,
FIMC-IS). Missing before was only the DTS graph, now added.

Patches in this folder (compile-checked against v7.1.1-exynos4):
- `0001-ARM-dts-tab3-add-front-camera.patch`: both sensors, CSIS0/1
  endpoints, FIMC-LITE, MCLK pinmux and regulators. Verified: the
  wifi8 DTB builds and contains both camera graphs.
- `0002-media-i2c-add-ISX012-sensor-driver.patch`: standalone ISX012
  subdev (power, standby/reset GPIOs, extclk, UYVY format). Verified:
  ARM object.
- `0003-media-i2c-add-SR130PC20-sensor-driver.patch`: same for the
  front sensor. Verified: ARM object.

Streaming: the vendor register tables are ported (init, PLL, preview
mode and stream stop, extracted from sr130pc20_regs.h and
isx012_regs_lt01.h) and wired to s_stream in both drivers, which still
compile to ARM objects. Not verified on hardware yet: the sensors must
bind over I2C and the CSIS/FIMC-LITE formats must match the YUV422
stream. The Cheip camera app also needs a working V4L2 capture
pipeline.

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
