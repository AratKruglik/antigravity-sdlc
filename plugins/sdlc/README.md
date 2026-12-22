# sdlc

The orchestration layer for **Antigravity SDLC**. It owns the pipeline; framework plugins
register themselves against it via `stack.md` profiles and never modify it.

- **`pipeline-orchestrator`** skill — the single, never-modified pipeline runner.
- **5 pipeline agents**, cost-tiered (`pro` on critical reasoning, `flash` on execution,
  `flash_lite` on structured output), plus **`product-researcher`** for `/sdlc:discover`.
- **`/sdlc:start`**, **`/sdlc:plan`**, **`/sdlc:audit`**, **`/sdlc:discover`**,
  **`/sdlc:doctor`**, **`/sdlc:status`**, **`/sdlc:batch`**, **`/sdlc:list-stacks`**,
  **`/sdlc:security-init`**, **`/sdlc:check-init`** — the command surface.
- **vanilla `stack.md`** — the `priority: 0` fallback profile that matches when no framework
  profile does.

## What gets installed

```
sdlc/
├── plugin.json                               # native Antigravity plugin manifest
├── hooks.json                                # root Antigravity camelCase lifecycle hooks
├── stack.md                                  # vanilla profile
├── security-patterns.yaml                    # 6 core_ stack-agnostic rules
├── skills/
│   ├── start/ plan/ audit/ discover/ doctor/ batch/   # slash commands: /sdlc:<dir>, one SKILL.md each
│   │   status/ list-stacks/ security-init/ check-init/
│   ├── pipeline-orchestrator/SKILL.md        # the orchestrator (core: fast path, dispatch, gates)
│   │   └── references/                       # read on demand: base-prompts, fallback-steps, resume, parallel-aspects, telemetry
│   ├── architect-conventions/SKILL.md        # shared architect contract
│   └── batch-pipeline/SKILL.md               # parallel worktree runs
├── recipes/                                  # default, bugfix, hotfix, refactor, docs-only
├── references/                               # pricing.json, task-type-patterns.json, deny-rules.json, GIT-FLOW.md
├── templates/                                # cost-baseline.md, REVIEW.md, CODEOWNERS
├── scripts/                                  # run-plan.sh, detect-stack.sh, usage-report.sh, detect-git-flow.sh, doctor.sh, security-init.sh, check-init.sh
├── evals/                                    # 5 behavioural eval cases
├── hooks/                                    # see below
└── agents/
    ├── business-analyst.md       (pro,        maxTurns 80,  read-only)
    ├── developer.md              (flash,      maxTurns 120, vanilla implementer)
    ├── qa-engineer.md            (flash,      maxTurns 60,  hard 3-attempt cap)
    ├── security-analyst.md       (pro,        maxTurns 80,  report-only — no edit_file)
    ├── product-researcher.md     (pro,        maxTurns 60,  /sdlc:discover desk research — no edit_file, no run_command)
    └── document-writer.md        (flash_lite, maxTurns 30,  structured PR output)
```

## Hooks

| Hook | Event | Purpose |
|---|---|---|
| `enforce-agent-model.sh` | `PreToolUse` / `invoke_subagent` | enforces roster allowlist & rewrites `Subagents[]` `Model` (`portable`: `pro`/`flash`/`flash_lite`; `inherit-pro`: `inherit`/`flash`/`flash_lite` + recipe escalation) |
| `dispatch-log.sh` | `PreToolUse` / `invoke_subagent`, `SessionStart` | records each dispatch and correlates subagent `conversation_id` |
| `subagent-usage.sh` | `Stop` | meters the finished subagent's `transcript.jsonl` (`PLANNER_RESPONSE`) and prices it |
| `safety-guard.sh` | `PreToolUse` / `run_command\|read_file\|view_file\|write_file\|write_to_file\|edit_file\|replace_file_content` | enforces `.agents/sdlc-deny-rules.json`, `.env*` exfiltration protection, and read-only agent confinement (`business-analyst`, `security-analyst`) |
| `pre-commit-guard.sh` | `PreToolUse` / `run_command` | denies `--no-verify` and staged secrets during a run |
| `config-protection.sh` | `PreToolUse` / `edit_file\|write_file` | shared by stack plugins; denies mid-run tooling-config edits, and (from `sdlc`) edits to `.agents/settings*.json`, `.agents/hooks/`, `.agents/sdlc.local.yaml`, `.agents/sdlc-check.sh` |
| `post-check-guard.sh` | `Stop` | sends the orchestrator back to the post-pipeline checks once when every phase is done and `05-post-checks.md` is missing |
| `post-implement-check.sh` | `Stop` | shared by stack plugins; runs their typecheck once per architect |
| `session-start-stack-cache.sh` | `SessionStart` | precomputes stack detection into `${PLUGIN_DATA}/stack-cache/` (fallback `~/.gemini/config/.sdlc-stack-cache/`) |
| `user-prompt-run-plan.sh` | `PreInvocation` | turn-0 debounced `/sdlc:start` pre-planner |
| `agent-result-context.sh` | `PreInvocation` | cursor-tracked parent wakeup telemetry, cost-cap, and `post_check` injector |

Every run-scoped hook is a no-op outside a pipeline run (except `safety-guard.sh` when armed via `/sdlc:security-init`), and every hook fails open.

## How it works

1. User runs `/sdlc:start "Add subscription billing"`.
2. The slash command invokes the `pipeline-orchestrator` skill.
3. The orchestrator resolves the stack profile per aspect (cache first, full scan otherwise),
   detects the git branching model, classifies the task type and proposes a branch.
4. It resolves a workflow recipe into a list of **groups** — a group is one pipeline step, and
   its members are dispatched concurrently.
5. Each dispatch returns a **compact summary** (≤2–3K tokens); detailed output goes to
   `docs/plans/{slug}/0X-<phase>.md`.
6. Development runs around a human approval gate: `pro` plans; after approval `qa-engineer`
   writes failing acceptance tests from the BA criteria (`03-qa-acceptance.md`); then `flash`
   implements against them and may not edit them.
7. `post_pipeline_checks` from the active profile run at the end and write `05-post-checks.md`;
   the `post-check-guard.sh` `Stop` hook sends the orchestrator back once if that step was skipped.
8. `_telemetry.json` is written with **measured** per-dispatch tokens and cost, then the run
   state file is deleted.

## Live progress UI (native Antigravity)

Instead of an external terminal mod, Antigravity SDLC renders live progress natively:

- **`update_steps`** — live phase checklist pinned in the chat UI (`pending` / `in_progress` / `done` / `skipped` / `failed`).
- **`update_focus`** — live status summary while tool calls and subagents run.
- **`ask_question`** — native multiple-choice prompts for branch approval, plan review, and cost-cap gates.
- **`/sdlc:status`** — prints a text snapshot (task, branch, per-phase markers, and measured cost so far) from `.agents/.sdlc-run-active.json` and `_usage.jsonl` anywhere, including headless `agy` CLI sessions.

## `/sdlc:start` flags

| Flag | Effect |
|---|---|
| `--resume` | continue a crashed or compacted run at the phase it reached |
| `--stack=NAME` | force a stack profile instead of auto-detecting |
| `--type=NAME` | force the task type instead of classifying it |
| `--workflow=NAME` | force a workflow recipe |
| `--redetect-stack` | ignore the session stack cache |
| `--redetect-git-flow` | ignore the cached branching-model detection |
| `--force-preflight` | re-run the dependency preflight instead of using its cache |

## Cost discipline

| Mechanism | Where |
|---|---|
| Model tiering + `effort` | `agents/*.md` frontmatter (`pro` / `flash` / `flash_lite`) |
| Two-tier development phase | `model_plan: pro` (architect plans) vs `model: flash` (architect implements) |
| Turn ceilings | `maxTurns:` per agent — a stuck agent costs a bounded amount |
| QA iteration cap | `agents/qa-engineer.md`, max 3 attempts |
| Compact handoffs | phase prompts in `pipeline-orchestrator/references/base-prompts.md` |
| Skip-rules | `pipeline-orchestrator/SKILL.md` Step 0c — four rules, each with its own trigger |
| Workflow cost caps | `caps.max_total_cost_usd` in a recipe |
| Tool restrictions | per-agent `tools:` allowlist + `commandExecutionPolicy: sandbox` |

Cost per run is **measured, not assumed** — see
[Measured Telemetry](../../README.md#measured-telemetry). Read your own
`docs/cost-baseline.md` rather than any figure quoted in documentation; prices come from
[`references/pricing.json`](references/pricing.json).

## External dependencies

`runtime-dependencies.json` declares optional external skill packages with a per-plugin policy.
All current entries are `policy: warn`: when one is missing the pipeline still runs, with
reduced rigor in the phases that would have used it, and the orchestrator sets a
`{plugin}_unavailable` flag the phase prompts read. The preflight runs once per session and
caches its result to `${PLUGIN_DATA}/deps-preflight.json` (fallback
`~/.gemini/config/.sdlc-deps-preflight.json`); `--force-preflight` re-runs it.
