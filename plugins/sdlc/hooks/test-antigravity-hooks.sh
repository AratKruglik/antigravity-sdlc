#!/usr/bin/env bash
# End-to-end test suite for all Antigravity SDLC lifecycle hooks (protojson contract).
set -euo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "${HOOK_DIR}/.." && pwd)"
export PLUGIN_ROOT

WORK=$(mktemp -d "${TMPDIR:-/tmp}/agy-sdlc-hooks-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
assert_eq() {
    local label="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        printf '  PASS  %s\n' "$label"
        pass=$((pass + 1))
    else
        printf '  FAIL  %s (expected=%s actual=%s)\n' "$label" "$expected" "$actual"
        fail=$((fail + 1))
    fi
}

assert_contains() {
    local label="$1" needle="$2" haystack="$3"
    if printf '%s' "$haystack" | grep -qF -- "$needle"; then
        printf '  PASS  %s\n' "$label"
        pass=$((pass + 1))
    else
        printf '  FAIL  %s (missing %s in: %s)\n' "$label" "$needle" "$haystack"
        fail=$((fail + 1))
    fi
}

# Set up fixture git repo with active v2 state file
REPO="${WORK}/repo"
mkdir -p "${REPO}/.agents" "${REPO}/docs/plans/demo-task" "${REPO}/.agents/agents"
(cd "$REPO" && GIT_CONFIG_GLOBAL=/dev/null git init -q -b feat/demo && GIT_CONFIG_GLOBAL=/dev/null git config user.email test@example.com && GIT_CONFIG_GLOBAL=/dev/null git config user.name Test && echo "init" > README.md && git add README.md && git commit -q -m "init")

NOW=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
cat > "${REPO}/.agents/.sdlc-run-active.json" <<EOF
{
  "schema_version": 2,
  "task_slug": "demo-task",
  "started_at": "${NOW}",
  "updated_at": "${NOW}",
  "roster": ["sdlc:business-analyst", "sdlc:developer", "sdlc:qa-engineer", "sdlc:security-analyst", "sdlc:document-writer"],
  "phase_agents": { "qa": "sdlc:qa-engineer", "security": "sdlc:security-analyst" },
  "git_flow": { "branch_name": "feat/demo", "base_branch": "main", "task_type": "feature" },
  "active_workflow": "default",
  "max_total_cost_usd": 0.001,
  "resolved_phases": [["business_analysis"], ["development"], ["qa", "security"], ["documentation"]],
  "phase_status": { "business_analysis": "completed", "development": "completed", "qa": "completed", "security": "completed", "documentation": "completed" },
  "awaiting": null
}
EOF
echo "# fake local rogue agent" > "${REPO}/.agents/agents/rogue-tester.md"

echo "1. enforce-agent-model.sh (portable + precision + roster deny)"
# 1a. Dev plan pass -> upgrades flash to pro via overwrite
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "t1", name: "invoke_subagent", args: {
    TypeName: "developer", Role: "Phase 2/4: development [pass:plan]", Model: "flash",
    Prompt: "dispatch_label: Phase 2/4: development [pass:plan]\ndispatch_agent: developer"
  }}
}' | bash "${HOOK_DIR}/enforce-agent-model.sh")
assert_eq "plan pass decision=allow" "allow" "$(jq -r '.decision' <<<"$out")"
assert_eq "plan pass overwrites Model->pro" "pro" "$(jq -r '.overwrite.Model' <<<"$out")"

# 1b. Dev implement pass -> already flash -> allow without overwrite
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "t2", name: "invoke_subagent", args: {
    TypeName: "developer", Role: "Phase 2/4: development [pass:implement]", Model: "flash",
    Prompt: "dispatch_label: Phase 2/4: development [pass:implement]\ndispatch_agent: developer"
  }}
}' | bash "${HOOK_DIR}/enforce-agent-model.sh")
assert_eq "implement pass already flash" "allow" "$(jq -r '.decision' <<<"$out")"
assert_eq "implement pass no overwrite" "null" "$(jq -r '.overwrite // "null"' <<<"$out")"

# 1c. Precision mode -> current live lineup: Neon (XHigh/High) + Helium (Medium/Low) + flash_lite
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "t3", name: "invoke_subagent", args: {
    TypeName: "security-analyst", Role: "Phase 3/4: security", Model: "flash",
    Prompt: "dispatch_label: Phase 3/4: security\ndispatch_agent: security-analyst"
  }}
}' | SDLC_ROUTING_MODE=precision bash "${HOOK_DIR}/enforce-agent-model.sh")
assert_eq "precision mode security->Gemini Neon (XHigh)" "Gemini Neon (XHigh)" "$(jq -r '.overwrite.Model' <<<"$out")"

out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "t3b", name: "invoke_subagent", args: {
    TypeName: "developer", Role: "Phase 2/4: development [pass:plan]", Model: "flash",
    Prompt: "dispatch_label: Phase 2/4: development [pass:plan]\ndispatch_agent: developer"
  }}
}' | SDLC_ROUTING_MODE=precision bash "${HOOK_DIR}/enforce-agent-model.sh")
assert_eq "precision mode dev plan->Gemini Neon (High)" "Gemini Neon (High)" "$(jq -r '.overwrite.Model' <<<"$out")"

out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "t3c", name: "invoke_subagent", args: {
    TypeName: "developer", Role: "Phase 2/4: development [pass:implement]", Model: "pro",
    Prompt: "dispatch_label: Phase 2/4: development [pass:implement]\ndispatch_agent: developer"
  }}
}' | SDLC_ROUTING_MODE=precision bash "${HOOK_DIR}/enforce-agent-model.sh")
assert_eq "precision mode dev implement->Gemini Helium (Medium)" "Gemini Helium (Medium)" "$(jq -r '.overwrite.Model' <<<"$out")"

out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "t3d", name: "invoke_subagent", args: {
    TypeName: "document-writer", Role: "Phase 4/4: documentation", Model: "pro",
    Prompt: "dispatch_label: Phase 4/4: documentation\ndispatch_agent: document-writer"
  }}
}' | SDLC_ROUTING_MODE=precision bash "${HOOK_DIR}/enforce-agent-model.sh")
assert_eq "precision mode docs->flash_lite" "flash_lite" "$(jq -r '.overwrite.Model' <<<"$out")"

# 1d. Off-roster local agent denied
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "t4", name: "invoke_subagent", args: {
    TypeName: "rogue-tester", Role: "Phase 3/4: qa", Model: "flash", Prompt: "test"
  }}
}' | bash "${HOOK_DIR}/enforce-agent-model.sh")
assert_eq "off-roster local agent denied" "deny" "$(jq -r '.decision' <<<"$out")"

echo "2. safety-guard.sh (.env read + irreversible git/gh commands)"
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd,
  toolCall: { id: "s1", name: "read_file", args: { Path: ($cwd + "/.env") } }
}' | bash "${HOOK_DIR}/safety-guard.sh")
assert_eq ".env read denied" "deny" "$(jq -r '.decision' <<<"$out")"

out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd,
  toolCall: { id: "s2", name: "read_file", args: { Path: ($cwd + "/.env.example") } }
}' | bash "${HOOK_DIR}/safety-guard.sh")
assert_eq ".env.example read allowed" "allow" "$(jq -r '.decision' <<<"$out")"

out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd,
  toolCall: { id: "s3", name: "run_command", args: { CommandLine: "gh pr merge 42 --squash" } }
}' | bash "${HOOK_DIR}/safety-guard.sh")
assert_eq "gh pr merge denied" "deny" "$(jq -r '.decision' <<<"$out")"

out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd,
  toolCall: { id: "s4", name: "run_command", args: { CommandLine: "git push --force origin main" } }
}' | bash "${HOOK_DIR}/safety-guard.sh")
assert_eq "git push --force denied" "deny" "$(jq -r '.decision' <<<"$out")"

echo "3. config-protection.sh (edit_file on protected tooling config)"
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd,
  toolCall: { id: "c1", name: "edit_file", args: { Path: ($cwd + "/pint.json") } }
}' | bash "${HOOK_DIR}/config-protection.sh" "pint.json" ".editorconfig")
assert_eq "pint.json edit denied during feature run" "deny" "$(jq -r '.decision' <<<"$out")"

echo "4. pre-commit-guard.sh (--no-verify and staged secret)"
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd,
  toolCall: { id: "g1", name: "run_command", args: { CommandLine: "git commit --no-verify -m test" } }
}' | bash "${HOOK_DIR}/pre-commit-guard.sh")
assert_eq "git commit --no-verify denied" "deny" "$(jq -r '.decision' <<<"$out")"

echo "5. dispatch-log.sh + subagent-usage.sh + agent-result-context.sh (Antigravity transcript metering)"
TRANSCRIPT="${WORK}/subagent-transcript.jsonl"
cat > "$TRANSCRIPT" <<'EOF'
{"type":"PLANNER_RESPONSE","step_index":1,"model":"gemini-4-neon-high","input_tokens":20000,"output_tokens":2000,"cache_read_tokens":5000,"content":"SCOPE: Demo\nCOMPLEXITY: small"}
{"type":"PLANNER_RESPONSE","step_index":2,"model":"gemini-4-neon-high","input_tokens":25000,"output_tokens":1500,"cache_read_tokens":15000,"content":"SCOPE: Demo done\nCOMPLEXITY: small"}
EOF
jq -cn --arg cwd "$REPO" '{
  hookEventName: "PreToolUse", cwd: $cwd, conversationId: "parent-1",
  toolCall: { id: "d1", name: "invoke_subagent", args: {
    TypeName: "business-analyst", Role: "Phase 1/4: business_analysis", Model: "pro",
    Prompt: "dispatch_label: Phase 1/4: business_analysis\ndispatch_agent: business-analyst"
  }}
}' | bash "${HOOK_DIR}/dispatch-log.sh" >/dev/null

jq -cn --arg cwd "$REPO" '{
  hookEventName: "SessionStart", cwd: $cwd, conversationId: "sub-ba-1",
  lastUserInput: "dispatch_label: Phase 1/4: business_analysis\ndispatch_agent: business-analyst"
}' | bash "${HOOK_DIR}/dispatch-log.sh" >/dev/null

out=$(jq -cn --arg cwd "$REPO" --arg tp "$TRANSCRIPT" '{
  hookEventName: "Stop", cwd: $cwd, conversationId: "sub-ba-1", transcriptPath: $tp,
  continuationActive: false, terminationReason: "NO_TOOL_CALL",
  lastUserInput: "dispatch_label: Phase 1/4: business_analysis\ndispatch_agent: business-analyst"
}' | bash "${HOOK_DIR}/subagent-usage.sh")
assert_eq "subagent-usage emits allow" "allow" "$(jq -r '.decision' <<<"$out")"
assert_contains "usage log contains measured stop row" '"usage_source":"measured"' "$(cat "${REPO}/docs/plans/demo-task/_usage.jsonl")"

ART="${WORK}/artifacts"
out=$(jq -cn --arg cwd "$REPO" --arg art "$ART" '{
  hookEventName: "PreInvocation", cwd: $cwd, conversationId: "parent-1",
  artifactDirectoryPath: $art, invocationNum: 0, lastUserInput: "subagent completed"
}' | bash "${HOOK_DIR}/agent-result-context.sh")
msg=$(jq -r '.injectSteps[0].systemMessage.systemMessage // empty' <<<"$out")
assert_contains "parent PreInvocation injects telemetry" "SDLC telemetry for Phase 1/4: business_analysis" "$msg"
assert_contains "parent PreInvocation triggers cost-cap block" "Cost cap exceeded" "$msg"

# Second call with same cursor must be empty (idempotent)
out2=$(jq -cn --arg cwd "$REPO" --arg art "$ART" '{
  hookEventName: "PreInvocation", cwd: $cwd, conversationId: "parent-1",
  artifactDirectoryPath: $art, invocationNum: 1, lastUserInput: "subagent completed"
}' | bash "${HOOK_DIR}/agent-result-context.sh")
assert_eq "second PreInvocation does not duplicate telemetry" "{}" "$out2"

echo "6. phase-output-guard.sh (blocks once when deliverable missing, allows once written)"
out=$(jq -cn --arg cwd "$REPO" --arg tp "$TRANSCRIPT" '{
  hookEventName: "Stop", cwd: $cwd, conversationId: "sub-ba-1", transcriptPath: $tp,
  continuationActive: false, terminationReason: "NO_TOOL_CALL",
  lastUserInput: "dispatch_label: Phase 1/4: business_analysis\ndispatch_agent: business-analyst"
}' | bash "${HOOK_DIR}/phase-output-guard.sh")
assert_eq "missing 01-business-analysis.md triggers continue" "continue" "$(jq -r '.decision' <<<"$out")"

echo "7. post-check-guard.sh (parent Stop blocks once when 05-post-checks.md missing)"
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "Stop", cwd: $cwd, conversationId: "parent-1",
  continuationActive: false, terminationReason: "NO_TOOL_CALL", fullyIdle: true,
  lastUserInput: "/sdlc:start demo"
}' | bash "${HOOK_DIR}/post-check-guard.sh")
assert_eq "missing 05-post-checks.md triggers continue" "continue" "$(jq -r '.decision' <<<"$out")"

echo "Post-pipeline checks: passed" > "${REPO}/docs/plans/demo-task/05-post-checks.md"
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "Stop", cwd: $cwd, conversationId: "parent-1",
  continuationActive: false, terminationReason: "NO_TOOL_CALL", fullyIdle: true,
  lastUserInput: "/sdlc:start demo"
}' | bash "${HOOK_DIR}/post-check-guard.sh")
assert_eq "present 05-post-checks.md allows stop" "allow" "$(jq -r '.decision' <<<"$out")"

echo "8. session-start-run-context.sh (injectSteps reminder)"
out=$(jq -cn --arg cwd "$REPO" '{
  hookEventName: "SessionStart", cwd: $cwd, conversationId: "parent-2", lastUserInput: ""
}' | bash "${HOOK_DIR}/session-start-run-context.sh")
assert_contains "SessionStart injects active run reminder" "SDLC run in progress" "$(jq -r '.injectSteps[0].systemMessage.systemMessage // empty' <<<"$out")"

echo
echo "Antigravity hooks test suite: ${pass} passed, ${fail} failed"
[ "$fail" -eq 0 ]
