#!/usr/bin/env bash
# PreToolUse(invoke_subagent) hook: enforce declared model tier & run roster.
#
# Antigravity sends camelCase protojson on stdin:
#   { "hookEventName": "PreToolUse", "cwd": "...",
#     "toolCall": { "id": "...", "name": "invoke_subagent",
#                   "args": { "Subagents": [ { "TypeName": "...", "Role": "...", "Model": "...", "Prompt": "..." } ] } } }
# Also supports legacy flat args { "TypeName": "...", "Role": "...", "Model": "...", "Prompt": "..." }.
#
# invoke_subagent.Subagents[].Model accepts only: "inherit" | "flash_lite" | "flash" | "pro".
#
# Output on stdout (strict protojson):
#   Allow as-is:          {"decision":"allow"}
#   Rewrite Subagents[]:  {"decision":"allow","overwrite":{"Subagents":[...]}}
#   Rewrite flat Model:   {"decision":"allow","overwrite":{"Model":"pro"}}
#   Block agent:          {"decision":"deny","reason":"..."}
#
# Fails open (allow) if neither jq nor python3 is available.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
tool=$(json_tool 2>/dev/null) || allow

deny() {
    local reason="$1"
    if [ "$tool" = jq ]; then
        jq -cn --arg r "$reason" '{decision:"deny", reason:$r}'
    else
        python3 -c 'import json,sys; print(json.dumps({"decision":"deny","reason":sys.argv[1]}, separators=(",",":")))' "$reason"
    fi
    exit 0
}

overwrite_model() {
    local model="$1"
    if [ "$tool" = jq ]; then
        jq -cn --arg m "$model" '{decision:"allow", overwrite:{Model:$m}}'
    else
        python3 -c 'import json,sys; print(json.dumps({"decision":"allow","overwrite":{"Model":sys.argv[1]}}, separators=(",",":")))' "$model"
    fi
    exit 0
}

overwrite_subagents() {
    local arr_json="$1"
    if [ "$tool" = jq ]; then
        jq -cn --argjson s "$arr_json" '{decision:"allow", overwrite:{Subagents:$s}}'
    else
        printf '%s' "$arr_json" | python3 -c 'import json,sys; print(json.dumps({"decision":"allow","overwrite":{"Subagents":json.load(sys.stdin)}}, separators=(",",":")))'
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

tier_rank() {
    case "$1" in
        flash_lite) echo 1 ;;
        flash)      echo 2 ;;
        pro)        echo 3 ;;
        *)          echo 0 ;;
    esac
}

log_line() {
    local line="$1"
    mkdir -p "$(dirname "$log_path")" 2>/dev/null || true
    printf '%s\n' "$line" >> "$log_path" 2>/dev/null || true
}

# Read routing_mode from .agents/sdlc.local.yaml (default: portable).
# Accepted values:
#   portable    — pro/flash/flash_lite aliases (harness falls back automatically on limited plans)
#   inherit-pro — maps pro -> inherit; keeps flash and flash_lite
#   inherit-all — maps all tiers -> inherit (alias: inherit)
#   flash-only  — caps pro -> flash; keeps flash and flash_lite (safe fallback without pro access)
# Legacy `precision` falls back to portable with one advisory log entry.
read_routing_mode() {
    local yaml="$1/.agents/sdlc.local.yaml" mode=""
    if [ -n "${SDLC_ROUTING_MODE:-}" ]; then
        mode="$SDLC_ROUTING_MODE"
    elif [ -f "$yaml" ]; then
        mode=$(awk '/^routing_mode:[[:space:]]*/ { sub(/^routing_mode:[[:space:]]*/, ""); sub(/[[:space:]]*#.*$/, ""); gsub(/["'\'' ]/, ""); print; exit }' "$yaml" 2>/dev/null)
    fi
    case "$mode" in
        portable|inherit-pro|inherit-all|flash-only) echo "$mode" ;;
        inherit) echo "inherit-all" ;;
        precision)
            if [ ! -f "$log_path" ] || ! grep -qF "legacy routing_mode=precision" "$log_path" 2>/dev/null; then
                log_line "[$(now_iso)] ADVISORY legacy routing_mode=precision treated as portable; invoke_subagent only accepts pro|flash|flash_lite|inherit (consider inherit-pro, inherit-all, or flash-only)"
            fi
            echo "portable"
            ;;
        *) echo "portable" ;;
    esac
}

tool_name=$(json_get "$payload" "toolCall.name")
[ "$tool_name" = "invoke_subagent" ] || allow

project_root=$(resolve_project_root "$payload")
log_path="${project_root}/docs/plans/_model-enforcement.log"
marker_path="${project_root}/.agents/.sdlc-run-active.json"

# ── 1. Run-marker roster guard state ──────────────────────────────────────────
state=""
marker_active=false
roster_json="[]"
if state=$(fresh_state_json "$project_root"); then
    marker_active=true
    r_raw=$(json_get "$state" "roster")
    [ -n "$r_raw" ] && roster_json="$r_raw"
fi

bare_agent_in_roster() {
    local bare="$1" roster="$2"
    [ -n "$roster" ] || return 1
    if [ "$tool" = jq ]; then
        printf '%s' "$roster" | jq -e --arg b "$bare" 'any(.[]; . == $b or endswith(":" + $b))' >/dev/null 2>&1
    else
        printf '%s' "$roster" | python3 -c 'import json,sys; r=json.load(sys.stdin); b=sys.argv[1]; sys.exit(0 if any(x==b or x.endswith(":"+b) for x in r) else 1)' "$bare"
    fi
}

find_local_agent() {
    local hit d
    for d in "${project_root}/.agents/agents" "${HOME}/.gemini/config/agents"; do
        [ -d "$d" ] || continue
        hit=$(find "$d" -maxdepth 2 -name "${1}.md" 2>/dev/null | head -1)
        [ -n "$hit" ] && { printf '%s' "$hit"; return 0; }
    done
    return 1
}

search_roots=()
if [ -n "${PLUGIN_ROOT:-}" ]; then
    search_roots+=("${PLUGIN_ROOT}" "$(dirname "${PLUGIN_ROOT}")")
fi
search_roots+=(
    "${HOME}/.gemini/config/plugins"
    "${project_root}/.agents/plugins"
    "${project_root}/plugins"
)

find_plugin_agent() {
    local bare="$1" qualified="$2" prefix="" r hit
    case "$qualified" in
        *:*) prefix="${qualified%%:*}" ;;
    esac
    if [ -n "$prefix" ]; then
        for r in "${search_roots[@]}"; do
            [ -d "$r" ] || continue
            hit=$(find "$r" -maxdepth 4 -path "*/${prefix}/agents/${bare}.md" \
                -not -path "*/.agents/agents/*" -not -path "*/.gemini/config/agents/*" 2>/dev/null | sort -r | head -1)
            [ -n "$hit" ] && { printf '%s' "$hit"; return 0; }
        done
    fi
    for r in "${search_roots[@]}"; do
        [ -d "$r" ] || continue
        hit=$(find "$r" -maxdepth 4 -path "*/agents/${bare}.md" \
            -not -path "*/.agents/agents/*" -not -path "*/.gemini/config/agents/*" 2>/dev/null | sort -r | head -1)
        [ -n "$hit" ] && { printf '%s' "$hit"; return 0; }
    done
    return 1
}

extract_fm() {
    local md_file="$1" key="$2"
    awk -v key="^${key}:[[:space:]]*" '/^---$/{f++; next} f==1 && $0 ~ key { sub(key, ""); sub(/[[:space:]]*#.*$/, ""); gsub(/["'\'' ]/, ""); print; exit }' "$md_file"
}

routing_mode=$(read_routing_mode "$project_root")

# Resolve one subagent entry; sets RESOLVED_DECLARED_MODEL (empty means unchanged/skip).
resolve_entry() {
    local agent_name_qualified="$1" role="$2" requested_model="$3" prompt_text="$4"
    RESOLVED_DECLARED_MODEL=""
    [ -n "$agent_name_qualified" ] || return 0
    local agent_name local_agent_path shadowed_md plugin_name md_path
    local dispatch_label field raw_tier portable_tier esc_raw esc_reason esc_tier
    local base_rank esc_rank resolved_tier declared_model ts
    agent_name=$(bare_agent "$agent_name_qualified")

    # D8: run-marker roster guard + local-agent shadowing check
    if [ "$marker_active" = true ]; then
        case "$agent_name_qualified" in
            *:*) ;;
            self|research|browser|image-generator|teamwork|teamwork_preview) ;;
            *)
                if local_agent_path=$(find_local_agent "$agent_name"); then
                    if ! bare_agent_in_roster "$agent_name" "$roster_json"; then
                        ts=$(now_iso)
                        log_line "[${ts}] DENIED local agent=${agent_name} path=${local_agent_path}"
                        deny "[model-enforcement] '${agent_name}' (${local_agent_path}) is not part of this SDLC pipeline run's roster. Re-dispatch using the active profile's declared agent, or add it under agent_overrides in .agents/sdlc.local.yaml. If no pipeline is running, remove ${marker_path}."
                    fi
                    if shadowed_md=$(find_plugin_agent "$agent_name" "$agent_name_qualified"); then
                        plugin_name=$(basename "$(dirname "$(dirname "$shadowed_md")")")
                        ts=$(now_iso)
                        log_line "[${ts}] DENIED shadowed local agent=${agent_name} local=${local_agent_path} plugin=${shadowed_md}"
                        deny "[model-enforcement] Unqualified '${agent_name}' would be shadowed by local agent (${local_agent_path}) instead of plugin agent (${shadowed_md}). Re-dispatch using the qualified name '${plugin_name}:${agent_name}'."
                    fi
                fi
                ;;
        esac
    fi

    # Locate plugin agent .md
    md_path=$(find_plugin_agent "$agent_name" "$agent_name_qualified") || return 0
    [ -n "$md_path" ] || return 0

    # Extract declared tier from frontmatter (model_plan when [pass:plan])
    dispatch_label=$(extract_trailer_field "$prompt_text" "dispatch_label")
    [ -n "$dispatch_label" ] || dispatch_label="$role"

    field="model"
    case "${dispatch_label} ${role}" in
        *"[pass:plan]"*) field="model_plan" ;;
    esac

    raw_tier=$(extract_fm "$md_path" "$field")
    if [ -z "$raw_tier" ] && [ "$field" = "model_plan" ]; then
        raw_tier=$(extract_fm "$md_path" "model")
    fi
    [ -n "$raw_tier" ] || return 0

    portable_tier=$(normalize_portable_tier "$raw_tier")
    [ -n "$portable_tier" ] || return 0

    # Deterministic upward-only escalation via prompt trailers
    resolved_tier="$portable_tier"
    esc_raw=$(extract_trailer_field "$prompt_text" "escalated_model" | tr -d "\"'[:space:]")
    esc_reason=$(extract_trailer_field "$prompt_text" "escalation_reason")
    if [ -n "$esc_raw" ] && [ -n "$esc_reason" ]; then
        esc_tier=$(normalize_portable_tier "$esc_raw")
        base_rank=$(tier_rank "$portable_tier")
        esc_rank=$(tier_rank "$esc_tier")
        if [ "$base_rank" -gt 0 ] && [ "$esc_rank" -gt "$base_rank" ]; then
            resolved_tier="$esc_tier"
            ts=$(now_iso)
            log_line "[${ts}] ESCALATED agent=${agent_name} tier=${esc_tier} reason=${esc_reason}"
        fi
    fi

    # Apply routing mode (only pro|flash|flash_lite|inherit are valid)
    case "$routing_mode" in
        inherit-pro)
            if [ "$resolved_tier" = "pro" ]; then
                declared_model="inherit"
            else
                declared_model="$resolved_tier"
            fi
            ;;
        inherit-all)
            declared_model="inherit"
            ;;
        flash-only)
            if [ "$resolved_tier" = "pro" ]; then
                declared_model="flash"
            else
                declared_model="$resolved_tier"
            fi
            ;;
        *)
            declared_model="$resolved_tier"
            ;;
    esac

    if [ "$requested_model" != "$declared_model" ]; then
        ts=$(now_iso)
        log_line "[${ts}] CORRECTED agent=${agent_name} field=${field} mode=${routing_mode} requested=${requested_model:-absent} enforced=${declared_model}"
        RESOLVED_DECLARED_MODEL="$declared_model"
    fi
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

changed=false
if is_subagents_array; then
    if [ "$tool" = jq ]; then
        subagents_json=$(printf '%s' "$payload" | jq -c '.toolCall.args.Subagents' 2>/dev/null || echo '[]')
        count=$(printf '%s' "$subagents_json" | jq 'length' 2>/dev/null || echo 0)
        i=0
        while [ "$i" -lt "$count" ]; do
            entry=$(printf '%s' "$subagents_json" | jq -c --argjson i "$i" '.[$i]' 2>/dev/null || echo '{}')
            tname=$(printf '%s' "$entry" | jq -r '.TypeName // empty' 2>/dev/null)
            role=$(printf '%s' "$entry" | jq -r '.Role // empty' 2>/dev/null)
            rmodel=$(printf '%s' "$entry" | jq -r '.Model // empty' 2>/dev/null)
            ptext=$(printf '%s' "$entry" | jq -r '.Prompt // empty' 2>/dev/null)
            resolve_entry "$tname" "$role" "$rmodel" "$ptext"
            if [ -n "$RESOLVED_DECLARED_MODEL" ]; then
                subagents_json=$(printf '%s' "$subagents_json" | jq -c --argjson i "$i" --arg m "$RESOLVED_DECLARED_MODEL" '.[$i].Model = $m')
                changed=true
            fi
            i=$((i + 1))
        done
    else
        subagents_json=$(json_get "$payload" "toolCall.args.Subagents")
        count=$(printf '%s' "$subagents_json" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null || echo 0)
        i=0
        while [ "$i" -lt "$count" ]; do
            entry=$(printf '%s' "$subagents_json" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)[int(sys.argv[1])]))' "$i" 2>/dev/null || echo '{}')
            tname=$(json_get "$entry" "TypeName")
            role=$(json_get "$entry" "Role")
            rmodel=$(json_get "$entry" "Model")
            ptext=$(json_get "$entry" "Prompt")
            resolve_entry "$tname" "$role" "$rmodel" "$ptext"
            if [ -n "$RESOLVED_DECLARED_MODEL" ]; then
                subagents_json=$(printf '%s' "$subagents_json" | python3 -c 'import json,sys; a=json.load(sys.stdin); a[int(sys.argv[1])]["Model"]=sys.argv[2]; print(json.dumps(a, separators=(",",":")))' "$i" "$RESOLVED_DECLARED_MODEL")
                changed=true
            fi
            i=$((i + 1))
        done
    fi
    if [ "$changed" = true ]; then
        overwrite_subagents "$subagents_json"
    fi
else
    tname=$(json_get "$payload" "toolCall.args.TypeName")
    [ -n "$tname" ] || allow
    rmodel=$(json_get "$payload" "toolCall.args.Model")
    role=$(json_get "$payload" "toolCall.args.Role")
    ptext=$(json_get "$payload" "toolCall.args.Prompt")
    resolve_entry "$tname" "$role" "$rmodel" "$ptext"
    if [ -n "$RESOLVED_DECLARED_MODEL" ]; then
        overwrite_model "$RESOLVED_DECLARED_MODEL"
    fi
fi

allow
