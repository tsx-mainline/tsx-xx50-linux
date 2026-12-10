#!/bin/sh
# Build the xx50 kernel for the mainline U-Boot (stock card protocol).
#
#   [BOARDS="tss752 tsw1050"] kernel/build-kernel.sh <kernel-tree> <out-dir>
#
# <kernel-tree> is a checkout of the tsx-xx50-lts branch. One kernel build
# (one zImage, one module tree) serves both boards. The build runs in docker
# (image tsx-xx50-build from ci/Dockerfile, built on first use).
# Output in <out-dir>:
#   zImage                    the kernel, with no DTB
#   imx53-crestron-<board>.dtb   the DTB of each board
#   zImage-dtb-<board>        the zImage with the DTB of the board appended
#   uImage-<board>            legacy U-Boot image of zImage-dtb-<board>, load
#                             and entry 0x71000000
#   modules/                  the module tree (lib/modules/<release>)
#   kernel.release, kernel.config, kernel.commit
# <board> is tss752 or tsw1050 (BOARDS lists the boards, default both). The
# uImage of one board does not start on the other board: tsx-kernel-slots
# refuses to write it there.
# The U-Boot reads 0x2000 sectors (4 MiB) from the kernel slot. The script
# stops with an error if a uImage is larger.
#
# Memory at boot: U-Boot reads the uImage to 0x70800000 and the ramdisk to
# 0x70D00000, and leaves the ramdisk there. It copies the zImage to the load
# address 0x71000000. The zImage unpacks the kernel to 0x70008000. The
# kernel (up to _end, with bss) must end below the ramdisk, and the zImage
# must start above the kernel, so the zImage does not move itself over the
# ramdisk. The script stops with an error if the kernel reaches 0x70D00000.
set -eu
[ $# -eq 2 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
KSRC=$(cd "$1" && pwd)
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
B=$OUT/kbuild
BOARDS=${BOARDS:-tss752 tsw1050}
IMAGE=${IMAGE:-tsx-xx50-build}
J=${J:-$(nproc)}
SLOT_MAX=$((0x2000 * 512))
LOADADDR=0x71000000
RAMDISK=$((0x70D00000))
PHYS=$((0x70000000))

docker image inspect "$IMAGE" >/dev/null 2>&1 || {
	echo "== build the docker image $IMAGE (one time)"
	docker build -q -t "$IMAGE" -f "$REPO/ci/Dockerfile" "$REPO/ci"
}
run() {
	docker run --rm -u "$(id -u):$(id -g)" -v "$KSRC:$KSRC" -v "$OUT:$OUT" -w "$KSRC" "$IMAGE" sh -ec "$1"
}
MK="make -s O=$B ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=tsx-build LOCALVERSION= -j$J"

echo "== configure: imx_v6_v7_defconfig + tsx-xx50.config"
mkdir -p "$B"
run "$MK imx_v6_v7_defconfig tsx-xx50.config 2>&1 | tee $OUT/config.log"
if grep -q 'not in final' "$OUT/config.log"; then
	echo "== config warnings (requested value not in the final .config):"
	grep -A1 'not in final' "$OUT/config.log" | grep -E 'Value requested|Actual value' || true
fi

DTBS=
for b in $BOARDS; do
	case $b in
	tss752|tsw1050) DTBS="$DTBS nxp/imx/imx53-crestron-$b.dtb";;
	*) echo "ERROR: BOARDS holds tss752 or tsw1050, not $b" >&2; exit 1;;
	esac
done
echo "== build zImage, the DTBs of $BOARDS and the modules (-j$J)"
run "$MK zImage$DTBS modules"
rm -rf "$OUT/modules"
run "$MK modules_install INSTALL_MOD_PATH=$OUT/modules INSTALL_MOD_STRIP=1 >/dev/null"

printf "== check the kernel end against the ramdisk at 0x%x\n" "$RAMDISK"
END=$(awk '$3 == "_end" {print $1}' "$B/System.map")
TEXT=$(awk '$3 == "_text" {print $1}' "$B/System.map")
[ -n "$END" ] && [ -n "$TEXT" ] || { echo "ERROR: no _end or _text in System.map" >&2; exit 1; }
KEND=$((0x$END - (0x$TEXT & ~0xfffff) + PHYS))
printf 'kernel end 0x%x, ramdisk 0x%x, %d KiB free\n' "$KEND" "$RAMDISK" $(((RAMDISK - KEND) / 1024))
if [ "$KEND" -ge "$RAMDISK" ]; then
	echo "ERROR: the kernel reaches the ramdisk of the stock U-Boot" >&2
	exit 1
fi

echo "== pack the uImages"
REL=$(cat "$B/include/config/kernel.release")
echo "$REL" > "$OUT/kernel.release"
cp "$B/.config" "$OUT/kernel.config"
git -C "$KSRC" log -1 --format="%H %s" > "$OUT/kernel.commit" 2>/dev/null || echo unknown > "$OUT/kernel.commit"
cp "$B/arch/arm/boot/zImage" "$OUT/zImage"
for b in $BOARDS; do
	cp "$B/arch/arm/boot/dts/nxp/imx/imx53-crestron-$b.dtb" "$OUT/imx53-crestron-$b.dtb"
	cat "$OUT/zImage" "$OUT/imx53-crestron-$b.dtb" > "$OUT/zImage-dtb-$b"
	run "mkimage -A arm -O linux -T kernel -C none -a $LOADADDR -e $LOADADDR -n 'tsx-xx50 $REL' -d $OUT/zImage-dtb-$b $OUT/uImage-$b >/dev/null"
	SZ=$(stat -c %s "$OUT/uImage-$b")
	echo "uImage-$b: $SZ bytes, slot limit $SLOT_MAX bytes ($((SZ * 100 / SLOT_MAX)) percent)"
	if [ "$SZ" -gt "$SLOT_MAX" ]; then
		echo "ERROR: uImage-$b is larger than the 4 MiB kernel slot of the U-Boot" >&2
		exit 1
	fi
done
echo "== done: $OUT/uImage-<board> for $BOARDS ($REL)"
