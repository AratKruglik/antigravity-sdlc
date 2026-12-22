---
name: status
description: "Show active SDLC pipeline run status — task, branch, per-phase line, and cost. Read-only. Not for: starting, planning, or auditing runs."
disable-model-invocation: true
---

# /sdlc:status

Plain-text snapshot of the run recorded in `.agents/.sdlc-run-active.json`, using the same phase markers as the band: `·` pending, `▶` running, `⏸` waiting, `✓` completed, `✗` failed, `–` skipped.

## Execution (script-first)

Run one `run_command` call and print its stdout verbatim:

```bash
bash "${PLUGIN_ROOT}/scripts/run-status.sh" --project-root .
```

Development checkout fallback: `bash plugins/sdlc/scripts/run-status.sh --project-root .`. With no active run it prints `SDLC: no active run`. Costs come from `scripts/usage-report.sh`; the script exits 3 when `jq` is missing — report that and stop.
