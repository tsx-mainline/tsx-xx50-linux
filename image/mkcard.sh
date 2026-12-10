#!/bin/sh
# Assemble the xx50 SD card image.
#
#   image/mkcard.sh [--tz ZONE] [--model MODEL] <stock-card-dump> <kernel-out-dir> <work-dir> <out-dir>
#   image/mkcard.sh [--tz ZONE] [--model MODEL] --uboot <u-boot.imx> <kernel-out-dir> <work-dir> <out-dir>
#
# --tz ZONE          the time zone of the panel, for example America/Denver.
#                    "none" writes no zone (the panel runs on UTC until the
#                    first save of the setup page). Without --tz, the script
#                    uses TSX_TZ, else it asks at a terminal, with the time
#                    zone of this computer as the default. Without a terminal,
#                    it takes that default (image/tz-select.sh). The zone goes
#                    into the data partition as /data/tsx/timezone. The panel
#                    uses it until the setup page saves a TZ_NAME.
# --model MODEL      tss752 (default) or tsw1050: the model of the kernel
#                    (its appended DTB) and of the root file system
# <stock-card-dump>  an image of the stock SD card of a TSS-752 (or at least
#                    its first MiB). The script copies the stock U-Boot and
#                    its env from it, byte for byte. No Crestron file is part
#                    of this repository.
# --uboot FILE       mainline U-Boot (uboot/build-uboot.sh) instead of a stock
#                    dump: u-boot-SET.imx. The script writes the default
#                    environment of the same build (u-boot-SET.env next to
#                    it) to 0x0C0000. U-Boot adds the MAC and the panel
#                    identity at the first start (docs/uboot.md).
#                    u-boot-SET.dcd.cfg next to it lets the checker compare
#                    the DDR setup.
# <kernel-out-dir>   output of kernel/build-kernel.sh: uImage-MODEL (the file
#                    uImage of the card parts of a release is the
#                    uImage-tss752)
# <work-dir>         holds uInitrd (image/mkinitrd.sh), tsx-xx50-rescue.img
#                    (image/mkrescue.sh), rootfs.ext4 and data.ext4
#                    (rootfs/mkrootfs.sh)
# Output: <out-dir>/$NAME.img.gz and $NAME.img.gz.sha256 (and the raw .img)
#
# Card layout (bytes, sectors of 512 bytes):
#   0x000000  MBR, disk id 0x7458a050 (the kernel finds root by PARTUUID)
#   0x000400  U-Boot with IVT and DCD        (the stock dump or --uboot)
#   0x0C0000  U-Boot env, 128 KiB, one copy  (the stock dump or --uboot)
#   0x100000  uInitrd, normal slot  (U-Boot reads sector 0x0800, 0x300 sectors)
#   0x200000  uInitrd, golden slot  (U-Boot reads sector 0x1000, 0x300 sectors)
#   0x300000  the rescue slot, 5 MiB  (the ramdisk unpacks the rescue system)
#   0x800000  uImage, normal slot   (U-Boot reads sector 0x4000, 0x2000 sectors)
#   0xC00000  uImage, golden slot   (U-Boot reads sector 0x6000, 0x2000 sectors)
#   16 MiB    p1 FAT16 "TSXLOG", 64 MiB (logs, readable on any PC)
#   80 MiB    p2 ext4 "tsxroot" (Alpine armv7, the packages)
#   after p2  p3 ext4 "tsxdata" (/data: the settings, the layout, the logs)
# Both U-Boots (stock and mainline) switch between the normal and the golden
# slots from the same retry counters. Both slots hold the same files, so both paths boot this
# kernel. After a boot of the golden slots, the ramdisk starts the rescue
# system of the rescue slot (docs/recovery.md).
set -eu
usage() { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
TZ_ARG=${TSX_TZ:-} MODEL=tss752 UBOOT=
while [ $# -gt 0 ]; do
	case "$1" in
	--tz) [ $# -ge 2 ] || usage; TZ_ARG=$2; shift 2;;
	--tz=*) TZ_ARG=${1#--tz=}; shift;;
	--model) [ $# -ge 2 ] || usage; MODEL=$2; shift 2;;
	--model=*) MODEL=${1#--model=}; shift;;
	--uboot) [ $# -ge 2 ] || usage; UBOOT=$2; shift 2;;
	--uboot=*) UBOOT=${1#--uboot=}; shift;;
	-*) usage;;
	*) break;;
	esac
done
case "$MODEL" in tss752|tsw1050) ;; *) echo "ERROR: unknown model '$MODEL' (tss752 or tsw1050)" >&2; exit 2;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
abs() { echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; }
if [ -n "$UBOOT" ]; then
	[ $# -eq 3 ] || usage
	UBOOT=$(abs "$UBOOT")
	UENV=${UBOOT%.imx}.env
	STOCK=
	[ -s "$UBOOT" ] && [ -s "$UENV" ] || { echo "ERROR: $UBOOT or $UENV is missing" >&2; exit 1; }
	[ "$MODEL" = tss752 ] || [ -n "${NAME:-}" ] || NAME=tsx-xx50-$MODEL
else
	[ $# -eq 4 ] || usage
	[ "$MODEL" = tss752 ] || { echo "ERROR: a card with the stock U-Boot is for the TSS-752 only. Use --uboot." >&2; exit 2; }
	STOCK=$(abs "$1")
	shift
fi
KOUT=$(cd "$1" && pwd)
WORK=$(cd "$2" && pwd)
OUT=$(mkdir -p "$3" && cd "$3" && pwd)
NAME=${NAME:-tsx-xx50-tss752}
LOG_MB=64
IMAGE=${IMAGE:-tsx-xx50-build}
KIMG=uImage-$MODEL
[ -s "$KOUT/$KIMG" ] || { [ "$MODEL" = tss752 ] && [ -s "$KOUT/uImage" ] && KIMG=uImage; }
for f in "$KOUT/$KIMG" "$WORK/uInitrd" "$WORK/tsx-xx50-rescue.img" "$WORK/rootfs.ext4" "$WORK/data.ext4"; do
	[ -s "$f" ] || { echo "ERROR: $f is missing" >&2; exit 1; }
done
# The time zone first: a wrong name stops the script before the long steps.
if [ -n "$TZ_ARG" ]; then ZONE=$("$HERE/tz-select.sh" "$TZ_ARG"); else ZONE=$("$HERE/tz-select.sh"); fi
ROOT_BYTES=$(stat -c %s "$WORK/rootfs.ext4")
P1_START=32768
P1_SECTORS=$((LOG_MB * 2048))
P2_START=$((P1_START + P1_SECTORS))
P2_SECTORS=$((ROOT_BYTES / 512))
P3_START=$((P2_START + P2_SECTORS))
P3_SECTORS=$(($(stat -c %s "$WORK/data.ext4") / 512))
TOTAL_SECTORS=$((P3_START + P3_SECTORS))
echo "== time zone of the panel: $ZONE"
echo "== card image: $((TOTAL_SECTORS / 2048)) MiB (TSXLOG $LOG_MB MiB, root $((P2_SECTORS / 2048)) MiB, data $((P3_SECTORS / 2048)) MiB)"

# The U-Boot and env range [0x400, 0xE0000) in the work dir: from the stock
# dump, or mainline U-Boot and its default environment (mkenvimage in the
# container).
if [ -n "$STOCK" ]; then
	dd if="$STOCK" of="$WORK/stock-uboot-env.bin" bs=1024 skip=1 count=$(((0xE0000 - 0x400) / 1024)) status=none
	[ "$(stat -c %s "$WORK/stock-uboot-env.bin")" -eq $((0xE0000 - 0x400)) ] || { echo "ERROR: the stock dump is too short" >&2; exit 1; }
else
	[ "$(od -An -tx1 -N4 "$UBOOT" | tr -d ' ')" = d1002040 ] || { echo "ERROR: $UBOOT has no i.MX IVT" >&2; exit 1; }
	[ "$(stat -c %s "$UBOOT")" -le $((0xC0000 - 0x400)) ] || { echo "ERROR: $UBOOT is larger than 0xbfc00 bytes" >&2; exit 1; }
	grep -q '^bootcmd=run tsx_boot$' "$UENV" && grep -q '^boot_retry=' "$UENV" ||
		{ echo "ERROR: $UENV is not the environment of the xx50 U-Boot" >&2; exit 1; }
	cp "$UBOOT" "$WORK/uboot.imx"
	cp "$UENV" "$WORK/uboot-env.txt"
fi
cp "$HERE/TSXLOG-README.txt" "$WORK/TSXLOG-README.txt"

docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -q -t "$IMAGE" -f "$HERE/../ci/Dockerfile" "$HERE/../ci"
docker run --rm -v "$WORK:/w" -v "$KOUT:/k:ro" -v "$OUT:/out" -v "$HERE:/img:ro" -e NAME="$NAME" -e KIMG="$KIMG" -e TZ_ZONE="$ZONE" \
	-e P1_START=$P1_START -e P1_SECTORS=$P1_SECTORS -e P2_START=$P2_START -e P2_SECTORS=$P2_SECTORS \
	-e P3_START=$P3_START -e P3_SECTORS=$P3_SECTORS \
	-e TOTAL_SECTORS=$TOTAL_SECTORS -e OWNER="$(id -u):$(id -g)" "$IMAGE" sh -euc '
	I=/out/$NAME.img
	rm -f $I $I.gz
	truncate -s $((TOTAL_SECTORS * 512)) $I
	printf "label: dos\nlabel-id: 0x7458a050\nunit: sectors\n\nstart=%s, size=%s, type=e\nstart=%s, size=%s, type=83\nstart=%s, size=%s, type=83\n" \
		$P1_START $P1_SECTORS $P2_START $P2_SECTORS $P3_START $P3_SECTORS | sfdisk -q --wipe never --wipe-partitions never $I
	if [ -s /w/stock-uboot-env.bin ]; then
		dd if=/w/stock-uboot-env.bin of=$I bs=1024 seek=1 conv=notrunc status=none
	else
		mkenvimage -s 131072 -o /w/uboot-env.bin /w/uboot-env.txt
		dd if=/w/uboot.imx of=$I bs=1024 seek=1 conv=notrunc status=none
		dd if=/w/uboot-env.bin of=$I bs=4096 seek=$((0xC0000 / 4096)) conv=notrunc status=none
	fi
	for off in 1048576 2097152; do dd if=/w/uInitrd of=$I bs=4096 seek=$((off / 4096)) conv=notrunc status=none; done
	for off in 8388608 12582912; do dd if=/k/$KIMG of=$I bs=4096 seek=$((off / 4096)) conv=notrunc status=none; done
	[ "$(wc -c < /w/tsx-xx50-rescue.img)" -le 5242880 ] || { echo "ERROR: the rescue system is larger than 5 MiB" >&2; exit 1; }
	dd if=/w/tsx-xx50-rescue.img of=$I bs=4096 seek=$((0x300000 / 4096)) conv=notrunc status=none
	rm -f /tmp/log.vfat
	mkfs.vfat -n TSXLOG -i 7458a051 -C /tmp/log.vfat $((P1_SECTORS / 2)) >/dev/null
	sed "s/\$/\r/" /w/TSXLOG-README.txt > /tmp/README.TXT
	mcopy -i /tmp/log.vfat /tmp/README.TXT ::README.TXT
	dd if=/tmp/log.vfat of=$I bs=512 seek=$P1_START conv=notrunc status=none
	dd if=/w/rootfs.ext4 of=$I bs=1M seek=$((P2_START / 2048)) conv=notrunc status=none
	dd if=/w/data.ext4 of=$I bs=1M seek=$((P3_START / 2048)) conv=notrunc status=none
	if [ "$TZ_ZONE" != none ]; then sh /img/data-tz.sh "$I?offset=$((P3_START * 512))" "$TZ_ZONE"; fi
	(cd /out && sha256sum $NAME.img > $NAME.img.sha256)
	gzip -9 -k $I
	(cd /out && sha256sum $NAME.img.gz > $NAME.img.gz.sha256)
	chown $OWNER $I $I.gz /out/$NAME.img.sha256 /out/$NAME.img.gz.sha256
'
rm -f "$WORK/stock-uboot-env.bin" "$WORK/uboot.imx" "$WORK/uboot-env.txt" "$WORK/uboot-env.bin" "$WORK/TSXLOG-README.txt"
ls -l "$OUT/$NAME.img" "$OUT/$NAME.img.gz"
cat "$OUT/$NAME.img.gz.sha256"
