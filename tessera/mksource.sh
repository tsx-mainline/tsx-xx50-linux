#!/bin/sh
# Pack the generated project of the panel app (Tessera) as the source archive
# of the package tsx-xx50-panel-app (tsx-aports). abuild compiles the program
# from it with compile.sh.
#
#   tessera/mksource.sh <work-dir> <out-dir> <version>
#
# <work-dir>  the work dir of tessera/build.sh after a build
# <version>   the release version, for example 0.3.11
# Env: ESPHOME_VENV   the ESPHome venv of build.sh (default: work-dir/venv).
#      XX50_REV, COMMON_REV   the commits of the two source trees (default:
#      git of this repo, and of TSX_COMMON or ../tsx-linux-common).
# Output: <out-dir>/tsx-xx50-panel-app-src-<version>.tar.gz with the folder
# tsx-xx50-panel-app-<version>/:
#   platformio.ini, the PlatformIO scripts, src/   the generated C++ project
#   compile.sh                                      compiles it
#   BUILDINFO     the ESPHome and PlatformIO versions, the commits of
#                 tsx-xx50-linux, tsx-linux-common and Tessera, the sha256 of
#                 the program that build.sh made
#   LICENSE, NOTICE   the AGPL-3.0 text and the notice of Tessera
#   licenses/     the licence texts of all parts of the program: ESPHome
#                 (MIT and GPL-3.0), LVGL, ArduinoJson, noise-c and libsodium
#                 (MIT and ISC), the fonts (OFL-1.1, Apache-2.0),
#                 tsx-xx50-linux and tsx-linux-common (GPL-2.0-or-later)
#   libdeps/      the libraries of platformio.ini (lib_deps) as PlatformIO
#                 installed them for the build, with their .piopm files
#   pio-core/     the PlatformIO platform native and tool-scons of the build
#                 (build tools). With libdeps/ and pio-core/, compile.sh
#                 needs no network.
#   source/       the corresponding source for the AGPL: Tessera at the
#                 pinned commit (tessera-<commit>.tar.gz, as upstream has it),
#                 the folder tessera/ of tsx-xx50-linux (the patches, the
#                 configuration, the host code, the build scripts) and the
#                 folder panel-app/esphome of tsx-linux-common (the
#                 components and host-mac.patch)
# The archive has fixed owners, modes and times, so the same project gives the
# same archive.
set -eu
[ $# -eq 3 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(cd "$1" && pwd)
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
VER=$3
NAME=tsx-xx50-panel
PROJ=$WORK/config/.esphome/build/$NAME
BIN=$WORK/tsx-panel-app
TREE=$WORK/config/tessera
SRC=$WORK/tessera-src
LIBDEPS=$PROJ/.pio/libdeps/$NAME
CORE=$WORK/pio-core
[ -f "$PROJ/platformio.ini" ] && [ -x "$BIN" ] || { echo "ERROR: no project or program in $WORK (run tessera/build.sh first)" >&2; exit 1; }
[ -f "$LIBDEPS/integrity.dat" ] || { echo "ERROR: no libraries in $LIBDEPS (run tessera/build.sh first)" >&2; exit 1; }
[ -d "$CORE/platforms/native" ] && [ -d "$CORE/packages/tool-scons" ] || { echo "ERROR: no platform native or tool-scons in $CORE" >&2; exit 1; }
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
[ -f "$COMMON/panel-app/esphome/patches/host-mac.patch" ] && [ -f "$COMMON/LICENSE" ] || { echo "ERROR: no panel-app/esphome or LICENSE in $COMMON (set TSX_COMMON)" >&2; exit 1; }
VENV=${ESPHOME_VENV:-$WORK/venv}
ESPHOME=$("$VENV/bin/esphome" version 2>/dev/null | sed 's/^Version: //' || echo unknown)
[ -x "$VENV/bin/esphome" ] || ESPHOME=${ESPHOME_VERSION:-unknown}
ESPHOME_LICENSE=$(ls "$VENV"/lib/python3*/site-packages/esphome-"$ESPHOME".dist-info/licenses/LICENSE 2>/dev/null | head -1)
[ -f "$ESPHOME_LICENSE" ] || { echo "ERROR: no LICENSE of ESPHome $ESPHOME in $VENV" >&2; exit 1; }
# lic SRC NAME: copy the licence text SRC to licenses/NAME (it must exist).
lic() { [ -f "$1" ] || { echo "ERROR: no licence text $1" >&2; exit 1; }; cp "$1" "$T/licenses/$2"; }
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
T=$D/tsx-xx50-panel-app-$VER
mkdir -p "$T/source" "$T/licenses" "$T/libdeps" "$T/pio-core/platforms" "$T/pio-core/packages"
cp -r "$PROJ/src" "$T/"
cp "$PROJ/platformio.ini" "$PROJ"/*.py "$HERE/compile.sh" "$TREE/LICENSE" "$TREE/NOTICE" "$T/"
# The libraries and the build tools as the build used them.
cp -r "$LIBDEPS" "$T/libdeps/$NAME"
cp -r "$CORE/platforms/native" "$T/pio-core/platforms/"
cp -r "$CORE/packages/tool-scons" "$T/pio-core/packages/"
# The licence texts. The file names say the part and the licence.
lic "$TREE/LICENSE" Tessera-AGPL-3.0.txt
lic "$TREE/NOTICE" Tessera-NOTICE.txt
lic "$ESPHOME_LICENSE" ESPHome-MIT-and-GPL-3.0.txt
lic "$LIBDEPS/lvgl/LICENCE.txt" LVGL-MIT.txt
lic "$LIBDEPS/ArduinoJson/LICENSE.txt" ArduinoJson-MIT.txt
lic "$LIBDEPS/noise-c/LICENSE" noise-c-MIT.txt
lic "$LIBDEPS/libsodium/LICENSE" libsodium-esphome-port-MIT.txt
lic "$LIBDEPS/libsodium/libsodium/LICENSE" libsodium-ISC.txt
lic "$TREE/fonts/Roboto-OFL.txt" Roboto-OFL-1.1.txt
lic "$TREE/fonts/NotoSansSymbols2-OFL.txt" NotoSansSymbols2-OFL-1.1.txt
lic "$TREE/fonts/MDI-LICENSE.txt" MaterialDesignIcons-LICENSE.txt
lic "$HERE/licenses/Apache-2.0.txt" Apache-2.0.txt
lic "$HERE/../LICENSE" tsx-xx50-linux-GPL-2.0-or-later.txt
lic "$COMMON/LICENSE" tsx-linux-common-GPL-2.0-or-later.txt
# Tessera as upstream has it (git archive writes the commit time into the
# files, so the same commit gives the same archive).
git -C "$SRC" archive --format=tar --prefix="tessera-$TESSERA_TAG/" "$TESSERA_COMMIT" | gzip -9n > "$T/source/tessera-$TESSERA_COMMIT.tar.gz"
# Our files: the folder tessera/ of this repo as it was at the build.
tar -C "$HERE/.." --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 --exclude=tessera/__pycache__ \
	-cf - tessera | gzip -9n > "$T/source/tsx-xx50-tessera-files.tar.gz"
# The folder panel-app/esphome of tsx-linux-common (the components that the
# program has and host-mac.patch).
tar -C "$COMMON" --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 --exclude=__pycache__ \
	-cf - panel-app/esphome LICENSE | gzip -9n > "$T/source/tsx-linux-common-panel-app-esphome.tar.gz"
{
	echo "package: tsx-xx50-panel-app $VER"
	echo "esphome: $ESPHOME"
	echo "platformio: ${PIO_VERSION:-6.1.19}"
	echo "tsx-xx50-linux: $XX50_REV"
	echo "tsx-linux-common: $COMMON_REV"
	echo "tessera: $TESSERA_TAG $TESSERA_COMMIT"
	for m in "$LIBDEPS"/*/.piopm "$CORE"/platforms/native/.piopm "$CORE"/packages/tool-scons/.piopm; do
		"${PYTHON:-python3}" -I -c 'import json, sys; m = json.load(open(sys.argv[1])); print("%s: %s/%s@%s" % (m["type"], m["spec"]["owner"], m["spec"]["name"], m["version"]))' "$m"
	done
	echo "program sha256 (build.sh): $(sha256sum "$BIN" | cut -d' ' -f1)"
} > "$T/BUILDINFO"
chmod -R u=rwX,go=rX "$T"
tar -C "$D" --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 -cf - "tsx-xx50-panel-app-$VER" |
	gzip -9n > "$OUT/tsx-xx50-panel-app-src-$VER.tar.gz"
cat "$T/BUILDINFO"
ls -l "$OUT/tsx-xx50-panel-app-src-$VER.tar.gz"
