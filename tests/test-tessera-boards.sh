#!/bin/sh
# Host test of the board dependence of Tessera. It checks:
#  - tessera/boards/tss752.yaml and tsw1050.yaml: the same substitution keys,
#    the glass (800x480 and 1280x800), the light bars on the TSS-752 only,
#    the backlight step (0 on the TSS-752, more than 0 on the TSW-1050)
#  - tessera/tsx-hw.yaml is one file for both boards: the touch device is
#    /dev/input/tsx-touch, the light bars are the links of tsx-hw, the light
#    entities follow LIGHT_BARS_INTERNAL, no value of one board
#  - tessera/gen.py takes the two boards and refuses another
#  - board.sh gives TSX_BOARD_ID, and panel-app-board.conf picks the program
#    tsx-panel-app-<board> (or the old name when the package has no such file)
# It needs sh, python3 and a tsx-linux-common checkout (TSX_COMMON, default:
# next to this repo) for tsx-panel-app-run. It compiles nothing and builds no
# program: tessera/build.sh does that (docs/build.md).
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
COMMON=${TSX_COMMON:-$HERE/../tsx-linux-common}
OV=$HERE/rootfs/overlay
B=$HERE/tessera/boards
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }
# sub FILE KEY: the value of a substitution of a board file
sub() { sed -n "s/^  $2: \"\\(.*\\)\"\$/\\1/p" "$1" | head -n 1; }

echo "== board files =="
keys() { sed -n 's/^  \([A-Z_0-9]*\): .*/\1/p' "$1" | sort -u; }
[ "$(keys "$B/tss752.yaml")" = "$(keys "$B/tsw1050.yaml")" ] && ok "the two board files set the same substitutions" || bad "keys differ: $(keys "$B/tss752.yaml" | tr '\n' ' ') | $(keys "$B/tsw1050.yaml" | tr '\n' ' ')"
[ "$(sub "$B/tss752.yaml" PANEL_W)x$(sub "$B/tss752.yaml" PANEL_H)" = 800x480 ] && ok "tss752: 800x480" || bad "tss752 glass"
[ "$(sub "$B/tsw1050.yaml" PANEL_W)x$(sub "$B/tsw1050.yaml" PANEL_H)" = 1280x800 ] && ok "tsw1050: 1280x800" || bad "tsw1050 glass"
[ "$(sub "$B/tss752.yaml" LIGHT_BARS_INTERNAL)" = false ] && [ "$(sub "$B/tsw1050.yaml" LIGHT_BARS_INTERNAL)" = true ] \
	&& ok "light bars: shown on the TSS-752, hidden on the TSW-1050" || bad "LIGHT_BARS_INTERNAL"
s752=$(sub "$B/tss752.yaml" BACKLIGHT_STEP_MS) s1050=$(sub "$B/tsw1050.yaml" BACKLIGHT_STEP_MS)
[ "$s752" = 0 ] && [ "${s1050:-0}" -gt 0 ] 2>/dev/null && ok "backlight step: 0 on the TSS-752, $s1050 ms on the TSW-1050" || bad "BACKLIGHT_STEP_MS: tss752 '$s752', tsw1050 '$s1050'"
[ "$(sub "$B/tss752.yaml" DEVICE_NAME)" != "$(sub "$B/tsw1050.yaml" DEVICE_NAME)" ] && ok "the two boards have two device names" || bad "same DEVICE_NAME"
for b in tss752 tsw1050; do
	d=$(sub "$B/$b.yaml" DISPLAY_DPI)
	python3 -c 'import sys; d=float(sys.argv[1]); sys.exit(0 if 100 < d < 200 else 1)' "$d" && ok "$b: DISPLAY_DPI $d" || bad "$b: DISPLAY_DPI $d"
done

echo "== tsx-hw.yaml is one file =="
H=$HERE/tessera/tsx-hw.yaml
grep -q '^    device: /dev/input/tsx-touch$' "$H" && ! grep -q 'name: ft5x06' "$H" && ok "touch: /dev/input/tsx-touch" || bad "touch device"
[ "$(grep -c '^    led: /run/tsx/leds/lightbar-\(left\|right\)$' "$H")" = 2 ] && ! grep -q 'led: rgb:' "$H" && ok "light bars: the links of tsx-hw" || bad "light bar paths"
[ "$(grep -c '^    internal: \${LIGHT_BARS_INTERNAL}$' "$H")" = 2 ] && ok "both light entities follow LIGHT_BARS_INTERNAL" || bad "LIGHT_BARS_INTERNAL in tsx-hw.yaml"
grep -q "tsx_tessera::set_backlight(state, \${BACKLIGHT_STEP_MS})" "$H" && grep -q "tsx_tessera::flush_backlight(\${BACKLIGHT_STEP_MS})" "$H" \
	&& ok "the backlight output and its flush use BACKLIGHT_STEP_MS" || bad "BACKLIGHT_STEP_MS in tsx-hw.yaml"
! grep -q -e 'PANEL_W' -e '1280' -e '800x' "$H" && ok "no glass size in tsx-hw.yaml" || bad "tsx-hw.yaml names a glass size"

echo "== gen.py =="
python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$HERE/tessera/gen.py" && ok "gen.py parses" || bad "gen.py syntax"
for b in tss752 tsw1050; do
	grep -q "'$b'" "$HERE/tessera/gen.py" && [ -f "$B/$b.yaml" ] && ok "gen.py and tessera/boards know $b" || bad "gen.py: $b"
done
if python3 -I "$HERE/tessera/gen.py" "$T" tsx9000 >"$T/out" 2>&1; then bad "gen.py accepted the board tsx9000"
else grep -q 'the board is tss752 or tsw1050' "$T/out" && ok "gen.py refuses another board" || bad "gen.py refusal: $(cat "$T/out")"; fi
grep -q 'BOARD=${BOARD:-tss752}' "$HERE/tessera/build.sh" && ok "build.sh: BOARD, default tss752" || bad "build.sh BOARD"

echo "== board.sh and the program of the board =="
mkdir -p "$T/dt1" "$T/dt2" "$T/bin"
printf 'crestron,tsw1050\0fsl,imx53\0' > "$T/dt1/compatible"
printf 'crestron,tss752\0fsl,imx53\0' > "$T/dt2/compatible"
v=$(TSX_DT_ROOT="$T/dt1" sh -c ". '$OV/usr/local/lib/tsx/board.sh'; echo \"\$TSX_BOARD_ID\"")
[ "$v" = tsw1050 ] && ok "board.sh: TSX_BOARD_ID tsw1050" || bad "board id of the TSW-1050: $v"
v=$(TSX_DT_ROOT="$T/dt2" sh -c ". '$OV/usr/local/lib/tsx/board.sh'; echo \"\$TSX_BOARD_ID\"")
[ "$v" = tss752 ] && ok "board.sh: TSX_BOARD_ID tss752" || bad "board id of the TSS-752: $v"
mkdir -p "$T/net/eth0"; echo 00:00:5e:00:53:2a > "$T/net/eth0/address"
bin() {  # bin DT: the program that tsx-panel-app-run would start
	TSX_DT_ROOT="$1" TSX_PANEL_APP_BINDIR="$T/bin" TSX_BOARD_CONF="$OV/usr/local/lib/tsx/board.sh" \
	TSX_PANEL_APP_CONF="$COMMON/panel-app/etc/tsx/panel-app.conf" TSX_PANEL_APP_BOARD_CONF="$OV/etc/tsx/panel-app-board.conf" \
	TSX_PANEL_APP_STATE_CONF="$T/state.conf" TSX_SYS_NET="$T/net" TSX_HOSTNAME=TSS-752-00005E00532A \
		sh "$COMMON/panel-app/usr/local/sbin/tsx-panel-app-run" --print | sed -n 's/^BIN=//p'
}
v=$(bin "$T/dt1"); [ "$v" = /usr/local/bin/tsx-panel-app ] && ok "no program of the board: the old name" || bad "old name: $v"
: > "$T/bin/tsx-panel-app-tsw1050"; chmod 755 "$T/bin/tsx-panel-app-tsw1050"
v=$(bin "$T/dt1"); [ "$v" = "$T/bin/tsx-panel-app-tsw1050" ] && ok "the TSW-1050 starts tsx-panel-app-tsw1050" || bad "TSW-1050 program: $v"
v=$(bin "$T/dt2"); [ "$v" = /usr/local/bin/tsx-panel-app ] && ok "the TSS-752 does not take the program of the TSW-1050" || bad "TSS-752 program: $v"
: > "$T/bin/tsx-panel-app-tss752"; chmod 755 "$T/bin/tsx-panel-app-tss752"
v=$(bin "$T/dt2"); [ "$v" = "$T/bin/tsx-panel-app-tss752" ] && ok "the TSS-752 starts tsx-panel-app-tss752" || bad "TSS-752 program: $v"

echo "== $N ok, $F failed =="
[ "$F" = 0 ]
