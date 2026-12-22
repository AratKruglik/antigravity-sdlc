---
name: plan
description: "BA specification and stack architect work plan written to docs/plans/ without editing code. Typed only. Not for: implementation (use /sdlc:start) or security audits (use /sdlc:audit)."
disable-model-invocation: true
---

# /sdlc:plan

Runs only the thinking half of `/sdlc:start`: the business analyst writes the specification, then the stack's architect writes the implementation plan with its numbered proposals. No source file is changed. It opens no branch, writes no pipeline state (`.agents/.sdlc-run-active.json`), runs no QA, security or documentation phase, and opens no PR.

Run it in this session, in order.

## Step 1 — Arguments

If `$ARGUMENTS` is empty, print this and stop — write nothing, dispatch nothing:

```
Usage: /sdlc:plan "<feature description>"
       e.g. /sdlc:plan "Add subscription billing with Stripe"
```

## Step 2 — Plan the run

One `run_command` call:

```bash
bash "${PLUGIN_ROOT:-$HOME/.gemini/config/plugins/sdlc}/scripts/run-plan.sh" --repo . --arguments "$ARGUMENTS"
```

Development checkout fallback: `bash plugins/sdlc/scripts/run-plan.sh --repo . --dev-root . --arguments "…"`. From its JSON take only:

- `task_slug`, `narrative_language`, `stack.project_shape`, `deps_preflight`
- `effective_profile.phase_agents.business_analysis` and `effective_profile.phase_agents.development` — a string (one architect) or an object `{aspect: agent}`
- `effective_profile.convention_skills`
- `print_blocks.stack` — print it verbatim

Ignore its git-flow branch proposal, workflow and skip rules: this command creates no branch and always runs the same two steps. If `halts[]` is non-empty, print each and stop. Without `jq` (an `error` field), fall back to `developer` as the architect and derive the slug as orchestrator Step 2 does.

If `docs/plans/{task_slug}/` already exists, ask **overwrite** / **new slug** (append `-2`, `-3`, … until free) / **abort**.

## Step 3 — Brief

Write `docs/plans/{task_slug}/_brief.md` with `$ARGUMENTS` verbatim, as orchestrator Step 2 item 3 does, then this line:

```
Mode: plan only (/sdlc:plan) — no code is written in this run.
```

## Step 4 — Business analysis

One `invoke_subagent` call using the `Subagents` array schema (`Subagents: [{ TypeName, Model, Role, Prompt }]`), built exactly as `pipeline-orchestrator/SKILL.md` Step 3b-1 builds it: the `business_analysis` base prompt from that skill's "Base prompts per phase" (`references/base-prompts.md`), then the `=== PER-CALL CONTEXT ===` trailer (`branch`/`pr_base_branch`: `none`). Do not copy or paraphrase the base prompt — read it from the skill.

- `TypeName`: the BA agent (`business-analyst` unless a profile overrides it)
- `Model`: the agent's `model:` frontmatter tier (`pro`). Always pass it — without it `enforce-agent-model.sh` rewrites the call.
- `Role`: `Business Analyst` (include `dispatch_agent: business-analyst` and `dispatch_label: Plan: {task_slug} → business_analysis` in the trailer)

Print the agent's compact summary.

## Step 5 — Implementation plan

For each development aspect in canonical order `database → backend → frontend → testing` (one dispatch when `phase_agents.development` is a string), sequentially — the frontend plan reads the backend plan's **Contract for frontend** — make one `invoke_subagent` call using `Subagents: [{ TypeName, Model, Role, Prompt }]`:

- `Prompt`: the `development_plan` base prompt from the skill, `{convention_skills}` filled in, then the per-call trailer with `aspect`, `dispatch_agent: {agent}`, `dispatch_label: Plan: {task_slug} — {aspect} [pass:plan] → {agent}`, and `detailed_output_path: docs/plans/{task_slug}/02-development-plan{-aspect}.md`; `inputs_available` lists `_brief.md`, `01-business-analysis.md` and earlier aspects' plans.
- `TypeName`: the architect name (bare agent name from `effective_profile.phase_agents.development`)
- `Model`: the agent's `model_plan:` tier, else its `model:` tier
- `Role`: `Implementation Architect` (include `[pass:plan]` in `dispatch_label` / `Prompt` so the model hook keeps `model_plan:`; without it the plan runs on the implementation tier).

There is no approval gate: the proposals are the deliverable for the reader to decide on.

## Step 6 — Report

Print, in `narrative_language`:

- each file written, as an absolute path
- the proposals from the architect summaries, numbered as returned
- `Open questions` from the BA summary
- the next step: `/sdlc:start "{$ARGUMENTS verbatim} — see docs/plans/{task_slug}/"`. The business analyst of that run reads sources the brief references; nothing else links the two runs.

If the current directory is inside a git repository, add: `Written inside git repository {repo root} — commit it or move it deliberately.` Do nothing further.
