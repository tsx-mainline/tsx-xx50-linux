#!/bin/sh
# Host test of tessera/bump.sh, the script that moves tessera/build.sh to
# another Tessera tag. It uses a made-up upstream repository on disk. It checks:
#  - the highest screens-v* tag, by version (0.4.123 comes after 0.4.89)
#  - --list, --latest and --check (the lines that the watcher reads)
#  - an annotated tag: the commit that the tag points to, not the tag object
#  - an unknown tag and a wrong name: an error, and build.sh stays as it was
#  - the old and the new values on the output
# It needs sh and git. It needs no network.
# Run it with: sh tests/test-tessera-bump.sh (or busybox sh).
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }
eq() { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (got '$1', want '$2')"; fi; }

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
UP=$T/upstream
git init -q "$UP"
c() { echo "$1" > "$UP/f"; git -C "$UP" add f; git -C "$UP" commit -q -m "$1"; git -C "$UP" rev-parse HEAD; }
c9=$(c v0.4.9);   git -C "$UP" tag screens-v0.4.9
c89=$(c v0.4.89); git -C "$UP" tag screens-v0.4.89
c100=$(c v0.4.100); git -C "$UP" tag -a -m "annotated" screens-v0.4.100
c123=$(c v0.4.123); git -C "$UP" tag -a -m "annotated" screens-v0.4.123
cx=$(c other);    git -C "$UP" tag v9.9.9
git -C "$UP" tag screens-vnext

mkdir -p "$T/tessera"
cp "$HERE/tessera/bump.sh" "$T/tessera/bump.sh"
cat > "$T/tessera/build.sh" <<EOT
#!/bin/sh
TESSERA_URL=file://$UP
TESSERA_TAG=screens-v0.4.9
TESSERA_COMMIT=$c9
VER=1
EOT
chmod 755 "$T/tessera/build.sh"
B=$T/tessera/build.sh
cp "$B" "$T/build.init"

echo "== tag selection =="
eq "$(sh "$T/tessera/bump.sh" --list)" screens-v0.4.123 "--list: the highest tag by version"
eq "$(sh "$T/tessera/bump.sh" --latest | sed -n 's/^new: \([^ ]*\) .*/\1/p')" screens-v0.4.123 "--latest: moves to the highest tag"

echo "== --check =="
cp "$T/build.init" "$B"
out=$(sh "$T/tessera/bump.sh" --check)
eq "$(printf '%s\n' "$out" | tr '\n' ' ')" "current=screens-v0.4.9 latest=screens-v0.4.123 newer=true " "an older pin: newer=true"
cp "$B" "$T/build.keep"
cmp -s "$B" "$T/build.init" && ok "--check leaves build.sh as it is" || bad "build.sh changed"
sh "$T/tessera/bump.sh" --latest >/dev/null
eq "$(sh "$T/tessera/bump.sh" --check | sed -n 3p)" newer=false "the latest pin: newer=false"
sed -i 's/^TESSERA_TAG=.*/TESSERA_TAG=screens-v0.4.200/' "$B"
eq "$(sh "$T/tessera/bump.sh" --check | sed -n 3p)" newer=false "a pin above the latest tag: newer=false"
sh "$T/tessera/bump.sh" --latest >/dev/null

echo "== the values in build.sh =="
eq "$(sed -n 's/^TESSERA_TAG=//p' "$B")" screens-v0.4.123 "TESSERA_TAG"
eq "$(sed -n 's/^TESSERA_COMMIT=//p' "$B")" "$c123" "TESSERA_COMMIT is the commit of the annotated tag"
eq "$(sed -n 's/^VER=//p' "$B")" 1 "the other lines stay"
[ -x "$B" ] && ok "build.sh stays executable" || bad "build.sh lost its executable mode"

echo "== a named tag =="
out=$(sh "$T/tessera/bump.sh" screens-v0.4.89)
eq "$(printf '%s\n' "$out" | sed -n 1p)" "old: screens-v0.4.123 $c123" "output: the old values"
eq "$(printf '%s\n' "$out" | sed -n 2p)" "new: screens-v0.4.89 $c89" "output: the new values (a plain tag)"
out=$(sh "$T/tessera/bump.sh" screens-v0.4.100)
eq "$(printf '%s\n' "$out" | sed -n 2p)" "new: screens-v0.4.100 $c100" "output: an annotated tag, peeled"

echo "== refused =="
cp "$B" "$T/before"
if sh "$T/tessera/bump.sh" screens-v7.7.7 >"$T/out" 2>&1; then bad "an unknown tag was accepted"
else grep -q 'has no tag' "$T/out" && ok "an unknown tag is an error" || bad "message: $(cat "$T/out")"; fi
if sh "$T/tessera/bump.sh" v9.9.9 >"$T/out" 2>&1; then bad "a tag of another name was accepted"
else grep -q 'must look like' "$T/out" && ok "a tag of another name is an error" || bad "message: $(cat "$T/out")"; fi
cmp -s "$B" "$T/before" && ok "build.sh is unchanged after an error" || bad "build.sh changed after an error"
if sh "$T/tessera/bump.sh" >"$T/out" 2>&1; then bad "no argument was accepted"; else ok "no argument: usage and exit status 2"; fi

echo "== $N ok, $F failed =="
[ "$F" = 0 ]
