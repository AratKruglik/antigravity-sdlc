#!/usr/bin/env bash
# SessionStart hook: remind a session when a fresh v2 SDLC run is in progress.
# Silent ({}) in subagents and in all projects without a fresh .agents/.sdlc-run-active.json.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

quiet() { printf '{}\n'; exit 0; }

payload=$(cat 2>/dev/null) || quiet
[ -n "$payload" ] || quiet
command -v jq >/dev/null 2>&1 || quiet
[ "$(json_get "$payload" "hookEventName")" = "SessionStart" ] || quiet

# Never inject into phase subagents
last_input=$(json_get "$payload" "lastUserInput")
[ -z "$(extract_trailer_field "$last_input" "dispatch_agent")" ] || quiet

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || quiet

text=$(printf '%s' "$state" | jq -r '
    select((.schema_version // 1) >= 2)
    | (.phase_status // {}) as $ps
    | ($ps | length) as $total
    | ([ $ps | to_entries[] | select(.value | IN("completed","skipped","skipped-cost-cap")) ] | length) as $done
    | ([ $ps | to_entries[] | select(.value | IN("completed","skipped","skipped-cost-cap") | not) ] | first) as $next
    | "SDLC run in progress: task \"\(.task_slug)\" on branch \(.git_flow.branch_name // "?"), \($done)/\($total) phase steps completed; next unfinished: \(if $next == null then "none" else "\($next.key) (\($next.value))" end). Continue with /sdlc:start --resume (orchestrator Step R)."' 2>/dev/null)
[ -n "$text" ] || quiet

emit_system_message_step "$text"
exit 0
