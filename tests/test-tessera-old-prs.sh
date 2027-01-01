#!/bin/sh
# Test of ci/tessera-old-prs.sh (the older pull requests that the workflow
# tessera-watch.yml closes), on made-up pull request lists. It needs sh and jq.
# Run it with: sh tests/test-tessera-old-prs.sh (or busybox sh).
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
BOT='{"login":"github-actions[bot]","email":"41898282+github-actions[bot]@users.noreply.github.com"}'
MAN='{"login":"someone","email":"someone@example.invalid"}'
# pr NUMBER BRANCH FORK AUTHOR COMMIT-AUTHOR...: one pull request
pr() {
	printf '{"number":%s,"headRefName":"%s","isCrossRepository":%s,"author":{"login":"%s"},"commits":[' "$1" "$2" "$3" "$4"
	shift 4; sep=
	for a in "$@"; do printf '%s{"authors":[%s]}' "$sep" "$a"; sep=,; done
	printf ']}'
}
# check NAME WANT PR...: the list for the new branch tessera/screens-v0.4.140
check() {
	name=$1 want=$2; shift 2
	{ printf '['; sep=; for p in "$@"; do printf '%s%s' "$sep" "$p"; sep=,; done; printf ']'; } > "$T/prs.json"
	got=$(PRS_JSON=$T/prs.json sh "$HERE/ci/tessera-old-prs.sh" tessera/screens-v0.4.140 | tr '\n' ' ')
	if [ "$got" = "$want" ]; then N=$((N + 1)); echo "  ok: $name"
	else F=$((F + 1)); echo "  FAIL: $name (got '$got', want '$want')"; fi
}
A=app/github-actions
new=$(pr 9 tessera/screens-v0.4.140 false $A "$BOT")
old=$(pr 8 tessera/screens-v0.4.139 false $A "$BOT")
older=$(pr 7 tessera/screens-v0.4.137 false $A "$BOT")

check "no pull request" ""
check "only the new one" "" "$new"
check "the older ones, not the new one" "7 8 " "$new" "$old" "$older"
check "a branch of another name stays" "8 " "$new" "$old" "$(pr 5 ci/0.3.16 false $A "$BOT")"
check "a tessera branch without a tag stays" "" "$(pr 5 tessera/fix false $A "$BOT")"
check "a fork stays" "" "$(pr 5 tessera/screens-v0.4.131 true $A "$BOT")"
check "a pull request of a person stays" "" "$(pr 5 tessera/screens-v0.4.131 false someone "$BOT")"
check "a commit of a person keeps it open" "8 " "$old" "$(pr 5 tessera/screens-v0.4.131 false $A "$BOT" "$MAN")"
check "no commit data keeps it open" "" "$(pr 5 tessera/screens-v0.4.131 false $A)"

echo "== $N ok, $F failed =="
[ "$F" = 0 ]
