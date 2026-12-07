#!/bin/bash
# Rebuild the samsung-lt01 combined boot+root disk image from the
# pmbootstrap rootfs tree, working around the pmbootstrap image copy
# losing /usr/bin and other top level entries.
#
# Run with sudo so file ownership is preserved:
#   sudo bash devices/samsung-lt01/rebuild-image.sh [output.img]
#
# Inputs (environment):
#   PMB_WORK   pmbootstrap work path (default ~/.local/var/pmbootstrap)
#   SSH_PUBKEY public key to install for the first user, if it exists
# Output:
#   $1 or /tmp/opencode/samsung-lt01-raw-rebuilt.img
#   The raw combined image: GPT with pmOS_boot (487M) and pmOS_root
#   (602M) inner partitions at the same sectors as the pmbootstrap
#   image. The GPT backup header still sits at the end of this file;
#   the install steps relocate it to the end of USERDATA.
set -euo pipefail

PMB_WORK="${PMB_WORK:-$HOME/.local/var/pmbootstrap}"
SRC="$PMB_WORK/chroot_rootfs_samsung-lt01"
WORK="${TMPDIR:-/tmp}/lt01-rebuild-work"
RAW="${1:-/tmp/opencode/samsung-lt01-raw-rebuilt.img}"
P1_BYTES=510656512
P2_BYTES=631242752
TOTAL_BYTES=1143996416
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

# SSH key for the first user, if one is configured
mkdir -p "$WORK/root-staging/home/user/.ssh"
chmod 700 "$WORK/root-staging/home/user/.ssh"
SSH_PUBKEY="${SSH_PUBKEY:-/home/matt/.ssh/id_ed25519.pub}"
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
  -U 34244DE3-7EFD-402A-BC22-DA77D45D8DEF \
  -n 1:2048:999423 -t 1:C12A7328-F81F-11D2-BA4B-00A0C93EC93B \
  -u 1:FC42F479-20AD-4E61-BA67-B9BC5F0CD244 -c 1:primary \
  -n 2:999424:2232319 -t 2:69DAD710-2CE4-4E3C-B16C-21A1D49ABED3 \
  -u 2:AF2A8B75-78C9-476C-B761-C29C7578DAE4 -c 2:primary \
  "$RAW"
dd if="$WORK/p1.img" of="$RAW" bs=512 seek=2048 conv=notrunc status=none
dd if="$WORK/p2.img" of="$RAW" bs=512 seek=999424 conv=notrunc status=none
sgdisk -v "$RAW"
sgdisk -p "$RAW"

if [ "$(id -u)" = 0 ] && [ -n "$OWNER" ]; then
  chown "$OWNER:$OWNER" "$RAW" || true
fi
chmod 644 "$RAW"
sha256sum "$RAW" | tee "$RAW.sha256"
echo "REBUILD_OK $RAW"
