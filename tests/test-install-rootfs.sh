#!/bin/sh
# Host test of tsx-install-rootfs (rescue system): the sha256 check of the
# source, the read-back of p2 and the progress lines. p2 and p3 are files
# (TSX_FILE_CARD). No panel, no root, no block device. It needs busybox,
# mke2fs, e2fsck, resize2fs and zstd. It checks:
#  - each format (ext4, gz, zst, card parts), from a file and from stdin:
#    p2 gets the file system, p2 is read back, the lines show MiB and percent
#  - a URL, with a fake wget
#  - no sha256, a wrong sha256, a damaged archive, a file system larger than
#    p2: nothing is written
#  - a stream with a wrong sha256: p2 is named as not usable
#  - a card that does not hold what was written: the read-back fails
#  - the verified write core holds no board name
# Run it with: sh tests/test-install-rootfs.sh (busybox sh on the build host).
set -eu
PATH=$PATH:/sbin:/usr/sbin
HERE=$(cd "$(dirname "$0")/.." && pwd)
IR=$HERE/image/rescue/overlay/usr/sbin/tsx-install-rootfs
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }

for t in mke2fs e2fsck resize2fs zstd sha256sum; do
	command -v $t >/dev/null 2>&1 || { echo "SKIP: the tool $t is missing"; exit 0; }
done

# ---- the sources -----------------------------------------------------------
mkdir -p "$T/root" "$T/parts/work" "$T/fake" "$T/run"
head -c 3000000 /dev/urandom > "$T/root/marker"
truncate -s 8M "$T/rootfs.ext4"
mke2fs -q -t ext4 -F -L tsxroot -d "$T/root" "$T/rootfs.ext4" >/dev/null 2>&1
gzip -c "$T/rootfs.ext4" > "$T/rootfs.ext4.gz"
zstd -q -c "$T/rootfs.ext4" > "$T/rootfs.ext4.zst"
cp "$T/rootfs.ext4" "$T/parts/work/rootfs.ext4"
echo "a part after the root file system" > "$T/parts/work/zz"
(cd "$T/parts" && tar -cf - ./work/rootfs.ext4 ./work/zz) | zstd -q -c > "$T/card-parts.tar.zst"
sha() { sha256sum < "$1" | cut -c1-64; }
ZERO=0000000000000000000000000000000000000000000000000000000000000000

# A fake wget that serves a file, and a fake sync that damages p2 when
# FAKE_DAMAGE is set (the card does not hold what was written).
cat > "$T/fake/wget" <<'EOF'
#!/bin/sh
exec cat "$FAKE_URL_FILE"
EOF
cat > "$T/fake/sync" <<'EOF'
#!/bin/sh
[ -z "${FAKE_DAMAGE:-}" ] || printf 'DAMAGE' | dd of="$FAKE_DAMAGE" bs=1 seek=2000000 conv=notrunc 2>/dev/null
exit 0
EOF
chmod 755 "$T/fake"/*
export FAKE_URL_FILE="$T/rootfs.ext4"

fresh() { # [size]: an empty card, p2 and p3
	rm -f "$T/card2" "$T/card3"
	truncate -s "${1:-16M}" "$T/card2"; : > "$T/card3"
	BEFORE=$(sha "$T/card2")
}
ir() { # args of tsx-install-rootfs. Sets RC, the output is in $T/out
	RC=0
	TSX_FILE_CARD=1 TSX_CARD_DEV=$T/card TSX_RUN=$T/run TSX_HB_S=1 TSX_TOOL_PATH="$T/fake:$PATH" \
		busybox sh "$IR" "$@" > "$T/out" 2>&1 || RC=$?
}
show() { sed 's/^/      | /' "$T/out"; }
has() { grep -q -e "$1" "$T/out"; }
marker() { debugfs -R "dump /marker $T/marker.out" "$T/card2" >/dev/null 2>&1 && cmp -s "$T/marker.out" "$T/root/marker"; }
good() { # description
	if [ "$RC" -eq 0 ] && marker && has "card2 verified: sha256 $(sha "$T/rootfs.ext4")" &&
		has 'written: 8/8 MiB (100%)' && has 'reading back 8388608 bytes' && has 'read back: 8/8 MiB (100%)'; then
		ok "$1: written, read back, MiB and percent"
	else
		bad "$1 (rc=$RC)"; show
	fi
}
untouched() { # description, text
	if [ "$RC" -ne 0 ] && has "$2" && has "Nothing was written" && [ "$(sha "$T/card2")" = "$BEFORE" ]; then
		ok "$1: refused, p2 unchanged"
	else
		bad "$1 (rc=$RC)"; show
	fi
}
unusable() { # description, text
	if [ "$RC" -ne 0 ] && has "$2" && has "NOT usable" && ! has "done in"; then ok "$1: fails, p2 named as not usable"
	else bad "$1 (rc=$RC)"; show; fi
}

echo "== syntax"
busybox sh -n "$IR" && ok "busybox sh -n" || bad "busybox sh -n"
if command -v debugfs >/dev/null 2>&1; then :; else echo "SKIP: debugfs is missing"; exit 0; fi

echo "== file sources"
for s in rootfs.ext4 rootfs.ext4.gz rootfs.ext4.zst card-parts.tar.zst; do
	fresh
	ir --yes --sha256 "$(sha "$T/$s")" "$T/$s"
	good "file $s"
	has 'source checked: .*(100%)' && ok "file $s: the source is checked with percent" || bad "file $s: no source check line"
	[ "$(grep -n 'source checked' "$T/out" | cut -d: -f1)" -lt "$(grep -n 'writing the image' "$T/out" | cut -d: -f1)" ] &&
		ok "file $s: checked before the write" || bad "file $s: order"
done
fresh
sha "$T/rootfs.ext4" > "$T/rootfs.ext4.sha256"
ir --yes "$T/rootfs.ext4"
good "SOURCE.sha256 next to the file"
rm -f "$T/rootfs.ext4.sha256"

echo "== streams"
for s in rootfs.ext4:ext4 rootfs.ext4.gz:gz rootfs.ext4.zst:zst card-parts.tar.zst:parts; do
	fresh
	ir --yes --sha256 "$(sha "$T/${s%:*}")" - "${s#*:}" < "$T/${s%:*}"
	good "stdin ${s#*:}"
done
fresh
ir --yes --sha256 "$(sha "$T/rootfs.ext4")" http://example.invalid/rootfs.ext4
good "a URL"
[ -z "$(ls "$T/run")" ] && ok "no temporary files stay" || bad "temporary files stay: $(ls "$T/run")"

echo "== refused before the write"
fresh
ir --yes "$T/rootfs.ext4"
untouched "a file with no sha256" "no sha256"
ir --yes - < "$T/rootfs.ext4"
untouched "stdin with no sha256" "no sha256"
ir --yes --sha256 abc "$T/rootfs.ext4"
untouched "a sha256 that is too short" "is not a sha256"
ir --yes --sha256 $ZERO "$T/rootfs.ext4"
untouched "a file with a wrong sha256" "expected $ZERO"
head -c 100000 "$T/rootfs.ext4.gz" > "$T/short.gz"
ir --yes --sha256 "$(sha "$T/short.gz")" "$T/short.gz"
untouched "a damaged archive" "cannot unpack"
head -c 100000 "$T/card-parts.tar.zst" > "$T/short.tar.zst"
ir --yes --sha256 "$(sha "$T/short.tar.zst")" "$T/short.tar.zst"
untouched "damaged card parts" "cannot unpack"
fresh 4M
ir --yes --sha256 "$(sha "$T/rootfs.ext4.gz")" "$T/rootfs.ext4.gz"
untouched "a file system larger than p2" "is larger than"
fresh
ir --sha256 "$(sha "$T/rootfs.ext4")" "$T/rootfs.ext4" < /dev/null
if [ "$RC" -ne 0 ] && has "use --yes" && [ "$(sha "$T/card2")" = "$BEFORE" ]; then ok "no --yes and no terminal: refused"; else bad "no --yes (rc=$RC)"; show; fi

echo "== failures after the write"
fresh
ir --yes --sha256 $ZERO - < "$T/rootfs.ext4"
unusable "stdin with a wrong sha256" "sha256 of the source stream"
fresh
ir --yes --sha256 "$(sha "$T/short.gz")" - gz < "$T/short.gz"
unusable "a damaged stream" "did not read or unpack"
fresh
export FAKE_DAMAGE="$T/card2"
ir --yes --sha256 "$(sha "$T/rootfs.ext4")" "$T/rootfs.ext4"
unusable "a card that does not hold the data (file)" "sha256 of what is in"
fresh
ir --yes --sha256 "$(sha "$T/rootfs.ext4")" - < "$T/rootfs.ext4"
unusable "a card that does not hold the data (stdin)" "sha256 of what is in"
unset FAKE_DAMAGE

echo "== the core"
core=$(sed -n '/^# ==== verified write: begin/,/^# ==== verified write: end/p' "$IR")
if [ -n "$core" ] && ! echo "$core" | grep -q -i -E 'xx50|tsx-|mmcblk|tsxroot|tsxdata|p2|p3'; then ok "the verified write core has no board name"; else bad "the core names the board"; fi

echo "== $N passed, $F failed"
[ "$F" = 0 ]
