---
name: doctor
description: >-
  Preflight diagnostic check for Antigravity SDLC: verifies installed plugins, stack detection,
  git branching model, model routing mode, safety setup (deny rules, sandbox, sdlc-check.sh),
  and cost baseline. Use when the user invokes /sdlc:doctor or troubleshoots pipeline setup.
---

# /sdlc:doctor

Runs a read-only diagnostic audit of the Antigravity SDLC setup in the current project.

## Fast path (default)

Run `scripts/doctor.sh` in a single `run_command` call and print its output verbatim:

```bash
bash "${PLUGIN_ROOT:-~/.gemini/config/plugins/sdlc}/scripts/doctor.sh" --repo .
```

(In a development checkout of `antigravity-sdlc`, pass `--dev-root .`: `bash plugins/sdlc/scripts/doctor.sh --repo . --dev-root .`.)

## What it checks

1. **Dependencies & plugins** — scans `~/.gemini/config/plugins/`, `.agents/plugins/`, and `plugins.json` for `sdlc`, foundation libraries, stack plugins, and optional external skills (`runtime-dependencies.json`).
2. **Stack detection** — always computes fresh via `scripts/detect-stack.sh` and compares against the `SessionStart` stack cache age and agreement.
3. **Git flow** — always computes fresh via `scripts/detect-git-flow.sh` and flags any stale `.agents/.sdlc-git-flow.json` cache.
4. **Model routing** — reports `routing_mode` (`portable` vs `precision`), checks agent frontmatter tiers (`pro` / `flash` / `flash_lite`), and detects local `.agents/agents/` name collisions.
5. **Run state** — reports active or stale (>6h) `.agents/.sdlc-run-active.json`.
6. **Safety setup** — audits `.agents/settings.json` + `.agents/sdlc-deny-rules.json` against `references/deny-rules.json`, checks `.agents/sdlc-check.sh`, and notes Antigravity Terminal Sandbox status.
7. **Cost baseline** — reads `docs/cost-baseline.md` (and seeds it from `templates/cost-baseline.md` if absent, never overwriting an existing file).

## No-`jq` fallback

If `jq` is unavailable or `scripts/doctor.sh` errors, read [references/manual-checks.md](./references/manual-checks.md) and perform the checks manually.
