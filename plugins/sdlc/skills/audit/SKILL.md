---
name: audit
description: "OWASP Top 10 security review of current branch changes or path, written to docs/plans/. Report-only, edits no code. Typed only. Not for: feature implementation or planning (use /sdlc:start or /sdlc:plan)."
disable-model-invocation: true
---

# /sdlc:audit

Runs only the security phase of `/sdlc:start`, on code that already exists. The `security-analyst` agent reports; nothing fixes its findings. It opens no branch, writes no pipeline state (`.agents/.sdlc-run-active.json`) and opens no PR.

Run it in this session, in order.

## Step 1 — Scope

- **With arguments**: each argument is a file or directory relative to the current directory. A path that does not exist is named and the command stops. Scope = every tracked or untracked, non-ignored file under them: `git ls-files --cached --others --exclude-standard -- <paths>`.
- **Without arguments**: the current branch's changes. Get `git_flow.base_branch` and `git_flow.current_branch_is_base` from one call to `bash "${PLUGIN_ROOT:-$HOME/.gemini/config/plugins/sdlc}/scripts/run-plan.sh" --repo . --arguments "audit"` (development checkout: `bash plugins/sdlc/scripts/run-plan.sh --repo . --dev-root . --arguments "audit"`). Scope = `git diff --name-only --diff-filter=d $(git merge-base <base> HEAD)` (committed plus uncommitted changes) plus `git ls-files --others --exclude-standard` (new files).

Stop with one line, dispatching nothing, when:

- not inside a git repository and no arguments were given: `Not a git repository — pass the paths to audit: /sdlc:audit src/`
- the scope is empty — on the base branch say `On {base}, there is no branch diff — pass the paths to audit: /sdlc:audit src/`; otherwise `No changes against {base}.`

Print the scope: `🔒 Audit scope: {N} files ({diff against <base> | paths: <args>})`, then up to 20 of them and `… and {N-20} more`.

## Step 2 — Workspace

`task_slug` = `audit-{current branch or the first path, transliterated to Latin, lowercased, every run of characters other than a-z and 0-9 as one dash, at most 30 characters}-{YYYYMMDD}`; if `docs/plans/{task_slug}/` exists, append `-2`, `-3`, … until free.

Write `docs/plans/{task_slug}/_brief.md`:

```markdown
# Security audit: {scope description}

Mode: security audit only (/sdlc:audit) — there is no implementation report; review the files below as they are.

## Files in scope
- {path}
```

## Step 3 — Review

One `invoke_subagent` call using the `Subagents` array schema:

```text
Subagents: [{ TypeName: "security-analyst", Model: "pro", Role: "Security Analyst", Prompt: ... }]
```

- `TypeName: "security-analyst"`
- `Model: "pro"` — Always pass it, or `enforce-agent-model.sh` rewrites the call. (Tip: paid-plan users can set `routing_mode: inherit-pro` and `/effort xhigh` in the session for XHigh reasoning depth.)
- `Role: "Security Analyst"`
- `Prompt`: the `security` base prompt from `pipeline-orchestrator/SKILL.md` ("Base prompts per phase" / `references/base-prompts.md`) — read it there, do not paraphrase it — with its first line replaced by `Review the files listed in docs/plans/{task_slug}/_brief.md. There is no implementation report (02-development.md) in this run; trace entry points and callers from those files.`, then the per-call trailer: `task_slug`, `dispatch_agent: security-analyst`, `dispatch_label: Audit: {task_slug} → security`, `narrative_language` (`uk` when most word characters of the branch name or arguments are Cyrillic, else `en`), `detailed_output_path: docs/plans/{task_slug}/04-security.md`, `inputs_available: [docs/plans/{task_slug}/_brief.md]`.

## Step 4 — Report

Print the agent's compact summary and the absolute path of `04-security.md`. For Critical and High findings, the next step is to fix them — by hand, or with `/sdlc:start "Fix security findings in docs/plans/{task_slug}/04-security.md" --type=fix`. Do nothing further.
