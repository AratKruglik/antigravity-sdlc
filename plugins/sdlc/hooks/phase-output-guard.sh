#!/usr/bin/env bash
# Stop hook (subagent): hold a pipeline phase agent until its handoff contract is satisfied.
#
# Checks:
#   - Deliverable file docs/plans/{slug}/0X-*.md exists and is non-empty
#   - Required compact-summary lines at column 0 in the subagent's last PLANNER_RESPONSE
#   - Security fact-forcing rule (STATUS: clean requires ENTRY_POINTS_CHECKED or CALLERS_TRACED)
#   - 3000-token compact handoff budget
#
# On violation (and continuationActive == false), returns:
#   {"decision":"continue","reason":"..."}
# so Antigravity keeps the subagent running in place rather than re-dispatching cold.
# Blocks at most once per subagent turn (continuationActive == true -> allow).
set -uo pipefail

COMPACT_BUDGET_TOKENS=3000

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
command -v jq >/dev/null 2>&1 || allow
[ "$(json_get "$payload" "hookEventName")" = "Stop" ] || allow
[ "$(json_get "$payload" "continuationActive")" != "true" ] || allow
[ "$(json_get "$payload" "terminationReason")" = "NO_TOOL_CALL" ] || allow

conv_id=$(json_get "$payload" "conversationId")
[ -n "$conv_id" ] || allow

root=$(resolve_project_root "$payload")
state=$(fresh_state_json "$root") || allow
slug=$(json_get "$state" "task_slug")
[ -n "$slug" ] || allow

last_input=$(json_get "$payload" "lastUserInput")
dispatch_label=$(extract_trailer_field "$last_input" "dispatch_label")

log="${root}/docs/plans/${slug}/_usage.jsonl"

phase=""; aspect=""; pass=""
if [ -n "$dispatch_label" ]; then
    parse_description "$dispatch_label"
    phase="$PARSED_PHASE"; aspect="$PARSED_ASPECT"; pass="$PARSED_PASS"
elif [ -f "$log" ]; then
    dispatch=$(jq -c -R 'fromjson? // empty' "$log" 2>/dev/null \
        | jq -sc --arg id "$conv_id" '[.[] | select(.event == "start" and .agent_id == $id)] | last // empty' 2>/dev/null)
    if [ -n "$dispatch" ]; then
        phase=$(json_get "$dispatch" "phase")
        aspect=$(json_get "$dispatch" "aspect")
        pass=$(json_get "$dispatch" "pass")
    fi
fi

# Only check tracked phase subagents (not the parent orchestrator or nested helpers)
[ -n "$phase" ] || allow

# Never block twice for the same (agent_id, phase, pass)
if [ -f "$log" ] && grep -qF "\"event\":\"guard_block\",\"agent_id\":\"${conv_id}\",\"phase\":\"${phase}\",\"pass\":\"${pass}\"" "$log" 2>/dev/null; then
    allow
fi

suffix=""
[ -n "$aspect" ] && suffix="-${aspect}"

expected_file=""
required=""
case "$pass" in
    fix)        required="FIXES_APPLIED:" ;;
    verify)     ;;
    acceptance) expected_file="03-qa-acceptance.md"; required="ACCEPTANCE_TESTS:|RUN_COMMAND:|STATUS:" ;;
    plan)       expected_file="02-development-plan${suffix}.md" ;;
    implement)
        expected_file="02-development${suffix}.md"
        required="FILES CREATED:|FILES MODIFIED:"
        ;;
    *)
        case "$phase" in
            business_analysis) expected_file="01-business-analysis.md"; required="SCOPE:|COMPLEXITY:" ;;
            development)       expected_file="02-development${suffix}.md"; required="FILES CREATED:|FILES MODIFIED:" ;;
            database)          expected_file="02-development-database.md"; required="FILES CREATED:|FILES MODIFIED:" ;;
            qa)                expected_file="03-qa${suffix}.md"; required="TESTS:|ITERATIONS_USED:|STATUS:" ;;
            security)          expected_file="04-security.md"; required="ISSUES_FOUND:|STATUS:|ENTRY_POINTS_CHECKED:|CALLERS_TRACED:" ;;
            documentation)     expected_file="05-pr.md"; required="PR_URL:" ;;
            post_checks)       ;;
            *)                 allow ;;
        esac
        ;;
esac

transcript=$(json_get "$payload" "transcriptPath")
message=$(handoff_message_from_transcript "$transcript")

has_line() { printf '%s\n' "$message" | grep -q "^${1}" 2>/dev/null; }
line_value() {
    printf '%s\n' "$message" | awk -v k="^${1}" '$0 ~ k { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }' | tr -d '[]' | tr -d ' '
}

problems=""
add_problem() { problems="${problems}
- $1"; }

if [ -n "$expected_file" ] && [ ! -s "${root}/docs/plans/${slug}/${expected_file}" ]; then
    add_problem "The full deliverable is missing: write it to docs/plans/${slug}/${expected_file} now, then return the compact summary again."
fi

if [ -n "$message" ]; then
    missing=""
    IFS="|"
    for label in $required; do
        [ -n "$label" ] || continue
        has_line "$label" || missing="${missing} \`${label}\`"
    done
    unset IFS
    [ -z "$missing" ] || add_problem "The compact summary must start these lines at column 0:${missing}. Add them (\"none\" or \"[]\" is fine when empty)."

    if [ "$phase" = security ] && [ -z "$pass" ] && has_line "STATUS:"; then
        status=$(line_value "STATUS:")
        entries=$(line_value "ENTRY_POINTS_CHECKED:" | tr '[:upper:]' '[:lower:]')
        callers=$(line_value "CALLERS_TRACED:" | tr '[:upper:]' '[:lower:]')
        if [ "$status" = clean ]; then
            case "${entries:-none}|${callers:-none}" in
                none\|none|"|"|none\||\|none)
                    add_problem "STATUS: clean is a conclusion, and ENTRY_POINTS_CHECKED / CALLERS_TRACED are both empty — that is an absence of analysis. Read the changed files' entry points and trace callers, then list what you checked in those two lines."
                    ;;
            esac
        fi
    fi

    chars=${#message}
    tokens=$(( chars / 4 ))
    if [ "$tokens" -gt "$COMPACT_BUDGET_TOKENS" ]; then
        add_problem "The compact summary is ~${tokens} tokens; the handoff budget is ${COMPACT_BUDGET_TOKENS}. Put details in the deliverable file and return only the labelled summary lines."
    fi
fi

[ -n "$problems" ] || allow

reason="Phase handoff contract not yet satisfied for ${phase}${aspect:+ — $aspect}${pass:+ [pass:$pass]}:${problems}"
mkdir -p "$(dirname "$log")" 2>/dev/null || true
append_row "$log" "$(jq -cn --arg id "$conv_id" --arg ph "$phase" --arg pa "$pass" --arg ts "$(now_iso)" '{event:"guard_block", agent_id:$id, phase:$ph, pass:$pa, ts:$ts, hook_event:"Stop"}')"
jq -cn --arg r "$reason" '{decision:"continue", reason:$r}'
exit 0
