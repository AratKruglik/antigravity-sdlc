# Claude Code vs. Google Antigravity — Harness Differences & Port Architecture

This document records every technical difference between the **Claude Code** harness (`AratKruglik/claude-sdlc` v3.0.0) and the **Google Antigravity** harness (`antigravity-sdlc` v2.0.0), and explains how each capability was ported idiomatically to Antigravity without losing orchestration rigor, safety guarantees, or token/quota efficiency.

---

## 1. Executive Summary Matrix

| Capability | Claude Code (`claude-sdlc` v3.0.0) | Google Antigravity (`antigravity-sdlc` v2.0.0) | Impact / Design Decision |
|---|---|---|---|
| **Plugin manifest** | `.claude-plugin/plugin.json` (allows `dependencies`, `userConfig`, `hooks`, `keywords`, `experimental`) | Root `plugin.json` (strict schema: `name`, `displayName`, `version`, `description`, `logo`, `suggestedPrompts`, `author`, `homepage`, `repository`, `disabled`; unknown fields silently dropped) | Moved all 35 manifests to root `plugin.json` with SVG logos (`assets/logo.svg`). Stored intra-repo dependency graph in root `catalog.json` + `runtime-dependencies.json` (`internal_dependencies`). Verified with `agy plugin validate --strict`. |
| **Plugin discovery & install** | `/plugin marketplace add` → `~/.claude/plugins/cache/` | 1) `~/.gemini/config/plugins/<name>/` (`agy plugin install <dir>`)<br>2) Declarative `~/.gemini/config/plugins.json` & `.agents/plugins.json` (`entries[].path`, `include_only`, `exclude`)<br>3) Workspace `.agents/plugins/` | Built `scripts/install.sh` with `--auto` (auto-detects project stack & resolves foundation dependencies), explicit plugin selection, `--all`, and 4 modes (`agy`, `copy`, `link`, `workspace`). Upgraded `detect-stack.sh` to discover across all 3 Antigravity roots + `plugins.json`. |
| **Skill body size cap** | No 24 KB loader cap | **Hard 24,000-byte cap per `SKILL.md` body** (loader truncates silently past 24 KB; `agy plugin validate --strict` warns!) | Split `pipeline-orchestrator/SKILL.md` (was 81 KB → now ~13 KB) and `doctor/SKILL.md` (was 24.5 KB → now ~2 KB) using Antigravity **progressive disclosure** (`references/base-prompts.md`, `references/manual-checks.md`). Prevents silent truncation AND saves ~15K context tokens per run! |
| **Legacy `workflows/` folder** | `plugins/sdlc/workflows/*.yaml` (custom recipe YAMLs) | Antigravity warns on `workflows/` inside plugins (`plugins don't load Markdown workflows`) | Renamed `plugins/sdlc/workflows/` → `plugins/sdlc/recipes/` (and `.agents/sdlc-recipes/` for project-local custom recipes). Zero warnings under `agy plugin validate --strict`. |
| **Hook file & schema** | `hooks/hooks.json` with `{"hooks":{"Event":[...]}}`, `snake_case` stdin, `hookSpecificOutput` / `exit 2` stdout | **Root `hooks.json`** with `{"named-hook":{"Event":[...]}}`, **camelCase protojson** stdin/stdout (strict schema; unknown keys fail open) | Placed native `hooks.json` at the root of `sdlc` + all 25 stack plugins. Rewrote all hooks to strict Antigravity protojson contracts using `$PLUGIN_ROOT` and `$PLUGIN_DATA`. |
| **Hook lifecycle events** | `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `SubagentStart`, `SubagentStop`, `Stop` | `SessionStart`, `PreInvocation`, `PreToolUse`, `PostToolUse`, `PostInvocation`, `Stop` (no separate `UserPromptSubmit`, `SubagentStart`, or `SubagentStop`) | Mapped every event natively (see §2 below): `UserPromptSubmit` → debounced `PreInvocation` (`invocationNum == 0`); `SubagentStart` → subagent `SessionStart`; `SubagentStop` → subagent `Stop`; `PostToolUse(Agent)` → cursor-tracked parent `PreInvocation`. |
| **Subagent execution model** | Synchronous `Agent()` tool (blocks until completion; parallel = multiple calls in one turn) | **Reactive async `invoke_subagent()`** (launches in background, returns `conversationId`; parent ends turn and wakes reactively on completion) | Adapted orchestrator to launch single or parallel (`qa ∥ security`) `invoke_subagent` calls in one turn and end turn cleanly without polling. Added `dispatch_label:` + `dispatch_agent:` in dynamic prompt trailer for exact correlation (eliminating Claude Code's racy FIFO matching!). |
| **Model routing & effort** | `opus` / `sonnet` / `haiku`; `Agent()` cannot vary `effort` per dispatch | Frontmatter `model:` accepts `pro` / `flash` / `flash_lite` / `inherit`; `invoke_subagent` accepts BOTH portable tiers **and** exact thinking-effort tiers (`Gemini Neon (XHigh)`, `Gemini Neon (High)`, `Gemini Helium (Medium)`, `Gemini Helium (Low)`, `flash_lite`) | **Upgraded two-mode routing:**<br>• `portable` (default, works on ALL Antigravity plans): `pro` (BA, Security, Dev plan), `flash` (Dev implement, QA, DB specialists), `flash_lite` (Docs).<br>• `precision` (`routing_mode: precision` in `.agents/sdlc.local.yaml`): leverages Antigravity's live Gemini 4 thinking-effort tiers (`Gemini Neon (XHigh)` for Security, `Gemini Neon (High)` for BA & Dev plan, `Gemini Helium (Medium)` for Dev implement & QA, `Gemini Helium (Low)` for DB specialists, `flash_lite` for Docs)! |
| **Measured telemetry** | Parses Claude transcript `message.usage` (deduped by `message.id`) | Parses Antigravity `transcriptPath` (`type == "PLANNER_RESPONSE"`, `input_tokens`, `output_tokens`, `cache_read_tokens`, `model`, deduped by `step_index`) | Rewrote `subagent-usage.sh` for Antigravity's native `PLANNER_RESPONSE` schema and Gemini 4 `references/pricing.json`. |
| **Agent tools & MCP** | `Read`, `Glob`, `Grep`, `Edit`, `Write`, `Bash`, `WebSearch`, `WebFetch`, `Skill`, `mcp__*` | `read_file`, `edit_file`, `write_file`, `run_command`, `manage_task`, `search_web`; `subagent: true`, `mainAgent: false`, `commandExecutionPolicy: sandbox`; `mcp_config.json` | Converted all 37 agents to native Antigravity frontmatter & least-privilege tools. Converted `laravel-plugin/mcp.json` → `mcp_config.json` (`disabled: true` by default). |
| **Safety & deny rules** | `.claude/settings.json` `permissions.deny` (`Read(.env)`, `Bash(git ...)`) + optional `/sandbox` | **Antigravity Terminal Sandbox ON by default** + `.agents/settings.json` (`action(target)` syntax) + **`PreToolUse` `safety-guard.sh` hook** enforcing irreversible deny rules even in Auto/Turbo mode | Defense in depth: `/sdlc:security-init` writes `.agents/settings.json` + `.agents/sdlc-deny-rules.json` (arming `safety-guard.sh` on `run_command` and `read_file`). |
| **Live progress UI** | Custom React/Ink terminal mod (`plugins/sdlc/band/`, requires Claude Code ≥ 2.1.346) | Native Antigravity `update_steps` live checklist, `update_focus` status bar, Auxiliary Pane (Subagents/Artifacts/Files Changed), and `ask_question` dialogs | Removed incompatible Claude Ink `band/` mod; integrated native `update_steps`, `update_focus`, and `ask_question` directly into `pipeline-orchestrator` + `/sdlc:status`. |

---

## 2. Deep Dive: Hook Event Mapping & Correlation

### 2.1 Why `UserPromptSubmit` → `PreInvocation` (with Debouncing)

Antigravity's `PreInvocation` fires before **every** model call within a turn (`invocationNum: 0, 1, 2, ...`), not just once per user prompt. Therefore `hooks/user-prompt-run-plan.sh`:
1. Exits immediately with `{}` unless `invocationNum == 0` and `lastUserInput` starts with `/sdlc:start` (or `sdlc:start`).
2. Debounces on `sha1(conversationId + lastUserInput)` in `artifactDirectoryPath/scratch/.sdlc-run-plan-debounce` so a prompt can never be injected twice.
3. Injects the precomputed run plan via `{"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}`.

### 2.2 Why `SubagentStart` / `SubagentStop` → Subagent `SessionStart` / `Stop` + Trailer Correlation

In Antigravity, every subagent spawned via `invoke_subagent` runs in its own conversation with its own `conversationId` and `transcriptPath`, and inherits the plugin's `SessionStart` and `Stop` hooks.

By placing two dynamic keys inside the `=== PER-CALL CONTEXT ===` trailer (which never invalidates the cacheable `=== STABLE PREFIX ===`):
```text
dispatch_label: Phase 2/6: development — backend [pass:plan]
dispatch_agent: laravel-architect
```
Every subagent hook knows **deterministically** which phase, aspect, pass, and agent it belongs to:
1. **`PreToolUse(invoke_subagent)` (parent):**
   - `enforce-agent-model.sh` enforces the roster & declared tier (`{"decision":"allow","overwrite":{"Model":"..."}}` or `{"decision":"deny","reason":"..."}`).
   - `dispatch-log.sh` records a `pending` row in `docs/plans/{slug}/_usage.jsonl`.
2. **`SessionStart` (subagent):**
   - `dispatch-log.sh` reads `dispatch_agent` / `dispatch_label` from `lastUserInput` and appends a `start` row keyed by `conversationId`.
   - `session-start-stack-cache.sh` and `session-start-run-context.sh` detect `dispatch_agent` and stay completely silent (`{}`) inside subagents.
3. **`Stop` (subagent):**
   - `subagent-usage.sh` parses `transcriptPath` (`type == "PLANNER_RESPONSE"`, deduped by `step_index`) and appends the measured `stop` row.
   - `phase-output-guard.sh` checks the deliverable file, required compact summary lines, security fact-forcing, and 3000-token budget; if violated and `continuationActive == false`, returns `{"decision":"continue","reason":"..."}` once so the subagent repairs its output in place.
   - Stack `post-implement-check.sh` (filtered via `--agents "laravel-architect|artisan-specialist"`) runs the stack's typecheck/linter once over `git diff {base}...HEAD` and appends a `post_check` row.
4. **`PreInvocation` (parent wakeup):**
   - `agent-result-context.sh` scans `_usage.jsonl` for completed `stop` / `post_check` rows whose `agent_id` has not yet been reported (tracked in `artifactDirectoryPath/scratch/.sdlc-reported-{slug}.txt`), and injects telemetry + running total + `💸` cost-cap warning + `post_check` diagnostics via `injectSteps` exactly once.
5. **`Stop` (parent):**
   - `post-check-guard.sh` verifies `dispatch_agent` is absent (parent only), `continuationActive == false`, `terminationReason == "NO_TOOL_CALL"`, `fullyIdle == true`, all phases settled, and `05-post-checks.md` missing → returns `{"decision":"continue","reason":"..."}` once.

### 2.3 Exact Advantage Over Claude Code's FIFO Pairing

In Claude Code, two concurrent dispatches of the same bare `agent_type` (e.g., QA fan-out) could swap aspect labels if `SubagentStart` fired out of order relative to `PreToolUse`. In Antigravity, because each subagent carries its own `dispatch_label` and `dispatch_agent` in `lastUserInput` and correlates directly via its unique `conversationId`, concurrent dispatches never swap labels.

---

## 3. Workspace & Configuration Path Mapping

| Purpose | Claude Code | Antigravity |
|---|---|---|
| Global installed plugins | `~/.claude/plugins/cache/` | `~/.gemini/config/plugins/` |
| Declarative plugin registry | *(marketplace cache only)* | `~/.gemini/config/plugins.json` & `.agents/plugins.json` |
| Project instructions | `CLAUDE.md` | `AGENTS.md` / `GEMINI.md` *(reads `CLAUDE.md` as fallback)* |
| Active run state | `.claude/.sdlc-run-active.json` | `.agents/.sdlc-run-active.json` |
| Project local overrides | `.claude/sdlc.local.yaml` | `.agents/sdlc.local.yaml` |
| Git flow cache | `.claude/.sdlc-git-flow.json` | `.agents/.sdlc-git-flow.json` |
| Post-pipeline check script | `.claude/sdlc-check.sh` | `.agents/sdlc-check.sh` |
| Security patterns & deny rules | `.claude/security-patterns.yaml`, `.claude/settings.json` | `.agents/security-patterns.yaml`, `.agents/settings.json`, `.agents/sdlc-deny-rules.json` |
| Project-local custom recipes | `.claude/sdlc-workflows/*.yaml` | `.agents/sdlc-recipes/*.yaml` |
| Plugin env variables | `CLAUDE_PLUGIN_ROOT`, `CLAUDE_PLUGIN_DATA` | `PLUGIN_ROOT`, `PLUGIN_DATA` |
