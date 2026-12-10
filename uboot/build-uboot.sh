#!/bin/sh
# Build U-Boot for an xx50 panel (i.MX53) from the U-Boot fork, branch
# tsx-xx50 (uboot/UBOOT_REV).
#
#   uboot/build-uboot.sh [--ddr SET] [--src DIR] <work-dir> <out-dir>
#
# One U-Boot binary serves all xx50 panels. It finds the model at run time
# (the product straps) and boots the card layout of the stock U-Boot of the
# TSS-752 (docs/uboot.md).
# --ddr SET      the DDR setup (DCD) in u-boot.imx: common (default, all
#                panels), tsw1050 or tss752 (the DCD of the stock card of
#                one model, for a comparison on that model only)
# --src DIR      build this U-Boot checkout (for example a worktree of the
#                fork). Without it, the script fetches the commit of
#                uboot/UBOOT_REV to <work-dir>/u-boot (uboot/fetch-uboot.sh).
# <work-dir>     gets the build tree (work-dir/build-SET) and the fetched
#                U-Boot tree
# <out-dir>      gets u-boot-SET.imx (write it to card offset 0x400),
#                u-boot-SET.env (the default environment as text, for
#                image/mkcard.sh), u-boot-SET.dcd.cfg (the DDR setup of
#                the build) and u-boot-SET.config
# Env: IMAGE  the docker image with the cross compiler (default
#             tsx-xx50-build, from ci/Dockerfile)
#      JOBS   make -j (default: the number of CPUs)
# The build runs in docker. SOURCE_DATE_EPOCH is the commit time of the
# U-Boot tree, so a build of the same commit gives the same bytes.
set -eu
usage() { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
SET=common SRC=
while [ $# -gt 0 ]; do
	case "$1" in
	--ddr) [ $# -ge 2 ] || usage; SET=$2; shift 2;;
	--ddr=*) SET=${1#--ddr=}; shift;;
	--src) [ $# -ge 2 ] || usage; SRC=$2; shift 2;;
	--src=*) SRC=${1#--src=}; shift;;
	-*) usage;;
	*) break;;
	esac
done
[ $# -eq 2 ] || usage
case "$SET" in
common) DDR=CRESTRON_XX50_DDR_COMMON;;
tsw1050) DDR=CRESTRON_XX50_DDR_TSW1050;;
tss752) DDR=CRESTRON_XX50_DDR_TSS752;;
*) echo "ERROR: unknown DDR setup '$SET' (common, tsw1050 or tss752)" >&2; exit 2;;
esac
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(mkdir -p "$1" && cd "$1" && pwd)
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
IMAGE=${IMAGE:-tsx-xx50-build}
JOBS=${JOBS:-$(nproc)}

if [ -z "$SRC" ]; then
	SRC=$WORK/u-boot
	"$HERE/fetch-uboot.sh" "$SRC"
fi
SRC=$(cd "$SRC" && pwd)
[ -f "$SRC/board/crestron/xx50/xx50.c" ] || { echo "ERROR: $SRC has no board/crestron/xx50 (not the tsx-xx50 branch)" >&2; exit 1; }
HEAD=$(git -C "$SRC" rev-parse HEAD)
PIN=$(sed -n 's/^commit=//p' "$HERE/UBOOT_REV")
EPOCH=$(git -C "$SRC" log -1 --format=%ct)
echo "== U-Boot $(git -C "$SRC" log -1 --format='%h %s')"
[ "$HEAD" = "$PIN" ] || echo "   NOTE: not the commit of uboot/UBOOT_REV ($PIN)"
[ -z "$(git -C "$SRC" status --porcelain --untracked-files=no)" ] || echo "   NOTE: the tree has changes that are not committed"

docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -q -t "$IMAGE" -f "$HERE/../ci/Dockerfile" "$HERE/../ci"
echo "== build with the DDR setup $SET"
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$SRC:/src" -v "$WORK:/w" -v "$OUT:/out" \
	-e SET="$SET" -e DDR="$DDR" -e JOBS="$JOBS" -e SOURCE_DATE_EPOCH="$EPOCH" \
	"$IMAGE" sh -euc '
	git config --global --add safe.directory /src
	B=/w/build-$SET
	M="make -s -C /src O=$B CROSS_COMPILE=arm-linux-gnueabihf-"
	rm -rf $B
	$M crestron_xx50_defconfig
	sed -i "/^CONFIG_CRESTRON_XX50_DDR_/d; /^# CONFIG_CRESTRON_XX50_DDR_/d; /^CONFIG_IMX_CONFIG=/d" $B/.config
	echo "CONFIG_$DDR=y" >> $B/.config
	$M olddefconfig
	grep -q "^CONFIG_$DDR=y" $B/.config || { echo "ERROR: CONFIG_$DDR is not set" >&2; exit 1; }
	grep "^CONFIG_IMX_CONFIG=" $B/.config | sed "s/^/   /"
	$M -j"$JOBS"
	$M u-boot-initial-env
	cfg=$(sed -n "s/^CONFIG_IMX_CONFIG=\"\(.*\)\"/\1/p" $B/.config)
	cp $B/u-boot-dtb.imx /out/u-boot-$SET.imx
	cp $B/u-boot-initial-env /out/u-boot-$SET.env
	cp /src/$cfg /out/u-boot-$SET.dcd.cfg
	cp $B/.config /out/u-boot-$SET.config
	echo "   u-boot-$SET.imx: $(wc -c < /out/u-boot-$SET.imx) bytes, $(strings $B/u-boot.bin | grep -m1 "^U-Boot 20")"
'
ls -l "$OUT/u-boot-$SET.imx" "$OUT/u-boot-$SET.env"
