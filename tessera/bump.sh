#!/bin/sh
# Move tessera/build.sh to another Tessera release.
#
#   tessera/bump.sh <tag>      for example tessera/bump.sh screens-v0.4.123
#   tessera/bump.sh --latest   the highest screens-v* tag of the upstream repo
#   tessera/bump.sh --list     print the highest upstream tag and stop
#
# The script reads the commit of the tag with git ls-remote (an annotated tag
# is peeled), writes TESSERA_TAG and TESSERA_COMMIT into tessera/build.sh and
# prints the old and the new values. It needs sh and git only.
# Env: TESSERA_URL  the upstream repository (default: the URL in build.sh).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
BUILD=$HERE/build.sh
URL=${TESSERA_URL:-$(sed -n 's/^TESSERA_URL=//p' "$BUILD")}

# latest_tag: the highest screens-vX.Y.Z tag, by version sort
latest_tag() {
	git ls-remote --tags "$URL" 'refs/tags/screens-v*' |
		sed -n 's|^[0-9a-f]*[[:space:]]*refs/tags/\(screens-v[0-9][0-9.]*\)\(\^{}\)\{0,1\}$|\1|p' |
		awk '{ v = substr($0, 9); n = split(v, a, "."); k = ""
		       for (i = 1; i <= 4; i++) k = k sprintf("%06d", (i <= n ? a[i] : 0))
		       print k, $0 }' | sort -u | tail -n 1 | cut -d' ' -f2
}

case "${1:-}" in
	''|-h|--help) awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2 ;;
	--list) latest_tag; exit 0 ;;
	--latest) TAG=$(latest_tag) ;;
	*) TAG=$1 ;;
esac
[ -n "$TAG" ] || { echo "ERROR: no screens-v* tag found at $URL" >&2; exit 1; }
case "$TAG" in screens-v[0-9]*) ;; *) echo "ERROR: the tag must look like screens-v0.4.123, not $TAG" >&2; exit 1 ;; esac

# The line of the peeled tag ends in ^{}. It wins over the tag object.
refs=$(git ls-remote "$URL" "refs/tags/$TAG" "refs/tags/$TAG^{}")
COMMIT=$(printf '%s\n' "$refs" | awk -v t="refs/tags/$TAG^{}" '$2 == t {print $1}')
[ -n "$COMMIT" ] || COMMIT=$(printf '%s\n' "$refs" | awk -v t="refs/tags/$TAG" '$2 == t {print $1}')
[ -n "$COMMIT" ] || { echo "ERROR: $URL has no tag $TAG" >&2; exit 1; }

OLD_TAG=$(sed -n 's/^TESSERA_TAG=//p' "$BUILD")
OLD_COMMIT=$(sed -n 's/^TESSERA_COMMIT=//p' "$BUILD")
[ -n "$OLD_TAG" ] && [ -n "$OLD_COMMIT" ] || { echo "ERROR: $BUILD has no TESSERA_TAG or TESSERA_COMMIT line" >&2; exit 1; }
tmp=$BUILD.new.$$
sed -e "s|^TESSERA_TAG=.*|TESSERA_TAG=$TAG|" -e "s|^TESSERA_COMMIT=.*|TESSERA_COMMIT=$COMMIT|" "$BUILD" > "$tmp"
chmod --reference="$BUILD" "$tmp" 2>/dev/null || chmod 755 "$tmp"
mv "$tmp" "$BUILD"
echo "old: $OLD_TAG $OLD_COMMIT"
echo "new: $TAG $COMMIT"
