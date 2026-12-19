#!/usr/bin/env bash
# SessionStart hook: precompute stack-profile detection once per session into
# ${PLUGIN_DATA}/stack-cache/ (or ~/.gemini/config/.sdlc-stack-cache/).
# Purely additive side effect: emits {} silently so unrelated sessions pay zero tokens.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

quiet() { printf '{}\n'; exit 0; }

payload=$(cat 2>/dev/null) || quiet
[ -n "$payload" ] || quiet
command -v jq >/dev/null 2>&1 || quiet

# Skip subagent sessions (they inherit project_shape from the orchestrator)
last_input=$(json_get "$payload" "lastUserInput")
[ -z "$(extract_trailer_field "$last_input" "dispatch_agent")" ] || quiet

cwd=$(resolve_project_root "$payload")
[ -n "$cwd" ] && [ -d "$cwd" ] || quiet

DETECT="${HOOK_DIR}/../scripts/detect-stack.sh"
[ -f "$DETECT" ] || quiet

bash "$DETECT" --repo "$cwd" --write-cache >/dev/null 2>&1 || true
quiet
