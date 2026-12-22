#!/usr/bin/env bash
# PreToolUse(invoke_subagent) + SessionStart(subagent) hook:
# append dispatch lifecycle events to docs/plans/{task_slug}/_usage.jsonl.
#
# Rows:
#   PreToolUse(invoke_subagent) -> {"event":"pending","ts","agent_type","description","phase","aspect","pass","parent_conversation_id"}
#   SessionStart (in subagent)  -> {"event":"start","ts","agent_id","agent_type","description","phase","aspect","pass"}
#
# Handles both toolCall.args.Subagents[] arrays and legacy flat toolCall.args.TypeName.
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

write_pending_row() {
    local raw_type="$1" role="$2" prompt_text="$3"
    local agent_type description row
    agent_type=$(bare_agent "$raw_type")
    [ -n "$agent_type" ] || return 0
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
}

is_subagents_array() {
    if [ "$tool" = jq ]; then
        printf '%s' "$payload" | jq -e '(.toolCall.args.Subagents | type) == "array"' >/dev/null 2>&1
    else
        printf '%s' "$payload" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    sys.exit(0 if isinstance((((d.get("toolCall") or {}).get("args") or {}).get("Subagents")), list) else 1)
except Exception:
    sys.exit(1)
' >/dev/null 2>&1
    fi
}

case "$event" in
    PreToolUse)
        [ "$(json_get "$payload" "toolCall.name")" = "invoke_subagent" ] || finish
        if is_subagents_array; then
            if [ "$tool" = jq ]; then
                subagents_json=$(printf '%s' "$payload" | jq -c '.toolCall.args.Subagents' 2>/dev/null || echo '[]')
                count=$(printf '%s' "$subagents_json" | jq 'length' 2>/dev/null || echo 0)
                i=0
                while [ "$i" -lt "$count" ]; do
                    entry=$(printf '%s' "$subagents_json" | jq -c --argjson i "$i" '.[$i]' 2>/dev/null || echo '{}')
                    raw_type=$(printf '%s' "$entry" | jq -r '.TypeName // empty' 2>/dev/null)
                    role=$(printf '%s' "$entry" | jq -r '.Role // empty' 2>/dev/null)
                    prompt_text=$(printf '%s' "$entry" | jq -r '.Prompt // empty' 2>/dev/null)
                    write_pending_row "$raw_type" "$role" "$prompt_text"
                    i=$((i + 1))
                done
            else
                subagents_json=$(json_get "$payload" "toolCall.args.Subagents")
                count=$(printf '%s' "$subagents_json" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null || echo 0)
                i=0
                while [ "$i" -lt "$count" ]; do
                    entry=$(printf '%s' "$subagents_json" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)[int(sys.argv[1])]))' "$i" 2>/dev/null || echo '{}')
                    raw_type=$(json_get "$entry" "TypeName")
                    role=$(json_get "$entry" "Role")
                    prompt_text=$(json_get "$entry" "Prompt")
                    write_pending_row "$raw_type" "$role" "$prompt_text"
                    i=$((i + 1))
                done
            fi
        else
            raw_type=$(json_get "$payload" "toolCall.args.TypeName")
            [ -n "$raw_type" ] || finish
            role=$(json_get "$payload" "toolCall.args.Role")
            prompt_text=$(json_get "$payload" "toolCall.args.Prompt")
            write_pending_row "$raw_type" "$role" "$prompt_text"
        fi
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
