#!/usr/bin/env bash
# PreToolUse(edit_file|write_file|replace_file_content|write_to_file) hook: protect tooling & SDLC config during a pipeline run.
#
# Invoked with protected globs as arguments:
#   bash config-protection.sh 'pint.json' 'phpstan.neon*' '.editorconfig'
#
# Active ONLY while a fresh .agents/.sdlc-run-active.json exists AND task_type != chore.
# Returns Antigravity protojson: {"decision":"allow"} or {"decision":"deny","reason":"..."}.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

[ "$#" -gt 0 ] || allow

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
json_tool >/dev/null || allow

[ "$(json_get "$payload" "hookEventName")" = "PreToolUse" ] || allow
case "$(json_get "$payload" "toolCall.name")" in
    edit_file|write_file|replace_file_content|write_to_file) ;;
    *) allow ;;
esac

target=$(json_get "$payload" "toolCall.args.Path")
[ -n "$target" ] || target=$(json_get "$payload" "toolCall.args.path")
[ -n "$target" ] || target=$(json_get "$payload" "toolCall.args.TargetFile")
[ -n "$target" ] || allow

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || allow
[ "$(json_get "$state" "git_flow.task_type")" != "chore" ] || allow

bs=\\
target="${target//"$bs"//}"
rel="${target#"${root//"$bs"//}"/}"
base="${target##*/}"

for glob in "$@"; do
    # shellcheck disable=SC2254
    case "$rel" in $glob) ;; *) case "$base" in $glob) ;; *) continue ;; esac ;; esac

    reason="\`${base}\` is protected configuration (tooling, Antigravity SDLC config, or the project's check script), and this is an SDLC pipeline run (task_type=$(json_get "$state" "git_flow.task_type")). Fix the code to satisfy the existing rules instead, or run a \`chore\` task when deliberately changing tooling config."
    if command -v jq >/dev/null 2>&1; then
        jq -cn --arg r "$reason" '{decision:"deny", reason:$r}'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json,sys; print(json.dumps({"decision":"deny","reason":sys.argv[1]}, separators=(",",":")))' "$reason"
    else
        printf '{"decision":"allow"}\n'
    fi
    exit 0
done

allow
