# Kernel notes for samsung-lt01

No kernel patches yet. This port uses the stock pmaports kernel package
`linux-postmarketos-exynos4` (mainline, currently 7.1.1), with the
appended device tree `exynos4212-tab3-wifi8` selected by the wifi
kernel variant (`deviceinfo_dtb_wifi` in the pmaports device package).
The APQ8064-style per-device kernel APKBUILD in
`devices/samsung-jflte/` is the pattern to follow if a patched kernel
fork ever becomes necessary here.

## Camera plan (researched 2026-12-08)

CORRECTION (2026-12-08, from the stock boot log in
../samsung-lt01-dump/logs/dmesg.txt): the front sensor actually
probing on this tablet is SR130PC20 (Siliconfile, i2c 0x20, ChipID
0xC1). The S5K6A3/S5K4E5 strings come from the shared camera HAL of the
Tab 3 family. The stock lt01wifi defconfig enables only
CONFIG_VIDEO_SR130PC20 among sensor drivers. There is no mainline
SR130PC20 driver, so the patches below are templates, not a working
camera path yet.

Sensors (from the stock system image and vendor kernel):
- Front: S5K6A3 (1.3 MP). Upstream has `drivers/media/i2c/s5k6a3.c`
  and the module `s5k6a3.ko` IS shipped for the running kernel.
- Rear: S5K4E5 (5 MP), driven through Samsung's FIMC-IS ISP
  (`fimc_is_fw.bin` plus `SlimISP_*.bin` from stock /vendor/firmware).
  An S5K4E5 subdev driver was posted in 2013 (exynos5-is series) but
  never merged; there is no mainline FIMC-IS driver either.

Current kernel gaps (checked on the running 7.1.1 system):
- FIMC and MIPI-CSIS (`exynos4-is`) are NOT built: no capture video
  nodes exist, only s5p-jpeg/mfc/g2d codecs and s5p-g2d. The pmaports
  6.10 config had VIDEO_SAMSUNG_EXYNOS4_IS=m / MIPI_CSIS=m / S5K6A3=m,
  so this may be a config difference in 7.1.1 worth checking upstream.
- No camera nodes in exynos4212-tab3 DTS: i2c sensor node, regulators,
  reset GPIOs, CSIS port endpoints are all missing.
- The Cheip camera app needs a working V4L2 capture pipeline.

Path forward (front camera first):
1. Kernel config: enable VIDEO_SAMSUNG_EXYNOS4_IS, VIDEO_FIMC,
   VIDEO_S5P_MIPI_CSIS, VIDEO_S5K6A3 (modules already exist for the
   sensor) and rebuild the exynos4 kernel.
2. DTS patch: s5k6a3 on i2c, CSIS0, FIMC-LITE capture; GPIOs and
   regulators taken from board-grande-camera.c in the vendor kernel
   (../samsung-lt01-dump).
3. Verify with v4l2-ctl/yavta that a frame can be captured, then wire
   the camera app.
Rear camera needs the FIMC-IS ISP driver and an S5K4E5 driver: a
separate, much larger project; not achievable with a config change.

Patches in this folder (compile-checked 2026-12-08 against v7.1.1-exynos4):
- `0001-ARM-dts-tab3-add-front-camera.patch`: front camera DTS graph
  (s5k6a3 on i2c1_isp, CSIS1 port 4, FIMC-LITE, MCLK pinmux, regulators).
  Verified: `samsung/exynos4212-tab3-wifi8.dtb` builds and contains the
  full media graph.
- `0002-media-i2c-add-S5K4E5-sensor-driver.patch`: standalone S5K4E5
  subdev driver (power, clock, format), adapted from s5k6a3.c plus the
  never-merged 2013 exynos5-is series. Verified: compiles to an ARM
  object. It cannot stream without the FIMC-IS ISP driver.
- `0003-media-i2c-add-SR130PC20-sensor-driver.patch`: standalone
  SR130PC20 subdev driver (the confirmed front sensor: power on
  svdda/svddio, reset and standby GPIOs, extclk, UYVY format).
  Verified: compiles to an ARM object. Streaming still needs the
  vendor register tables ported from sr130pc20.c in the vendor kernel.

To deploy, the kernel package must be rebuilt with these patches
(pmaports kernel APKBUILD with the patches and the device package
depending on it), then the boot image reflashed. That is the next step,
and it needs a CI run.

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
