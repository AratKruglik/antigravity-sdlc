#!/usr/bin/env bash
# Shared helpers for every Antigravity sdlc hook.
# Sourced, never executed. Every function is fail-open: on any doubt it returns
# non-zero or an empty string and the caller emits a safe allow/{} response.
#
# Antigravity hooks receive camelCase protojson on stdin:
#   conversationId, workspacePaths[], transcriptPath, artifactDirectoryPath,
#   modelName, lastUserInput, hookEventName, cwd, toolCall.{id,name,args},
#   invocationNum, continuationActive, terminationReason, fullyIdle.
#
# JSON tool selection: jq when present, python3 otherwise.
# SDLC_HOOK_JSON_TOOL=python3 forces the fallback path for testing.

MARKER_MAX_AGE_SECONDS=21600

json_tool() {
    case "${SDLC_HOOK_JSON_TOOL:-}" in
        python3) command -v python3 >/dev/null 2>&1 && { echo python3; return 0; } ;;
        jq)      command -v jq >/dev/null 2>&1 && { echo jq; return 0; } ;;
    esac
    if command -v jq >/dev/null 2>&1; then echo jq; return 0; fi
    if command -v python3 >/dev/null 2>&1; then echo python3; return 0; fi
    return 1
}

# $1 = JSON text, $2 = dotted key path (a.b.c). Prints "" when absent.
json_get() {
    local json="$1" path="$2"
    case "$(json_tool 2>/dev/null || true)" in
        jq)
            printf '%s' "$json" | jq -r --arg p "$path" '
                getpath($p | split(".")) // empty
                | if type == "string" then . else tojson end' 2>/dev/null
            ;;
        python3)
            printf '%s' "$json" | python3 -c '
import json, sys
path = sys.argv[1].split(".")
try:
    d = json.load(sys.stdin)
    for k in path:
        if isinstance(d, list):
            d = d[int(k)]
        else:
            d = d[k]
    if d is None:
        pass
    elif isinstance(d, str):
        print(d)
    elif isinstance(d, bool):
        print("true" if d else "false")
    else:
        print(json.dumps(d))
except Exception:
    pass
' "$path" 2>/dev/null
            ;;
    esac
}

now_iso() {
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'from datetime import datetime, timezone; print(datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z")' 2>/dev/null && return 0
    fi
    date -u +"%Y-%m-%dT%H:%M:%SZ"
}

iso_to_epoch() {
    local ts="$1" bsd
    bsd=$(printf '%s' "$ts" | sed -E 's/\.[0-9]+//; s/Z$/+0000/; s/([+-][0-9]{2}):([0-9]{2})$/\1\2/')
    date -u -d "$ts" +%s 2>/dev/null \
        || date -u -j -f "%Y-%m-%dT%H:%M:%S%z" "$bsd" +%s 2>/dev/null \
        || echo ""
}

# $1 = payload JSON. Prints the project root the run state file lives under.
resolve_project_root() {
    local payload="$1" cwd ws
    cwd=$(json_get "$payload" "cwd")
    if [ -n "$cwd" ] && [ -d "$cwd" ]; then printf '%s' "$cwd"; return 0; fi
    ws=$(json_get "$payload" "workspacePaths.0")
    if [ -n "$ws" ] && [ -d "$ws" ]; then printf '%s' "$ws"; return 0; fi
    if [ -n "${ANTIGRAVITY_PROJECT_DIR:-}" ] && [ -d "$ANTIGRAVITY_PROJECT_DIR" ]; then
        printf '%s' "$ANTIGRAVITY_PROJECT_DIR"; return 0
    fi
    pwd
}

# $1 = project root. Prints fresh run state JSON (.agents/.sdlc-run-active.json), else returns 1.
fresh_state_json() {
    local root="$1" marker json ts epoch now age
    marker="${root}/.agents/.sdlc-run-active.json"
    [ -f "$marker" ] || return 1
    json=$(cat "$marker" 2>/dev/null) || return 1
    ts=$(json_get "$json" "updated_at")
    [ -n "$ts" ] || ts=$(json_get "$json" "started_at")
    [ -n "$ts" ] || return 1
    epoch=$(iso_to_epoch "$ts")
    [ -n "$epoch" ] || return 1
    now=$(date -u +%s)
    age=$(( now - epoch ))
    { [ "$age" -ge 0 ] && [ "$age" -lt "$MARKER_MAX_AGE_SECONDS" ]; } || return 1
    printf '%s' "$json"
}

active_task_slug() {
    local root="$1" json slug
    json=$(fresh_state_json "$root") || return 1
    slug=$(json_get "$json" "task_slug")
    [ -n "$slug" ] || return 1
    printf '%s' "$slug"
}

usage_log_path() {
    local dir="$1/docs/plans/$2"
    mkdir -p "$dir" 2>/dev/null || return 1
    printf '%s/_usage.jsonl' "$dir"
}

append_row() {
    printf '%s\n' "$2" >> "$1" 2>/dev/null
}

# Strip a "plugin:" prefix: "sdlc:qa-engineer" -> "qa-engineer".
bare_agent() {
    printf '%s' "${1##*:}"
}

# Extract a single-line trailer field (e.g. `dispatch_agent:` or `dispatch_label:`) from text.
extract_trailer_field() {
    local text="$1" key="$2"
    printf '%s\n' "$text" | awk -v k="^${key}:[[:space:]]*" '
        $0 ~ k { sub(k, ""); sub(/[[:space:]]*$/, ""); print; exit }
    ' 2>/dev/null
}

# Return 0 if the payload belongs to a subagent conversation.
is_subagent_payload() {
    local payload="$1" root_cid conv_id last_input
    root_cid=$(json_get "$payload" "rootConversationId")
    conv_id=$(json_get "$payload" "conversationId")
    if [ -n "$root_cid" ] && [ -n "$conv_id" ] && [ "$root_cid" != "$conv_id" ]; then
        return 0
    fi
    last_input=$(json_get "$payload" "lastUserInput")
    if [ -n "$(extract_trailer_field "$last_input" "dispatch_agent")" ] \
       || [ -n "$(extract_trailer_field "$last_input" "dispatch_label")" ]; then
        return 0
    fi
    return 1
}

# Extract the subagent's last text response from an Antigravity transcript.jsonl.
# Antigravity transcript lines have type=="PLANNER_RESPONSE" and content/response text.
handoff_message_from_transcript() {
    local file="$1"
    [ -n "$file" ] && [ -f "$file" ] || return 0
    if command -v jq >/dev/null 2>&1; then
        jq -R 'fromjson? // empty' "$file" 2>/dev/null | jq -rs '
            [ .[] | select(.type == "PLANNER_RESPONSE" or .type == "NOTIFY_USER")
              | (.content // .response // .message // empty)
              | if type == "string" then . elif type == "object" then (.text // .message // empty) else empty end
              | select(length > 0) ] | last // empty' 2>/dev/null
    elif command -v python3 >/dev/null 2>&1; then
        python3 - "$file" <<'PY' 2>/dev/null
import json, sys
last = ""
with open(sys.argv[1], encoding="utf-8", errors="replace") as fh:
    for line in fh:
        try:
            obj = json.loads(line)
        except Exception:
            continue
        if obj.get("type") not in ("PLANNER_RESPONSE", "NOTIFY_USER"):
            continue
        c = obj.get("content") or obj.get("response") or obj.get("message") or ""
        if isinstance(c, dict):
            c = c.get("text") or c.get("message") or ""
        if isinstance(c, str) and c.strip():
            last = c
sys.stdout.write(last)
PY
    fi
}

# Parse the orchestrator's dispatch label contract:
#   Phase {N}/{M}: {phase}[ — {aspect}][ [pass:{pass}]]
# into three globals: PARSED_PHASE, PARSED_ASPECT, PARSED_PASS.
# shellcheck disable=SC2034
parse_description() {
    local description="$1" rest
    PARSED_PHASE=""; PARSED_ASPECT=""; PARSED_PASS=""
    case "$description" in
        "Phase "*": "*) ;;
        *) return 0 ;;
    esac
    rest="${description#Phase*: }"
    case "$rest" in
        *"[pass:"*"]"*)
            PARSED_PASS="${rest##*\[pass:}"
            PARSED_PASS="${PARSED_PASS%%\]*}"
            rest="${rest%% \[pass:*}"
            ;;
    esac
    case "$rest" in
        *" — "*)
            PARSED_ASPECT="${rest#* — }"
            rest="${rest%% — *}"
            ;;
    esac
    PARSED_PHASE="${rest%% *}"
}

# Emit Antigravity PreInvocation / SessionStart injectSteps JSON with a single systemMessage.
emit_system_message_step() {
    local msg="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -cn --arg m "$msg" '{injectSteps:[{systemMessage:{systemMessage:$m}}]}'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json,sys; print(json.dumps({"injectSteps":[{"systemMessage":{"systemMessage":sys.argv[1]}}]}, separators=(",",":")))' "$msg"
    else
        printf '{}\n'
    fi
}
