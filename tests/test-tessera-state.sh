#!/bin/sh
# Host test of the screen state that the Tessera panel app writes for the
# other services (tessera/tsx_tessera.h, tessera/tsx-hw.yaml). It checks:
#  - the rule of tsx-hw.yaml: every standby is a dark screen (s.dark =
#    s.dimmed)
#  - the idled.state and screen.state files of publish_state() for a
#    standby at a low and at a high level and for a screen in use, with
#    set_backlight() on a made-up sysfs backlight
#  - with TSX_COMMON (a tsx-linux-common checkout): tsx-autoupdate
#    (__is_idle) reads a standby as idle and a screen in use as not idle
# It compiles a small C++ program with c++ (g++) and a stub of the ESPHome
# log header. It needs no hardware and no ESPHome.
# Run it with: sh tests/test-tessera-state.sh (or busybox sh).
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
CXX=${CXX:-c++}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }
eq() { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (got '$1', want '$2')"; fi; }

echo "== the rule of tsx-hw.yaml"
n=$(grep -c '^ *s\.dark = s\.dimmed;$' "$HERE/tessera/tsx-hw.yaml" || true)
eq "$n" 1 "tsx-hw.yaml sets s.dark = s.dimmed once"

mkdir -p "$T/inc/esphome/core"
cat > "$T/inc/esphome/core/log.h" <<'EOF'
#pragma once
#include <cstdio>
#define ESP_LOGI(tag, ...) ((void) (tag))
#define ESP_LOGW(tag, ...) ((void) (tag))
EOF

cat > "$T/t.cpp" <<'EOF'
#include "tsx_tessera.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
using namespace tsx_tessera;
// The output level of an ESPHome light at pct percent (gamma_correct 2.8,
// the default of the light of Tessera's features/backlight.yaml).
static float out_level(int pct) { return powf(pct / 100.0f, 2.8f); }
// state standby|active PCT: the backlight at PCT, then publish_state() with
// the rule of tsx-hw.yaml. It prints the raw backlight value.
int main(int argc, char **argv) {
  if (argc != 4 || std::string(argv[1]) != "state")
    return 2;
  const bool standby = std::string(argv[2]) == "standby";
  const int pct = atoi(argv[3]);
  set_backlight(out_level(pct));
  ScreenInfo s;
  s.dimmed = standby;
  s.dark = s.dimmed;  // tsx-hw.yaml
  s.brightness_pct = standby ? 100 : pct;
  s.standby_pct = standby ? pct : 20;
  s.standby_s = 60;
  publish_state(s);
  printf("%d\n", last_backlight);
  return 0;
}
EOF
echo "== compile ($CXX)"
if "$CXX" -std=gnu++17 -O1 -Wall -Wextra -Werror -I"$T/inc" -I"$HERE/tessera" -o "$T/t" "$T/t.cpp" 2> "$T/cc.log"; then
	ok "tsx_tessera.h compiles with -Wall -Wextra -Werror"
else
	cat "$T/cc.log"
	bad "tsx_tessera.h does not compile"
	echo "$N ok, $F failed"
	exit 1
fi

echo "== set_backlight and publish_state"
BL=$T/sys/backlight
mkdir -p "$BL"
echo 255 > "$BL/max_brightness"
state() { # standby|active PCT: one run in a fresh output folder, a copy of idled.state in $T/idled-$1-$2
	rm -rf "$T/out"; mkdir -p "$T/out"
	env TSX_BACKLIGHT="$BL" TSX_PANEL_APP_OUT_DIR="$T/out" "$T/t" state "$1" "$2"
	cp "$T/out/idled.state" "$T/idled-$1-$2"
}
eq "$(state standby 10)" 1 "night standby 10 %: raw 1"
eq "$(cat "$T/out/idled.state")" blank "night standby: idled.state says blank"
eq "$(sed -n 1p "$T/out/screen.state")" "screen off" "night standby: screen.state says off"
eq "$(state standby 20)" 3 "default standby 20 %: raw 3"
eq "$(cat "$T/out/idled.state")" blank "default standby: idled.state says blank"
eq "$(state standby 60)" 61 "standby 60 %: raw 61"
eq "$(cat "$T/out/idled.state")" blank "a standby at a high level: idled.state says blank"
eq "$(sed -n 1p "$T/out/screen.state")" "screen off" "a standby at a high level: screen.state says off"
eq "$(state active 100)" 255 "in use at 100 %: raw 255"
eq "$(cat "$T/out/idled.state")" "on 255" "in use: idled.state says on 255"
eq "$(sed -n 1p "$T/out/screen.state")" "screen on" "in use: screen.state says on"
eq "$(state active 5)" 1 "in use at 5 %: raw 1"
eq "$(cat "$T/out/idled.state")" "on 1" "in use at a low level: idled.state says on 1"

if [ -n "${TSX_COMMON:-}" ] && [ -f "$TSX_COMMON/autoupdate/usr/local/sbin/tsx-autoupdate" ]; then
	echo "== tsx-autoupdate of tsx-linux-common reads the state"
	AU=$TSX_COMMON/autoupdate/usr/local/sbin/tsx-autoupdate
	echo "TSX_FAMILY=xx50" > "$T/board.sh"
	idle() { # STATE-FILE: 0 when tsx-autoupdate sees an idle screen
		env TSX_BOARD_CONF="$T/board.sh" TSX_IDLED_STATE="$1" TSX_RUN_DIR="$T/run" TSX_STATE_DIR="$T/state" \
			TSX_LOG="$T/au.log" sh "$AU" __is_idle && echo 0 || echo 1
	}
	eq "$(idle "$T/idled-standby-10")" 0 "a night standby is idle"
	eq "$(idle "$T/idled-standby-60")" 0 "a standby at a high level is idle"
	eq "$(idle "$T/idled-active-100")" 1 "a screen in use is not idle"
	eq "$(idle "$T/idled-active-5")" 1 "a screen in use at a low level is not idle"
else
	echo "== tsx-autoupdate: skipped (set TSX_COMMON to a tsx-linux-common checkout)"
fi

echo "$N ok, $F failed"
[ "$F" = 0 ]
