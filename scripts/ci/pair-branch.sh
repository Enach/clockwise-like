#!/usr/bin/env bash
# Which branch of the other repo does this CI run pair with? (PAC-127, PAC-165)
#
# The rule, in this order:
#   1. no pac-N in this branch's name                  -> main
#   2. the other repo has a branch with exactly this name (compared
#      case-insensitively); one with an open PR wins   -> that branch
#   3. the other repo has exactly one open PR whose title starts with
#      "[PAC-N]" (same N, case-insensitive)            -> that PR's branch
#   4. no such title; exactly one open PR whose branch name contains pac-N
#      as a whole token (pac-12 is not pac-127)        -> that PR's branch
#   5. otherwise                                       -> main
# Several candidates in 3 or 4 is never guessed between: the step warns,
# lists them, and uses main. Guessing is the PAC-127 hazard: a sibling batch
# such as factory/pac-122-obs checked against factory/pac-122-b0 is the
# wrong half. Rules 3 and 4 exist for CodeDen (PAC-165), whose branches are
# codeden/<slug>-<id>: the two halves of a paired change never share a name.
# They do pick a single unrelated open PR that shares the pac-N, so keep one
# [PAC-N] pair in flight at a time (docs/factory/README.md, "Paired branches").
#
# This file is identical in Enach/clockwise-like and Enach/smart-calendar-flow.
# Tests: scripts/ci/pair-branch.test.sh (run by CI right before the pairing).
#
# Usage in CI:  OTHER=owner/repo LABEL=web|api BRANCH=... GH_TOKEN=... \
#               bash scripts/ci/pair-branch.sh
# Writes ref=<branch> to $GITHUB_OUTPUT (when set) and logs the decision.

# pair_decide BRANCH NAMES_OK NAMES PRS_OK PRS LABEL
#   NAMES_OK/PRS_OK: 1 when the list could be read, 0 when not.
#   NAMES: the other repo's branch names (newline-separated).
#   PRS: its open PRs, one per line: "<head ref><TAB><title>".
#   Prints log lines, then "ref=<ref>" and "why=<why>" as the last two lines.
#   Pure: no network, no globals.
pair_decide() {
  local branch=$1 names_ok=$2 names=$3 prs_ok=$4 prs=$5 label=${6:-other}
  local t tag m o heads by_title by_head n ref=main why
  t=$(grep -oiE -- 'pac-[0-9]+' <<<"$branch" | head -1 | tr '[:upper:]' '[:lower:]' || true)
  tag=$(printf '%s' "$t" | tr '[:lower:]' '[:upper:]')
  heads=$(printf '%s\n' "$prs" | awk -F'\t' 'NF && $1 != "" {print $1}' || true)
  if [ -z "$t" ]; then
    why="no pac-N in branch name"
    case "$branch" in codeden/*)
      echo "::notice::$branch has no pac-N, so no [PAC-N] PR of the $label repo can be looked for; using main (a paired change needs pac-N in the branch name)" ;;
    esac
  elif [ "$names_ok" != 1 ]; then
    why="could not list $label branches"
    echo "::warning::could not list $label branches; using main"
  else
    # Exact name, case-insensitive (as the pac-N match always was).
    m=$(printf '%s\n' "$names" | awk -v b="$branch" 'NF && tolower($0) == tolower(b)' || true)
    o=""
    if [ -n "$m" ]; then
      if [ "$prs_ok" = 1 ]; then
        o=$(printf '%s\n' "$m" | grep -xF -f <(printf '%s\n' "$heads") -- || true)
      else
        echo "::warning::could not list open $label PRs; pairing by exact branch name only (no open-PR preference)"
      fi
    fi
    echo "candidates for $branch: $(printf '%s\n' "$m" | paste -sd' ' -) | with an open PR: $(printf '%s\n' "$o" | paste -sd' ' -)"
    if [ -n "$o" ]; then
      ref=$(_pair_pick "$branch" "$o") why="same name as this branch, with an open PR"
    elif [ -n "$m" ]; then
      ref=$(_pair_pick "$branch" "$m") why="same name as this branch, no open PR"
    elif [ "$prs_ok" != 1 ]; then
      why="no $label branch named $branch, and could not list open $label PRs"
      echo "::warning::could not list open $label PRs, so no PR titled [$tag] could be looked for; using main"
    else
      by_title=$(_pair_by_title "$t" "$prs")
      by_head=""
      if [ -z "$by_title" ]; then by_head=$(_pair_by_head "$t" "$heads"); fi
      echo "open $label PRs titled [$tag]: $(printf '%s\n' "$by_title" | paste -sd' ' -) | with $t in the branch name: $(printf '%s\n' "$by_head" | paste -sd' ' -)"
      if [ -n "$by_title" ]; then
        n=$(($(printf '%s\n' "$by_title" | wc -l)))
        if [ "$n" -eq 1 ]; then
          ref=$by_title why="the only open $label PR titled [$tag]"
        else
          why="$n open $label PRs titled [$tag], not guessing"
          echo "::warning::$n open $label PRs are titled [$tag] ($(printf '%s\n' "$by_title" | paste -sd' ' -)); not guessing which one pairs with $branch, using main"
        fi
      elif [ -n "$by_head" ]; then
        n=$(($(printf '%s\n' "$by_head" | wc -l)))
        if [ "$n" -eq 1 ]; then
          ref=$by_head why="the only open $label PR with $t in its branch name"
        else
          why="$n open $label PRs with $t in the branch name, not guessing"
          echo "::warning::$n open $label PRs have $t in their branch name ($(printf '%s\n' "$by_head" | paste -sd' ' -)); not guessing which one pairs with $branch, using main"
        fi
      else
        why="no $label branch named $branch and no open $label PR for $tag"
      fi
    fi
  fi
  echo "ref=$ref"
  echo "why=$why"
}

# Several names equal ignoring case: the exact spelling, else the first sorted.
_pair_pick() {
  if printf '%s\n' "$2" | grep -qxF -- "$1"; then printf '%s\n' "$1"
  else printf '%s\n' "$2" | LC_ALL=C sort | head -1; fi
}

# Head refs of the PRs whose title starts with "[pac-N]" (case-insensitive;
# leading blanks ignored). $1 is the lower-case pac-N.
_pair_by_title() {
  printf '%s\n' "$2" | awk -v want="[$1]" '
    { i = index($0, "\t"); if (i < 2) next
      head = substr($0, 1, i - 1); title = tolower(substr($0, i + 1))
      sub(/^[ \t]+/, "", title)
      if (index(title, want) == 1) print head }' | LC_ALL=C sort -u
}

# Head refs that contain pac-N as a whole token: not preceded or followed by a
# letter or digit, so pac-12 does not match pac-127 or xpac-12.
_pair_by_head() {
  printf '%s\n' "$2" | awk -v t="$1" '
    NF { s = tolower($0)
         while ((i = index(s, t)) > 0) {
           before = (i == 1) ? "" : substr(s, i - 1, 1)
           after = substr(s, i + length(t), 1)
           if (before !~ /[a-z0-9]/ && after !~ /[a-z0-9]/) { print; break }
           s = substr(s, i + 1); } }' | LC_ALL=C sort -u
}

pair_main() {
  : "${OTHER:?OTHER=owner/repo required}" "${BRANCH:?BRANCH required}"
  local label=${LABEL:-$OTHER} names prs names_ok=0 prs_ok=0 out ref why
  if names=$(gh api --paginate "repos/$OTHER/branches?per_page=100" --jq '.[].name'); then names_ok=1; fi
  # Open PRs from the repo itself (head.repo is null for a deleted fork;
  # owner/repo names are case-insensitive), as "<head ref><TAB><title>".
  if prs=$(gh api --paginate "repos/$OTHER/pulls?state=open&per_page=100" \
      --jq '.[] | select((.head.repo.full_name // "" | ascii_downcase) == ("'"$OTHER"'" | ascii_downcase)) | .head.ref + "\t" + (.title | gsub("[\\t\\r\\n]"; " "))'); then
    prs_ok=1
  fi
  out=$(pair_decide "$BRANCH" "$names_ok" "$names" "$prs_ok" "$prs" "$label")
  printf '%s\n' "$out" | head -n -2
  ref=$(printf '%s\n' "$out" | tail -2 | sed -n 's/^ref=//p')
  why=$(printf '%s\n' "$out" | tail -1 | sed 's/^why=//')
  [ -n "${GITHUB_OUTPUT:-}" ] && echo "ref=$ref" >> "$GITHUB_OUTPUT"
  echo "$label ref: $ref ($why)"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  pair_main
fi
