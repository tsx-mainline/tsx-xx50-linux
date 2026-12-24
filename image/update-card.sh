#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Write a new xx50 card image onto an existing card and keep the data.
#
#   image/update-card.sh [options] <new-image> <target>
#
# <new-image>  the card image from image/mkcard.sh: NAME.img or NAME.img.gz.
#              If NAME.img.sha256 or NAME.img.gz.sha256 is next to it, the
#              script checks the file against it. A .gz image needs free
#              space in the temporary directory for the unpacked image.
# <target>     the card: a block device (/dev/sdX, /dev/mmcblkN) or a card
#              image file (for tests). Do not give a partition.
#
# Options:
#   --yes, -y     do not ask for "yes"
#   --dry-run, -n do all checks, show the plan, write nothing
#   --no-data     accept a target that has no p3 (no data partition)
#   --force-id    accept a disk id other than 0x7458a050
#   --tmpdir DIR  where the script unpacks a .gz image (default: $TMPDIR, /tmp)
#   --sha256 FILE the checksum file of <new-image> (default: <new-image>.sha256)
#   --all-slots   also write the golden slots (for a card with no good kernel
#                 in its golden slots)
#
# The script writes these ranges from the new image to the same offsets of
# the target, and nothing else:
#   0x100000  uInitrd, normal slot, 1 MiB
#   0x800000  uImage, normal slot, 4 MiB
#   0x300000  the rescue slot, 5 MiB (the rescue system; only when the new
#             image has one)
#   p2        tsxroot, the root file system (start and size of the new image)
#   0x200000  uInitrd, golden slot, 1 MiB   (only with --all-slots)
#   0xC00000  uImage, golden slot, 4 MiB    (only with --all-slots)
# The script keeps these ranges of the target as they are: the MBR, the stock
# U-Boot and its env (0x400 to 0xE0000), the golden slots, p1 (TSXLOG) and p3
# (tsxdata, /data). So the settings, the layout, the keys and the logs on p3
# stay. The golden slots keep the last good kernel: U-Boot boots them after
# two failed boots of the normal slots. After good boots of the new kernel,
# "tsx-kernel-slots promote" on the panel copies it to the golden slots.
#
# The script refuses to write when:
#   - the new image has no valid p2, or is shorter than its p2
#   - the p2 of the new image starts at another sector than the p2 of the
#     target, or is larger than the p2 of the target
#   - p3 of the target starts before the end of the new p2
#   - the target has no p3 and --no-data is not set
#   - a partition of the target is mounted or is swap
#   - the disk id of the new image or of the target is not 0x7458a050
#     and --force-id is not set
#   - the target has a partition below 16 MiB (the slots would overwrite it)
#
# After the write, the script reads each written range back from the target
# and compares its sha256 with the same range of the new image. A card is
# bootable again only after the script ends without error. If it stops in the
# middle of a write, run it again with the same arguments.
#
# If p2 of the target is larger than the new p2, the new file system is
# smaller than the partition. After the read-back check, the script runs
# e2fsck -f -y and resize2fs on p2, to fill the partition. Only p2 changes,
# p3 does not move. This step needs e2fsck and resize2fs, and the script
# checks for them before it writes. For a card, the tools work on the p2
# device (/dev/sdX2 or /dev/mmcblkNp2). For an image file, the script copies
# p2 to a file in the temporary directory, grows the file system there, and
# writes the copy back with a second read-back check. This needs no root and
# free space of the size of p2 in the temporary directory. (resize2fs on a
# file with an offset would cut the file, so the script does not use it.)
#
# The script needs card-lib.sh next to it.
# Needs: sh, dd, od, awk, sha256sum, gzip (for .gz), readlink, mktemp. Writing
# to a block device needs root. Progress shows as MiB and percent.
set -eu
PATH=$PATH:/sbin:/usr/sbin
export PATH

DISK_ID=$((0x7458a050))
RAW_END=$((32768))	# sectors: no partition may start below 16 MiB

CARD_PROG=update-card
usage() { awk 'NR > 2 && !/^#/ {exit} NR > 2 {sub(/^# ?/, ""); print}' "$0"; }
# The checks, the copy and the read-back are in card-lib.sh, next to this
# script. write-card.sh uses the same code.
. "$(dirname "$(readlink -f "$0")")/card-lib.sh"

# ---- the main program ---------------------------------------------------------
YES=0 DRY=0 NODATA=0 FORCEID=0 ALLSLOTS=0 TMPD=${TMPDIR:-/tmp} SHAFILE=
while [ $# -gt 0 ]; do
	case $1 in
	--yes|-y) YES=1 ;;
	--dry-run|-n) DRY=1 ;;
	--no-data) NODATA=1 ;;
	--force-id) FORCEID=1 ;;
	--all-slots) ALLSLOTS=1 ;;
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

# ---- 1. verify and unpack the new image -----------------------------------
prepare_image "$IMG" "$SHAFILE" "$TMPD"

# ---- 2. read both partition tables ---------------------------------------
say "read the partition tables"
parse_mbr "$SRC" N
parse_mbr "$TARGET" T
[ "$N_sig" -eq $((0x55 * 256 + 0xAA)) ] || die "the new image has no MBR signature (is it a card image?)"
[ "$T_sig" -eq $((0x55 * 256 + 0xAA)) ] || die "the target has no MBR signature (no partition table)"
SRC_BYTES=$(file_bytes "$SRC")
TGT_BYTES=$(file_bytes "$TARGET")
printf '   %-8s %12s %12s %12s\n' "" "p2 start" "p2 sectors" "p3 start"
printf '   %-8s %12s %12s %12s\n' new "$N_start2" "$N_size2" "$N_start3"
printf '   %-8s %12s %12s %12s\n' target "$T_start2" "$T_size2" "$T_start3"
printf '   disk id: new 0x%08x, target 0x%08x\n' "$N_id" "$T_id"

# ---- 3. refusals ------------------------------------------------------------
if [ "$FORCEID" -eq 0 ]; then
	[ "$N_id" -eq "$DISK_ID" ] || refuse "the disk id of the new image is not 0x7458a050 (--force-id accepts it)"
	[ "$T_id" -eq "$DISK_ID" ] || refuse "the disk id of the target is not 0x7458a050. It may not be an xx50 card (--force-id accepts it)"
fi
[ "$N_size2" -gt 0 ] && [ "$N_type2" -ne 0 ] || refuse "the new image has no p2"
[ "$T_size2" -gt 0 ] && [ "$T_type2" -ne 0 ] || refuse "the target has no p2"
if [ "$N_size2" -gt 0 ] && [ "$T_size2" -gt 0 ]; then
	[ "$N_start2" -eq "$T_start2" ] || refuse "p2 starts at sector $N_start2 in the new image and at sector $T_start2 on the target"
	[ "$N_size2" -le "$T_size2" ] || refuse "the new p2 ($N_size2 sectors) is larger than the p2 of the target ($T_size2 sectors)"
	[ $(((N_start2 + N_size2) * 512)) -le "$SRC_BYTES" ] || refuse "the new image is shorter than its p2 ($SRC_BYTES bytes)"
	[ $(((T_start2 + T_size2) * 512)) -le "$TGT_BYTES" ] || refuse "the target is smaller than its partition table says ($TGT_BYTES bytes)"
fi
if [ "$T_size3" -gt 0 ] && [ "$T_type3" -ne 0 ]; then
	[ "$N_size2" -le 0 ] || [ "$T_start3" -ge $((N_start2 + N_size2)) ] ||
		refuse "p3 of the target (sector $T_start3) starts before the end of the new p2 (sector $((N_start2 + N_size2)))"
	HAVE_P3=1
else
	HAVE_P3=0
	[ "$NODATA" -eq 1 ] || refuse "the target has no p3 (no data partition). Use --no-data to write it anyway."
fi
for n in 1 2 3 4; do
	eval "_s=\$T_size$n _st=\$T_start$n"
	if [ "$_s" -gt 0 ] && [ "$_st" -lt "$RAW_END" ]; then
		refuse "partition $n of the target starts at sector $_st, below the kernel slots (sector $RAW_END)"
	fi
done
refusals_end

# ---- 4. plan ----------------------------------------------------------------
P2_OFF=$((N_start2 * 512)) P2_LEN=$((N_size2 * 512)) P2_LEN2=$((T_size2 * 512))
RESIZE=0
[ "$N_size2" -eq "$T_size2" ] || RESIZE=1
if [ "$RESIZE" -eq 1 ]; then
	for t in e2fsck resize2fs; do
		command -v $t >/dev/null 2>&1 || die "the p2 of the target is larger than the new p2, and the tool $t is missing"
	done
	if [ "$KIND" = device ]; then
		case $(basename "$REAL") in
		*[0-9]) P2DEV=${REAL}p2 ;;
		*) P2DEV=${REAL}2 ;;
		esac
	else
		# resize2fs would truncate an image file at the new file system size
		# and ignore the offset of p2. So the script grows a copy of p2 and
		# writes the copy back.
		[ -d "$TMPD" ] && [ -w "$TMPD" ] || die "the temporary directory $TMPD is not writable"
		[ -n "$TMPW" ] || TMPW=$(mktemp -d "$TMPD/update-card.XXXXXX")
		AVAIL=$(df -Pk "$TMPW" | awk 'NR == 2 {print $4}')
		[ -z "$AVAIL" ] || [ $((AVAIL / 1024)) -ge $((T_size2 / 2048 + 8)) ] ||
			die "not enough free space in $TMPD for the p2 copy: need $((T_size2 / 2048)) MiB, have $((AVAIL / 1024)) MiB (use --tmpdir)"
	fi
fi
RANGES="initrd-normal:$((0x100000)):$MIB
uImage-normal:$((0x800000)):$((4 * MIB))
p2-tsxroot:$P2_OFF:$P2_LEN"
# The rescue slot: only from an image that has a rescue system.
if [ "$(dd if="$SRC" bs=512 skip=$((0x300000 / 512)) count=1 2>/dev/null | head -c 12)" = "TSX-RESCUE 1" ]; then
	RANGES="rescue:$((0x300000)):$((5 * MIB))
$RANGES"
else
	echo "== WARNING: the new image has no rescue system: the rescue slot of the target stays as it is" >&2
fi
[ "$ALLSLOTS" -eq 0 ] || RANGES="$RANGES
initrd-golden:$((0x200000)):$MIB
uImage-golden:$((0xC00000)):$((4 * MIB))"
say "plan: write to $TARGET ($KIND, $((TGT_BYTES / MIB)) MiB)"
printf '   %-15s %12s %10s\n' range offset size
echo "$RANGES" | while IFS=: read -r nm off len; do
	printf '   %-15s 0x%08x %7d MiB\n' "$nm" "$off" $((len / MIB))
done
if [ "$ALLSLOTS" -eq 1 ]; then
	echo "   kept as they are: the MBR, the stock U-Boot and env (0x400 to 0xE0000), p1"
else
	echo "   kept as they are: the MBR, the stock U-Boot and env (0x400 to 0xE0000), the golden slots, p1"
fi
if [ "$HAVE_P3" -eq 1 ]; then
	echo "   kept as it is: p3, the data partition (sector $T_start3, $((T_size3 / 2048)) MiB)"
else
	echo "   the target has no p3 (--no-data)"
fi
if [ "$RESIZE" -eq 1 ]; then
	echo "   after the write: e2fsck and resize2fs of p2, from $((N_size2 / 2048)) MiB to $((T_size2 / 2048)) MiB"
fi
[ "$DRY" -eq 0 ] || { say "dry run: nothing written"; exit 0; }
confirm_write "$YES" "Write this to $TARGET?"

# ---- 5. write ---------------------------------------------------------------
T0=$(date +%s)
say "write"
write_ranges "$SRC" "$TARGET"

# ---- 6. read back and compare --------------------------------------------
verify_ranges "$SRC" "$TARGET"

# ---- 7. grow p2 -------------------------------------------------------------
if [ "$RESIZE" -eq 1 ]; then
	say "grow the file system of p2 to $((T_size2 / 2048)) MiB"
	if [ "$KIND" = device ]; then
		blockdev --flushbufs "$P2DEV" 2>/dev/null || true
		[ -b "$P2DEV" ] || die "$P2DEV does not exist. Run e2fsck -f -y and resize2fs on the p2 of the card."
		FS=$P2DEV
	else
		FS=$TMPW/p2.img
		copy_range "copy p2 to a file" "$TARGET" "$FS" "$P2_OFF" 0 "$P2_LEN2"
	fi
	RC=0
	e2fsck -f -y "$FS" || RC=$?
	[ "$RC" -le 1 ] || die "e2fsck failed (exit $RC). The new files are written and the p2 file system keeps its old size."
	resize2fs -p "$FS" ||
		die "resize2fs failed. The new files are written and the p2 file system keeps its old size."
	e2fsck -f -n "$FS" >/dev/null || die "e2fsck found errors after the resize"
	if [ "$KIND" = file ]; then
		copy_range "write the grown p2" "$FS" "$TARGET" 0 "$P2_OFF" "$P2_LEN2"
		[ "$(hash_range "read grown p2 (copy)" "$FS" 0 "$P2_LEN2")" = "$(hash_range "read grown p2 (target)" "$TARGET" "$P2_OFF" "$P2_LEN2")" ] ||
			die "the read-back check of the grown p2 failed. Write the card again."
		rm -f "$FS"
	fi
	sync
fi

say "done in $(($(date +%s) - T0)) s: kernel slots and p2 updated$([ "$HAVE_P3" -eq 1 ] && echo ", p3 kept")"
