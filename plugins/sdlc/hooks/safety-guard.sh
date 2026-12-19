#!/usr/bin/env bash
# PreToolUse(run_command|read_file) hook: enforce irreversible-action deny rules.
#
# Active when:
#   - A fresh .agents/.sdlc-run-active.json exists in the workspace, OR
#   - .agents/sdlc-deny-rules.json exists with "enforce_always": true (written by /sdlc:security-init).
#
# Blocks irreversible commands and secret reads that cannot be undone:
#   - Reading .env / .env.local / .env.production / .env.staging / .env.development (allows .env.example)
#   - git reset --hard, git checkout -- / git checkout ., git clean, git restore, git stash drop
#   - git push --force / -f / +ref
#   - gh pr merge, gh api ...merge
#
# Antigravity PreToolUse output: {"decision":"deny","reason":"..."} or {"decision":"allow"}.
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

root=$(resolve_project_root "$payload")

# Check whether guard is armed: active run OR opt-in always-on deny file
armed=false
if fresh_state_json "$root" >/dev/null 2>&1; then
    armed=true
elif [ -f "${root}/.agents/sdlc-deny-rules.json" ]; then
    if [ "$(json_get "$(cat "${root}/.agents/sdlc-deny-rules.json" 2>/dev/null)" "enforce_always")" = "true" ]; then
        armed=true
    fi
fi
[ "$armed" = true ] || allow

tool_name=$(json_get "$payload" "toolCall.name")

case "$tool_name" in
    read_file)
        fpath=$(json_get "$payload" "toolCall.args.Path")
        [ -n "$fpath" ] || fpath=$(json_get "$payload" "toolCall.args.path")
        base="${fpath##*/}"
        case "$base" in
            .env.example|.env.sample|.env.template|.env.dist) allow ;;
            .env|.env.local|.env.*.local|.env.production|.env.development|.env.staging)
                deny "[sdlc-safety-guard] Reading '${base}' is blocked by SDLC safety policy to prevent secret exfiltration into model context. Inspect '.env.example' for variable names instead."
                ;;
        esac
        ;;
    run_command)
        cmd=$(json_get "$payload" "toolCall.args.CommandLine")
        [ -n "$cmd" ] || cmd=$(json_get "$payload" "toolCall.args.command")
        [ -n "$cmd" ] || allow

        # Normalize whitespace for matching
        norm=$(printf '%s' "$cmd" | tr '\n\t' '  ' | sed -E 's/[[:space:]]+/ /g')

        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+reset[[:space:]].*--hard'; then
            deny "[sdlc-safety-guard] 'git reset --hard' is irreversible and blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+checkout[[:space:]]+(--[[:space:]]|\.[[:space:]]*($|[;&|]))'; then
            deny "[sdlc-safety-guard] 'git checkout --' / 'git checkout .' discards uncommitted work and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+clean[[:space:]]'; then
            deny "[sdlc-safety-guard] 'git clean' permanently deletes untracked files and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+restore[[:space:]]'; then
            deny "[sdlc-safety-guard] 'git restore' discards working tree changes and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+stash[[:space:]]+(drop|clear)'; then
            deny "[sdlc-safety-guard] 'git stash drop/clear' permanently drops stashed changes and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+push[[:space:]].*(--force([[:space:]]|=|$)|-f([[:space:]]|$)|[[:space:]]\+[^[:space:]]+)'; then
            deny "[sdlc-safety-guard] Force-pushing is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])gh[[:space:]]+pr[[:space:]]+merge([[:space:]]|$)'; then
            deny "[sdlc-safety-guard] 'gh pr merge' is blocked: merging PRs is reserved for a human reviewer."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])gh[[:space:]]+api[[:space:]].*/merge([[:space:]"'\'']|$)'; then
            deny "[sdlc-safety-guard] Merging via 'gh api' is blocked: merging PRs is reserved for a human reviewer."
        fi
        ;;
esac

allow
