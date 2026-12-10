#!/bin/sh
# Get the U-Boot tree that uboot/UBOOT_REV names (a shallow fetch of one
# commit of the U-Boot fork).
#
#   uboot/fetch-uboot.sh <dir>
#
# <dir>  the folder for the U-Boot tree. If it holds a git tree at the
#        commit already, the script does nothing.
# Env: UBOOT_URL  the U-Boot fork (default: url= of uboot/UBOOT_REV)
# The commit must be on a branch of the fork (GitHub gives a commit by its
# hash only when a branch or a tag holds it).
set -eu
[ $# -eq 1 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
DIR=$1
URL=${UBOOT_URL:-$(sed -n 's/^url=//p' "$HERE/UBOOT_REV")}
REV=$(sed -n 's/^commit=//p' "$HERE/UBOOT_REV")
BRANCH=$(sed -n 's/^branch=//p' "$HERE/UBOOT_REV")
[ -n "$REV" ] || { echo "ERROR: no commit= in $HERE/UBOOT_REV" >&2; exit 1; }
[ -n "$URL" ] || { echo "ERROR: no url= in $HERE/UBOOT_REV" >&2; exit 1; }
if [ "$(git -C "$DIR" rev-parse HEAD 2>/dev/null)" = "$REV" ]; then
	echo "== $DIR is at $REV"
	exit 0
fi
echo "== fetch $URL $REV ($BRANCH)"
mkdir -p "$DIR"
git -C "$DIR" init -q
git -C "$DIR" fetch -q --depth 1 "$URL" "$REV"
git -C "$DIR" -c advice.detachedHead=false checkout -q FETCH_HEAD
echo "== $DIR is at $(git -C "$DIR" log -1 --format='%h %s')"
