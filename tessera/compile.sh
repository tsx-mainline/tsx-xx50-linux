#!/bin/sh
# Compile the generated project of the panel app (Tessera) for armv7 Alpine
# (PlatformIO "native").
#
#   compile.sh <project-dir> <out-file>
#
# <project-dir>  the project that tessera/build.sh generates, or the folder of
#                the source archive that tessera/mksource.sh makes (tsx-aports
#                builds the package tsx-xx50-panel-app from it with this
#                script).
# <out-file>     the stripped program
# Needs pio (PlatformIO) in PATH, g++, libdrm-dev and libjpeg-turbo-dev. The
# program links libdrm and libjpeg (-ldrm -ljpeg in platformio.ini). In the
# source archive, the libraries of platformio.ini (lib_deps, exact versions)
# and the native platform are in libdeps/ and pio-core/, so the build needs no
# network. In a project of build.sh, PlatformIO downloads them to the project
# and to PLATFORMIO_CORE_DIR. Env: JOBS (default: the number of CPUs).
# platformio.ini names the project folder as @PROJECT_DIR@. The script
# writes a copy with the real folder and leaves platformio.ini as it is.
set -eu
[ $# -eq 2 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
P=$(cd "$1" && pwd)
OUT=$2
NAME=$(sed -n 's/^\[env:\(.*\)\]$/\1/p' "$P/platformio.ini" | head -1)
[ -n "$NAME" ] || { echo "ERROR: no [env:...] in $P/platformio.ini" >&2; exit 1; }
grep -q -e '-ljpeg' "$P/platformio.ini" || { echo "ERROR: platformio.ini does not link libjpeg (-ljpeg)" >&2; exit 1; }
[ -f /usr/include/jpeglib.h ] || { echo "ERROR: no libjpeg-turbo-dev (jpeglib.h)" >&2; exit 1; }
sed "s|@PROJECT_DIR@|$P|g" "$P/platformio.ini" > "$P/platformio-build.ini"
# A source archive of mksource.sh has the libraries (libdeps/) and the
# platform native with tool-scons (pio-core/). PlatformIO then uses them and
# downloads nothing. The libraries go to .pio/libdeps, the folder of a
# build.sh build: the program has their paths (__FILE__), so the program is
# the same as the program of build.sh.
if [ -d "$P/libdeps" ] && [ ! -d "$P/.pio/libdeps" ]; then
	mkdir -p "$P/.pio"
	cp -R "$P/libdeps" "$P/.pio/libdeps"
fi
if [ -d "$P/pio-core/platforms" ] && [ -d "$P/pio-core/packages" ]; then
	export PLATFORMIO_PLATFORMS_DIR="$P/pio-core/platforms" PLATFORMIO_PACKAGES_DIR="$P/pio-core/packages"
fi
pio run -d "$P" -c "$P/platformio-build.ini" -j "${JOBS:-$(nproc)}"
strip -o "$OUT" "$P/.pio/build/$NAME/program"
echo "compile.sh: $OUT ($(wc -c < "$OUT") bytes)"
