#!/usr/bin/env bash
# PreInvocation hook (parent orchestrator): when one or more SDLC phase subagents
# have completed since the last parent invocation, inject their measured usage
# records, running totals, cost-cap warning (when exceeded), and any stack
# post_check diagnostics via injectSteps.
#
# Why PreInvocation instead of PostToolUse:
#   In Antigravity, invoke_subagent returns immediately (background launch), and
#   the parent wakes reactively when subagents finish. When the parent wakes,
#   PreInvocation fires — by that point each finished subagent's Stop hook has
#   already written its `stop` and `post_check` rows to _usage.jsonl.
#
# Deduplication: tracks reported agent_ids in artifactDirectoryPath/scratch/
#   .sdlc-reported-agents.txt (falling back to .agents/.sdlc-reported-agents.txt)
#   so each completed dispatch is injected into the parent exactly once.
set -uo pipefail

COMPACT_BUDGET_TOKENS=3000
POST_CHECK_MAX_CHARS=6000

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"
REPORT="${HOOK_DIR}/../scripts/usage-report.sh"

quiet() { printf '{}\n'; exit 0; }

payload=$(cat 2>/dev/null) || quiet
[ -n "$payload" ] || quiet
command -v jq >/dev/null 2>&1 || quiet
[ -f "$REPORT" ] || quiet
[ "$(json_get "$payload" "hookEventName")" = "PreInvocation" ] || quiet

# Never run inside a phase subagent
is_subagent_payload "$payload" && quiet

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || quiet
slug=$(json_get "$state" "task_slug")
[ -n "$slug" ] || quiet

log="${root}/docs/plans/${slug}/_usage.jsonl"
[ -f "$log" ] || quiet

art_dir=$(json_get "$payload" "artifactDirectoryPath")
if [ -n "$art_dir" ]; then
    mkdir -p "${art_dir}/scratch" 2>/dev/null || true
    cursor_file="${art_dir}/scratch/.sdlc-reported-${slug}.txt"
else
    cursor_file="${root}/docs/plans/${slug}/.reported-agents.txt"
fi
touch "$cursor_file" 2>/dev/null || quiet
stat_file="${cursor_file}.stat"
checks_file="${cursor_file}.checks"

# Fast mtime/size short-circuit so unchanged logs skip usage-report.sh
log_stat=$(stat -c '%s:%Y' "$log" 2>/dev/null || stat -f '%z:%m' "$log" 2>/dev/null || echo "")
if [ -n "$log_stat" ] && [ -f "$stat_file" ] && [ "$(cat "$stat_file" 2>/dev/null)" = "$log_stat" ]; then
    quiet
fi
save_stat() {
    [ -n "$log_stat" ] && printf '%s' "$log_stat" > "$stat_file" 2>/dev/null || true
}

report=$(bash "$REPORT" "$slug" --project-root "$root" 2>/dev/null) || quiet
[ -n "$report" ] || quiet

# Find completed/unmeasured non-nested dispatches keyed by agent_id|turns|completed_at
# so resumed idle subagents (send_message) with new turns/completed_at are reported again.
new_keys=$(printf '%s' "$report" | jq -r '
    [ .dispatches[]
      | select((.nested | not) and (.status == "completed" or .status == "unmeasured") and (.agent_id != null))
      | "\(.agent_id)|\(.turns // 0)|\(.completed_at // "")" ] | unique[]' 2>/dev/null)
if [ -z "$new_keys" ]; then
    save_stat
    quiet
fi

unreported=()
while IFS= read -r key; do
    [ -n "$key" ] || continue
    grep -qxF "$key" "$cursor_file" 2>/dev/null || unreported+=("$key")
done <<<"$new_keys"
if [ "${#unreported[@]}" -eq 0 ]; then
    save_stat
    quiet
fi

unreported_json=$(printf '%s\n' "${unreported[@]}" | jq -R . | jq -sc .)
unreported_ids_json=$(printf '%s\n' "${unreported[@]}" | sed 's/|.*//' | jq -R . | jq -sc 'unique')

text=$(printf '%s' "$report" | jq -r \
    --argjson keys "$unreported_json" --argjson state "$state" --argjson budget "$COMPACT_BUDGET_TOKENS" '
    def nz: if . == null then "—" else tostring end;
    def money: if . == null then "—" else "$" + (tostring) end;
    def total_in:
      if .input_tokens == null then "—"
      else (.input_tokens + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)) | tostring
      end;
    ([ .dispatches[] | select(("\(.agent_id)|\(.turns // 0)|\(.completed_at // "")") as $k | $keys | index($k) != null) ]) as $new
    | if ($new | length) == 0 then empty else
      ($new[] |
        "SDLC telemetry for \(.description // .agent_type): usage_source=\(.status | if . == "completed" then "measured" else . end) model_id=\(.model | nz) input=\(total_in) (cache_read=\(.cache_read_input_tokens | nz)) output=\(.output_tokens | nz) turns=\(.turns | nz) cost_usd=\(.cost_usd | nz) pricing_note=\(.pricing_note | nz)",
        (if ((.last_message_chars // 0) / 4 | floor) > $budget
         then "compact_handoff_violation: true (~\((.last_message_chars / 4) | floor) tokens > \($budget))" else empty end)
      ),
      ("Running total: phases=\(.total_cost_usd | money) nested=\(.nested_cost_usd | money) input=\((.totals.input_tokens // 0) + (.totals.cache_creation_input_tokens // 0) + (.totals.cache_read_input_tokens // 0)) output=\(.totals.output_tokens // 0) (measured rows only)"),
      (($state.max_total_cost_usd) as $cap
       | if ($cap | type) == "number" and .total_cost_usd > $cap then
           ([ $state.resolved_phases[]?[]? ]
            | map(select(. as $p
                         | [ ($state.phase_status // {}) | to_entries[]
                             | select((.key | split("/")[0]) == $p)
                             | select(.value | IN("completed","skipped","skipped-cost-cap") | not) ]
                         | length > 0))
            | join(", ")) as $remaining
           | "💸 Cost cap exceeded for workflow '\''\($state.active_workflow // "default")'\''\n   Cap: $\($cap)   Spent so far: $\(.total_cost_usd)\n   Remaining phases: \(if $remaining == "" then "none" else $remaining end)\nAsk the user: continue / stop here (SKILL.md 3d-3)."
         else empty end)
    end' 2>/dev/null)
if [ -z "$text" ]; then
    save_stat
    quiet
fi

# Append unseen post_check diagnostics logged by stack Stop hooks for these agent_ids
touch "$checks_file" 2>/dev/null || true
seen_checks_json=$(jq -R 'select(length > 0)' "$checks_file" 2>/dev/null | jq -sc . || echo '[]')
new_checks_json=$(jq -R 'fromjson? // empty' "$log" 2>/dev/null \
    | jq -sc --argjson ids "$unreported_ids_json" --argjson seen "$seen_checks_json" '
        [.[] | select(.event == "post_check" and (.agent_id as $id | $ids | index($id) != null))
         | {key: "\(.agent_id)|\(.ts // "")", message: (.message // "")}
         | select(.key as $k | $seen | index($k) == null)]' 2>/dev/null || echo '[]')
checks=$(printf '%s' "$new_checks_json" | jq -r --argjson max "$POST_CHECK_MAX_CHARS" '
    [.[].message | select(length > 0)]
    | join("\n\n")
    | if length > $max then .[0:$max] + "\n… truncated; re-run the check for the rest." else . end' 2>/dev/null)
new_check_keys=$(printf '%s' "$new_checks_json" | jq -r '[.[].key] | unique[]' 2>/dev/null || true)

[ -z "$checks" ] || text="${text}

${checks}"

# Persist reported dispatch keys, post_check keys, and log stat
printf '%s\n' "${unreported[@]}" >> "$cursor_file" 2>/dev/null || true
[ -z "$new_check_keys" ] || printf '%s\n' "$new_check_keys" >> "$checks_file" 2>/dev/null || true
save_stat

emit_system_message_step "$text"
exit 0
