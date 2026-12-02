#!/usr/bin/env bash
# Tests for scripts/ci/pair-branch.sh (PAC-127, PAC-165). No network: they call
# the pure decision function. Run: bash scripts/ci/pair-branch.test.sh
# This file is identical in Enach/clockwise-like and Enach/smart-calendar-flow.
set -uo pipefail
# shellcheck source-path=SCRIPTDIR source=pair-branch.sh
. "$(dirname "${BASH_SOURCE[0]}")/pair-branch.sh"

fails=0 runs=0
# expect NAME WANT_REF BRANCH NAMES_OK NAMES PRS_OK PRS
expect() {
  local name=$1 want=$2 out got; shift 2
  runs=$((runs + 1))
  out=$(pair_decide "$@" other)
  got=$(printf '%s\n' "$out" | sed -n 's/^ref=//p')
  if [ "$got" = "$want" ]; then echo "ok   $name -> $got"
  else fails=$((fails + 1)); echo "FAIL $name: want $want, got $got"; printf '     %s\n' "$out"; fi
}
# check NAME PATTERN BRANCH NAMES_OK NAMES PRS_OK PRS: the log has a line matching PATTERN (grep -E).
check() {
  local name=$1 pat=$2 out; shift 2
  runs=$((runs + 1))
  out=$(pair_decide "$@" other)
  if grep -qE -- "$pat" <<<"$out"; then echo "ok   $name"
  else fails=$((fails + 1)); echo "FAIL $name: no line matching $pat"; printf '     %s\n' "$out"; fi
}
L() { printf '%s\n' "$@"; }  # newline-separated list
P() { local r; for r in "$@"; do printf '%s\t%s\n' "${r%%|*}" "${r#*|}"; done; }  # open PRs: "head|title" -> "head<TAB>title"

# Rules 1 and 2 (PAC-127): no pac-N -> main; an exact-name branch wins.
expect "exact match with an open PR" factory/pac-127 \
  factory/pac-127 1 "$(L main factory/pac-127 factory/pac-127-b1)" 1 "$(P 'factory/pac-127|[PAC-127] a' 'factory/pac-127-b1|[PAC-127] b')"
expect "exact match without a PR" factory/pac-127 \
  factory/pac-127 1 "$(L main factory/pac-127 factory/pac-127-obs)" 1 "$(P 'factory/pac-127-obs|[PAC-127] obs')"
expect "exact match, open PRs unknown" factory/pac-127 \
  factory/pac-127 1 "$(L main factory/pac-127)" 0 ""
expect "exact match beats a single [PAC-N] title" factory/pac-127 \
  factory/pac-127 1 "$(L main factory/pac-127 codeden/pac-127-x-ab12)" 1 "$(P 'codeden/pac-127-x-ab12|[PAC-127] x')"
expect "no pac-N in the name -> main" main \
  dependabot/npm/vite-6 1 "$(L main dependabot/npm/vite-6)" 1 "$(P 'dependabot/npm/vite-6|Bump vite')"
expect "case-insensitive: PAC-127 vs pac-127" factory/pac-127 \
  Factory/PAC-127 1 "$(L main factory/pac-127)" 1 "$(P 'factory/pac-127|[PAC-127] a')"
expect "case-insensitive: exact spelling preferred" Factory/PAC-127 \
  Factory/PAC-127 1 "$(L factory/pac-127 Factory/PAC-127)" 1 ""
expect "case-insensitive: open PR beats spelling" factory/pac-127 \
  Factory/PAC-127 1 "$(L factory/pac-127 Factory/PAC-127)" 1 "$(P 'factory/pac-127|[PAC-127] a')"
expect "branch list unreadable -> main" main \
  factory/pac-127 0 "" 1 "$(P 'factory/pac-127|[PAC-127] a')"
expect "regex characters are literal" main \
  factory/pac-127.x 1 "$(L factory/pac-127ax)" 1 ""

check "codeden branch without pac-N: notice" '^::notice::codeden/take-over-28f8 has no pac-N' \
  codeden/take-over-28f8 1 "$(L main)" 1 "$(P 'codeden/x|[PAC-163] x')"
expect "codeden branch without pac-N -> main" main \
  codeden/take-over-28f8 1 "$(L main)" 1 "$(P 'codeden/x|[PAC-163] x')"
expect "a later whole-token pac-N in the head ref still counts" fix/xpac-165-then-pac-165 \
  codeden/pac-165-a-1 1 "$(L main)" 1 "$(P 'fix/xpac-165-then-pac-165|untagged')"
expect "PR list readable but empty -> main" main \
  codeden/pac-165-a-1 1 "$(L main)" 1 ""

# Rule 3 (PAC-165): exactly one open PR titled [PAC-N].
expect "single [PAC-N] title (CodeDen names differ)" codeden/pac-165-contract-web-9f3a \
  codeden/pac-165-contract-api-1b2c 1 "$(L main codeden/pac-165-contract-web-9f3a codeden/other-77)" \
  1 "$(P 'codeden/pac-165-contract-web-9f3a|[PAC-165] Contract (web): regenerate' 'codeden/other-77|[PAC-99] other')"
expect "title match is case-insensitive, leading blanks ignored" codeden/web-half-9f3a \
  codeden/pac-165-x-1b2c 1 "$(L main codeden/web-half-9f3a)" 1 "$(P 'codeden/web-half-9f3a|  [pac-165] web half')"
expect "title only counts at the start" main \
  codeden/pac-165-x-1b2c 1 "$(L main fix/thing)" 1 "$(P 'fix/thing|Follow-up to [PAC-165]')"
expect "title beats a single head-ref match" codeden/titled-1 \
  codeden/pac-165-x-1b2c 1 "$(L main codeden/titled-1 codeden/pac-165-y-2)" \
  1 "$(P 'codeden/titled-1|[PAC-165] titled' 'codeden/pac-165-y-2|untitled half')"

# Rule 4: no [PAC-N] title; exactly one open PR with pac-N in its branch name.
expect "single head-ref match" codeden/pac-165-web-9f3a \
  codeden/pac-165-api-1b2c 1 "$(L main codeden/pac-165-web-9f3a)" 1 "$(P 'codeden/pac-165-web-9f3a|Regenerate the client')"
expect "head-ref match is case-insensitive" Feat/PAC-165 \
  codeden/pac-165-api-1b2c 1 "$(L main Feat/PAC-165)" 1 "$(P 'Feat/PAC-165|no tag')"
# A lone sibling batch with an open PR is now picked (rule 4); several are not.
expect "lone sibling with an open PR -> that PR" factory/pac-50 \
  impl/pac-50 1 "$(L main factory/pac-50)" 1 "$(P 'factory/pac-50|no tag')"

# Ambiguous -> main, with a warning naming the candidates (never a guess).
expect "two [PAC-N] titles -> main" main \
  codeden/pac-122-sf-016-1 1 "$(L main codeden/a-1 codeden/b-2)" 1 "$(P 'codeden/a-1|[PAC-122] SF-016 (web)' 'codeden/b-2|[PAC-122] SF-079 (web)')"
check "two [PAC-N] titles: warning lists both" '^::warning::2 open other PRs are titled \[PAC-122\] \(codeden/a-1 codeden/b-2\)' \
  codeden/pac-122-sf-016-1 1 "$(L main codeden/a-1 codeden/b-2)" 1 "$(P 'codeden/a-1|[PAC-122] SF-016 (web)' 'codeden/b-2|[PAC-122] SF-079 (web)')"
expect "two [PAC-N] titles, one head-ref match: still main" main \
  codeden/pac-122-x-1 1 "$(L main codeden/a-1 codeden/b-2)" 1 "$(P 'codeden/a-1|[PAC-122] a' 'codeden/b-2|[PAC-122] b' 'codeden/pac-122-c-3|c')"
# PAC-122: api factory/pac-122-b0 merged and deleted, two sibling batches open.
expect "two sibling batch branches -> main" main \
  factory/pac-122-b0 1 "$(L main factory/pac-122-obs factory/pac-122-b1)" 1 "$(P 'factory/pac-122-obs|obs' 'factory/pac-122-b1|b1')"
check "two head-ref matches: warning lists both" '^::warning::2 open other PRs have pac-122 in their branch name \(factory/pac-122-b1 factory/pac-122-obs\)' \
  factory/pac-122-b0 1 "$(L main factory/pac-122-obs factory/pac-122-b1)" 1 "$(P 'factory/pac-122-obs|obs' 'factory/pac-122-b1|b1')"

# A different N is ignored, in titles and in branch names.
expect "pac-12 is not pac-127 (branch names)" main \
  factory/pac-12 1 "$(L main factory/pac-127 factory/pac-12-b0)" 1 "$(P 'factory/pac-127|untagged')"
expect "[PAC-12] does not match [PAC-127] or [PAC-1]" main \
  codeden/pac-12-x-1 1 "$(L main codeden/a codeden/b)" 1 "$(P 'codeden/a|[PAC-127] a' 'codeden/b|[PAC-1] b' 'codeden/xpac-12-c|c')"

# The open-PR list cannot be read: no exact name -> main, with a warning.
expect "PR list unreadable -> main" main \
  codeden/pac-165-x-1 1 "$(L main codeden/pac-165-web-2)" 0 ""
check "PR list unreadable: warning" '^::warning::could not list open other PRs, so no PR titled \[PAC-165\]' \
  codeden/pac-165-x-1 1 "$(L main codeden/pac-165-web-2)" 0 ""

# The decision log lines are kept.
log=$(pair_decide factory/pac-122-b0 1 "$(L factory/pac-122-obs)" 1 "$(P 'factory/pac-122-obs|[PAC-9] x')" web)
runs=$((runs + 1))
if grep -q '^candidates for factory/pac-122-b0: ' <<<"$log" && grep -q '^open web PRs titled \[PAC-122\]: ' <<<"$log"; then
  echo "ok   decision log lines"
else fails=$((fails + 1)); echo "FAIL decision log lines:"; printf '     %s\n' "$log"; fi

echo "$((runs - fails))/$runs passed"
[ "$fails" -eq 0 ]
