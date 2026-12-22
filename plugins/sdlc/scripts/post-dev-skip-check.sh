#!/usr/bin/env bash
# Deterministic post-development diff evaluator for prospective /sdlc:start runs.
#
# Closes the gap where lightweight-no-db could not fire on prospective runs (no commits ahead
# at pre-flight time). Inspects the committed branch diff against --base (when resolved) plus
# staged, unstaged, and untracked files, excluding docs/plans/ and .agents/.
#
# Prints one JSON object on stdout and exits 0 always (exit 2 on unknown flag/missing arg,
# exit 3 if jq is missing).
#
# Usage: post-dev-skip-check.sh [--repo DIR] [--base BRANCH]
set -uo pipefail

usage() {
    echo "usage: post-dev-skip-check.sh [--repo DIR] [--base BRANCH]"
}

repo="."
base=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo)
            [ $# -ge 2 ] || { usage >&2; exit 2; }
            repo="$2"; shift 2 ;;
        --base)
            [ $# -ge 2 ] || { usage >&2; exit 2; }
            base="$2"; shift 2 ;;
        -h|--help)
            usage; exit 0 ;;
        *)
            usage >&2; exit 2 ;;
    esac
done

if ! command -v jq >/dev/null 2>&1; then
    printf '{"error":"jq is required"}\n'
    exit 3
fi

repo_abs=$(cd "$repo" 2>/dev/null && pwd -P) || repo_abs="$repo"

emit_empty() {
    local reason="$1" base_resolved="${2:-false}"
    jq -cn --arg b "$base" --argjson br "$base_resolved" --arg r "$reason" '{
        schema_version: 1,
        base: (if $b == "" then null else $b end),
        base_resolved: $br,
        reason: $r,
        loc_touched: 0,
        changed_files: [],
        has_migrations: false,
        path_hit: null,
        content_hit: null,
        security_critical_paths: false,
        skip_security: false
    }'
    exit 0
}

if [ ! -d "$repo_abs" ]; then
    emit_empty "repo not accessible" false
fi
if ! command -v git >/dev/null 2>&1 || ! git -C "$repo_abs" rev-parse --git-dir >/dev/null 2>&1; then
    emit_empty "git unavailable or not a git repository" false
fi

EMPTY_TREE="4b825dc642cb6eb9a060e54bf8d69288fbee4904"
PATHSPEC=(-- . ':!docs/plans/' ':!.agents/')
PATH_RE='(auth|password|crypt|secret|token|jwt|session|upload|exec|shell|raw|query|fetch|http|storage|serializ|payment|billing|stripe|webhook|oauth|rbac|acl|policy|middleware|migration)'
CONTENT_RE='DB::raw|eval\(|exec\(|shell_exec|child_process|subprocess|pickle|unserialize'

base_resolved=false
if [ -n "$base" ] && git -C "$repo_abs" rev-parse --verify --quiet "$base" >/dev/null 2>&1; then
    base_resolved=true
fi

has_head=false
git -C "$repo_abs" rev-parse --verify --quiet HEAD >/dev/null 2>&1 && has_head=true

# Collect tracked diff without double-counting lines both committed on the branch and edited
# in the working tree: when --base resolves and shares a merge-base with HEAD, diff working
# tree directly against the merge-base.
diff_mode="worktree"
diff_ref=""
if [ "$base_resolved" = true ] && [ "$has_head" = true ]; then
    if mb=$(git -C "$repo_abs" merge-base "$base" HEAD 2>/dev/null) && [ -n "$mb" ]; then
        diff_mode="single"
        diff_ref="$mb"
    else
        diff_mode="triple_plus_wt"
    fi
elif [ "$has_head" = true ]; then
    diff_mode="single"
    diff_ref="HEAD"
else
    diff_mode="single"
    diff_ref="$EMPTY_TREE"
fi

tracked_files=""
tracked_loc=0
content_hit=""

filter_excluded_paths() {
    grep -vE '^(docs/plans/|\.agents/)' || true
}

sum_numstat() {
    awk -F'\t' '
        {
            path = $3
            if (path ~ /^(docs\/plans\/|\.agents\/)/) next
            if ($1 ~ /^[0-9]+$/) i += $1
            if ($2 ~ /^[0-9]+$/) d += $2
        }
        END { print i + d + 0 }
    '
}

first_diff_content_hit() {
    grep '^+' | grep -v '^+++ ' | grep -nE "$CONTENT_RE" | head -1 | cut -c1-160 || true
}

if [ "$diff_mode" = "single" ]; then
    tracked_files=$(git -C "$repo_abs" diff --name-only "$diff_ref" "${PATHSPEC[@]}" 2>/dev/null | filter_excluded_paths)
    tracked_loc=$(git -C "$repo_abs" diff --numstat "$diff_ref" "${PATHSPEC[@]}" 2>/dev/null | sum_numstat)
    content_hit=$(git -C "$repo_abs" diff -U0 "$diff_ref" "${PATHSPEC[@]}" 2>/dev/null | first_diff_content_hit)
else
    f1=$(git -C "$repo_abs" diff --name-only "${base}...HEAD" "${PATHSPEC[@]}" 2>/dev/null | filter_excluded_paths)
    f2=$(git -C "$repo_abs" diff --name-only --cached "${PATHSPEC[@]}" 2>/dev/null | filter_excluded_paths)
    f3=$(git -C "$repo_abs" diff --name-only "${PATHSPEC[@]}" 2>/dev/null | filter_excluded_paths)
    tracked_files=$(printf '%s\n%s\n%s\n' "$f1" "$f2" "$f3")
    l1=$(git -C "$repo_abs" diff --numstat "${base}...HEAD" "${PATHSPEC[@]}" 2>/dev/null | sum_numstat)
    l2=$(git -C "$repo_abs" diff --numstat --cached "${PATHSPEC[@]}" 2>/dev/null | sum_numstat)
    l3=$(git -C "$repo_abs" diff --numstat "${PATHSPEC[@]}" 2>/dev/null | sum_numstat)
    tracked_loc=$(( l1 + l2 + l3 ))
    content_hit=$(git -C "$repo_abs" diff -U0 "${base}...HEAD" "${PATHSPEC[@]}" 2>/dev/null | first_diff_content_hit)
    [ -n "$content_hit" ] || content_hit=$(git -C "$repo_abs" diff -U0 --cached "${PATHSPEC[@]}" 2>/dev/null | first_diff_content_hit)
    [ -n "$content_hit" ] || content_hit=$(git -C "$repo_abs" diff -U0 "${PATHSPEC[@]}" 2>/dev/null | first_diff_content_hit)
fi

# Untracked files (respecting .gitignore, excluding docs/plans/ and .agents/)
untracked_files=$(git -C "$repo_abs" ls-files --others --exclude-standard 2>/dev/null | filter_excluded_paths)
untracked_loc=0
if [ -n "$untracked_files" ]; then
    while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        full="${repo_abs}/${rel}"
        [ -f "$full" ] || continue
        # Best-effort text check: skip binary files containing NUL bytes.
        if LC_ALL=C grep -Iq . "$full" 2>/dev/null; then
            lines=$(awk 'END { print NR + 0 }' "$full" 2>/dev/null || echo 0)
            untracked_loc=$(( untracked_loc + lines ))
            if [ -z "$content_hit" ]; then
                hit=$(grep -nE "$CONTENT_RE" "$full" 2>/dev/null | head -1 | cut -c1-160 || true)
                [ -n "$hit" ] && content_hit="${hit}"
            fi
        fi
    done <<< "$untracked_files"
fi

loc_touched=$(( tracked_loc + untracked_loc ))

files_json=$(printf '%s\n%s\n' "$tracked_files" "$untracked_files" \
    | jq -Rsc 'split("\n") | map(select(length > 0)) | unique | sort')

has_migrations=$(jq -r 'any(.[]; test("(database/migrations|/migrations/)"))' <<< "$files_json")
path_hit=$(jq -r --arg re "$PATH_RE" '[.[] | select(test($re; "i"))] | .[0] // ""' <<< "$files_json")

jq -cn \
    --arg b "$base" \
    --argjson br "$base_resolved" \
    --argjson loc "$loc_touched" \
    --argjson files "$files_json" \
    --argjson mig "$has_migrations" \
    --arg ph "$path_hit" \
    --arg ch "$content_hit" '
    (if $ph == "" then null else $ph end) as $path_hit
    | (if $ch == "" then null else $ch end) as $content_hit
    | ($path_hit != null or $mig) as $sec_paths
    | {
        schema_version: 1,
        base: (if $b == "" then null else $b end),
        base_resolved: $br,
        loc_touched: $loc,
        changed_files: $files,
        has_migrations: $mig,
        path_hit: $path_hit,
        content_hit: $content_hit,
        security_critical_paths: $sec_paths,
        skip_security: ($loc > 0 and $loc < 50 and ($mig | not) and ($sec_paths | not) and $content_hit == null)
    }'
exit 0
