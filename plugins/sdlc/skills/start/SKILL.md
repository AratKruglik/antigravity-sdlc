---
name: start
description: "Run full SDLC pipeline (BA→Dev→QA→Security→Docs) for a feature with stack & git auto-detection. Not for: planning-only (/sdlc:plan), audits (/sdlc:audit), or multi-task batches (/sdlc:batch)."
disable-model-invocation: true
---

# /sdlc:start

Single entry point for the SDLC pipeline. It runs **synchronously in the current Antigravity session** (not a detached background job): interactive gates stop for your reply, progress updates via `update_steps` / `update_focus`, and `documentation` opens a Pull Request via `gh pr create` (human merges). Runs checkpoint to `.agents/.sdlc-run-active.json`, so `/sdlc:start --resume` continues from the first unfinished phase.

The `PreInvocation` hook (`hooks/user-prompt-run-plan.sh`) precomputes Steps 0a–1c and `task_slug` via `scripts/run-plan.sh` before orchestration begins; without `jq` or hooks, `pipeline-orchestrator` falls back to its inline script/file checks (`read_file` / `run_command`).

## Step 1 — Validate input & extract flags

If `$ARGUMENTS` is empty **and does not contain `--resume`**, ask the user for a feature description and stop. With `--resume`, the description is optional (loaded from `.agents/.sdlc-run-active.json`).

Extract and strip these flags from `$ARGUMENTS`:

| Flag | Remembered as | Effect |
|---|---|---|
| `--stack=NAME` | `forced_stack` | skips stack auto-detection |
| `--type=NAME` | `forced_task_type` | skips task-type classification (`feature`, `fix`, `bugfix`, `hotfix`, `release`, `refactor`, `docs`, `chore`) |
| `--workflow=NAME` | `forced_workflow` | skips workflow auto-selection |
| `--redetect-git-flow` | `redetect_git_flow` | ignores cached branching-model detection |
| `--redetect-stack` | `redetect_stack` | ignores the `SessionStart` stack-detection cache |
| `--force-preflight` | `force_preflight` | ignores cached dependency preflight |
| `--resume` | `resume` | continues `.agents/.sdlc-run-active.json` from its first unfinished phase (Step R); mutually exclusive with a new description |

Print verbatim:

```text
▶ /sdlc:start
   Description: <the cleaned-up description>
   Forced stack: <forced_stack or "auto-detect">
   Forced task type: <forced_task_type or "auto-classify">
```

## Step 2 — Delegate to `pipeline-orchestrator`

Use `lookup_skill` to load and execute `pipeline-orchestrator` with the cleaned-up description and extracted flags. **Do not improvise or inline orchestration logic** — `pipeline-orchestrator/SKILL.md` is the single authority for Steps R and 0a–5, print-verbatim blocks (`🎯`, `🌿`, `▶ Phase N/M`), gates, model routing, and final telemetry.

## Step 3 — Hard rules & fatal errors

- Never edit project source files directly; delegate to specialist subagents.
- Never skip announcement prints or exit early after BA without an explicit documented abort.
- On unrecoverable failure: print `⛔ Pipeline halted at phase: <name>. Reason: <one-line>`, write partial telemetry to `docs/plans/{task_slug}/_telemetry.json` with `aborted_at_phase: <name>`, and stop.

## Examples

```text
/sdlc:start "Add subscription billing with Stripe"
/sdlc:start "Add /healthz endpoint" --stack=vanilla
/sdlc:start "Fix typo in README"
/sdlc:start "Null pointer in payment handler" --type=hotfix
/sdlc:start "Rework the invoice exporter" --redetect-git-flow
/sdlc:start --resume
```

## Headless mode

Set `SDLC_NONINTERACTIVE=true` (or enable the `noninteractive` plugin option; env var wins) for CI / automation:

- `policy=block` dependency failures emit JSON to stdout and exit 1 (no install prompts).
- `policy=warn` writes one line to stderr and continues; `policy=graceful-degrade` is silent.
- The **branch gate does not ask**: detected model and task type are used as-is, a branch is created when on a base branch, and one summary line goes to stderr. Low-confidence detection falls back to `github-flow`. Set `git.auto_create_branch: false` in `.agents/sdlc.local.yaml` to stay on the checked-out branch.
- The **development plan approval gate** still applies — see `pipeline-orchestrator/SKILL.md` Step 3b-special.
