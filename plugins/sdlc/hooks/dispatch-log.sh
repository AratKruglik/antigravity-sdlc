#!/usr/bin/env bash
# PreToolUse(invoke_subagent) + SessionStart(subagent) hook:
# append dispatch lifecycle events to docs/plans/{task_slug}/_usage.jsonl.
#
# Rows:
#   PreToolUse(invoke_subagent) -> {"event":"pending","ts","agent_type","description","phase","aspect","pass","parent_conversation_id"}
#   SessionStart (in subagent)  -> {"event":"start","ts","agent_id","agent_type","description","phase","aspect","pass"}
#
# Always emits valid Antigravity protojson (`{"decision":"allow"}` for PreToolUse, `{}` for SessionStart).
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

payload=$(cat 2>/dev/null) || { printf '{}\n'; exit 0; }
[ -n "$payload" ] || { printf '{}\n'; exit 0; }

event=$(json_get "$payload" "hookEventName")
finish() {
    if [ "$event" = "PreToolUse" ]; then
        printf '{"decision":"allow"}\n'
    else
        printf '{}\n'
    fi
    exit 0
}

tool=$(json_tool 2>/dev/null) || finish
root=$(resolve_project_root "$payload")
slug=$(active_task_slug "$root") || finish
log=$(usage_log_path "$root" "$slug") || finish
ts=$(now_iso)
conv_id=$(json_get "$payload" "conversationId")

case "$event" in
    PreToolUse)
        [ "$(json_get "$payload" "toolCall.name")" = "invoke_subagent" ] || finish
        agent_type=$(bare_agent "$(json_get "$payload" "toolCall.args.TypeName")")
        [ -n "$agent_type" ] || finish
        role=$(json_get "$payload" "toolCall.args.Role")
        prompt_text=$(json_get "$payload" "toolCall.args.Prompt")
        description=$(extract_trailer_field "$prompt_text" "dispatch_label")
        [ -n "$description" ] || description="$role"
        parse_description "$description"

        if [ "$tool" = jq ]; then
            row=$(jq -cn --arg ts "$ts" --arg at "$agent_type" --arg d "$description" \
                --arg ph "$PARSED_PHASE" --arg as "$PARSED_ASPECT" --arg pa "$PARSED_PASS" \
                --arg pcid "$conv_id" \
                '{event:"pending", ts:$ts, agent_type:$at, description:$d,
                  phase:(if $ph=="" then null else $ph end),
                  aspect:(if $as=="" then null else $as end),
                  pass:(if $pa=="" then null else $pa end),
                  parent_conversation_id:(if $pcid=="" then null else $pcid end)}')
        else
            row=$(python3 -c '
import json, sys
ts, at, d, ph, as_, pa, pcid = sys.argv[1:8]
print(json.dumps({"event":"pending","ts":ts,"agent_type":at,"description":d,
    "phase":ph or None,"aspect":as_ or None,"pass":pa or None,
    "parent_conversation_id":pcid or None}, separators=(",",":")))
' "$ts" "$agent_type" "$description" "$PARSED_PHASE" "$PARSED_ASPECT" "$PARSED_PASS" "$conv_id")
        fi
        [ -n "${row:-}" ] && append_row "$log" "$row"
        ;;

    SessionStart)
        # Only log a subagent start when lastUserInput carries dispatch_agent: or dispatch_label:
        last_input=$(json_get "$payload" "lastUserInput")
        agent_type=$(bare_agent "$(extract_trailer_field "$last_input" "dispatch_agent")")
        description=$(extract_trailer_field "$last_input" "dispatch_label")
        [ -n "$agent_type" ] || [ -n "$description" ] || finish
        [ -n "$conv_id" ] || finish
        parse_description "$description"

        if [ "$tool" = jq ]; then
            row=$(jq -cn --arg ts "$ts" --arg id "$conv_id" --arg at "${agent_type:-unknown}" \
                --arg d "$description" --arg ph "$PARSED_PHASE" --arg as "$PARSED_ASPECT" --arg pa "$PARSED_PASS" \
                '{event:"start", ts:$ts, agent_id:$id, agent_type:$at,
                  description:(if $d=="" then null else $d end),
                  phase:(if $ph=="" then null else $ph end),
                  aspect:(if $as=="" then null else $as end),
                  pass:(if $pa=="" then null else $pa end)}')
        else
            row=$(python3 -c '
import json, sys
ts, cid, at, d, ph, as_, pa = sys.argv[1:8]
print(json.dumps({"event":"start","ts":ts,"agent_id":cid,"agent_type":at,
    "description":d or None,"phase":ph or None,"aspect":as_ or None,"pass":pa or None}, separators=(",",":")))
' "$ts" "$conv_id" "${agent_type:-unknown}" "$description" "$PARSED_PHASE" "$PARSED_ASPECT" "$PARSED_PASS")
        fi
        [ -n "${row:-}" ] && append_row "$log" "$row"
        ;;
esac

finish
