---
name: check-init
description: Write .agents/sdlc-check.sh — one script that runs every post-pipeline check of the active stacks and exits non-zero on any failure — for a pre-push check, a required CI job and cloud sessions. Safe to re-run.
---

# /sdlc:check-init

Writes `.agents/sdlc-check.sh` in the current project. It runs the same commands the pipeline's Step 4 runs (each active stack's `## Post-pipeline checks`, or `post_pipeline_checks` from `.agents/sdlc.local.yaml` when set), runs every one even after a failure, lists what failed and exits 1 if anything did.

One script means a human before a push, CI on every PR and an unattended cloud session all agree on what "done" means, instead of each one remembering its own list.

## Execution (script-first)

Run one `run_command` call and relay its output:

```bash
bash "${PLUGIN_ROOT}/scripts/check-init.sh" --repo . [--dry-run]
```

Development checkout fallback: `bash plugins/sdlc/scripts/check-init.sh --repo . --dev-root .`.

## Behaviour

- The file is managed: one that carries the marker line is regenerated, one without it is left alone with a warning. Delete the marker line to take the file over.
- No checks for the project (vanilla stack, or `post_pipeline_checks: []`): nothing is written.
- `--dry-run` prints the script and writes nothing.
- During a pipeline run the file is protected from agent edits, together with `.agents/settings*.json`, `.agents/sdlc.local.yaml` and `.agents/hooks/`, so a check cannot be loosened to make a diff pass (a `chore` run stands the guard down). The guard intercepts `edit_file` and `write_file`; Antigravity's terminal sandbox (`commandExecutionPolicy: sandbox`) isolates shell commands at OS level.

## After it runs

Tell the user, in one line each:

- Run `bash .agents/sdlc-check.sh` before a push.
- Add it as a CI job on every pull request and make that job required by name in branch protection; a job behind a condition or not required does not gate anything.
- Leave out any check slower than about two minutes; move those to a separate CI job.
- Re-run `/sdlc:check-init` after installing a stack plugin or changing `post_pipeline_checks`.
- For the rest of the review setup, point at the two templates shipped with the plugin: `${PLUGIN_ROOT}/templates/REVIEW.md` (what counts as Important, evidence, skips, a five-nit cap; the security-analyst applies it when it is in the project root) and `${PLUGIN_ROOT}/templates/CODEOWNERS` (owners for `.github/`, `.agents/`, acceptance tests and manifests). Copy them only if the user asks.
