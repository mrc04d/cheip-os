#!/bin/bash
# Rebuild the samsung-lt01 combined boot+root disk image from the
# pmbootstrap rootfs tree, working around the pmbootstrap image copy
# losing /usr/bin and other top level entries.
#
# Run with sudo so file ownership is preserved:
#   sudo bash devices/samsung-lt01/rebuild-image.sh [output.img [source.img]]
#
# Inputs (environment):
#   PMB_WORK   pmbootstrap work path (default ~/.local/var/pmbootstrap)
#   SSH_PUBKEY public key to install for the first user, if it exists
# Args:
#   $1  output raw combined image (default /tmp/opencode/samsung-lt01-raw-rebuilt.img)
#   $2  optional pmbootstrap-generated raw image to take the partition
#       layout and GUIDs from. The root partition is grown if the
#       staged rootfs needs more room than the generated layout has.
# Output:
#   The raw combined image: GPT with pmOS_boot and pmOS_root inner
#   partitions. The GPT backup header still sits at the end of this
#   file; the install steps relocate it to the end of USERDATA.
set -euo pipefail

USER_HOME="$HOME"
if [ -n "${SUDO_USER:-}" ]; then
  USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
fi
PMB_WORK="${PMB_WORK:-$USER_HOME/.local/var/pmbootstrap}"
SRC="$PMB_WORK/chroot_rootfs_samsung-lt01"
WORK="${TMPDIR:-/tmp}/lt01-rebuild-work"
RAW="${1:-/tmp/opencode/samsung-lt01-raw-rebuilt.img}"
SOURCE_IMG="${2:-}"
OWNER="${SUDO_USER:-}"

echo "== Staging root filesystem from $SRC"
rm -rf "$WORK"
mkdir -p "$WORK/root-staging" "$WORK/boot-staging"
tar -C "$SRC" \
  --exclude=./dev --exclude=./proc --exclude=./sys \
  --exclude=./run --exclude=./tmp --exclude=./boot \
  -cf - . | tar -C "$WORK/root-staging" -xpf -
mkdir -p "$WORK/root-staging/dev" "$WORK/root-staging/proc" \
  "$WORK/root-staging/sys" "$WORK/root-staging/run" \
  "$WORK/root-staging/tmp" "$WORK/root-staging/boot"
chmod 1777 "$WORK/root-staging/tmp"
rm -f "$WORK/root-staging/usr/bin/qemu-arm-static"

# BCM4334: disable firmware 4-way handshake offload (FWSUP + SAE) or
# wpa_supplicant >= 2.11 waits forever for a port-authorized event
# that upstream brcmfmac never sends (looks like "wrong password").
mkdir -p "$WORK/root-staging/etc/modprobe.d"
cp "$(dirname "$0")/files/brcmfmac-lt01.conf" "$WORK/root-staging/etc/modprobe.d/brcmfmac.conf"

# USB: reuse the initramfs gadget (g1) instead of switching gadgets at
# boot; switching wedges dwc2 endpoints (enumeration works, bulk data
# dies). The lt01-usbnet watchdog re-asserts 172.16.42.1 and the DHCP
# server on whichever interface name the gadget netdev received.
cp "$(dirname "$0")/files/cheip-usb-lt01" "$WORK/root-staging/usr/libexec/cheip/cheip-usb"
chmod 755 "$WORK/root-staging/usr/libexec/cheip/cheip-usb"
cp "$(dirname "$0")/files/lt01-usbnet" "$WORK/root-staging/usr/libexec/lt01-usbnet"
chmod 755 "$WORK/root-staging/usr/libexec/lt01-usbnet"
cp "$(dirname "$0")/files/lt01-usbnet.initd" "$WORK/root-staging/etc/init.d/lt01-usbnet"
chmod 755 "$WORK/root-staging/etc/init.d/lt01-usbnet"
mkdir -p "$WORK/root-staging/etc/runlevels/default"
ln -sf /etc/init.d/lt01-usbnet "$WORK/root-staging/etc/runlevels/default/lt01-usbnet"
cp "$(dirname "$0")/files/cheip-usb.conf" "$WORK/root-staging/etc/NetworkManager/conf.d/cheip-usb.conf"

# Shell renderer: linuxkms-*-mdp backends are Lumia-only; force the
# generic software KMS renderer and skip the GPU UI probe path.
mkdir -p "$WORK/root-staging/var/lib/cheip"
cp "$(dirname "$0")/files/shell.env" "$WORK/root-staging/var/lib/cheip/shell.env"
touch "$WORK/root-staging/var/lib/cheip/gpu-ui-off" "$WORK/root-staging/var/lib/cheip/gpu-trying"

# Remote access over USB: this PC's public key joins the one the image
# ships, so SSH works after a fresh flash (dropbear is key-only).
cp "$(dirname "$0")/files/remote-dev.pub" "$WORK/root-staging/usr/share/cheip/remote-dev.pub"
cat "$WORK/root-staging/usr/share/cheip/remote-dev.pub" >> "$WORK/root-staging/usr/share/cheip/claude-dev.pub"

# SSH key for the first user, if one is configured
mkdir -p "$WORK/root-staging/home/user/.ssh"
chmod 700 "$WORK/root-staging/home/user/.ssh"
SSH_PUBKEY="${SSH_PUBKEY:-$USER_HOME/.ssh/id_ed25519.pub}"
if [ -f "$SSH_PUBKEY" ]; then
  cp "$SSH_PUBKEY" "$WORK/root-staging/home/user/.ssh/authorized_keys"
  chmod 600 "$WORK/root-staging/home/user/.ssh/authorized_keys"
fi
chown -R 10000:10000 "$WORK/root-staging/home/user"

# Filesystem UUIDs come from the fstab pmbootstrap generated, so the
# rebuilt filesystems keep matching the boot image command line.
ROOT_UUID=$(awk '$2 == "/" {sub("UUID=", "", $1); print $1}' "$WORK/root-staging/etc/fstab")
BOOT_UUID=$(awk '$2 == "/boot" {sub("UUID=", "", $1); print $1}' "$WORK/root-staging/etc/fstab")
test -n "$ROOT_UUID" && test -n "$BOOT_UUID"
echo "== Filesystem UUIDs: root=$ROOT_UUID boot=$BOOT_UUID"

echo "== Staging boot filesystem"
cp -a "$SRC/boot/." "$WORK/boot-staging/"

# Partition layout: take it from the generated image when given, and
# grow the root partition if the staged rootfs needs more room. The
# generated layout sizes are the fallback for plain console builds.
DISK_GUID=34244DE3-7EFD-402A-BC22-DA77D45D8DEF
PART1_GUID=FC42F479-20AD-4E61-BA67-B9BC5F0CD244
PART2_GUID=AF2A8B75-78C9-476C-B761-C29C7578DAE4
P1_START=2048
P1_END=999423
P2_START=999424
P2_END=2232319
if [ -n "$SOURCE_IMG" ] && [ -f "$SOURCE_IMG" ]; then
  echo "== Layout from generated image $SOURCE_IMG"
  read -r P1_START P1_END < <(sgdisk -p "$SOURCE_IMG" | awk '$1 == 1 {print $2, $3}')
  read -r P2_START P2_END < <(sgdisk -p "$SOURCE_IMG" | awk '$1 == 2 {print $2, $3}')
  DISK_GUID=$(sgdisk -p "$SOURCE_IMG" | awk -F': ' '/Disk identifier/{print $2}')
  PART1_GUID=$(sgdisk -i 1 "$SOURCE_IMG" | awk -F': ' '/Partition unique GUID/{print $2}')
  PART2_GUID=$(sgdisk -i 2 "$SOURCE_IMG" | awk -F': ' '/Partition unique GUID/{print $2}')
fi
P1_BYTES=$(( (P1_END - P1_START + 1) * 512 ))
REQ_BYTES=$(du -sb "$WORK/root-staging" | cut -f1)
REQ_BYTES=$(( REQ_BYTES + REQ_BYTES / 20 + 16777216 ))
REQ_SECTORS=$(( (REQ_BYTES + 512 * 2048 - 1) / (512 * 2048) * 2048 ))
GEN_P2_SECTORS=$(( P2_END - P2_START + 1 ))
P2_SECTORS=$GEN_P2_SECTORS
if [ "$REQ_SECTORS" -gt "$P2_SECTORS" ]; then
  P2_SECTORS=$REQ_SECTORS
fi
# mkfs -d needs more headroom than the live copy pmbootstrap sized the
# generated partition for (journal and inode table overhead differ), so
# always add 5% plus 64 MiB, aligned up to 2048 sectors.
P2_SECTORS=$(( P2_SECTORS + P2_SECTORS / 20 + 131072 ))
P2_SECTORS=$(( (P2_SECTORS + 2047) / 2048 * 2048 ))
P2_END=$(( P2_START + P2_SECTORS - 1 ))
P2_BYTES=$(( P2_SECTORS * 512 ))
TOTAL_BYTES=$(( (P2_END + 1 + 2048) * 512 ))
echo "== Layout: p1 $P1_START-$P1_END ($P1_BYTES bytes), p2 $P2_START-$P2_END ($P2_BYTES bytes), total $TOTAL_BYTES bytes"

echo "== Creating partition filesystems"
truncate -s "$P1_BYTES" "$WORK/p1.img"
mkfs.ext2 -F -q -L pmOS_boot -U "$BOOT_UUID" -d "$WORK/boot-staging" "$WORK/p1.img"
truncate -s "$P2_BYTES" "$WORK/p2.img"
mkfs.ext4 -F -q -L pmOS_root -U "$ROOT_UUID" -i 8192 -d "$WORK/root-staging" "$WORK/p2.img"

echo "== Checking filesystems"
e2fsck -fn "$WORK/p1.img"
e2fsck -fn "$WORK/p2.img"
debugfs -R 'ls -l /usr/bin' "$WORK/p2.img" 2>/dev/null | grep -q busybox
echo "usr/bin check passed"

echo "== Assembling combined disk image"
truncate -s "$TOTAL_BYTES" "$RAW"
sgdisk --clear \
  -U "$DISK_GUID" \
  -n 1:"$P1_START":"$P1_END" -t 1:C12A7328-F81F-11D2-BA4B-00A0C93EC93B \
  -u 1:"$PART1_GUID" -c 1:primary \
  -n 2:"$P2_START":"$P2_END" -t 2:69DAD710-2CE4-4E3C-B16C-21A1D49ABED3 \
  -u 2:"$PART2_GUID" -c 2:primary \
  "$RAW"
dd if="$WORK/p1.img" of="$RAW" bs=512 seek="$P1_START" conv=notrunc status=none
dd if="$WORK/p2.img" of="$RAW" bs=512 seek="$P2_START" conv=notrunc status=none
sgdisk -v "$RAW"
sgdisk -p "$RAW"

if [ "$(id -u)" = 0 ] && [ -n "$OWNER" ]; then
  chown "$OWNER:$OWNER" "$RAW" || true
fi
chmod 644 "$RAW"
sha256sum "$RAW" | tee "$RAW.sha256"
echo "REBUILD_OK $RAW"
