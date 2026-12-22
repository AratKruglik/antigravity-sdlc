#!/usr/bin/env bash
# PreToolUse(run_command) hook: guard `git commit` and `pr-prepare.sh --commit-message`
# during an SDLC pipeline run.
#
# Active ONLY while a fresh .agents/.sdlc-run-active.json exists.
# Denies `--no-verify` (on git commit) and staged secrets (naming file:line).
# Fails open on any error.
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

[ "$(json_get "$payload" "hookEventName")" = "PreToolUse" ] || allow
[ "$(json_get "$payload" "toolCall.name")" = "run_command" ] || allow

command=$(json_get "$payload" "toolCall.args.CommandLine")
[ -n "$command" ] || command=$(json_get "$payload" "toolCall.args.command")
is_git_commit=false
case "$command" in
    *"git commit"*) is_git_commit=true ;;
    *"pr-prepare.sh"*"--commit-message"*) ;;
    *) allow ;;
esac

root=$(resolve_project_root "$payload")
fresh_state_json "$root" >/dev/null || allow

if [ "$is_git_commit" = true ]; then
    case "$command" in
        *--no-verify*|*" -n "*)
            deny "This run is an SDLC pipeline run, and \`git commit --no-verify\` skips the project's own pre-commit hooks. Commit without it."
            ;;
    esac
fi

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
    'ghp_[A-Za-z0-9]{36}|a GitHub personal access token' \
    'gho_[A-Za-z0-9]{36}|a GitHub OAuth token' \
    'xox[baprs]-[A-Za-z0-9-]{10,}|a Slack token' \
    '-----BEGIN [A-Z ]*PRIVATE KEY|a private key block'
do
    pattern="${rule%%|*}"
    label="${rule#*|}"
    if hit=$(locate "$pattern"); then
        deny "Staged change at ${hit} looks like ${label}. Commit blocked: unstage it, move the value to an environment variable or secret store, and rotate it if real."
    fi
done

# High-precision hardcoded credential literal check (case-insensitive via tolower()):
# requires a quoted string literal >=12 credential chars and skips placeholders/env refs.
cred_hit=$(printf '%s\n' "$staged" | awk '
    /^\+\+\+ / { file = substr($0, 7); next }
    /^@@ / { split($3, a, ","); line = a[1] + 0; if (line < 0) line = -line; next }
    /^\+/ {
        body = substr($0, 2)
        low = tolower(body)
        if (match(low, /(password|passwd|secret|api_?key|access_?token|auth_?token|private_?key)[[:space:]]*[:=][[:space:]]*["'\''][a-z0-9_\/+=-]{12,}["'\'']/)) {
            frag = substr(low, RSTART, RLENGTH)
            val = frag
            sub(/^[^:=]*[:=][[:space:]]*/, "", val)
            if (val !~ /(example|changeme|placeholder|dummy|fake|your_|xxxx|process\.env|os\.environ|env\(|getenv|config\()/) {
                print file ":" line
                found = 1
                exit
            }
        }
        line++
        next
    }
    END { if (!found) exit 1 }
' 2>/dev/null) && deny "Staged change at ${cred_hit} looks like a hardcoded credential literal. Commit blocked: unstage it, move the value to an environment variable or secret store, and rotate it if real."

allow
