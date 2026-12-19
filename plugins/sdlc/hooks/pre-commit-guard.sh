#!/usr/bin/env bash
# PreToolUse(run_command) hook: guard `git commit` during an SDLC pipeline run.
#
# Active ONLY while a fresh .agents/.sdlc-run-active.json exists.
# Denies `--no-verify` and staged secrets (naming file:line).
# Fails open on any error.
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

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
json_tool >/dev/null || allow

[ "$(json_get "$payload" "hookEventName")" = "PreToolUse" ] || allow
[ "$(json_get "$payload" "toolCall.name")" = "run_command" ] || allow

command=$(json_get "$payload" "toolCall.args.CommandLine")
[ -n "$command" ] || command=$(json_get "$payload" "toolCall.args.command")
case "$command" in
    *"git commit"*) ;;
    *) allow ;;
esac

root=$(resolve_project_root "$payload")
fresh_state_json "$root" >/dev/null || allow

case "$command" in
    *--no-verify*|*" -n "*)
        deny "This run is an SDLC pipeline run, and \`git commit --no-verify\` skips the project's own pre-commit hooks. Commit without it."
        ;;
esac

command -v git >/dev/null 2>&1 || allow
staged=$(cd "$root" 2>/dev/null && git diff --cached -U0 2>/dev/null) || allow
[ -n "$staged" ] || allow

added=$(printf '%s\n' "$staged" | grep -E '^(\+\+\+ |\+)' || true)
[ -n "$added" ] || allow

locate() {
    local pattern="$1"
    printf '%s\n' "$staged" | awk -v pat="$pattern" '
        /^\+\+\+ / { file = substr($0, 7); next }
        /^@@ / { split($3, a, ","); line = a[1] + 0; if (line < 0) line = -line; next }
        /^\+/ {
            body = substr($0, 2)
            if (body ~ pat) { print file ":" line; found = 1; exit }
            line++
            next
        }
        END { if (!found) exit 1 }
    ' 2>/dev/null
}

for rule in \
    'sk-[A-Za-z0-9_-]{20,}|an OpenAI/Anthropic-style API key' \
    'AIza[0-9A-Za-z_-]{35}|a Google API key' \
    'AKIA[0-9A-Z]{16}|an AWS access key id' \
    '-----BEGIN [A-Z ]*PRIVATE KEY|a private key block' \
    '(password|secret|token|api_?key)[[:space:]]*[:=][[:space:]]*.[^"'"'"']{8,}|a hardcoded credential literal'
do
    pattern="${rule%%|*}"
    label="${rule#*|}"
    if hit=$(locate "$pattern"); then
        deny "Staged change at ${hit} looks like ${label}. Commit blocked: unstage it, move the value to an environment variable or secret store, and rotate it if real."
    fi
done

allow
