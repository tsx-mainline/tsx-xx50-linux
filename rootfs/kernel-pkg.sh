#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Put the kernel modules into the image tree. mkrootfs.sh runs this script in
# its build container.
#
#   kernel-pkg.sh ROOT KERNEL_OUT REPOSITORIES
#
# ROOT          the image tree, with its apk database.
# KERNEL_OUT    the kernel out folder of the image (kernel.release,
#               kernel.commit, modules/).
# REPOSITORIES  the apk repositories file of the build.
#
# The package tsx-xx50-kernel-lts gives a panel the later kernels and rescue
# systems through apk upgrade. The script installs it only when the package
# has the kernel release and the kernel commit of KERNEL_OUT. The package then
# owns the module tree.
#
# The kernel release alone does not name a kernel: it stays the same from one
# commit to the next. A package of another commit would give the image modules
# that do not fit its kernel. A later apk upgrade could also write a kernel
# that is older than the kernel of the image.
#
# In all other cases, the script copies the modules of KERNEL_OUT as files
# that no package owns, and prints a WARNING.
#
# Env: TSX_KERNEL_PKG  auto (default), or no: always copy the modules. Use it
#                      for a kernel tree with changes that are not committed,
#                      because kernel.commit does not show them.
#      TSX_KEYS_DIR    the apk keys of the build (default /etc/apk/keys).
set -eu
[ $# -eq 3 ] || { echo "usage: kernel-pkg.sh ROOT KERNEL_OUT REPOSITORIES" >&2; exit 2; }
R=$1
KOUT=$2
REPOS=$3
P=tsx-xx50-kernel-lts
KEYS=${TSX_KEYS_DIR:-/etc/apk/keys}
MODE=${TSX_KERNEL_PKG:-auto}
case "$MODE" in auto|no) ;; *) echo "ERROR: TSX_KERNEL_PKG must be auto or no" >&2; exit 2;; esac
REL=$(cat "$KOUT/kernel.release")
# The first word of kernel.commit is the commit id.
commit_of() { [ ! -r "$1" ] || awk 'NR == 1 { print $1 }' "$1"; }
COMMIT=$(commit_of "$KOUT/kernel.commit")
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

apk_root() {
	_cmd=$1
	shift
	apk "$_cmd" --root "$R" -q --force-missing-repositories --keys-dir "$KEYS" --repositories-file "$REPOS" "$@"
}

copy() {
	echo "WARNING: kernel modules $REL: $*." >&2
	echo "WARNING: The image has no package $P. apk upgrade does not update its kernel or its rescue system." >&2
	mkdir -p "$R/lib/modules"
	cp -a "$KOUT/modules/lib/modules/$REL" "$R/lib/modules/"
	exit 0
}

[ "$MODE" = auto ] || copy "TSX_KERNEL_PKG=no"
case "$COMMIT" in
""|unknown) copy "$KOUT/kernel.commit names no commit";;
esac
apk_root fetch -o "$TMP" $P || copy "the repositories have no package $P"
mkdir "$TMP/x"
gzip -dc "$TMP/$P"-*.apk | tar -x -C "$TMP/x"
pkg_rel=$(cat "$TMP/x/usr/share/tsx/kernel-lts.release")
pkg_commit=$(commit_of "$TMP/x/usr/share/tsx/kernel-lts.commit")
[ "$pkg_rel" = "$REL" ] || copy "the package $P has the kernel release $pkg_rel"
[ "$pkg_commit" = "$COMMIT" ] || copy "the package $P has the kernel commit $pkg_commit, not $COMMIT"

# The hook of the package writes kernel slots only on a panel. It does nothing
# in a build container.
apk_root add $P
[ "$(commit_of "$R/usr/share/tsx/kernel-lts.commit")" = "$COMMIT" ] && [ -d "$R/lib/modules/$REL" ] ||
	{ echo "ERROR: the installed $P is not the package that was checked" >&2; exit 1; }
echo "-- kernel modules $REL: from the package $P"
