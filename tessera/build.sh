#!/bin/sh
# Build the panel app of the xx50 panels: Tessera (the touch-screen firmware
# of github.com/MaxGramser/homeassistant_espscreen, AGPL-3.0) as an ESPHome
# host program for an xx50 panel (Alpine armv7, DRM/KMS with tsx_drm, touch with
# tsx_evdev). One program is built for one board: the glass is fixed at build
# time. See docs/tessera.md.
#
#   BOARD=tss752|tsw1050 tessera/build.sh [work-dir]
#
# BOARD      the board file of tessera/boards (default tss752)
# work-dir   default ./out/tessera-<board>. It holds the Tessera clone, the
#            PlatformIO cache, the generated project and the program.
#            The program has no value of one panel: the service tsx-panel-app
#            gives it the names, the MAC and the API key at start.
# Env: ESPHOME_VENV     an ESPHome venv to use (default: work-dir/venv,
#                       made when it is missing).
#      ESPHOME_VERSION  the ESPHome release (default 2026.11.1).
#      PIO_VERSION      the PlatformIO release (default 6.1.19).
#      TSX_COMMON       the tsx-linux-common checkout at COMMON_REF (default:
#                       the folder tsx-linux-common next to this repo), for
#                       the components tsx_runtime, tsx_drm, tsx_evdev and
#                       tsx_leds. The patches to the ESPHome core
#                       (host-mac.patch, host-prefs-safe.patch) are in
#                       tessera/esphome-patches (they fit ESPHOME_VERSION).
# Steps:
#   1. Fetch Tessera at the pinned tag and check its commit.
#   2. Copy it into the configuration folder and apply patches/*.patch.
#   3. gen.py writes the configuration (Tessera tools/render/host.py with
#      the tsx hardware of tsx-hw.yaml).
#   4. ESPHome writes the C++ project (--only-generate, TZ=UTC), the patches
#      of tsx-linux-common go on src/esphome.
#   5. An armv7 Alpine 3.24 container compiles it with
#      tessera/compile.sh (PlatformIO "native").
# Output: <work-dir>/tsx-panel-app, stripped. The panel needs the packages
# libdrm, libjpeg-turbo and libstdc++. tessera/mksource.sh packs the project
# as the source archive of the package tsx-xx50-panel-app (one archive for each
# board).
set -eu
[ "${1:-}" != -h ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
BOARD=${BOARD:-tss752}
[ -f "$HERE/boards/$BOARD.yaml" ] || { echo "ERROR: no tessera/boards/$BOARD.yaml (BOARD is tss752 or tsw1050)" >&2; exit 1; }
WORK=$(mkdir -p "${1:-$PWD/out/tessera-$BOARD}" && cd "${1:-$PWD/out/tessera-$BOARD}" && pwd)

# The Tessera release to build. tessera/bump.sh changes the two lines below
# (docs/tessera.md, "Version", has the firmware version of the release).
TESSERA_URL=https://github.com/MaxGramser/homeassistant_espscreen.git
TESSERA_TAG=screens-v0.4.123
TESSERA_COMMIT=3ae067a27fa4fc932e00845476a20de43272199c

VER=${ESPHOME_VERSION:-2026.11.1}
PIO=${PIO_VERSION:-6.1.19}
VENV=${ESPHOME_VENV:-$WORK/venv}
# The build image: Alpine 3.24 armv7 with PlatformIO, libdrm-dev and
# libjpeg-turbo-dev (the live camera view).
IMG=tsx-xx50-tessera:armv7-pio$PIO
# The ESPHome name of gen.py (the fallback name of the program).
NAME=tsx-xx50-panel
OUT=tsx-panel-app
COMMON=${TSX_COMMON:-$HERE/../../tsx-linux-common}
[ -d "$COMMON/panel-app/esphome/components/tsx_runtime" ] || { echo "ERROR: no panel-app/esphome in $COMMON (set TSX_COMMON)" >&2; exit 1; }
t0=$(date +%s)

echo "== Tessera $TESSERA_TAG"
SRC=$WORK/tessera-src
[ -d "$SRC/.git" ] || git init -q "$SRC"
if [ "$(git -C "$SRC" rev-parse -q --verify "$TESSERA_COMMIT^{commit}" 2>/dev/null)" != "$TESSERA_COMMIT" ]; then
	git -C "$SRC" fetch -q --depth 1 "$TESSERA_URL" "refs/tags/$TESSERA_TAG:refs/tags/$TESSERA_TAG"
fi
got=$(git -C "$SRC" rev-parse "$TESSERA_TAG^{commit}")
[ "$got" = "$TESSERA_COMMIT" ] || { echo "ERROR: $TESSERA_TAG is $got, not $TESSERA_COMMIT" >&2; exit 1; }

echo "== ESPHome $VER (venv $VENV)"
[ -x "$VENV/bin/esphome" ] || python3 -m venv "$VENV"
"$VENV/bin/esphome" version 2>/dev/null | grep -q " $VER\$" || "$VENV/bin/pip" install -q "esphome==$VER"

echo "== armv7 build image $IMG"
if ! docker image inspect "$IMG" >/dev/null 2>&1; then
	docker pull -q --platform linux/arm/v7 alpine:3.24 >/dev/null
	printf '%s\n' 'FROM alpine:3.24' \
		'RUN apk add --no-cache build-base libdrm-dev libjpeg-turbo-dev python3 py3-pip git' \
		"RUN python3 -m venv /opt/pio && /opt/pio/bin/pip install --no-cache-dir platformio==$PIO" \
		'ENV PATH=/opt/pio/bin:$PATH PLATFORMIO_CORE_DIR=/pio-core' |
		docker build --platform linux/arm/v7 -q -t "$IMG" - >/dev/null
fi

echo "== configuration"
CONF=$WORK/config
mkdir -p "$CONF" "$WORK/pio-core"
rm -rf "$CONF/tessera" "$CONF/tsx-panel-app"
mkdir "$CONF/tessera"
git -C "$SRC" archive "$TESSERA_COMMIT" | tar -x -C "$CONF/tessera"
for p in "$HERE"/patches/*.patch; do
	[ -e "$p" ] || continue
	patch -s -d "$CONF/tessera" -p1 < "$p"
	echo "   patch $(basename "$p")"
done
mkdir -p "$CONF/tsx-panel-app/components"
for c in tsx_runtime tsx_drm tsx_evdev tsx_leds; do
	cp -r "$COMMON/panel-app/esphome/components/$c" "$CONF/tsx-panel-app/components/"
done
rm -f "$CONF/secrets.yaml"
"$VENV/bin/python" -I "$HERE/gen.py" "$CONF" "$BOARD"
echo "$BOARD" > "$WORK/board"

echo "== generate the project for $NAME"
TZ=UTC "$VENV/bin/python" -I "$HERE/generate.py" "$CONF/$BOARD-host.yaml"
PROJ=$CONF/.esphome/build/$NAME
for p in "$HERE"/esphome-patches/*.patch; do
	patch -s -d "$PROJ/src/esphome" -p1 < "$p"
	echo "   patch $(basename "$p")"
done
# The project folder becomes @PROJECT_DIR@ (compile.sh fills it in), the
# configuration folder becomes relative (#line directives).
grep -rlF "$PROJ" "$PROJ/platformio.ini" "$PROJ/src" | while IFS= read -r f; do sed -i "s|$PROJ|@PROJECT_DIR@|g" "$f"; done
grep -rlF "$CONF/" "$PROJ/src" | while IFS= read -r f; do sed -i "s|$CONF/||g" "$f"; done
if grep -rqF "$WORK" "$PROJ/platformio.ini" "$PROJ/src"; then
	echo "ERROR: the project still names $WORK:" >&2
	grep -rlF "$WORK" "$PROJ/platformio.ini" "$PROJ/src" >&2
	exit 1
fi
cp "$HERE/compile.sh" "$PROJ/compile.sh"
t1=$(date +%s)

echo "== compile in the armv7 container"
L32=
[ "$(uname -m)" != aarch64 ] || L32=linux32
docker run --rm --platform linux/arm/v7 --user "$(id -u):$(id -g)" -e HOME=/tmp \
	-v "$WORK:$WORK" -v "$WORK/pio-core:/pio-core" -w "$PROJ" "$IMG" \
	$L32 sh "$PROJ/compile.sh" "$PROJ" "$WORK/$OUT"
t2=$(date +%s)
ls -l "$WORK/$OUT"
echo "== done: generate $((t1 - t0)) s, compile $((t2 - t1)) s"
