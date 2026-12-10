#!/bin/sh
# Build the xx50 card image for the Crestron TSS-752.
#
#   TSX_COMMON=<tsx-linux-common checkout> [PROFILE=console|tessera] [AUTHORIZED_KEYS=<pubkey file>] [TSX_APK_LOCAL=<apk tree>] \
#     ./build.sh <kernel-tree> <stock-card-dump> [out-dir]
#
# <kernel-tree>      a checkout of the tsx-xx50-lts kernel branch (kernel/KERNEL_REV).
#                    The kernel step builds the uImage of both boards. The card
#                    of this script holds uImage-tss752. Set BOARDS=tss752 to
#                    build the TSS-752 kernel only.
# <stock-card-dump>  an image of the stock SD card of the panel (the first
#                    MiB is enough). It gives the stock U-Boot and its env.
# out-dir            default ./out
# Needs docker. A host that is not armv7 or arm64 needs qemu-user binfmt
# support for the armv7 rootfs step. Steps: kernel, rootfs, ramdisk, rescue
# system, card image, offline checks. AUTHORIZED_KEYS and TSX_APK_LOCAL: see
# rootfs/mkrootfs.sh. TSX_COMMON: see image/mkinitrd.sh (the boot splash)
# and image/mkrescue.sh (the rescue system). TSX_TZ: the time zone of the
# panel, for example America/Denver, or none (see image/mkcard.sh). Without
# it, the card step asks at a terminal and takes the time zone of this
# computer as the default.
# PROFILE: the image profile, tessera (default) or console (see
# rootfs/mkrootfs.sh and docs/userland.md, "Profiles").
# Output:
# <out-dir>/tsx-xx50-tss752.img.gz and its .sha256. With PROFILE=console the
# name is tsx-xx50-tss752-console.
set -eu
[ $# -ge 2 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
KSRC=$1 STOCK=$2 OUT=${3:-$HERE/out}
mkdir -p "$OUT"
case "${PROFILE:-tessera}" in
tessera) NAME=${NAME:-tsx-xx50-tss752};;
console) NAME=${NAME:-tsx-xx50-tss752-console};;
*) echo "ERROR: PROFILE must be console or tessera" >&2; exit 1;;
esac
export NAME
"$HERE/kernel/build-kernel.sh" "$KSRC" "$OUT/kernel"
"$HERE/rootfs/mkrootfs.sh" "$OUT/kernel" "$OUT/work"
"$HERE/image/mkinitrd.sh" "$OUT/kernel" "$OUT/work"
"$HERE/image/mkrescue.sh" "$OUT/work"
"$HERE/image/mkcard.sh" "$STOCK" "$OUT/kernel" "$OUT/work" "$OUT"
python3 "$HERE/image/check-card.py" "$OUT/$NAME.img" "$STOCK"
