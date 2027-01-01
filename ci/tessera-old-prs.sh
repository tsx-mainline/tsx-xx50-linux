#!/bin/sh
# Print the numbers of the open pull requests that a new Tessera pull request
# replaces, one on each line. tessera-watch.yml closes them.
#
#   ci/tessera-old-prs.sh <branch>    the branch of the new pull request
#
# A pull request is on the list when all of these are true:
#  - its branch is tessera/screens-v*, and it is not <branch>
#  - the branch is in this repository, not in a fork
#  - GitHub Actions opened it, and each commit is from GitHub Actions. A commit
#    of a person is work on that tag, so that pull request stays open.
# It needs gh (with GH_TOKEN) and jq.
# Env: PRS_JSON  a file with the output of gh pr list, for the test.
set -eu
[ $# = 1 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
if [ -n "${PRS_JSON:-}" ]; then
	prs=$(cat "$PRS_JSON")
else
	# With commits, GitHub refuses a limit of 50 or more (500,000 nodes).
	prs=$(gh pr list --state open --base main --limit 30 \
		--json number,headRefName,isCrossRepository,author,commits)
fi
printf '%s\n' "$prs" | jq -r --arg new "$1" '
	def bot: . == "app/github-actions" or . == "github-actions" or . == "github-actions[bot]";
	sort_by(.number)[]
	| select(.headRefName | startswith("tessera/screens-v"))
	| select(.headRefName != $new)
	| select(.isCrossRepository == false)
	| select(.author.login | bot)
	| select((.commits | length) > 0)
	| select(all(.commits[]; (.authors | length) > 0
		and all(.authors[]; (.login | bot) or .email == "41898282+github-actions[bot]@users.noreply.github.com")))
	| .number'
