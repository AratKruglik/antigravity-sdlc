#!/usr/bin/env bash
# PreInvocation hook: precompute the /sdlc:start run plan and inject it via injectSteps.
#
# Antigravity fires PreInvocation before EVERY model call in a turn:
#   - Gate strictly on invocationNum == 0 (start of turn).
#   - Trigger ONLY when lastUserInput begins with `/sdlc:start` or `sdlc:start`.
#   - Debounce by (conversationId, prompt hash) in artifactDirectoryPath/scratch/ so a
#     repeated invocation never injects the same plan twice.
#   - Emits valid Antigravity PreInvocationHookResult protojson:
#       {}   (when not triggered or on any error)
#       {"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

PLANNER="${HOOK_DIR}/../scripts/run-plan.sh"
MARKER="=== SDLC RUN PLAN (precomputed by hooks/user-prompt-run-plan.sh) ==="
END_MARKER="=== END RUN PLAN ==="
CONTEXT_CAP="${SDLC_RUN_PLAN_CONTEXT_CAP:-9500}"

quiet() { printf '{}\n'; exit 0; }

command -v jq >/dev/null 2>&1 || quiet
[ -f "$PLANNER" ] || quiet

payload=$(cat 2>/dev/null) || quiet
[ -n "$payload" ] || quiet

[ "$(json_get "$payload" "hookEventName")" = "PreInvocation" ] || quiet
is_subagent_payload "$payload" && quiet
inv_num=$(json_get "$payload" "invocationNum")
[ "${inv_num:-0}" = "0" ] || quiet

prompt=$(json_get "$payload" "lastUserInput")
case "$prompt" in
    *[![:space:]]*) ;;
    *) quiet ;;
esac

trimmed=$(printf '%s' "$prompt" | sed -E 's/^[[:space:]]+//')
arguments=""
case "$trimmed" in
    "/sdlc:start"|"/sdlc:start "*|"/sdlc:start"$'\n'*)
        arguments=$(printf '%s' "$trimmed" | sed -E 's#^/sdlc:start[[:space:]]*##')
        ;;
    "sdlc:start"|"sdlc:start "*|"sdlc:start"$'\n'*)
        arguments=$(printf '%s' "$trimmed" | sed -E 's#^sdlc:start[[:space:]]*##')
        ;;
    *) quiet ;;
esac

# Debounce using artifactDirectoryPath/scratch/ so the same turn prompt is injected once
art_dir=$(json_get "$payload" "artifactDirectoryPath")
conv_id=$(json_get "$payload" "conversationId")
if [ -n "$art_dir" ]; then
    scratch_dir="${art_dir}/scratch"
    mkdir -p "$scratch_dir" 2>/dev/null || true
    key_hash=$(printf '%s|%s' "$conv_id" "$trimmed" | (shasum 2>/dev/null || sha1sum 2>/dev/null || cksum) | awk '{print $1}')
    state_file="${scratch_dir}/.sdlc-run-plan-debounce"
    if [ -f "$state_file" ] && [ "$(cat "$state_file" 2>/dev/null)" = "$key_hash" ]; then
        quiet
    fi
    printf '%s' "$key_hash" > "$state_file" 2>/dev/null || true
fi

cwd=$(resolve_project_root "$payload")
[ -d "$cwd" ] || quiet

args=(--repo "$cwd" --arguments "$arguments")
self_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." 2>/dev/null && pwd -P)
cwd_real=$(cd "$cwd" 2>/dev/null && pwd -P)
[ -n "$self_root" ] && [ "$self_root" = "$cwd_real" ] && [ -f "${cwd}/plugins/sdlc/scripts/run-plan.sh" ] && args+=(--dev-root "$cwd")

headless=false
case "${SDLC_NONINTERACTIVE:-}" in
    true|1) headless=true ;;
esac
[ "$headless" = true ] && args+=(--headless)

plan=$(bash "$PLANNER" "${args[@]}" 2>/dev/null) || quiet
[ -n "$plan" ] || quiet
jq -e 'type == "object" and (.error // null) == null' <<<"$plan" >/dev/null 2>&1 || quiet

compact=$(jq -c '
    del(.generated_at, .stack.all_profiles, .stack.matched_profiles, .stack.plugins_root,
        .stack.repo, .stack.stack_md_scanned)
    | if .git_flow.documented_convention_hits then
        .git_flow.documented_convention_hits |= map(.text |= (if length > 200 then .[0:200] + "…" else . end))
      else . end' <<<"$plan" 2>/dev/null) || quiet

context="${MARKER}
${compact}
${END_MARKER}"

if [ "$(jq -rn --arg c "$context" '$c | length')" -gt "$CONTEXT_CAP" ]; then
    data_dir="${PLUGIN_DATA:-${art_dir:+${art_dir}/scratch}}"
    [ -n "$data_dir" ] || quiet
    safe_conv=$(printf '%s' "${conv_id:-session}" | tr -cd 'A-Za-z0-9_-')
    plan_file="${data_dir}/run-plan-${safe_conv:-session}.json"
    mkdir -p "$(dirname "$plan_file")" 2>/dev/null && printf '%s\n' "$compact" > "$plan_file" || quiet
    context="${MARKER}
The run plan exceeds the hook context cap. Read ${plan_file} once with read_file and use its JSON as the run plan.
${END_MARKER}"
fi

emit_system_message_step "$context"
exit 0
