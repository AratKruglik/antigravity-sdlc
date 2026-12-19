#!/usr/bin/env bash
# PreToolUse(invoke_subagent) hook: enforce declared model tier & run roster.
#
# Antigravity sends camelCase protojson on stdin:
#   { "hookEventName": "PreToolUse", "cwd": "...",
#     "toolCall": { "id": "...", "name": "invoke_subagent",
#                   "args": { "TypeName": "...", "Role": "...", "Model": "...", "Prompt": "..." } } }
#
# Output on stdout (strict protojson):
#   Allow as-is:  {"decision":"allow"}
#   Rewrite tier: {"decision":"allow","overwrite":{"Model":"pro"}}
#   Block agent:  {"decision":"deny","reason":"..."}
#
# Fails open (allow) if neither jq nor python3 is available.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

deny() {
    local reason="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -cn --arg r "$reason" '{decision:"deny", reason:$r}'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json,sys; print(json.dumps({"decision":"deny","reason":sys.argv[1]}, separators=(",",":")))' "$reason"
    else
        printf '{"decision":"allow"}\n'
    fi
    exit 0
}

overwrite_model() {
    local model="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -cn --arg m "$model" '{decision:"allow", overwrite:{Model:$m}}'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json,sys; print(json.dumps({"decision":"allow","overwrite":{"Model":sys.argv[1]}}, separators=(",",":")))' "$model"
    else
        printf '{"decision":"allow"}\n'
    fi
    exit 0
}

# Portable tier aliases accepted universally across all Antigravity plans.
normalize_portable_tier() {
    case "$1" in
        pro|opus)          echo "pro" ;;
        flash|sonnet)      echo "flash" ;;
        flash_lite|haiku)  echo "flash_lite" ;;
        inherit)           echo "inherit" ;;
        *)                 echo "" ;;
    esac
}

# Optional precision routing mode (Antigravity paid Pro/Ultra/Team/Enterprise):
# maps (portable_tier, effort) -> current Antigravity model + thinking-effort selector
# (verified against https://antigravity.google/docs/models.md: Neon flagship, Helium fast subagent model).
map_precision_model() {
    local tier="$1" effort="$2"
    case "${tier}:${effort}" in
        pro:xhigh)         echo "Gemini Neon (XHigh)" ;;
        pro:high|pro:*)    echo "Gemini Neon (High)" ;;
        flash:xhigh)       echo "Gemini Helium (XHigh)" ;;
        flash:high)        echo "Gemini Helium (High)" ;;
        flash:low)         echo "Gemini Helium (Low)" ;;
        flash:*)           echo "Gemini Helium (Medium)" ;;
        flash_lite:*)      echo "flash_lite" ;;
        inherit:*)         echo "inherit" ;;
        *)                 echo "$tier" ;;
    esac
}

# Read routing_mode from .agents/sdlc.local.yaml (default: portable)
read_routing_mode() {
    local yaml="$1/.agents/sdlc.local.yaml"
    if [ -n "${SDLC_ROUTING_MODE:-}" ]; then
        printf '%s' "$SDLC_ROUTING_MODE"; return 0
    fi
    [ -f "$yaml" ] || { echo "portable"; return 0; }
    local mode
    mode=$(awk '/^routing_mode:[[:space:]]*/ { sub(/^routing_mode:[[:space:]]*/, ""); sub(/[[:space:]]*#.*$/, ""); gsub(/["'\'' ]/, ""); print; exit }' "$yaml" 2>/dev/null)
    case "$mode" in
        precision|portable) echo "$mode" ;;
        *) echo "portable" ;;
    esac
}

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
json_tool >/dev/null || allow

tool_name=$(json_get "$payload" "toolCall.name")
[ "$tool_name" = "invoke_subagent" ] || allow

agent_name_qualified=$(json_get "$payload" "toolCall.args.TypeName")
[ -n "$agent_name_qualified" ] || allow
agent_name=$(bare_agent "$agent_name_qualified")
requested_model=$(json_get "$payload" "toolCall.args.Model")
role=$(json_get "$payload" "toolCall.args.Role")
prompt_text=$(json_get "$payload" "toolCall.args.Prompt")

project_root=$(resolve_project_root "$payload")
log_path="${project_root}/docs/plans/_model-enforcement.log"
marker_path="${project_root}/.agents/.sdlc-run-active.json"

# ── 1. Run-marker roster guard: block off-roster project/user-local agents ───
state=""
marker_active=false
roster_json="[]"
phase_agents_json="{}"
if state=$(fresh_state_json "$project_root"); then
    marker_active=true
    if command -v jq >/dev/null 2>&1; then
        roster_json=$(printf '%s' "$state" | jq -c '.roster // []' 2>/dev/null || echo '[]')
        phase_agents_json=$(printf '%s' "$state" | jq -c '.phase_agents // {}' 2>/dev/null || echo '{}')
    fi
fi

bare_agent_in_roster() {
    local bare="$1" roster="$2"
    [ -n "$roster" ] || return 1
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$roster" | jq -e --arg b "$bare" 'any(.[]; . == $b or endswith(":" + $b))' >/dev/null 2>&1
        return $?
    elif command -v python3 >/dev/null 2>&1; then
        printf '%s' "$roster" | python3 -c 'import json,sys; r=json.load(sys.stdin); b=sys.argv[1]; sys.exit(0 if any(x==b or x.endswith(":"+b) for x in r) else 1)' "$bare"
        return $?
    fi
    return 1
}

find_local_agent() {
    local hit
    for d in "${project_root}/.agents/agents" "${HOME}/.gemini/config/agents"; do
        [ -d "$d" ] || continue
        hit=$(find "$d" -maxdepth 2 -name "${1}.md" 2>/dev/null | head -1)
        [ -n "$hit" ] && { printf '%s' "$hit"; return 0; }
    done
    return 1
}

if [ "$marker_active" = true ]; then
    case "$agent_name_qualified" in
        *:*) ;;
        self|research|browser|image-generator) ;;
        *)
            if local_agent_path=$(find_local_agent "$agent_name"); then
                if ! bare_agent_in_roster "$agent_name" "$roster_json"; then
                    mkdir -p "$(dirname "$log_path")" 2>/dev/null || true
                    ts=$(now_iso)
                    printf '[%s] DENIED local agent=%s path=%s\n' "$ts" "$agent_name" "$local_agent_path" >> "$log_path" 2>/dev/null || true
                    deny "[model-enforcement] '${agent_name}' (${local_agent_path}) is not part of this SDLC pipeline run's roster. Re-dispatch using the active profile's declared agent, or add it under agent_overrides in .agents/sdlc.local.yaml. If no pipeline is running, remove ${marker_path}."
                fi
            fi
            ;;
    esac
fi

# ── 2. Locate plugin agent .md ────────────────────────────────────────────────
search_roots=()
if [ -n "${PLUGIN_ROOT:-}" ]; then
    search_roots+=("${PLUGIN_ROOT}" "$(dirname "${PLUGIN_ROOT}")")
fi
search_roots+=(
    "${HOME}/.gemini/config/plugins"
    "${project_root}/.agents/plugins"
    "${project_root}/plugins"
)

md_path=""
for root in "${search_roots[@]}"; do
    [ -d "$root" ] || continue
    hit=$(find "$root" -maxdepth 4 -path "*/agents/${agent_name}.md" 2>/dev/null | sort -r | head -1)
    if [ -n "$hit" ]; then
        md_path="$hit"
        break
    fi
done

[ -n "$md_path" ] || allow

# ── 3. Extract declared tier + effort from frontmatter ────────────────────────
# Determine pass from Role or Prompt trailer (`dispatch_label:` or `[pass:plan]`)
dispatch_label=$(extract_trailer_field "$prompt_text" "dispatch_label")
[ -n "$dispatch_label" ] || dispatch_label="$role"

field="model"
case "${dispatch_label} ${role}" in
    *"[pass:plan]"*) field="model_plan" ;;
esac

extract_fm() {
    awk -v key="^$1:[[:space:]]*" '/^---$/{f++; next} f==1 && $0 ~ key { sub(key, ""); sub(/[[:space:]]*#.*$/, ""); gsub(/["'\'' ]/, ""); print; exit }' "$md_path"
}

raw_tier=$(extract_fm "$field")
if [ -z "$raw_tier" ] && [ "$field" = "model_plan" ]; then
    raw_tier=$(extract_fm "model")
fi
[ -n "$raw_tier" ] || allow

portable_tier=$(normalize_portable_tier "$raw_tier")
[ -n "$portable_tier" ] || allow

effort=$(extract_fm "effort")
routing_mode=$(read_routing_mode "$project_root")

if [ "$routing_mode" = "precision" ]; then
    # Planning pass uses high effort when upgraded to pro
    eff_for_call="${effort:-medium}"
    [ "$field" = "model_plan" ] && eff_for_call="high"
    declared_model=$(map_precision_model "$portable_tier" "$eff_for_call")
else
    declared_model="$portable_tier"
fi

[ "$requested_model" = "$declared_model" ] && allow

# ── 4. Rewrite Model via Antigravity PreToolUse overwrite ─────────────────────
mkdir -p "$(dirname "$log_path")" 2>/dev/null || true
ts=$(now_iso)
printf '[%s] CORRECTED agent=%s field=%s mode=%s requested=%s enforced=%s\n' \
    "$ts" "$agent_name" "$field" "$routing_mode" "${requested_model:-absent}" "$declared_model" >> "$log_path" 2>/dev/null || true

overwrite_model "$declared_model"
