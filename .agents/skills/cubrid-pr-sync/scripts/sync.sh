#!/usr/bin/env bash

set -euo pipefail

readonly ENGINE_UPSTREAM="CUBRID/cubrid"
readonly PUBLIC_TC_REPO="CUBRID/cubrid-testcases"
readonly PRIVATE_TC_REPO="CUBRID/cubrid-testcases-private-ex"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

usage() {
  printf 'Usage: %s <CUBRID-PR-number-or-URL> [public-tc] [private-tc]\n' "${0##*/}" >&2
  exit 2
}

parse_pr_number() {
  local input=$1

  if [[ "$input" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$input"
    return
  fi

  if [[ "$input" =~ ^https://github\.com/[Cc][Uu][Bb][Rr][Ii][Dd]/cubrid/pull/([0-9]+)/?([?#].*)?$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return
  fi

  die "expected a PR number or https://github.com/CUBRID/cubrid/pull/<number>"
}

branch_sha() {
  local repo=$1
  local branch=$2
  gh api "repos/$repo/branches/$branch" --jq '.commit.sha'
}

require_push_access() {
  local repo=$1
  local can_push
  can_push=$(gh api "repos/$repo" --jq '.permissions.push')
  [[ "$can_push" == "true" ]] || die "authenticated user cannot push to $repo"
}

behind_by() {
  local repo=$1
  local develop_sha=$2
  local branch_tip=$3
  gh api "repos/$repo/compare/$develop_sha...$branch_tip" --jq '.behind_by'
}

# The number of files GitHub lists for the merge base of base..head -> head (at most
# 300), then their names (old and new name of a rename).
changed_files() {
  local repo=$1
  local base=$2
  local head=$3
  gh api "repos/$repo/compare/$base...$head" \
    --jq '(.files // [] | length), (.files // [] | .[] | .filename, (.previous_filename // empty))'
}

# A behind branch and develop that changed the same file since their merge base can merge
# cleanly and still not build, or carry one fix twice: the server-side merge pushes before
# anything builds. Print the shared files; return 1 when there are any, or when GitHub's
# 300-file limit hides part of either side.
report_overlap() {
  local label=$1
  local repo=$2
  local branch=$3
  local develop_sha=$4
  local branch_tip=$5
  local behind=$6
  local branch_side develop_side shared

  if [[ "$behind" == "0" ]]; then
    return 0
  fi
  branch_side=$(changed_files "$repo" "$develop_sha" "$branch_tip") \
    || die "cannot list the files $repo:$branch changed"
  develop_side=$(changed_files "$repo" "$branch_tip" "$develop_sha") \
    || die "cannot list the files develop changed in $repo"

  if (( $(head -n 1 <<< "$branch_side") >= 300 || $(head -n 1 <<< "$develop_side") >= 300 )); then
    printf 'OVERLAP  %-10s %s:%s unknown: one side changed 300+ files, more than GitHub lists\n' \
      "$label" "$repo" "$branch"
    return 1
  fi

  shared=$(LC_ALL=C comm -12 <(tail -n +2 <<< "$branch_side" | LC_ALL=C sort -u) \
                             <(tail -n +2 <<< "$develop_side" | LC_ALL=C sort -u))
  if [[ -z "$shared" ]]; then
    return 0
  fi
  printf 'OVERLAP  %-10s %s:%s and develop %s both changed:\n' \
    "$label" "$repo" "$branch" "${develop_sha:0:12}"
  sed 's/^/           /' <<< "$shared"
  return 1
}

merge_develop() {
  local label=$1
  local repo=$2
  local branch=$3
  local develop_sha=$4
  local old_tip=$5
  local behind=$6
  local message=$7
  local new_tip

  if [[ "$behind" == "0" ]]; then
    printf 'SKIPPED  %-10s %s:%s already contains develop %s\n' \
      "$label" "$repo" "$branch" "${develop_sha:0:12}"
    return
  fi

  printf 'MERGING  %-10s %s:%s (%s commit(s) behind)\n' \
    "$label" "$repo" "$branch" "$behind"
  gh api --method POST "repos/$repo/merges" \
    -f base="$branch" \
    -f head="$develop_sha" \
    -f commit_message="$message" \
    --silent || die "merge failed for $repo:$branch; earlier repositories may already be updated"

  new_tip=$(branch_sha "$repo" "$branch")
  printf 'MERGED   %-10s %s -> %s\n' "$label" "${old_tip:0:12}" "${new_tip:0:12}"
}

# A TC branch takes its develop only when the caller names it or its TC PR conflicts (ADR 0093, 2026-12-22): gha-ci
# merges develop into it before it builds. 0: take it; 1: leave it; a conflict cannot be merged here and is reported.
tc_wanted() {
  local label=$1 repo=$2 branch=$3 behind=$4 wanted=$5
  local mergeable="" try

  [[ " $wanted " == *" $label "* ]] && return 0
  for try in 1 2 3 4 5; do
    mergeable=$(gh pr list -R "$repo" --head "$branch" --state open --json mergeable --jq '.[0].mergeable // "NO_PR"') \
      || die "cannot read the TC PR of $repo:$branch"
    [[ "$mergeable" == "UNKNOWN" ]] || break
    sleep 3
  done
  case "$mergeable" in
    CONFLICTING)
      printf 'CONFLICT %-10s %s:%s conflicts with develop\n' "$label" "$repo" "$branch"
      return 0 ;;
    UNKNOWN) die "GitHub has not computed whether $repo:$branch conflicts; rerun" ;;
  esac
  printf 'LEFT     %-10s %s:%s (%s commit(s) behind, no conflict)\n' "$label" "$repo" "$branch" "$behind"
  return 1
}

verify_contains_develop() {
  local label=$1
  local repo=$2
  local branch=$3
  local develop_sha=$4
  local current_tip current_behind

  current_tip=$(branch_sha "$repo" "$branch")
  current_behind=$(behind_by "$repo" "$develop_sha" "$current_tip")
  [[ "$current_behind" == "0" ]] || die "$repo:$branch does not contain pinned develop $develop_sha"
  printf 'VERIFIED %-10s head=%s develop=%s\n' \
    "$label" "${current_tip:0:12}" "${develop_sha:0:12}"
}

main() {
  [[ $# -ge 1 ]] || usage
  local wanted="${*:2}" name take_public=0 take_private=0
  for name in $wanted; do [[ "$name" == public-tc || "$name" == private-tc ]] || usage; done

  local pr_number pr_fields state base_ref engine_repo engine_branch pr_url tc_branch
  local engine_develop public_develop private_develop
  local engine_tip public_tip private_tip
  local engine_behind public_behind private_behind
  local overlap=0
  local -a fields

  pr_number=$(parse_pr_number "$1")
  command -v gh >/dev/null 2>&1 || die "gh is required"

  pr_fields=$(gh api "repos/$ENGINE_UPSTREAM/pulls/$pr_number" \
    --jq '.state, .base.ref, (.head.repo.full_name // ""), .head.ref, .html_url') \
    || die "cannot read $ENGINE_UPSTREAM PR #$pr_number"
  mapfile -t fields <<< "$pr_fields"
  state=${fields[0]:-}
  base_ref=${fields[1]:-}
  engine_repo=${fields[2]:-}
  engine_branch=${fields[3]:-}
  pr_url=${fields[4]:-}

  [[ "$state" == "open" ]] || die "$pr_url is not open"
  [[ "$base_ref" == "develop" ]] || die "$pr_url targets '$base_ref', not 'develop'"
  [[ -n "$engine_repo" ]] || die "$pr_url has no accessible head repository"

  tc_branch="tc/pr-$pr_number"

  printf 'Preflight: %s\n' "$pr_url"
  require_push_access "$engine_repo"
  require_push_access "$PUBLIC_TC_REPO"
  require_push_access "$PRIVATE_TC_REPO"

  engine_develop=$(branch_sha "$ENGINE_UPSTREAM" develop)
  public_develop=$(branch_sha "$PUBLIC_TC_REPO" develop)
  private_develop=$(branch_sha "$PRIVATE_TC_REPO" develop)
  engine_tip=$(branch_sha "$engine_repo" "$engine_branch")
  public_tip=$(branch_sha "$PUBLIC_TC_REPO" "$tc_branch")
  private_tip=$(branch_sha "$PRIVATE_TC_REPO" "$tc_branch")

  engine_behind=$(behind_by "$engine_repo" "$engine_develop" "$engine_tip")
  public_behind=$(behind_by "$PUBLIC_TC_REPO" "$public_develop" "$public_tip")
  private_behind=$(behind_by "$PRIVATE_TC_REPO" "$private_develop" "$private_tip")

  printf 'Pinned develop: engine=%s public-tc=%s private-tc=%s\n' \
    "${engine_develop:0:12}" "${public_develop:0:12}" "${private_develop:0:12}"

  if tc_wanted public-tc "$PUBLIC_TC_REPO" "$tc_branch" "$public_behind" "$wanted"; then take_public=1; fi
  if tc_wanted private-tc "$PRIVATE_TC_REPO" "$tc_branch" "$private_behind" "$wanted"; then take_private=1; fi

  report_overlap engine "$engine_repo" "$engine_branch" "$engine_develop" "$engine_tip" "$engine_behind" \
    || overlap=1
  (( ! take_public )) || report_overlap public-tc "$PUBLIC_TC_REPO" "$tc_branch" "$public_develop" "$public_tip" "$public_behind" \
    || overlap=1
  (( ! take_private )) || report_overlap private-tc "$PRIVATE_TC_REPO" "$tc_branch" "$private_develop" "$private_tip" "$private_behind" \
    || overlap=1
  if (( overlap )); then
    printf 'STOPPED: nothing was merged. Merge locally against these develop tips, build and gate,\n' >&2
    printf 'push, then rerun to verify: engine=%s public-tc=%s private-tc=%s\n' \
      "$engine_develop" "$public_develop" "$private_develop" >&2
    exit 3
  fi

  merge_develop engine "$engine_repo" "$engine_branch" "$engine_develop" "$engine_tip" "$engine_behind" \
    "Merge CUBRID/develop into $engine_branch"
  (( ! take_public )) || merge_develop public-tc "$PUBLIC_TC_REPO" "$tc_branch" "$public_develop" "$public_tip" "$public_behind" \
    "Merge develop into $tc_branch"
  (( ! take_private )) || merge_develop private-tc "$PRIVATE_TC_REPO" "$tc_branch" "$private_develop" "$private_tip" "$private_behind" \
    "Merge develop into $tc_branch"

  verify_contains_develop engine "$engine_repo" "$engine_branch" "$engine_develop"
  (( ! take_public )) || verify_contains_develop public-tc "$PUBLIC_TC_REPO" "$tc_branch" "$public_develop"
  (( ! take_private )) || verify_contains_develop private-tc "$PRIVATE_TC_REPO" "$tc_branch" "$private_develop"
  printf 'DONE: branches are synchronized; CI completion was not awaited.\n'
}

main "$@"
