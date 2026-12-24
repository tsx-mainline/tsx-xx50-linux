#!/bin/sh
# Host test of image/write-card.sh. It makes a small fake card image with the
# layout of image/mkcard.sh and runs the script on image files. A made-up
# sysfs and mount list stand in for a block device (CARD_TEST_DEV, CARD_SYS,
# UPDATE_CARD_MOUNTS). It needs no root and writes no /dev file. It checks:
#  - a write of a .img and of a .img.gz: the target holds the image, the
#    bytes after it stay, the read-back line, MiB and percent
#  - the dry run, the prompt, the plan of the old partitions, the warning
#    for a card with data
#  - the refusals: partition, mounted, swap, in use (holders), target too
#    small, not a card image, disk id, short image, wrong sha256. A refused
#    run does not change the target.
#  - a target that does not hold the data: the read-back fails
# Run it with: sh tests/test-write-card.sh (or busybox sh, or dash).
# Env: TEST_SH  the shell that runs write-card.sh (default: sh)
set -eu
PATH=$PATH:/sbin:/usr/sbin
HERE=$(cd "$(dirname "$0")/.." && pwd)
WC=$HERE/image/write-card.sh
TEST_SH=${TEST_SH:-sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }
for t in sfdisk truncate dd sha256sum gzip od; do
	command -v $t >/dev/null 2>&1 || { echo "SKIP: the tool $t is missing"; exit 0; }
done

MB=1048576
P1=32768 P2=34816 P3=51200 END=53248	# sectors, 26 MiB
# mkimg FILE TAG [ID]
mkimg() {
	rm -f "$1"; truncate -s $((END * 512)) "$1"
	printf 'label: dos\nlabel-id: %s\nunit: sectors\n\nstart=%s, size=2048, type=e\nstart=%s, size=16384, type=83\nstart=%s, size=2048, type=83\n' \
		"${3:-0x7458a050}" $P1 $P2 $P3 | sfdisk -q --wipe never --wipe-partitions never "$1"
	yes "$2" | head -c $((8 * MB)) | dd of="$1" bs=512 seek=$P2 conv=notrunc 2>/dev/null
}
whole() { sha256sum < "$1" | cut -d' ' -f1; }
head_of() { head -c $((END * 512)) "$1" | sha256sum | cut -d' ' -f1; }
fresh() { # [MiB]: a target with other data
	rm -f "$T/tgt"; yes old-card-data | head -c $((${1:-32} * MB)) > "$T/tgt"
	BEFORE=$(whole "$T/tgt")
}
run() {
	RC=0
	$TEST_SH "$WC" "$@" > "$T/out" 2>&1 < /dev/null || RC=$?
}
runin() {
	_in=$1; shift
	RC=0
	printf '%s\n' "$_in" | $TEST_SH "$WC" "$@" > "$T/out" 2>&1 || RC=$?
}
show() { sed 's/^/      | /' "$T/out"; }
has() { grep -q -e "$1" "$T/out"; }
written() { # description
	if [ "$RC" -eq 0 ] && [ "$(head_of "$T/tgt")" = "$(whole "$T/new.img")" ] && has "ok   card  $(whole "$T/new.img")" &&
		has '26 of 26 MiB  100%' && has 'read card (target)'; then ok "$1: written, read back, MiB and percent"
	else bad "$1 (rc=$RC)"; show; fi
}
refused() { # description, text
	if [ "$RC" -eq 1 ] && has "$2" && [ "$(whole "$T/tgt")" = "$BEFORE" ]; then ok "$1: refused, target unchanged"
	else bad "$1 (rc=$RC)"; show; fi
}

mkimg "$T/new.img" new
( cd "$T" && sha256sum new.img > new.img.sha256 )

echo "== usage"
run
[ "$RC" -eq 2 ] && has 'write-card.sh \[options\]' && ok "no arguments: usage, exit 2" || { bad "usage (rc=$RC)"; show; }

echo "== write"
fresh
run --yes "$T/new.img" "$T/tgt"
written ".img"
[ "$(tail -c +$((END * 512 + 1)) "$T/tgt" | sha256sum)" = "$(yes old-card-data | head -c $((32 * MB)) | tail -c +$((END * 512 + 1)) | sha256sum)" ] &&
	ok "the bytes after the image stay" || bad "bytes after the image changed"
gzip -c "$T/new.img" > "$T/gz.img.gz"
( cd "$T" && sha256sum gz.img.gz > gz.img.gz.sha256 )
fresh
run --yes --tmpdir "$T" "$T/gz.img.gz" "$T/tgt"
written ".img.gz"
has 'sha256 ok' && ok ".img.gz: the checksum file is checked" || bad "no checksum line"
[ -z "$(ls "$T" | grep '^write-card\.' || true)" ] && ok "the temporary image is removed" || bad "temporary files stay"

echo "== prompt, dry run, plan"
fresh
run --dry-run "$T/new.img" "$T/tgt"
[ "$RC" -eq 0 ] && has 'dry run' && has 'ALL DATA' && [ "$(whole "$T/tgt")" = "$BEFORE" ] && ok "--dry-run: plan shown, nothing written" || { bad "dry run (rc=$RC)"; show; }
runin no "$T/new.img" "$T/tgt"
refused "answer no" "Nothing was written"
runin "" "$T/new.img" "$T/tgt"
refused "no answer" "Nothing was written"
runin yes "$T/new.img" "$T/tgt"
written "answer yes"
# The target is now an xx50 card with a p3.
run --dry-run "$T/new.img" "$T/tgt"
has 'partition 3: type 0x83, 1 MiB' && has 'deletes the data' && ok "an xx50 card: its partitions and a warning" || { bad "no warning"; show; }

echo "== refusals"
fresh 16
run --yes "$T/new.img" "$T/tgt"
refused "a target smaller than the image" "smaller than the image"
fresh
truncate -s 8M "$T/zero.img"
run --yes "$T/zero.img" "$T/tgt"
refused "a file that is not a card image" "no MBR signature"
mkimg "$T/id.img" new 0x11111111
run --yes "$T/id.img" "$T/tgt"
refused "another disk id" "disk id of the image"
run --yes --force-id "$T/id.img" "$T/tgt"
[ "$RC" -eq 0 ] && [ "$(head_of "$T/tgt")" = "$(whole "$T/id.img")" ] && ok "--force-id: written" || { bad "--force-id (rc=$RC)"; show; }
fresh
head -c $((20 * MB)) "$T/new.img" > "$T/short.img"
run --yes "$T/short.img" "$T/tgt"
refused "an image shorter than its partitions" "shorter than its p"
sed 's/^./0/; s/^\(.\)./\11/' "$T/new.img.sha256" > "$T/wrong.sha256"
run --yes --sha256 "$T/wrong.sha256" "$T/new.img" "$T/tgt"
refused "a wrong sha256" "does not match"
run --yes "$T/new.img" "$T/nothing"
refused "a missing target" "does not exist"

echo "== refusals of a block device (made-up sysfs and mount lists)"
S=$T/sys
dev() { # reset the made-up sysfs
	rm -rf "$S"; mkdir -p "$S/tgt/holders" "$S/tgt/tgt1/holders" "$S/tgt/device"
	echo "Fake Card Reader" > "$S/tgt/device/model"
	: > "$T/mounts"
}
dr() {
	CARD_TEST_DEV=$T/tgt CARD_SYS=$S UPDATE_CARD_MOUNTS=$T/mounts run "$@"
}
real=$(readlink -f "$T")/tgt
fresh; dev
dr --dry-run "$T/new.img" "$T/tgt"
[ "$RC" -eq 0 ] && has '(device,' && has 'model: Fake Card Reader' && ok "a free device: the plan shows the model" || { bad "free device (rc=$RC)"; show; }
dev; : > "$S/tgt/partition"
dr --yes "$T/new.img" "$T/tgt"
refused "a partition" "is a partition"
dev; echo "${real}1 /mnt ext4 rw 0 0" > "$T/mounts"
dr --yes "$T/new.img" "$T/tgt"
refused "a mounted partition" "is mounted or is swap"
dev; echo "$real partition 1000 0 -2" > "$T/mounts"
dr --yes "$T/new.img" "$T/tgt"
refused "swap" "is mounted or is swap"
dev; mkdir "$S/tgt/holders/dm-0"
dr --yes "$T/new.img" "$T/tgt"
refused "a disk that LVM or encryption uses" "is in use"
dev; mkdir "$S/tgt/tgt1/holders/md0"
dr --yes "$T/new.img" "$T/tgt"
refused "a partition that RAID uses" "is in use"

echo "== read-back"
# A dd that loses the writes to the target.
mkdir -p "$T/fake"
REALDD=$(command -v dd)
cat > "$T/fake/dd" <<EOF
#!/bin/sh
for a; do [ "\$a" = "of=$T/tgt" ] && exit 0; done
exec $REALDD "\$@"
EOF
chmod 755 "$T/fake/dd"
fresh
RC=0
PATH="$T/fake:$PATH" $TEST_SH "$WC" --yes "$T/new.img" "$T/tgt" > "$T/out" 2>&1 < /dev/null || RC=$?
[ "$RC" -eq 1 ] && has 'FAIL card' && has 'NOT good' && ! has 'done in' && ok "a target that loses the data: the read-back fails" || { bad "read-back (rc=$RC)"; show; }

echo "== shared code"
for f in write-card update-card; do
	grep -q '/card-lib.sh"' "$HERE/image/$f.sh" && ! grep -q -E '^(is_mounted|parse_mbr|copy_range|hash_range|check_target|verify_ranges)\(\)' "$HERE/image/$f.sh" &&
		ok "$f.sh takes the checks from card-lib.sh" || bad "$f.sh has its own checks"
done

echo
echo "$N checks passed, $F failed"
[ "$F" -eq 0 ]
