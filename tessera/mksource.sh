#!/bin/sh
# Pack the generated project of the panel app (Tessera) for one board as a
# source archive of the package tsx-xx50-panel-app (tsx-aports). abuild
# compiles the program from it with compile.sh.
#
#   tessera/mksource.sh <work-dir> <out-dir> <version>
#
# <work-dir>  the work dir of tessera/build.sh after a build (it holds the
#             file "board" with the board name)
# <version>   the release version, for example 0.3.11
# Env: ESPHOME_VENV   the ESPHome venv of build.sh (default: work-dir/venv).
#      XX50_REV, COMMON_REV   the commits of the two source trees (default:
#      git of this repo, and of TSX_COMMON or ../tsx-linux-common).
# Output: <out-dir>/tsx-xx50-panel-app-<board>-src-<version>.tar.gz with the
# folder tsx-xx50-panel-app-<board>-<version>/:
#   platformio.ini, the PlatformIO scripts, src/   the generated C++ project
#   compile.sh                                      compiles it
#   BUILDINFO     the ESPHome and PlatformIO versions, the commits of
#                 tsx-xx50-linux, tsx-linux-common and Tessera, the sha256 of
#                 the program that build.sh made
#   LICENSE, NOTICE   the AGPL-3.0 text and the notice of Tessera
#   source/       the corresponding source for the AGPL: Tessera at the
#                 pinned commit (tessera-<commit>.tar.gz, as upstream has it)
#                 and the folder tessera/ of tsx-xx50-linux (the patches, the
#                 configuration, the host code, the build scripts)
# The archive has fixed owners, modes and times, so the same project gives the
# same archive.
set -eu
[ $# -eq 3 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(cd "$1" && pwd)
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
VER=$3
BOARD=$(cat "$WORK/board" 2>/dev/null) || { echo "ERROR: no file $WORK/board (run tessera/build.sh first)" >&2; exit 1; }
NAME=tsx-xx50-panel
PROJ=$WORK/config/.esphome/build/$NAME
BIN=$WORK/tsx-panel-app
TREE=$WORK/config/tessera
SRC=$WORK/tessera-src
[ -f "$PROJ/platformio.ini" ] && [ -x "$BIN" ] || { echo "ERROR: no project or program in $WORK (run tessera/build.sh first)" >&2; exit 1; }
if grep -rqF "$WORK" "$PROJ/platformio.ini" "$PROJ/src"; then
	echo "ERROR: the project names $WORK (build.sh did not finish)" >&2; exit 1
fi
TESSERA_TAG=$(sed -n 's/^TESSERA_TAG=//p' "$HERE/build.sh")
TESSERA_COMMIT=$(sed -n 's/^TESSERA_COMMIT=//p' "$HERE/build.sh")
[ -n "$TESSERA_TAG" ] && [ -n "$TESSERA_COMMIT" ] || { echo "ERROR: no TESSERA_TAG or TESSERA_COMMIT in build.sh" >&2; exit 1; }
[ -f "$TREE/LICENSE" ] && [ -f "$TREE/NOTICE" ] || { echo "ERROR: no LICENSE or NOTICE in $TREE" >&2; exit 1; }
git -C "$SRC" rev-parse -q --verify "$TESSERA_COMMIT^{commit}" >/dev/null || { echo "ERROR: $SRC has no commit $TESSERA_COMMIT" >&2; exit 1; }
COMMON=${TSX_COMMON:-$HERE/../../tsx-linux-common}
XX50_REV=${XX50_REV:-$(git -C "$HERE/.." rev-parse HEAD 2>/dev/null || echo unknown)}
COMMON_REV=${COMMON_REV:-$(git -C "$COMMON" rev-parse HEAD 2>/dev/null || echo unknown)}
VENV=${ESPHOME_VENV:-$WORK/venv}
ESPHOME=$("$VENV/bin/esphome" version 2>/dev/null | sed 's/^Version: //' || echo unknown)
[ -x "$VENV/bin/esphome" ] || ESPHOME=${ESPHOME_VERSION:-unknown}
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
T=$D/tsx-xx50-panel-app-$BOARD-$VER
mkdir -p "$T/source"
cp -r "$PROJ/src" "$T/"
cp "$PROJ/platformio.ini" "$PROJ"/*.py "$HERE/compile.sh" "$TREE/LICENSE" "$TREE/NOTICE" "$T/"
# Tessera as upstream has it (git archive writes the commit time into the
# files, so the same commit gives the same archive).
git -C "$SRC" archive --format=tar --prefix="tessera-$TESSERA_TAG/" "$TESSERA_COMMIT" | gzip -9n > "$T/source/tessera-$TESSERA_COMMIT.tar.gz"
# Our files: the folder tessera/ of this repo as it was at the build.
tar -C "$HERE/.." --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 --exclude=tessera/__pycache__ \
	-cf - tessera | gzip -9n > "$T/source/tsx-xx50-tessera-files.tar.gz"
{
	echo "package: tsx-xx50-panel-app $VER"
	echo "board: $BOARD"
	echo "esphome: $ESPHOME"
	echo "platformio: ${PIO_VERSION:-6.1.19}"
	echo "tsx-xx50-linux: $XX50_REV"
	echo "tsx-linux-common: $COMMON_REV"
	echo "tessera: $TESSERA_TAG $TESSERA_COMMIT"
	echo "program sha256 (build.sh): $(sha256sum "$BIN" | cut -d' ' -f1)"
} > "$T/BUILDINFO"
chmod -R u=rwX,go=rX "$T"
tar -C "$D" --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 -cf - "tsx-xx50-panel-app-$BOARD-$VER" |
	gzip -9n > "$OUT/tsx-xx50-panel-app-$BOARD-src-$VER.tar.gz"
cat "$T/BUILDINFO"
ls -l "$OUT/tsx-xx50-panel-app-$BOARD-src-$VER.tar.gz"
