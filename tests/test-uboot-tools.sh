#!/bin/sh
# Host test of the U-Boot tools: uboot/dcd2imximage.py and the U-Boot checks
# of image/check-card.py. No hardware, no build, no stock card: the test
# makes a small card with an IVT, a DCD of three writes and an env.
#   tests/test-uboot-tools.sh
# Checks:
#   - dcd2imximage.py writes one DATA line per DCD write, with names
#   - --compare accepts its own output and refuses a changed value
#   - dcd2imximage.py refuses a signed image and a DCD with a check command
#   - an old layout (DCD right after start and length) is not a plugin
#   - check-card.py reads the DATA lines of an imximage.cfg in order, reads
#     the same writes from the DCD of the card, and reads the env variables
#   - uboot/UBOOT_REV names the fork, the branch and a full commit hash
# Needs python3.
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "PASS  $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }
D2I="python3 $HERE/uboot/dcd2imximage.py"

# mkcard <file> <csf> <dcd-offset-from-ivt> <command-tag>
mkcard() {
	python3 - "$@" <<'EOF'
import struct, sys
path, csf, dcd_rel, tag = sys.argv[1], int(sys.argv[2], 0), int(sys.argv[3], 0), int(sys.argv[4], 0)
b = bytearray(0x1000)
start = 0x777ff000
self_ = start + 0x400
writes = [(0x53fa8714, 0), (0x63fd9000, 0xc3110000), (0x63fd901c, 0x003f8030)]
body = b"".join(struct.pack(">II", a, v) for a, v in writes)
cmd = struct.pack(">BHB", tag, 4 + len(body), 0x04) + body
dcd = struct.pack(">BHB", 0xD2, 4 + len(cmd), 0x40) + cmd
b[0x400:0x420] = struct.pack("<8I", 0x402000d1, 0x77800000, 0, self_ + dcd_rel, self_ + 0x20, self_, csf, 0)
b[0x420:0x428] = struct.pack("<II", start, 0x1000)
b[0x400 + dcd_rel:0x400 + dcd_rel + len(dcd)] = dcd
open(path, "wb").write(b)
EOF
}

mkcard "$T/card.bin" 0 0x2c 0xcc
if $D2I --model TEST "$T/card.bin" > "$T/x.cfg"; then ok "dcd2imximage.py reads the test card"; else bad "dcd2imximage.py reads the test card"; fi
[ "$(grep -c '^DATA 4 ' "$T/x.cfg")" = 3 ] && ok "three DATA lines" || bad "three DATA lines"
grep -q '^DATA 4 0x63fd9000 0xc3110000.*ESDCTL_ESDCTL' "$T/x.cfg" && ok "register name ESDCTL_ESDCTL" || bad "register name ESDCTL_ESDCTL"
grep -q 'MRW MR63 = 0x00, CS0' "$T/x.cfg" && ok "ESDSCR command text" || bad "ESDSCR command text"
grep -q '^IMAGE_VERSION 2$' "$T/x.cfg" && grep -q '^BOOT_FROM sd$' "$T/x.cfg" && ok "imximage header" || bad "imximage header"
$D2I --compare "$T/x.cfg" "$T/card.bin" >/dev/null && ok "--compare accepts its own output" || bad "--compare accepts its own output"
sed 's/0xc3110000/0xc3190000/' "$T/x.cfg" > "$T/y.cfg"
if $D2I --compare "$T/y.cfg" "$T/card.bin" >/dev/null; then bad "--compare refuses a changed value"; else ok "--compare refuses a changed value"; fi

mkcard "$T/signed.bin" 0x777f8000 0x2c 0xcc
if $D2I "$T/signed.bin" >/dev/null 2>&1; then bad "a signed image is refused"; else ok "a signed image is refused"; fi
mkcard "$T/check.bin" 0 0x2c 0xcf
if $D2I "$T/check.bin" >/dev/null 2>&1; then bad "a check command is refused"; else ok "a check command is refused"; fi
mkcard "$T/old.bin" 0 0x28 0xcc
if $D2I "$T/old.bin" >/dev/null 2>&1; then ok "a DCD right after start and length is read"; else bad "a DCD right after start and length is read"; fi

# chk <name>: run the python of stdin with the check-card.py module as chk
chk() {
	if python3 - "$HERE" "$T" > "$T/chk.out" 2>&1; then ok "$1"; else bad "$1"; cat "$T/chk.out"; fi
}
W3='[(0x53fa8714, 0), (0x63fd9000, 0xc3110000), (0x63fd901c, 0x003f8030)]'
LOAD='import importlib.util, struct, sys, zlib
here, t = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("chk", here + "/image/check-card.py")
chk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(chk)'
chk "check-card.py reads the DATA lines in order" <<EOF
$LOAD
sys.exit(0 if chk.cfg_writes(t + "/x.cfg") == $W3 else 1)
EOF
chk "check-card.py reads the DCD writes of the card" <<EOF
$LOAD
csf, w, bad = chk.dcd_writes(open(t + "/card.bin", "rb"))
sys.exit(0 if csf == 0 and w == $W3 and not bad else 1)
EOF
chk "check-card.py sees the CSF of a signed image and a check command" <<EOF
$LOAD
csf, _w, _b = chk.dcd_writes(open(t + "/signed.bin", "rb"))
_c, _w, bad = chk.dcd_writes(open(t + "/check.bin", "rb"))
sys.exit(0 if csf and bad else 1)
EOF
chk "check-card.py reads the env variables" <<EOF
$LOAD
data = b"bootcmd=run tsx_boot\\0boot_retry=0\\0golden=0\\0\\0".ljust(0x1fffc, b"\\0")
env = struct.pack("<I", zlib.crc32(data)) + data
v = chk.env_vars(env)
sys.exit(0 if v == {"bootcmd": "run tsx_boot", "boot_retry": "0", "golden": "0"} else 1)
EOF

R=$HERE/uboot/UBOOT_REV
if grep -q '^url=https://' "$R" && grep -q '^branch=tsx-xx50$' "$R" && grep -Eq '^commit=[0-9a-f]{40}$' "$R"; then
	ok "UBOOT_REV: url, branch tsx-xx50, full commit hash"
else
	bad "UBOOT_REV: url, branch tsx-xx50, full commit hash"
fi

echo "== $pass passed, $fail failed"
[ "$fail" = 0 ]
