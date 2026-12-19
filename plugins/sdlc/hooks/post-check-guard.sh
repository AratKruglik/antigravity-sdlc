#!/usr/bin/env bash
# Stop hook (parent orchestrator): a pipeline run cannot end before Step 4
# post-pipeline checks have written docs/plans/{task_slug}/05-post-checks.md.
#
# Antigravity Stop contract:
#   - Fires on turn termination.
#   - Skips subagent conversations (identified by dispatch_agent: in lastUserInput).
#   - Skips when continuationActive == true, terminationReason != NO_TOOL_CALL, or fullyIdle != true.
#   - Skips when any phase step is still pending/planned/approved or awaiting != null.
#   - Returns {"decision":"continue","reason":"..."} once to send the orchestrator back to Step 4.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
command -v jq >/dev/null 2>&1 || allow

[ "$(json_get "$payload" "hookEventName")" = "Stop" ] || allow
[ "$(json_get "$payload" "continuationActive")" != "true" ] || allow
[ "$(json_get "$payload" "terminationReason")" = "NO_TOOL_CALL" ] || allow
[ "$(json_get "$payload" "fullyIdle")" != "false" ] || allow

# Never fire inside a phase subagent
last_input=$(json_get "$payload" "lastUserInput")
[ -z "$(extract_trailer_field "$last_input" "dispatch_agent")" ] || allow
[ -z "$(extract_trailer_field "$last_input" "dispatch_label")" ] || allow

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || allow
slug=$(jq -r '.task_slug // empty' <<<"$state" 2>/dev/null)
[ -n "$slug" ] || allow

open=$(jq -r '[(.phase_status // {}) | to_entries[] | select(.value | test("^(completed|failed|skipped.*)$") | not)] | length' <<<"$state" 2>/dev/null) || allow
[ "$open" = "0" ] || allow
[ "$(jq -r '.awaiting // empty' <<<"$state")" = "" ] || allow
[ "$(jq -r '(.phase_status // {}) | length' <<<"$state")" != "0" ] || allow

[ ! -f "${root}/docs/plans/${slug}/05-post-checks.md" ] || allow

reason="Every phase of run ${slug} is finished, but Step 4 (post-pipeline checks) has not written docs/plans/${slug}/05-post-checks.md. Run Step 4 now, then Step 5. If the check list is empty, write that file with 'Post-pipeline checks: skipped (empty list).' If you ended the turn to ask the user something, end it again: this hook blocks at most once."
jq -cn --arg r "$reason" '{decision:"continue", reason:$r}'
exit 0
