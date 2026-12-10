#!/bin/sh
# Host test of image/check-card.py --uboot (a card with mainline U-Boot) on
# small made-up card images. No hardware, no build, no stock card, no
# Crestron file.
#   tests/test-check-card-uboot.sh
# The test makes a card that has everything the checker looks at: an
# u-boot.imx with an IVT and a DCD, the env, the MBR, a kernel and a ramdisk
# in both slots, the rescue slot, the FAT label and two ext4 superblocks. The
# DTB in the kernel comes from dtc. The checks:
#   - the good card passes for tss752 and for tsw1050 (--cfg too)
#   - each bad card fails with the expected line: another U-Boot on the card,
#     a signed U-Boot, a DCD that differs from --cfg, a bad env CRC, another
#     boot command, no retry counters, a kernel of the other model, a
#     damaged kernel CRC, golden and normal kernel slots that differ, a
#     ramdisk that cannot start the rescue, no rescue slot, a wrong FAT
#     label, a partition inside the raw area
# Needs python3 and dtc (the test stops with exit 0 and a note without dtc).
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
command -v dtc >/dev/null 2>&1 || { echo "SKIP  dtc is not installed"; exit 0; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "PASS  $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }

# mkdts MODEL TEXT FILE: a board DTS with the nodes that check-card.py reads.
mkdts() {
	cat > "$3" <<EOF
/dts-v1/;
/ {
	#address-cells = <1>;
	#size-cells = <1>;
	model = "$2";
	compatible = "crestron,$1", "fsl,imx53";
	chosen { stdout-path = "serial0:115200n8"; };
	memory@70000000 { device_type = "memory"; reg = <0x70000000 0x20000000 0xb0000000 0x20000000>; };
	reserved-memory {
		#address-cells = <1>;
		#size-cells = <1>;
		ranges;
		ramoops@72100000 { reg = <0x72100000 0x100000>; };
	};
};
EOF
}
mkdts tss752 "Crestron TSS-752" "$T/tss752.dts"
mkdts tsw1050 "Crestron TSW-1050" "$T/tsw1050.dts"
dtc -q -I dts -O dtb -o "$T/tss752.dtb" "$T/tss752.dts"
dtc -q -I dts -O dtb -o "$T/tsw1050.dtb" "$T/tsw1050.dts"

# mkcard.py: python module that makes the card; the cases change one thing.
cat > "$T/mk.py" <<'EOF'
import gzip, os, struct, sys, zlib

def newc(names):
    out = b""
    for i, n in enumerate(names):
        nb = n.encode() + b"\0"
        out += b"070701" + b"".join(b"%08X" % v for v in (i + 1, 0o100644, 0, 0, 1, 0, 0, 0, 0, 0, 0, len(nb), 0))
        out += nb + bytes(-(110 + len(nb)) % 4)
    nb = b"TRAILER!!!\0"
    out += b"070701" + b"".join(b"%08X" % v for v in (0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, len(nb), 0))
    return out + nb + bytes(-(110 + len(nb)) % 4)

def uimage(data, typ, name):
    hdr = bytearray(struct.pack(">IIIIIIIBBBB32s", 0x27051956, 0, 0, len(data), 0x71000000, 0x71000000,
                                zlib.crc32(data), 5, 2, typ, 0, name.encode()))
    struct.pack_into(">I", hdr, 4, zlib.crc32(bytes(hdr)))
    return bytes(hdr) + data

def imx(csf=0, value=0xc3110000):
    b = bytearray(0x2000)
    start, self_ = 0x777ff000, 0x777ff000 + 0x400
    body = b"".join(struct.pack(">II", a, v) for a, v in [(0x53fa8714, 0), (0x63fd9000, value)])
    cmd = struct.pack(">BHB", 0xCC, 4 + len(body), 0x04) + body
    dcd = struct.pack(">BHB", 0xD2, 4 + len(cmd), 0x40) + cmd
    b[0x400:0x420] = struct.pack("<8I", 0x402000d1, 0x77800000, 0, self_ + 0x2c, self_ + 0x20, self_, csf, 0)
    b[0x420:0x428] = struct.pack("<II", start, 0x2000)
    b[0x42c:0x42c + len(dcd)] = dcd
    return bytes(b[0x400:])

def env(text):
    data = text.ljust(0x1fffc, b"\0")
    return struct.pack("<I", zlib.crc32(data)) + data

def card(path, dtb, uboot_card, env_text=b"bootcmd=run tsx_boot\0boot_retry=0\0golden_boot_retry=0\0golden=0\0\0",
         env_crc_bad=False, golden_dtb=None, rd_name="tsx-xx50 initrd (rescue 1)", rescue=True,
         label=b"TSXLOG", p1=32768, kernel_crc_bad=False, splash="800x480"):
    img = bytearray((32768 + 3 * 2048) * 512)
    img[0x400:0x400 + len(uboot_card)] = uboot_card
    e = bytearray(env(env_text))
    if env_crc_bad:
        e[0] ^= 1
    img[0xC0000:0xC0000 + len(e)] = e
    img[440:444] = struct.pack("<I", 0x7458A050)
    parts = [(0x0e, p1), (0x83, 34816), (0x83, 36864)]
    for i, (t, s) in enumerate(parts):
        img[446 + 16 * i + 4] = t
        img[446 + 16 * i + 8:446 + 16 * i + 16] = struct.pack("<II", s, 2048)
    img[510:512] = b"\x55\xaa"
    def kernel(d):
        z = bytearray(4096)
        z[0x24:0x30] = struct.pack("<III", 0x016F2818, 0, len(z))
        return uimage(bytes(z) + open(d, "rb").read(), 2, "tsx-xx50 test")
    k = kernel(dtb)
    if kernel_crc_bad:
        k = k[:-1] + bytes([k[-1] ^ 1])
    kg = kernel(golden_dtb or dtb)
    img[0x800000:0x800000 + len(k)] = k
    img[0xC00000:0xC00000 + len(kg)] = kg
    rd = uimage(gzip.compress(newc(["init", "dev/console", "usr/local/bin/tsx-splash",
        f"usr/share/tsx/splash/splash-{splash}.ppm", "usr/share/tsx/splash/font-16.psf"])), 3, rd_name)
    for off in (0x100000, 0x200000):
        img[off:off + len(rd)] = rd
    if rescue:
        arch = gzip.compress(newc(["sbin/init", "etc/init.d/rcS", "etc/inittab", "usr/sbin/tsx-rescue-status",
            "usr/sbin/tsx-rescue-login", "usr/sbin/tsx-boot-mainline", "usr/sbin/dropbear",
            "usr/local/sbin/tsx-boot-ok", "usr/local/sbin/tsx-kernel-slots"]))
        hdr = b"TSX-RESCUE 1\nsize %d\nversion test\n" % len(arch)
        img[0x300000:0x300000 + 512 + len(arch)] = hdr.ljust(512, b"\0") + arch
    b1 = 32768 * 512
    img[b1 + 0x36:b1 + 0x3B] = b"FAT16"
    img[b1 + 0x2B:b1 + 0x36] = label.ljust(11)
    for start, lab in ((34816, b"tsxroot"), (36864, b"tsxdata")):
        sb = start * 512 + 1024
        img[sb + 56:sb + 58] = struct.pack("<H", 0xEF53)
        img[sb + 120:sb + 120 + len(lab)] = lab
    open(path, "wb").write(img)

def cfg(path, value=0xc3110000):
    open(path, "w").write("DATA 4 0x53fa8714 0x00000000\nDATA 4 0x63fd9000 0x%08x\n" % value)
EOF

# new CASE: make the card of the case with the python of the arguments.
new() {
	python3 - "$T" "$@" <<'EOF'
import sys
sys.path.insert(0, sys.argv[1])
import mk
t = sys.argv[1]
name, *rest = sys.argv[2:]
kw = {}
ub = mk.imx()
dtb = t + "/tss752.dtb"
if name == "good-1050":
    dtb = t + "/tsw1050.dtb"; kw["splash"] = "1280x800"
elif name == "wrong-model":
    dtb = t + "/tsw1050.dtb"
elif name == "signed":
    ub = mk.imx(csf=0x777f8000)
elif name == "crc":
    kw["env_crc_bad"] = True
elif name == "bootcmd":
    kw["env_text"] = b"bootcmd=bootm\0boot_retry=0\0golden_boot_retry=0\0golden=0\0\0"
elif name == "counters":
    kw["env_text"] = b"bootcmd=run tsx_boot\0\0"
elif name == "golden":
    kw["golden_dtb"] = t + "/tsw1050.dtb"
elif name == "rdname":
    kw["rd_name"] = "tsx-xx50 initrd"
elif name == "norescue":
    kw["rescue"] = False
elif name == "label":
    kw["label"] = b"OTHER"
elif name == "overlap":
    kw["p1"] = 8192
elif name == "kcrc":
    kw["kernel_crc_bad"] = True
mk.card(t + "/" + name + ".img", dtb, ub, **kw)
open(t + "/u-boot.imx", "wb").write(mk.imx())
open(t + "/other.imx", "wb").write(mk.imx(value=0xc3190000))
mk.cfg(t + "/good.cfg")
mk.cfg(t + "/other.cfg", 0xc3190000)
EOF
}

chk() { python3 "$HERE/image/check-card.py" "$@"; }

# good CARD MODEL...: the checker ends with 0
new good; new good-1050
if chk --uboot "$T/u-boot.imx" --cfg "$T/good.cfg" "$T/good.img" > "$T/out" 2>&1; then ok "a good tss752 card passes"; else bad "a good tss752 card: $(grep FAIL "$T/out")"; fi
if chk --model tsw1050 --uboot "$T/u-boot.imx" --cfg "$T/good.cfg" "$T/good-1050.img" > "$T/out" 2>&1; then ok "a good tsw1050 card passes"; else bad "a good tsw1050 card: $(grep FAIL "$T/out")"; fi
grep -q "ALL CHECKS PASS" "$T/out" && ok "the result line says ALL CHECKS PASS" || bad "no result line"

# refuse NAME PATTERN [CHECK-ARGS before the card]: the checker ends with 1
# and prints a FAIL line that has PATTERN.
refuse() {
	_n=$1 _p=$2; shift 2
	new "$_n"
	if chk "$@" "$T/$_n.img" > "$T/out" 2>&1; then bad "$_n: no failure"
	elif grep "^FAIL" "$T/out" | grep -q -- "$_p"; then ok "$_n: fails ($_p)"
	else bad "$_n: no FAIL line with '$_p': $(grep FAIL "$T/out" | head -n 3)"; fi
}
U="--uboot $T/u-boot.imx --cfg $T/good.cfg"
refuse wrong-model "model 'Crestron TSS-752'" $U
refuse signed "no signature" $U
refuse crc "env CRC" $U
refuse bootcmd "bootcmd=run tsx_boot" $U
refuse counters "retry counters" $U
refuse golden "normal and golden kernel slots are identical" $U
refuse rdname "can start the rescue system" $U
refuse norescue "rescue slot header" $U
refuse label "FAT label TSXLOG" $U
refuse overlap "no overlap" $U
refuse kcrc "data CRC" $U
# the card has another U-Boot than the file, and a DCD that differs from --cfg
new good
if chk --uboot "$T/other.imx" --cfg "$T/good.cfg" "$T/good.img" > "$T/out" 2>&1; then bad "another u-boot.imx: no failure"
elif grep "^FAIL" "$T/out" | grep -q "holds u-boot.imx"; then ok "another u-boot.imx: fails (the card holds u-boot.imx at 0x400)"
else bad "another u-boot.imx: $(grep FAIL "$T/out" | head -n 3)"; fi
if chk --uboot "$T/u-boot.imx" --cfg "$T/other.cfg" "$T/good.img" > "$T/out" 2>&1; then bad "a DCD that differs from --cfg: no failure"
elif grep "^FAIL" "$T/out" | grep -q "same order"; then ok "a DCD that differs from --cfg: fails"
else bad "DCD cfg: $(grep FAIL "$T/out" | head -n 3)"; fi
# the arguments: --uboot and a stock dump together
if chk --uboot "$T/u-boot.imx" "$T/good.img" "$T/good.img" >/dev/null 2>&1; then bad "--uboot with a stock dump: no refusal"; else ok "--uboot with a stock dump: refused"; fi

echo "== $pass passed, $fail failed"
[ "$fail" = 0 ]
