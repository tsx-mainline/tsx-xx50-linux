#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Host test for rootfs/kernel-pkg.sh: when the image installs the package
# tsx-xx50-kernel-lts and when it copies the modules. It runs the script with a
# made-up apk and made-up kernel out folders. It needs no container and no
# network.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
S=$HERE/rootfs/kernel-pkg.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }
eq() { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (got '$1', want '$2')"; fi; }

REL=6.18.0-test
C1=1111111111111111111111111111111111111111
C2=2222222222222222222222222222222222222222

# A fake apk. fetch copies the made-up package. add unpacks it into the root.
mkdir -p "$T/bin"
cat > "$T/bin/apk" <<'APK'
#!/bin/sh
cmd=$1; shift
root= out=
while [ $# -gt 0 ]; do
	case $1 in
	--root) root=$2; shift;;
	-o) out=$2; shift;;
	--keys-dir|--repositories-file) shift;;
	esac
	shift
done
echo "$cmd" >> "$FAKE_LOG"
[ -s "$FAKE_PKG" ] || exit 1
case $cmd in
fetch) cp "$FAKE_PKG" "$out/tsx-xx50-kernel-lts-1-r0.apk";;
add) gzip -dc "$FAKE_PKG" | tar -x -C "$root";;
esac
APK
chmod +x "$T/bin/apk"

# mkpkg RELEASE COMMIT: the package $T/pkg.apk
mkpkg() {
	rm -rf "$T/p"
	mkdir -p "$T/p/usr/share/tsx" "$T/p/lib/modules/$1"
	echo "$1" > "$T/p/usr/share/tsx/kernel-lts.release"
	echo "$2 a subject" > "$T/p/usr/share/tsx/kernel-lts.commit"
	echo package > "$T/p/lib/modules/$1/from"
	tar -C "$T/p" -cf - . | gzip > "$T/pkg.apk"
}
# run COMMIT-LINE [MODE]: a new kernel out folder and image tree, then the script
run() {
	rm -rf "$T/k" "$T/r" "$T/log"
	mkdir -p "$T/k/modules/lib/modules/$REL" "$T/r"
	echo "$REL" > "$T/k/kernel.release"
	echo "$1" > "$T/k/kernel.commit"
	echo build > "$T/k/modules/lib/modules/$REL/from"
	: > "$T/log"
	PATH="$T/bin:$PATH" FAKE_PKG="$T/pkg.apk" FAKE_LOG="$T/log" TSX_KERNEL_PKG=${2:-auto} \
		sh "$S" "$T/r" "$T/k" /dev/null > "$T/out" 2>&1
	RC=$?
}
from() { cat "$T/r/lib/modules/$REL/from" 2>/dev/null; }
added() { grep -c -x add "$T/log"; }
# copied MESSAGE WHY: the modules of the build, no package, a WARNING
copied() {
	eq "$RC/$(from)/$(added)" "0/build/0" "$1: the modules of the build, no package"
	grep -q "^WARNING: kernel modules $REL: .*$2" "$T/out" && ok "$1: a WARNING says why" || bad "$1: $(cat "$T/out")"
}

mkpkg $REL $C1
run "$C1 another subject"
eq "$RC/$(from)/$(added)" "0/package/1" "same release and commit: the package owns the modules"
grep -q WARNING "$T/out" && bad "same release and commit: a WARNING" || ok "same release and commit: no WARNING"
run "$C2 subject"
copied "another commit" "kernel commit $C1"
run "unknown"
copied "unknown commit" "names no commit"
run "$C1 subject" no
copied "TSX_KERNEL_PKG=no" "TSX_KERNEL_PKG=no"
mkpkg 6.18.1-test $C1
run "$C1 subject"
copied "another release" "kernel release 6.18.1-test"
rm "$T/pkg.apk"
run "$C1 subject"
copied "no package in the repositories" "have no package"
run "$C1 subject" wrong
eq "$RC" 2 "an unknown TSX_KERNEL_PKG stops the build"

grep -q 'sh /src/kernel-pkg.sh $T /kout /tmp/repositories' "$HERE/rootfs/mkrootfs.sh" && ok "mkrootfs.sh runs kernel-pkg.sh" || bad "mkrootfs.sh does not run kernel-pkg.sh"
grep -q -e '-e TSX_KERNEL_PKG=' "$HERE/rootfs/mkrootfs.sh" && ok "mkrootfs.sh gives TSX_KERNEL_PKG to the container" || bad "mkrootfs.sh: no TSX_KERNEL_PKG"

echo "== $N ok, $F failed"
[ "$F" = 0 ]
