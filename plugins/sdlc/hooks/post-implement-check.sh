#!/usr/bin/env bash
# Stop hook (stack plugin, subagent): run the stack's typecheck/lint once after
# that stack's architect finishes, and log findings as a `post_check` row in
# docs/plans/{slug}/_usage.jsonl so agent-result-context.sh relays them to the orchestrator.
#
# Invoked from stack plugin hooks.json:
#   bash post-implement-check.sh --agents "laravel-architect|artisan-specialist" --lang php --service-hint app -- ./vendor/bin/phpstan analyse
#
# Always emits {"decision":"allow"} (advisory only; never loops the subagent).
set -uo pipefail

MAX_LINES=40

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"
# shellcheck source=_runner-lib.sh
. "${HOOK_DIR}/_runner-lib.sh"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

agents_regex=""; lang="any"; hint=""
while [ $# -gt 0 ]; do
    case "$1" in
        --agents)       agents_regex="${2:-}"; shift 2 ;;
        --lang)         lang="${2:-any}"; shift 2 ;;
        --service-hint) hint="${2:-}"; shift 2 ;;
        --)             shift; break ;;
        *)              break ;;
    esac
done

[ "$#" -gt 0 ] || allow

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
json_tool >/dev/null || allow
[ "$(json_get "$payload" "hookEventName")" = "Stop" ] || allow

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || allow

conv_id=$(json_get "$payload" "conversationId")
last_input=$(json_get "$payload" "lastUserInput")
agent=$(bare_agent "$(extract_trailer_field "$last_input" "dispatch_agent")")
slug=$(json_get "$state" "task_slug")

if [ -z "$agent" ] && [ -n "$slug" ] && [ -n "$conv_id" ] && command -v jq >/dev/null 2>&1; then
    log_try="${root}/docs/plans/${slug}/_usage.jsonl"
    if [ -f "$log_try" ]; then
        agent=$(jq -R 'fromjson? // empty' "$log_try" 2>/dev/null \
            | jq -rs --arg id "$conv_id" '[.[] | select(.event == "start" and .agent_id == $id) | .agent_type] | last // empty' 2>/dev/null)
    fi
fi

# Must be a matching stack architect subagent (never the parent orchestrator)
[ -n "$agent" ] || allow
if [ -n "$agents_regex" ]; then
    printf '%s' "$agent" | grep -Eq "^(${agents_regex})$" || allow
fi

base=$(json_get "$state" "git_flow.base_branch")
[ -n "$base" ] || allow

command -v git >/dev/null 2>&1 || allow
changed=$(cd "$root" 2>/dev/null && git diff --name-only "${base}...HEAD" 2>/dev/null) || allow
[ -n "$changed" ] || allow

runner_resolve "$lang" "$root" "$hint" "$@" || allow
output=$(runner_exec "$root" "$@" 2>&1) && allow
[ -n "$output" ] || allow

trimmed=$(printf '%s\n' "$output" | head -n "$MAX_LINES")
total=$(printf '%s\n' "$output" | wc -l | tr -d ' ')
if [ "$total" -gt "$MAX_LINES" ]; then
    trimmed="${trimmed}
… ${total} lines total; re-run \`$*\` for the rest."
fi

message="Post-implement check after ${agent} (\`$*\`) reported problems:

${trimmed}

These are diagnostics, not a verdict: some may come from work another aspect has not finished.
Treat them as a retry hint for this aspect's implement-pass validation."

if command -v jq >/dev/null 2>&1 && [ -n "$conv_id" ] && [ -n "$slug" ] && log=$(usage_log_path "$root" "$slug"); then
    append_row "$log" "$(jq -cn --arg id "$conv_id" --arg ts "$(now_iso)" --arg m "$message" \
        '{event:"post_check", agent_id:$id, ts:$ts, message:$m}')"
fi

allow
