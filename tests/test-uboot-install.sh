#!/bin/sh
# Host test of tsx-uboot-install (rootfs/overlay/usr/local/sbin) on card
# image files. No hardware.
#   tests/test-uboot-install.sh
# Checks:
#   - --dry-run writes nothing
#   - a write puts the file at 0x400, keeps the env and the rest of the card,
#     and saves the old range 0x400..0xC0000
#   - --restore writes the saved range back (the card is the same as before)
#   - refusals: no IVT, a signature (CSF), a file that reaches the env, a bad
#     env CRC (and --yes writes anyway), another disk id, a partition below
#     16 MiB
# Needs python3 (to make the test card) and cmp.
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
INST=$HERE/rootfs/overlay/usr/local/sbin/tsx-uboot-install
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "PASS  $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }

# mk <card> <disk-id> <p1-start>: a 16 MiB card with an MBR, an old U-Boot
# and a valid env. mkimx <file> <size> <csf>: a test u-boot.imx.
mk() {
	python3 - "$@" <<'EOF'
import struct, sys, zlib
path, did, p1 = sys.argv[1], int(sys.argv[2], 0), int(sys.argv[3], 0)
b = bytearray(16 << 20)
b[440:444] = struct.pack("<I", did)
b[446 + 4] = 0x0E
b[446 + 8:446 + 16] = struct.pack("<II", p1, 1000)
b[510:512] = b"\x55\xaa"
b[0x400:0x404] = bytes.fromhex("d1002040")
b[0x500:0x50a] = b"OLD UBOOT!"
b[0xbfff0:0xc0000] = b"END OF OLD AREA!"
data = b"bootcmd=saveenv;run bootcmd_SD\0ethaddr=02:00:00:00:00:01\0\0".ljust(0x1FFFC, b"\0")
b[0xC0000:0xE0000] = struct.pack("<I", zlib.crc32(data)) + data
b[0x800000:0x800004] = b"KERN"
open(path, "wb").write(b)
EOF
}
mkimx() {
	python3 - "$@" <<'EOF'
import struct, sys
path, size, csf = sys.argv[1], int(sys.argv[2], 0), int(sys.argv[3], 0)
b = bytearray(size)
b[0:4] = bytes.fromhex("d1002040")
b[24:28] = struct.pack("<I", csf)
b[100:110] = b"NEW UBOOT!"
open(path, "wb").write(b)
EOF
}
run() { TSX_CARD_DEV="$T/card.bin" TSX_SAVE_DIR="$T/save" busybox sh "$INST" "$@" > "$T/out" 2>&1; }
range() { dd if="$1" bs=1 skip=$(($2)) count=$(($3)) 2>/dev/null | sha256sum | cut -d' ' -f1; }

mk "$T/card.bin" 0x7458a050 32768
cp "$T/card.bin" "$T/orig.bin"
mkimx "$T/u.imx" 0x5b000 0

run --dry-run "$T/u.imx" && cmp -s "$T/card.bin" "$T/orig.bin" && ok "--dry-run writes nothing" || bad "--dry-run writes nothing"

if run "$T/u.imx"; then ok "the write ends without error"; else bad "the write ends without error"; cat "$T/out"; fi
[ "$(range "$T/card.bin" 0x400 0x5b000)" = "$(range "$T/u.imx" 0 0x5b000)" ] && ok "the new U-Boot is at 0x400" || bad "the new U-Boot is at 0x400"
[ "$(range "$T/card.bin" 0x5b400 0xFC000)" = "$(range "$T/orig.bin" 0x5b400 0xFC000)" ] &&
	[ "$(range "$T/card.bin" 0xE0000 0xF20000)" = "$(range "$T/orig.bin" 0xE0000 0xF20000)" ] &&
	[ "$(range "$T/card.bin" 0 0x400)" = "$(range "$T/orig.bin" 0 0x400)" ] &&
	ok "the MBR, the env and the rest of the card stay" || bad "the MBR, the env and the rest of the card stay"
saved=$(ls "$T"/save/tsx-uboot-saved-*.bin 2>/dev/null | head -n 1)
[ -n "$saved" ] && [ "$(range "$saved" 0 0xBFC00)" = "$(range "$T/orig.bin" 0x400 0xBFC00)" ] &&
	ok "the old range is saved" || bad "the old range is saved"
grep -q "tsx-uboot-install --restore $saved" "$T/out" && ok "the output names the restore command" || bad "the output names the restore command"

run --restore "$saved" && cmp -s "$T/card.bin" "$T/orig.bin" && ok "--restore gives the old card back" || bad "--restore gives the old card back"

# refused <name> <args...>: the script exits 1 and the card does not change
refused() {
	_n=$1; shift
	cp "$T/card.bin" "$T/before.bin"
	if run "$@"; then bad "$_n (no refusal)"; elif [ $? -ne 1 ]; then bad "$_n (exit code)"; elif cmp -s "$T/card.bin" "$T/before.bin"; then ok "$_n"; else bad "$_n (card changed)"; fi
}
printf 'not an imx file' > "$T/plain.bin"
refused "refuses a file with no IVT" "$T/plain.bin"
mkimx "$T/signed.imx" 0x5b000 0x777ff000
refused "refuses a signed image" "$T/signed.imx"
mkimx "$T/big.imx" 0xBFC01 0
refused "refuses a file that reaches the env" "$T/big.imx"
refused "refuses a restore file of a wrong size" --restore "$T/u.imx"

printf 'xx' | dd of="$T/card.bin" bs=1 seek=$((0xC0010)) conv=notrunc 2>/dev/null
refused "refuses a bad env CRC" "$T/u.imx"
run --yes "$T/u.imx" && [ "$(range "$T/card.bin" 0x400 0x5b000)" = "$(range "$T/u.imx" 0 0x5b000)" ] &&
	ok "--yes writes with a bad env CRC" || bad "--yes writes with a bad env CRC"

mk "$T/card.bin" 0x12345678 32768
refused "refuses another disk id" "$T/u.imx"
mk "$T/card.bin" 0x7458a050 2048
refused "refuses a partition below 16 MiB" "$T/u.imx"

busybox sh -n "$INST" && ok "busybox sh -n" || bad "busybox sh -n"

echo "== $pass passed, $fail failed"
[ "$fail" = 0 ]
