#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Write the first xx50 card: the whole card image onto a spare card.
#
#   image/write-card.sh [options] <image> <target>
#
# <image>      the card image from image/mkcard.sh: NAME.img or NAME.img.gz.
#              If NAME.img.sha256 or NAME.img.gz.sha256 is next to it, the
#              script checks the file against it. A .gz image needs free
#              space in the temporary directory for the unpacked image.
# <target>     the card: a block device (/dev/sdX, /dev/mmcblkN) or a card
#              image file (for tests). Do not give a partition.
#
# Options:
#   --yes, -y     do not ask for "yes"
#   --dry-run, -n do all checks, show the plan, write nothing
#   --force-id    accept an image with a disk id other than 0x7458a050
#   --tmpdir DIR  where the script unpacks a .gz image (default: $TMPDIR, /tmp)
#   --sha256 FILE the checksum file of <image> (default: <image>.sha256)
#
# ALL DATA ON <target> IS LOST. To put a new image on a card that already
# runs, and keep its data, use image/update-card.sh.
#
# The script refuses to write when:
#   - the target is a partition, is mounted or is swap, or another device
#     uses it (LVM, encryption, RAID)
#   - the target is smaller than the image
#   - the image has no partition table or no p2, or is shorter than its
#     partitions
#   - the disk id of the image is not 0x7458a050 and --force-id is not set
#
# After the write, the script reads the written bytes back from the target
# and compares their sha256 with the image. If the script stops in the middle
# of a write, run it again.
#
# The script needs card-lib.sh next to it.
# Needs: sh, dd, od, awk, sha256sum, gzip (for .gz), readlink, mktemp. Writing
# to a block device needs root. Progress shows as MiB and percent.
set -eu
PATH=$PATH:/sbin:/usr/sbin
export PATH

DISK_ID=$((0x7458a050))
CARD_PROG=write-card
usage() { awk 'NR > 2 && !/^#/ {exit} NR > 2 {sub(/^# ?/, ""); print}' "$0"; }
. "$(dirname "$(readlink -f "$0")")/card-lib.sh"

YES=0 DRY=0 FORCEID=0 TMPD=${TMPDIR:-/tmp} SHAFILE=
while [ $# -gt 0 ]; do
	case $1 in
	--yes|-y) YES=1 ;;
	--dry-run|-n) DRY=1 ;;
	--force-id) FORCEID=1 ;;
	--tmpdir) [ $# -ge 2 ] || { usage; exit 2; }; TMPD=$2; shift ;;
	--sha256) [ $# -ge 2 ] || { usage; exit 2; }; SHAFILE=$2; shift ;;
	-h|--help) usage; exit 0 ;;
	--) shift; break ;;
	-*) echo "unknown option: $1" >&2; usage; exit 2 ;;
	*) break ;;
	esac
	shift
done
[ $# -eq 2 ] || { usage; exit 2; }
IMG=$1 TARGET=$2
card_traps
check_tools
check_target "$IMG" "$TARGET"

# ---- 1. verify and unpack the image ----------------------------------------
prepare_image "$IMG" "$SHAFILE" "$TMPD"

# ---- 2. refusals -----------------------------------------------------------
SRC_BYTES=$(file_bytes "$SRC")
TGT_BYTES=$(file_bytes "$TARGET")
parse_mbr "$SRC" N
[ "$N_sig" -eq $((0x55 * 256 + 0xAA)) ] || die "the image has no MBR signature (is it a card image?)"
[ "$FORCEID" -eq 1 ] || [ "$N_id" -eq "$DISK_ID" ] || refuse "the disk id of the image is not 0x7458a050 (--force-id accepts it)"
[ "$N_size2" -gt 0 ] && [ "$N_type2" -ne 0 ] || refuse "the image has no p2"
for n in 1 2 3 4; do
	eval "_s=\$N_size$n _st=\$N_start$n"
	[ "$_s" -le 0 ] || [ $(((_st + _s) * 512)) -le "$SRC_BYTES" ] ||
		refuse "the image is shorter than its p$n ($SRC_BYTES bytes)"
done
[ "$SRC_BYTES" -le "$TGT_BYTES" ] || refuse "the target ($((TGT_BYTES / MIB)) MiB) is smaller than the image ($((SRC_BYTES / MIB)) MiB)"
refusals_end

# ---- 3. plan ---------------------------------------------------------------
# What the target holds now, so that a wrong disk is easy to see.
say "the target now: $TARGET ($KIND, $((TGT_BYTES / MIB)) MiB)"
if [ "$KIND" = device ]; then
	MODEL=$(cat "$CARD_SYS/$(basename "$REAL")/device/model" 2>/dev/null || true)
	[ -z "$MODEL" ] || echo "   model: $MODEL"
fi
parse_mbr "$TARGET" T
if [ "$T_sig" -eq $((0x55 * 256 + 0xAA)) ]; then
	for n in 1 2 3 4; do
		eval "_s=\$T_size$n _ty=\$T_type$n"
		[ "$_s" -le 0 ] || printf '   partition %d: type 0x%02x, %d MiB\n' "$n" "$_ty" $((_s / 2048))
	done
	if [ "$T_id" -eq "$DISK_ID" ] && [ "$T_size3" -gt 0 ]; then
		echo "== WARNING: this looks like an xx50 card with data on p3. This write deletes the data. image/update-card.sh keeps it." >&2
	fi
else
	echo "   no partition table"
fi
RANGES="card:0:$SRC_BYTES"
say "plan: write $((SRC_BYTES / MIB)) MiB to $TARGET. ALL DATA on it is lost."
[ "$DRY" -eq 0 ] || { say "dry run: nothing written"; exit 0; }
confirm_write "$YES" "Erase $TARGET and write the image?"

# ---- 4. write and read back -------------------------------------------------
T0=$(date +%s)
say "write"
write_ranges "$SRC" "$TARGET"
verify_ranges "$SRC" "$TARGET"
say "done in $(($(date +%s) - T0)) s. Remove the card."
