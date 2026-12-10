#!/bin/sh
# Host test of the console scripts of the board layer (profile console):
#  - tsx-console-key: the ssh key file SSH-KEY.TXT of the TSXLOG partition
#  - the service tsx-console: the key import and the idle state of the update
#  - tsx-banner of tsx-linux-common (TSX_COMMON) writes /etc/issue for the
#    login on tty1
# It needs busybox (or sh) and a tsx-linux-common checkout (TSX_COMMON,
# default: next to this repo).
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
COMMON=${TSX_COMMON:-$HERE/../tsx-linux-common}
S=$HERE/rootfs/overlay/usr/local/sbin
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }
for f in "$S/tsx-console-key" "$HERE/rootfs/overlay/etc/init.d/tsx-console"; do
	busybox sh -n "$f" && ok "$(basename "$f") passes busybox sh -n" || bad "$(basename "$f"): busybox sh -n"
done

echo "== tsx-console-key =="
mkdir -p "$T/log"
cat > "$T/cfg" <<'EOS'
#!/bin/sh
[ "$1" = set ] && [ "$2" = SSH_AUTHORIZED_KEY ] || exit 2
[ -z "${FAKE_REFUSE:-}" ] || exit 1
printf '%s\n' "$3" > "$FAKE_OUT"
EOS
chmod +x "$T/cfg"
KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleExampleExampleExampleExampleExample user@example'
key() { TSX_KEY_DIR="$T/log" TSX_CONFIG="$T/cfg" FAKE_OUT="$T/stored" sh "$S/tsx-console-key" "$@"; }
key >/dev/null; [ ! -e "$T/stored" ] && ok "no file: nothing happens" || bad "no file: something was stored"
printf '# my key\r\n%s\r\n' "$KEY" > "$T/log/SSH-KEY.TXT"
key >/dev/null
[ "$(cat "$T/stored" 2>/dev/null)" = "$KEY" ] && ok "the first public key is stored (CRLF and comments handled)" || bad "stored: $(cat "$T/stored" 2>&1)"
[ ! -e "$T/log/SSH-KEY.TXT" ] && [ -e "$T/log/SSH-KEY.OK" ] && ok "the file becomes SSH-KEY.OK" || bad "file state: $(ls "$T/log")"
rm -f "$T/log"/* "$T/stored"
printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----\n' > "$T/log/SSH-KEY.TXT"
key >/dev/null; [ ! -e "$T/stored" ] && [ -e "$T/log/SSH-KEY.BAD" ] && ok "a private key is refused and never stored" || bad "private key: $(ls "$T/log")"
rm -f "$T/log"/*; echo "hello" > "$T/log/SSH-KEY.TXT"
key >/dev/null; [ ! -e "$T/stored" ] && [ -e "$T/log/SSH-KEY.BAD" ] && ok "a file with no key is refused" || bad "no key: $(ls "$T/log")"
rm -f "$T/log"/*; echo "$KEY" > "$T/log/SSH-KEY.TXT"
FAKE_REFUSE=1 TSX_KEY_DIR="$T/log" TSX_CONFIG="$T/cfg" FAKE_OUT="$T/stored" sh "$S/tsx-console-key" >/dev/null; rc=$?
[ "$rc" = 0 ] && [ -e "$T/log/SSH-KEY.TXT" ] && ok "tsx-config refuses: exit 0, the file stays" || bad "refused: rc $rc, $(ls "$T/log")"

echo "== the service tsx-console =="
I=$HERE/rootfs/overlay/etc/init.d/tsx-console
grep -q '^		echo blank > /run/tsx-idled.state$' "$I" && ok "the idle state is blank, so the automatic update installs" || bad "tsx-console: no idle state"
grep -q 'TSX_PROFILE_FILE:-/etc/tsx/profile}" 2>/dev/null)" = console ]' "$I" && ok "the idle state is set only on the profile console" || bad "tsx-console: the idle state is not limited to the profile console"
grep -q '^	/usr/local/sbin/tsx-console-key$' "$I" && ok "the service runs tsx-console-key" || bad "tsx-console: no key import"
grep -q 'before tsx-config tsx-autoupdate' "$I" && ok "it runs before tsx-config and tsx-autoupdate" || bad "tsx-console: order"
# tsx-autoupdate takes "blank" as idle (tsx-linux-common)
if [ -r "$COMMON/autoupdate/usr/local/sbin/tsx-autoupdate" ]; then
	echo blank > "$T/idled"
	TSX_BOARD_CONF="$HERE/rootfs/overlay/usr/local/lib/tsx/board.sh" TSX_IDLED_STATE="$T/idled" sh "$COMMON/autoupdate/usr/local/sbin/tsx-autoupdate" __is_idle && ok "tsx-autoupdate: the state blank is idle" || bad "tsx-autoupdate: blank is not idle"
fi

echo "== tsx-banner writes the issue for it (tsx-linux-common) =="
if [ -r "$COMMON/base/usr/local/sbin/tsx-banner" ]; then
	mkdir -p "$T/run"; echo TSS-752 > "$T/run/model"
	TSX_BANNER_ART="$COMMON/base/etc/tsx/banner.art" TSX_ISSUE_FILE="$T/issue2" TSX_MOTD_FILE="$T/motd2" TSX_RUN="$T/run" TSX_IP=192.0.2.9 \
		TSX_ROOTPW_BIN=/bin/true TSX_NO_RESPAWN=1 sh "$COMMON/base/usr/local/sbin/tsx-banner" >/dev/null 2>&1
	grep -q 'model:    TSS-752' "$T/issue2" && grep -q 'address:  192.0.2.9' "$T/issue2" && ok "tsx-banner: model and address in /etc/issue" || bad "tsx-banner issue: $(cat "$T/issue2" 2>&1 | head -5)"
else
	echo "  skip: no tsx-linux-common checkout"
fi

echo "== $N ok, $F failed =="
[ "$F" = 0 ]
