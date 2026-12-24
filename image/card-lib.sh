# SPDX-License-Identifier: GPL-2.0-or-later
# card-lib.sh: the checks, the copy and the read-back of update-card.sh and
# write-card.sh. It is not a program: the scripts source it.
# Test hooks: UPDATE_CARD_MOUNTS (mount and swap lists), CARD_SYS
# (/sys/class/block), CARD_TEST_DEV (a file that counts as a block device).
MIB=1048576
CHUNK=$((16 * MIB))
CARD_SYS=${CARD_SYS:-/sys/class/block}

die() { echo "ERROR: $*" >&2; exit 1; }
say() { echo "== $*"; }

# ---- the partition table (read from the MBR bytes, no sfdisk needed) ------
# parse_mbr FILE PREFIX sets PREFIX_sig PREFIX_id and, for n = 1 to 4,
# PREFIX_type<n> PREFIX_start<n> PREFIX_size<n> (sectors).
parse_mbr() {
	_f=$1 _p=$2
	set -- $(dd if="$_f" bs=512 count=1 2>/dev/null | od -An -v -tu1)
	[ $# -eq 512 ] || die "cannot read the first sector of $_f"
	eval "${_p}_sig=$((${511} * 256 + ${512}))"
	shift 440
	eval "${_p}_id=$(($1 + $2 * 256 + $3 * 65536 + $4 * 16777216))"
	shift 6
	for _n in 1 2 3 4; do
		eval "${_p}_type$_n=$5"
		eval "${_p}_start$_n=$((${9} + ${10} * 256 + ${11} * 65536 + ${12} * 16777216))"
		eval "${_p}_size$_n=$((${13} + ${14} * 256 + ${15} * 65536 + ${16} * 16777216))"
		shift 16
	done
}

# ---- mounted? ---------------------------------------------------------------
# is_mounted DEVICE: succeed if DEVICE or one of its partitions is a source in
# the mount lists. A disk name that ends in a digit has partitions with "p".
is_mounted() {
	awk -v dev="$1" '
		BEGIN { pat = (dev ~ /[0-9]$/) ? "^" dev "p[0-9]+$" : "^" dev "[0-9]+$" }
		$1 == dev || $1 ~ pat { f = 1 }
		END { exit !f }' ${UPDATE_CARD_MOUNTS:-/proc/mounts /proc/swaps} 2>/dev/null
}

# is_held DEVICE: succeed if another device uses DEVICE or one of its
# partitions (LVM, an encrypted volume, RAID). The mount lists do not show
# that.
is_held() {
	_hn=$(basename "$1")
	for _h in "$CARD_SYS/$_hn"/holders/* "$CARD_SYS/$_hn"/"$_hn"*/holders/*; do
		[ ! -e "$_h" ] || return 0
	done
	return 1
}
is_blk() { [ -b "$1" ] || { [ -n "${CARD_TEST_DEV:-}" ] && [ "$1" = "$CARD_TEST_DEV" ]; }; }

# ---- copy and hash with live progress -------------------------------------
progress() { # label done total
	_d=$(($2 / MIB)) _t=$(($3 / MIB))
	[ "$3" -gt 0 ] || return 0
	_pc=$(($2 * 100 / $3))
	if [ -t 2 ]; then
		printf '\r   %-26s %5d of %d MiB  %3d%%' "$1" "$_d" "$_t" "$_pc" >&2
		[ "$2" -lt "$3" ] || printf '\n' >&2
	elif [ "$_pc" -ge "${_next:-0}" ] || [ "$2" -ge "$3" ]; then
		printf '   %-26s %5d of %d MiB  %3d%%\n' "$1" "$_d" "$_t" "$_pc" >&2
		_next=$((_pc / 10 * 10 + 10))
	fi
}

# piece SRC DST SOFF DOFF LEN: copy LEN bytes from byte offset SOFF of SRC to
# byte offset DOFF of DST. DST "-" is stdout. Block sizes: 1 MiB while it
# fits, then 512, then single bytes.
piece() {
	_s=$1 _o=$2 _sp=$3 _dp=$4 _n=$5
	for _b in $MIB 512 1; do
		_k=$((_n / _b * _b))
		[ "$_k" -gt 0 ] && [ $((_sp % _b)) -eq 0 ] && [ $((_dp % _b)) -eq 0 ] || continue
		if [ "$_o" = "-" ]; then
			dd if="$_s" bs=$_b skip=$((_sp / _b)) count=$((_k / _b)) status=none || return 1
		else
			dd if="$_s" of="$_o" bs=$_b skip=$((_sp / _b)) seek=$((_dp / _b)) \
				count=$((_k / _b)) conv=$CONV status=none || return 1
		fi
		_sp=$((_sp + _k)) _dp=$((_dp + _k)) _n=$((_n - _k))
	done
}

# copy_range LABEL SRC DST SOFF DOFF LEN: copy in chunks, show progress.
copy_range() {
	_lbl=$1 _src=$2 _dst=$3 _soff=$4 _doff=$5 _len=$6
	_next=0 _done=0
	progress "$_lbl" 0 "$_len"
	while [ "$_done" -lt "$_len" ]; do
		_c=$((_len - _done))
		[ "$_c" -le "$CHUNK" ] || _c=$CHUNK
		piece "$_src" "$_dst" $((_soff + _done)) $((_doff + _done)) "$_c" || return 1
		_done=$((_done + _c))
		progress "$_lbl" "$_done" "$_len"
	done
}

# hash_range LABEL FILE OFF LEN: print the sha256 of the byte range.
hash_range() {
	copy_range "$1" "$2" - "$3" "$3" "$4" | sha256sum | cut -d' ' -f1
}

file_bytes() { # file or block device
	if [ -b "$1" ]; then
		blockdev --getsize64 "$1" 2>/dev/null && return 0
		_nm=$(basename "$(readlink -f "$1")")
		echo $(( $(cat "/sys/class/block/$_nm/size") * 512 ))
	else
		wc -c < "$1" | tr -d ' '
	fi
}

# ---- the steps of a write --------------------------------------------------
TMPW=
GZPID=
cleanup() {
	[ -z "$GZPID" ] || kill "$GZPID" 2>/dev/null || true
	[ -z "$TMPW" ] || rm -rf "$TMPW"
}
card_traps() {
	trap cleanup EXIT
	trap 'echo "interrupted" >&2; exit 130' INT TERM
}
check_tools() {
	for t in dd od awk sha256sum cut readlink mktemp wc; do
		command -v $t >/dev/null 2>&1 || die "the tool $t is missing"
	done
}

# check_target IMG TARGET: the refusals of the target. Sets KIND, REAL, CONV.
check_target() {
	[ -f "$1" ] || die "$1 is not a file"
	[ -e "$2" ] || die "$2 does not exist"
	if is_blk "$2"; then
		KIND=device
		REAL=$(readlink -f "$2")
		CONV=fsync
		[ ! -e "$CARD_SYS/$(basename "$REAL")/partition" ] || die "$2 is a partition. Give the whole disk."
		is_mounted "$REAL" && die "$2 or one of its partitions is mounted or is swap. Unmount it first."
		is_held "$REAL" && die "$2 or one of its partitions is in use (LVM, encryption or RAID). Is it the correct disk?"
		[ -w "$2" ] || die "no write access to $2 (run as root)"
	elif [ -f "$2" ]; then
		KIND=file
		REAL=$(readlink -f "$2")
		CONV=notrunc,fsync
		[ -w "$2" ] || die "no write access to $2"
	else
		die "$2 is not a block device or a file"
	fi
	[ "$(readlink -f "$1")" != "$REAL" ] || die "the new image and the target are the same file"
}

# prepare_image IMG SHAFILE TMPDIR: check IMG against SHAFILE (default
# IMG.sha256) and unpack a .gz image into TMPDIR. Sets SRC (the raw image).
prepare_image() {
	_img=$1 _shafile=${2:-$1.sha256} _tmpd=$3
	if [ -r "$_shafile" ]; then
		say "check $(basename "$_img") against $(basename "$_shafile")"
		read -r WANT _ < "$_shafile" || WANT=
		GOT=$(hash_range "sha256 of the image" "$_img" 0 "$(file_bytes "$_img")")
		[ "$GOT" = "$WANT" ] || die "the sha256 of $_img does not match $_shafile (got $GOT)"
		echo "   sha256 ok"
	else
		echo "== WARNING: no checksum file ($_shafile). The new image is not verified." >&2
	fi
	SRC=$_img
	case $_img in
	*.gz)
		command -v gzip >/dev/null 2>&1 || die "the tool gzip is missing"
		[ -d "$_tmpd" ] && [ -w "$_tmpd" ] || die "the temporary directory $_tmpd is not writable"
		TMPW=$(mktemp -d "$_tmpd/${CARD_PROG:-card}.XXXXXX")
		SRC=$TMPW/new.img
		# The last 4 bytes of a gzip file hold the size of the data (modulo 4 GiB).
		set -- $(tail -c 4 "$_img" | od -An -v -tu1)
		ISIZE=$(($1 + $2 * 256 + $3 * 65536 + $4 * 16777216))
		if command -v df >/dev/null 2>&1; then
			AVAIL=$(df -Pk "$TMPW" | awk 'NR == 2 {print $4}')
			if [ -n "$AVAIL" ] && [ "$ISIZE" -gt 0 ] && [ $((AVAIL / 1024)) -lt $((ISIZE / MIB + 8)) ]; then
				die "not enough free space in $_tmpd: need $((ISIZE / MIB)) MiB, have $((AVAIL / 1024)) MiB (use --tmpdir)"
			fi
		fi
		say "unpack $(basename "$_img") ($((ISIZE / MIB)) MiB) to $_tmpd"
		gzip -dc "$_img" > "$SRC" &
		GZPID=$!
		T0=$(date +%s)
		while kill -0 "$GZPID" 2>/dev/null; do
			_sz=$(wc -c < "$SRC" 2>/dev/null | tr -d ' ' || echo 0)
			[ "$ISIZE" -le 0 ] || _pc=$((_sz * 100 / ISIZE))
			[ "${_pc:-0}" -le 99 ] || _pc=99
			printf '   unpacked %5d MiB  %3d%%  (%ds)\n' $((_sz / MIB)) "${_pc:-0}" $(($(date +%s) - T0)) >&2
			sleep 2
		done
		if wait "$GZPID"; then GZPID=; else GZPID=; die "gzip could not unpack $_img"; fi
		echo "   unpacked $(($(file_bytes "$SRC") / MIB)) MiB" ;;
	esac
}

# refuse TEXT collects the reasons. refusals_end stops when there is one.
REFUSE=
refuse() { REFUSE="$REFUSE
   - $*"; }
refusals_end() {
	[ -n "$REFUSE" ] || return 0
	echo "REFUSED. Nothing was written. Reasons:$REFUSE" >&2
	exit 1
}

# confirm_write YES QUESTION: ask for "yes" when YES is 0.
confirm_write() {
	[ "$1" -eq 0 ] || return 0
	printf '%s Type yes: ' "$2" >&2
	ANS=
	read -r ANS || ANS=
	[ "$ANS" = yes ] || die "not confirmed. Nothing was written."
}

# write_ranges SRC TARGET and verify_ranges SRC TARGET work on the lines
# name:offset:length of RANGES.
write_ranges() {
	echo "$RANGES" | {
		while IFS=: read -r nm off len; do
			copy_range "$nm" "$1" "$2" "$off" "$off" "$len" || exit 1
		done
	} || die "the write failed. The card is NOT good. Write it again."
	sync
	[ "$KIND" = device ] && command -v blockdev >/dev/null 2>&1 && blockdev --flushbufs "$2" 2>/dev/null || true
}
verify_ranges() {
	say "read back and compare sha256"
	BAD=0
	for r in $(echo "$RANGES" | tr '\n' ' '); do
		nm=${r%%:*} rest=${r#*:} off=${rest%%:*} len=${rest#*:}
		a=$(hash_range "read $nm (new)" "$1" "$off" "$len")
		b=$(hash_range "read $nm (target)" "$2" "$off" "$len")
		if [ "$a" = "$b" ]; then
			echo "   ok   $nm  $a"
		else
			echo "   FAIL $nm  new $a  target $b" >&2
			BAD=1
		fi
	done
	[ "$BAD" -eq 0 ] || die "the read-back check failed. The card is NOT good. Write it again."
}
