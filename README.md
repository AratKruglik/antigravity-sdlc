<p align="center">
  <img src="assets/banner.svg" width="100%" alt="antigravity-sdlc: one SDLC pipeline for every stack on Google Antigravity, from a feature request to a reviewed pull request">
</p>

<p align="center">
  <b>A feature request in, a reviewed pull request out — natively built for Google Antigravity.</b><br>
  One orchestrator runs BA → Plan → Tests → Code → QA ∥ Security → Docs → Checks via Antigravity subagents &amp; hooks,<br>
  with an approval gate before any code is written, failing acceptance tests before the code,<br>
  deny rules + Terminal Sandbox for what cannot be undone, Stop-guarded checks, and the right Gemini model tier for each phase.
</p>

<p align="center">
  <a href="https://github.com/AratKruglik/antigravity-sdlc/releases/latest"><img src="https://img.shields.io/github/v/release/AratKruglik/antigravity-sdlc?label=release&color=4A8BF5" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/Google%20Antigravity-native%20plugins-4A8BF5" alt="Google Antigravity native plugins">
  <img src="https://img.shields.io/badge/stacks-25-9B7BF0" alt="25 stack plugins">
  <img src="https://img.shields.io/badge/agents-37-2BB3A6" alt="37 agents">
  <img src="https://img.shields.io/badge/models-Neon%20%C2%B7%20Helium%20%C2%B7%20Flash--Lite-9B7BF0" alt="Gemini Neon, Gemini Helium, and Flash-Lite">
  <a href="#safety-setup-for-unattended-runs"><img src="https://img.shields.io/badge/safety-deny%20rules%20%C2%B7%20sandbox%20%C2%B7%20tests%20first-E5534B" alt="Deny rules, sandbox, tests first, enforced checks"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3DBE6B" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#installation-step-by-step"><b>Installation</b></a> ·
  <a href="#quickstart"><b>Quickstart</b></a> ·
  <a href="#how-it-works-stack-provider-pattern"><b>How it works</b></a> ·
  <a href="#pipeline-phases"><b>Pipeline</b></a> ·
  <a href="#safety-setup-for-unattended-runs">Safety</a> ·
  <a href="#cost-optimization-model--effort">Costs &amp; Routing</a> ·
  <a href="HARNESS-DIFF.md">Claude → Antigravity Diff</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

Multi-stack AI-assisted SDLC pipelines for **Google Antigravity** (App, CLI `agy`, IDE & Extensions), ported from [`claude-sdlc` v3.0.0](https://github.com/AratKruglik/claude-sdlc) and re-engineered natively for Antigravity's plugin loader, protojson lifecycle hooks, reactive subagent runtime, progressive skill disclosure, and Gemini 4 model tiering.

**v2.1.0** *(ported from `claude-sdlc` v3.0.0)* — **35 native Antigravity plugins** (all validated with `agy plugin validate --strict`): 1 core orchestrator (`sdlc`) + 9 shared foundation libraries + 25 stack providers covering JS/TS, PHP/Laravel/Symfony, Laravel for Rust/Go, JVM/.NET, Python, Dart/Flutter, and Swift/Apple.

**Safe to leave running (new in 2.0.0):** irreversible commands (`.env` reads, `git reset --hard`, `git push --force`, `gh pr merge`) are denied deterministically via Antigravity `PreToolUse` (`safety-guard.sh` reading `.agents/sdlc-deny-rules.json`) on top of Antigravity's native Terminal Sandbox; QA writes failing acceptance tests from the spec before the architect writes production code; a `Stop` hook will not let a run end before its post-pipeline checks write `05-post-checks.md`; and a human always merges the PR.

**Quota & limit efficient:** two-tier development phase (`pro` plans, `flash` implements), two-layer model enforcement (`invoke_subagent` + `PreToolUse` `overwrite`), `portable` (default `pro`/`flash`/`flash_lite`) and `inherit-pro` routing modes, deterministic recipe escalation, idle subagent reuse via `send_message`, progressive disclosure under Antigravity's 24 KB skill cap, `PreInvocation` fast-path run planning, skip-rules, and measured `transcript.jsonl` (`PLANNER_RESPONSE`) telemetry. See [MODEL-ROUTING.md](MODEL-ROUTING.md) and [HARNESS-DIFF.md](HARNESS-DIFF.md).

---

## Quickstart

```bash
# 1. Clone the repository
git clone https://github.com/AratKruglik/antigravity-sdlc.git ~/antigravity-sdlc

# 2. Auto-detect your project's stack & install ONLY the needed plugins (+ dependencies)
~/antigravity-sdlc/scripts/install.sh --auto /path/to/your-project

# 3. Inside Antigravity (opened in your project), initialize the safety net (once per project)
/sdlc:security-init   # .agents/settings.json deny rules + safety-guard.sh + security patterns
/sdlc:check-init      # .agents/sdlc-check.sh: every post-pipeline check in one script for CI

# 4. Verify your installation
/sdlc:doctor          # plugins, stack detection, git flow, routing mode, safety audit
/sdlc:list-stacks     # matched stack profiles and priorities

# 5. Run the pipeline
/sdlc:start "Add subscription billing with Stripe"
```

> **Execution model:** `/sdlc:start` orchestrates subagents via Antigravity's reactive `invoke_subagent` runtime while keeping you in control at key gates: the **branch gate** (Step 0b-git), the **development plan approval gate** (`approve`, a pick like `3b`, free-text changes, or `abort`), and final PR merge. Progress is shown live via Antigravity's native `update_steps` checklist and `update_focus` status bar.

---

## Installation (step-by-step)

Antigravity supports installing plugins globally (`~/.gemini/config/plugins/`), registering them zero-copy via `plugins.json`, or sharing them per-project via `.agents/plugins.json`. Pick the workflow that fits you best:

### Option A — Automatic Stack Detection (Recommended)

Point `scripts/install.sh --auto` at your project repository. It runs `detect-stack.sh` across all 25 stack profiles, automatically resolves every required foundation library (`js-foundation`, `php-foundation`, `python-foundation`, etc.) plus `sdlc` core, and installs only what your project actually uses:

```bash
git clone https://github.com/AratKruglik/antigravity-sdlc.git ~/antigravity-sdlc

# Preview what will be installed (no changes made)
~/antigravity-sdlc/scripts/install.sh --auto /path/to/your-project --dry-run

# Install via `agy plugin install` (or copy to ~/.gemini/config/plugins/)
~/antigravity-sdlc/scripts/install.sh --auto /path/to/your-project
```

### Option B — Zero-Copy Link via `~/.gemini/config/plugins.json` (Best for `git pull` updates)

Instead of copying plugin folders, register your clone directly in Antigravity's global `~/.gemini/config/plugins.json` with an `include_only` filter. Running `git pull` inside `~/antigravity-sdlc` updates every plugin immediately:

```bash
# Auto-detect and link only your project's stacks
~/antigravity-sdlc/scripts/install.sh --auto /path/to/your-project --mode link

# Or specify stacks explicitly (dependencies like sdlc + php-foundation + js-foundation are added automatically)
~/antigravity-sdlc/scripts/install.sh laravel-plugin inertia-react-plugin --mode link

# Note: --all (35 plugins) adds significant customization metadata across every session.
# Prefer --auto /path/to/your-project or explicit stacks above unless you need every stack.
~/antigravity-sdlc/scripts/install.sh --all --mode link
```

### Option C — Explicit Stack Install via `scripts/install.sh` or `agy plugin install`

List all available plugins and their dependencies:

```bash
~/antigravity-sdlc/scripts/install.sh --list
```

Install specific stacks with automatic dependency resolution:

```bash
# Examples:
~/antigravity-sdlc/scripts/install.sh laravel-plugin inertia-vue-plugin
~/antigravity-sdlc/scripts/install.sh nextjs-plugin
~/antigravity-sdlc/scripts/install.sh nestjs-plugin angular-plugin
~/antigravity-sdlc/scripts/install.sh fastapi-plugin react-plugin
~/antigravity-sdlc/scripts/install.sh spring-boot-plugin
~/antigravity-sdlc/scripts/install.sh flutter-plugin
~/antigravity-sdlc/scripts/install.sh apple-plugin
~/antigravity-sdlc/scripts/install.sh laravel-rust-plugin inertia-react-plugin
~/antigravity-sdlc/scripts/install.sh laravel-go-plugin inertia-react-plugin
```

Or install manually using Antigravity's native CLI (`agy`):

```bash
# Always install core first, plus the matching *-foundation if required by your stack:
agy plugin install ~/antigravity-sdlc/plugins/sdlc
agy plugin install ~/antigravity-sdlc/plugins/php-foundation
agy plugin install ~/antigravity-sdlc/plugins/laravel-plugin

# Verify installed plugins
agy plugin list
```

### Option D — Team Sharing via Workspace `.agents/plugins.json`

Commit `.agents/plugins.json` in a project repository (pointing to a shared checkout or submodule) so every teammate gets the exact same stack plugins automatically:

```bash
~/antigravity-sdlc/scripts/install.sh --auto /path/to/your-project --mode workspace
```

### Post-Install Verification (Once per Project)

Open your project in Antigravity (App, IDE, or `agy` CLI) and run:

```text
/sdlc:security-init --dry-run   # preview deny rules & security patterns first
/sdlc:security-init             # writes .agents/settings.json, .agents/sdlc-deny-rules.json, .agents/security-patterns.yaml
/sdlc:check-init                # writes .agents/sdlc-check.sh — make it a required CI job
/sdlc:doctor                    # verifies plugins, stack detection, git flow, routing mode, safety
/sdlc:list-stacks               # lists every matched stack profile and priority
```

> **Desktop UI note:** Newly installed plugins are picked up by Antigravity's language server on the very next turn. If you open the **Customizations → Plugins** page in the desktop app and don't see a newly installed plugin yet, refresh the UI or restart the desktop app.

---

## How It Works: Stack Provider Pattern

```text
┌───────────────────────────────────────────────────────────────────────┐
│                              sdlc (core)                              │
│  ┌─────────────────────────────────────────────────────────────────┐  │
│  │ pipeline-orchestrator (skill ≤20KB + progressive references/)   │  │
│  │                                                                 │  │
│  │ 1  BA                 -> business-analyst (pro / high)          │  │
│  │ 2  Dev  plan          => stack provider's architect (pro)       │  │
│  │         approval gate    you approve, pick (3b) or change       │  │
│  │         tests first   -> qa-engineer [pass:acceptance] (flash)  │  │
│  │         implement     => stack provider's architect (flash)     │  │
│  │ X  extra phases       => stack-specific (e.g. database)         │  │
│  │ 3  QA ∥ Security      -> qa-engineer (flash) ∥ security (pro)   │  │
│  │ 4  Docs / PR          -> document-writer (flash_lite, human PR) │  │
│  │    post-checks        -> stack's checks; Stop hook enforces     │  │
│  └─────────────────────────────────────────────────────────────────┘  │
│  root hooks.json: PreInvocation · PreToolUse · PostToolUse · Stop     │
│  safety: safety-guard.sh + .agents/settings.json + Terminal Sandbox   │
│                                  ▲                                    │
│                                  │ reads stack.md profiles            │
└──────────────────────────────────┬────────────────────────────────────┘
                                   │
     ┌──────────────┬──────────────┼──────────────┬──────────────┐
     │              │              │              │              │
┌────▼─────┐   ┌────▼─────┐   ┌────▼─────┐   ┌────▼─────┐   ┌────▼─────┐
│ laravel  │   │  nodejs  │   │  nestjs  │   │  nextjs  │   │  react   │
│  plugin  │   │  plugin  │   │  plugin  │   │  plugin  │   │  plugin  │
│ stack.md │   │ stack.md │   │ stack.md │   │ stack.md │   │ stack.md │
└──────────┘   └──────────┘   └──────────┘   └──────────┘   └──────────┘
   … and 20 more stack plugins, each with its own stack.md & hooks.json
```

**Key principles:**

1. **Core never changes.** Pipeline logic lives exclusively in `plugins/sdlc/skills/pipeline-orchestrator/`.
2. **Plugins register themselves** via `stack.md` frontmatter — declaring auto-detection rules, priority, aspects, agents per phase, and convention skills.
3. **Per-aspect dispatch.** Multi-stack projects get specialist agents per aspect (`database → backend → frontend → testing`).
4. **Priority wins.** Higher priority numbers encode framework specialization (`nextjs` 250 > `react` 150 > `nodejs` 100 > `vanilla` 0).
5. **Enforced, not suggested.** Irreversible commands are blocked by `safety-guard.sh` + `.agents/settings.json` + Antigravity's Terminal Sandbox; config edits are blocked by `config-protection.sh`; end-of-run checks are enforced by `post-check-guard.sh` (`Stop`).

### Stack Priority Table

| Priority | Plugin | Aspects | Detect |
|---|---|---|---|
| 0 | `vanilla` (sdlc) | — | `*` (always matches) |
| 100 | `nodejs-plugin` | backend | `package.json` + express/fastify/koa/hapi/hono (framework-less Node: `--stack=nodejs`) |
| 100 | `laravel-plugin` | backend, database | `composer.json` + `laravel/framework` |
| 100 | `symfony-plugin` | backend, database | `composer.json` + `symfony/framework-bundle` |
| 100 | `java-plugin` | backend | `pom.xml` or `build.gradle` or `build.gradle.kts` |
| 100 | `aspnet-core-plugin` | backend, database | `appsettings.json` in the root or up to 4 levels deep |
| 100 | `python-plugin` | backend | `pyproject.toml` or `requirements.txt` or `setup.py` or `Pipfile` |
| 100 | `dart-plugin` | backend | `pubspec.yaml` |
| 100 | `swift-plugin` | backend | `Package.swift` |
| 100 | `laravel-rust-plugin` | backend | `Cargo.toml` + `laravel-rust` crate |
| 100 | `laravel-go-plugin` | backend | `go.mod` + `go.laravel.com` |
| 120 | `kotlin-plugin` | backend | Kotlin JVM plugin in `build.gradle(.kts)` / `libs.versions.toml` / `pom.xml` |
| 150 | `react-plugin` | frontend | `package.json` + `react` (without `next`, `react-native`) |
| 150 | `vue-plugin` | frontend | `package.json` + `vue` |
| 150 | `spring-boot-plugin` | backend | any build file or `gradle/libs.versions.toml` + `spring-boot` marker |
| 150 | `django-plugin` | backend, database | Django `manage.py`, or Django in `pyproject.toml`/`requirements.txt`/`Pipfile`/`setup.py` |
| 150 | `fastapi-plugin` | backend, database | `fastapi` in `pyproject.toml`/`requirements.txt`/`Pipfile`/`setup.py` |
| 150 | `flask-plugin` | backend, database | `Flask` in `pyproject.toml`/`requirements.txt`/`Pipfile`/`setup.py` |
| 175 | `inertia-vue-plugin` | frontend | `package.json` + `@inertiajs/vue3` |
| 175 | `inertia-react-plugin` | frontend | `package.json` + `@inertiajs/react` |
| 200 | `nestjs-plugin` | backend, database | `package.json` + `@nestjs/core` |
| 200 | `angular-plugin` | frontend | `package.json` + `@angular/core` |
| 250 | `nextjs-plugin` | backend, frontend | `package.json` + `next` |
| 300 | `react-native-plugin` | frontend | `package.json` + `react-native` |
| 300 | `flutter-plugin` | backend, frontend | `pubspec.yaml` + `sdk: flutter` |
| 300 | `apple-plugin` | backend, frontend | `*.xcodeproj` / `*.xcworkspace` / `Project.swift` / `Tuist.swift` / XcodeGen `project.yml` in root |

---

## Pipeline Phases

```text
Phase 1: BA → business-analyst (pro / high)
          ↓ output: docs/plans/{slug}/01-business-analysis.md
Phase 2: Dev → [stack agent] (pro plan → approval gate → flash implement)
          ↓ between the gate and the code:
            qa [pass:acceptance] → failing tests, one per BA acceptance criterion
          ↓ output: docs/plans/{slug}/02-development-plan.md, 03-qa-acceptance.md, 02-development.md
Phase 3: QA ∥ Security → qa-engineer (flash / medium, max 3 attempts)
                       ∥ security-analyst (pro / xhigh, report-only)
          ↓ output: docs/plans/{slug}/03-qa.md, 04-security.md
          ↓ then, only if Critical/High were found:
            security [pass:fix]  → the development architect applies minimal-diff fixes
            qa [pass:verify]     → the existing suite is re-run
Phase 4: Docs → document-writer (flash_lite / low)
          ↓ output: PR on GitHub (decisions, risk, revert plan; a human merges)
Then:    post-pipeline checks → 05-post-checks.md (Stop hook enforces completion)
```

- **Tests before code:** After you approve the plan, `qa-engineer` writes one failing acceptance test per BA criterion before the architect writes production code.
- **Short-answer approval gate:** Plans arrive as numbered proposals with alternatives in `02-development-plan.md`. Reply `approve`, `3b`, `2a 5c`, free text, or `abort`.
- **Report-only Security:** `security-analyst` has no `edit_file` tool. Critical/High findings are applied by the development architect in `[pass:fix]`, then verified by `qa-engineer` in `[pass:verify]`.
- **OpenSpec support:** When `openspec/` exists at the repo root, BA/Dev/Docs keep OpenSpec change specs in sync automatically.

---

## Commands

| Command | Purpose |
|---|---|
| `/sdlc:start "feature"` | Run the full pipeline (5 phases, acceptance tests before code, parallel QA ∥ Security, Stop-guarded post-checks) |
| `/sdlc:batch "task1" "task2"` | Run isolated parallel pipelines for multiple tasks using Antigravity `Workspace: "branch"` subagents |
| `/sdlc:discover "idea"` | Desk research on a new-service idea: alternatives, first segment, kill-level hypotheses, verdict (`docs/discovery/{slug}/`) |
| `/sdlc:plan "feature"` | Specification and implementation plan only (BA + Architect proposals in `docs/plans/{slug}/`). No code, branch, or PR |
| `/sdlc:audit [path ...]` | Security review only: OWASP Top 10 report on branch diff or given paths (`docs/plans/audit-…/04-security.md`) |
| `/sdlc:list-stacks` | Show detected stack profiles and their priorities |
| `/sdlc:doctor` | Preflight audit: installed plugins, stack detection, git flow, routing mode, safety rules, check script, cost baseline |
| `/sdlc:status` | Active run snapshot: task, branch, per-phase status, cost/tokens so far |
| `/sdlc:security-init` | Materialize `.agents/security-patterns.yaml`, `.agents/sdlc-security-guidance.md`, `.agents/settings.json` deny rules, and `.agents/sdlc-deny-rules.json` |
| `/sdlc:check-init` | Write `.agents/sdlc-check.sh`: every post-pipeline check of the active stacks in one script for pre-push and CI |

### `/sdlc:start` flags

| Flag | Effect |
|---|---|
| `--stack=NAME` | Force a stack profile instead of auto-detecting |
| `--type=NAME` | Force task type (`feature`, `fix`, `bugfix`, `hotfix`, `release`, `refactor`, `docs`, `chore`) |
| `--workflow=NAME` | Force a workflow recipe (`default`, `bugfix`, `hotfix`, `refactor`, `docs-only`, or custom in `.agents/sdlc-recipes/`) |
| `--redetect-git-flow` | Ignore cached `.agents/.sdlc-git-flow.json` and re-detect |
| `--redetect-stack` | Ignore `SessionStart` stack cache and re-scan |
| `--force-preflight` | Ignore cached dependency preflight |
| `--resume` | Resume an active/interrupted run from `.agents/.sdlc-run-active.json` |

---

## Dynamic Workflow Recipes & Git Flow Awareness

Recipes live in `plugins/sdlc/recipes/*.yaml` (or project-local `.agents/sdlc-recipes/*.yaml`):

| Recipe | Phases | Auto-selects when |
|---|---|---|
| `default` | BA → Dev → (QA ∥ Security) → Docs | any task |
| `bugfix` | Dev → (QA ∥ Security) → Docs | task type is `fix` or `bugfix`; ≤500 LOC |
| `hotfix` | Dev → (QA ∥ Security) → Docs | task type is `hotfix`; ≤200 LOC; runaway cost cap |
| `refactor` | Dev → (QA ∥ Security) → Docs | task type is `refactor` |
| `docs-only` | Docs | task type is `docs`; config-only diff; runaway cost cap |

**Git Flow Awareness:** Before Phase 1, `scripts/detect-git-flow.sh` detects `git-flow` vs `github-flow`, learns your branch naming convention (`{prefix}/{TICKET}-{slug}`) from repo history and `AGENTS.md`/`GEMINI.md`/`CONTRIBUTING.md`, proposes the branch via `ask_question`, and sets the correct `--base` for PR creation (with back-merge reminders on `hotfix` and `release`). See [`plugins/sdlc/references/GIT-FLOW.md`](plugins/sdlc/references/GIT-FLOW.md).

---

## Safety Setup for Unattended Runs

Antigravity gives you three layered, deterministic safety boundaries:

1. **Antigravity Terminal Sandbox (OS-level, ON by default):** Every subagent with `run_command` ships with `commandExecutionPolicy: sandbox` so shell commands are contained by macOS `sandbox-exec` / Linux namespaces with no unauthorized network or host-filesystem writes.
2. **Deterministic Deny Rules (`safety-guard.sh` + `.agents/sdlc-deny-rules.json`):** `/sdlc:security-init` writes `.agents/sdlc-deny-rules.json`, which is the active runtime enforcement enforced by `plugins/sdlc/hooks/safety-guard.sh` (`PreToolUse` on `run_command|read_file`) to block `.env` reads, `git reset --hard`, `git push --force`, `gh pr merge`, etc. even in Auto or Turbo modes. Native Antigravity CLI user permissions live at `~/.gemini/antigravity-cli/settings.json` (and `/sdlc:security-init` also generates workspace `.agents/settings.json` deny entries).
3. **Run-Scoped Guards & Enforced Post-Checks:**
   - `pre-commit-guard.sh` (`PreToolUse(run_command)`): blocks `git commit --no-verify` and staged secrets (naming `file:line`).
   - `config-protection.sh` (`PreToolUse(edit_file|write_file)`): blocks edits to stack linter/typecheck configs and `.agents/sdlc*` unless `task_type == chore`.
   - `phase-output-guard.sh` (`Stop` on subagents): enforces deliverable files, compact summary labels, security fact-forcing, and the 3000-token handoff budget in place (`{"decision":"continue"}`).
   - `post-check-guard.sh` (`Stop` on parent): prevents the run from ending until Step 4 writes `docs/plans/{slug}/05-post-checks.md`.
   - `/sdlc:check-init`: generates `.agents/sdlc-check.sh` so humans and CI run the exact same checks.

---

## Hook Fast Path & Measured Telemetry

Every static check is computed in bash + `jq` outside the model via Antigravity's protojson hooks (`plugins/sdlc/hooks.json` + stack `hooks.json`):

| Lifecycle Hook | Script | Role |
|---|---|---|
| `SessionStart` | `session-start-stack-cache.sh` | Precomputes stack detection into `$PLUGIN_DATA/stack-cache/` silently (`{}`) |
| `SessionStart` | `dispatch-log.sh` | Correlates subagent `conversationId` with `dispatch_label` / `dispatch_agent` |
| `SessionStart` | `session-start-run-context.sh` | Injects a one-line resume reminder when `.agents/.sdlc-run-active.json` is fresh |
| `PreInvocation` (`invocationNum==0`) | `user-prompt-run-plan.sh` | Precomputes Steps 0a–1c + task slug for `/sdlc:start` (debounced via `artifactDirectoryPath/scratch/`) |
| `PreInvocation` (parent wakeup) | `agent-result-context.sh` | Injects newly completed subagent telemetry, running totals, `💸` cost-cap block, and stack `post_check` findings |
| `PreToolUse(invoke_subagent)` | `enforce-agent-model.sh` | Enforces run roster + declared/escalated `model` / `model_plan` tier via `overwrite: {"Subagents": [...]}` |
| `PreToolUse(run_command\|read_file)` | `safety-guard.sh`, `pre-commit-guard.sh` | Blocks `.env` reads, destructive git/gh commands, `--no-verify`, and staged secrets |
| `PreToolUse(edit_file\|write_file)` | `config-protection.sh` | Protects `.agents/sdlc*` and stack linter configs during non-`chore` runs |
| `PostToolUse(edit_file\|write_file)` | Stack `hooks.json` → `run-tool.sh` | Runs file-scoped stack formatters (`pint`, `prettier`, `ruff`, `gofmt`, `rustfmt`, …) local-first, Docker-second |
| `Stop` (subagent) | `subagent-usage.sh`, `phase-output-guard.sh`, `post-implement-check.sh` | Measures `PLANNER_RESPONSE` tokens from `transcriptPath`, enforces handoff contract once, and runs batched stack lint/typecheck |
| `Stop` (parent) | `post-check-guard.sh` | Blocks stopping once if all phases finished without writing `05-post-checks.md` |

---

## Cost Optimization: model + effort

### Routing Modes & Fallback (`portable` / `inherit-pro` / `inherit-all` / `flash-only`)

`invoke_subagent`'s `Model` field accepts only **4 abstract tier aliases**: `"inherit" | "flash_lite" | "flash" | "pro"`. These are **not** legacy Gemini Pro/Flash model names — the Antigravity harness maps them to the live lineup available on your plan and falls back automatically when a frontier model is unavailable.

1. **`portable` (default — works on ALL Antigravity plans: Free, Plus, Pro, Ultra, Team, Enterprise):**
   Uses Antigravity's universal aliases: `pro` (high-leverage planning, BA, security — resolves to **Gemini Neon** / **Carbon** on paid plans, or automatically falls back to **Gemini Helium** / **Hydrogen** on limited plans), `flash` (bulk implementation, QA, migrations — **Gemini Helium** / **Hydrogen**), and `flash_lite` (PR documentation).
2. **`inherit-pro` (opt-in for paid Google AI Pro / Ultra / Team / Enterprise plans):**
   Set `routing_mode: inherit-pro` in `.agents/sdlc.local.yaml` (or `export SDLC_ROUTING_MODE=inherit-pro`). Maps `pro`-tier dispatches (`business-analyst`, `security-analyst`, Dev `[pass:plan]`, and escalated dispatches) to `inherit` so your exact session model and effort flow through (e.g. `Gemini Neon` at `High`/`XHigh`), while keeping `flash` and `flash_lite` phases cheap.
3. **`inherit-all` (alias: `inherit` — explicit session fallback):**
   Maps **all** tiers (`pro`, `flash`, `flash_lite`) to `inherit` so every subagent uses the current session model.
4. **`flash-only` (explicit no-`pro` fallback / quota saver):**
   Caps `pro` (including escalated dispatches) to `flash`, keeping `flash_lite` unchanged.
5. **Exact per-worker model+effort names:** Model+effort labels such as `Neon High`/`XHigh` or `Helium Medium`/`Low` apply only to `/swarm` or CLI `--model`/`--effort` flags, not `invoke_subagent`'s `Model` field.

> **Parent session recommendation:** Use **`Gemini Helium (Medium/High)`** (or `Gemini Neon (Low)`) for routine `/sdlc:start` parent sessions instead of `Orchestrator (Neon)` to avoid wasteful double Planner→Executor roundtrips on mechanical orchestrator wakeups. Use `Gemini Neon` (`High` or `XHigh`) with `routing_mode: inherit-pro` for `/sdlc:audit` or high-assurance runs.

### model+effort table for all agents

Development-phase agents carry a second tier in `model_plan` — resolved for the planning pass only, with `model` used for implementation.

| Agent | Plugin | model | model_plan | effort | Rationale |
|---|---|---|---|---|---|
| `business-analyst` | sdlc | `pro` | — | `high` | Requirement errors cascade through every later phase; small token volume, maximum leverage |
| `security-analyst` | sdlc | `pro` | — | `xhigh` | Non-obvious vulnerabilities (TOCTOU, JWT confusion, SSRF) need deep reasoning, and a miss here is silent |
| `developer` | sdlc | `flash` | `pro` | `medium` | Vanilla fallback — `pro` plans, `flash` executes against the approved plan |
| `qa-engineer` | sdlc | `flash` | — | `medium` | Writes failing acceptance tests before code, then tests against them; 3-attempt cap keeps quota bounded |
| `document-writer` | sdlc | `flash_lite` | — | `low` | Structured PR & release notes from known artifacts; lowest quota footprint |
| `product-researcher` | sdlc | `pro` | — | `high` | Desk research for `/sdlc:discover`; runs once per idea, outside the pipeline |
| `angular-architect` | angular | `flash` | `pro` | `medium` | Angular standalone/NgModule, signals, NgRx |
| `apple-architect` | apple | `flash` | `pro` | `medium` | iOS / iPadOS / macOS / watchOS apps — SwiftUI, Observation, SwiftData |
| `dart-architect` | dart | `flash` | `pro` | `medium` | Plain Dart — packages, CLIs, shelf/dart_frog servers |
| `aspnet-core-architect` | aspnet-core | `flash` | `pro` | `medium` | Minimal API / MVC, DTOs, FluentValidation, DI, authorization, HTTPS/HSTS |
| `django-architect` | django | `flash` | `pro` | `medium` | Django views, DRF ViewSets/serializers, URLconf, models |
| `fastapi-architect` | fastapi | `flash` | `pro` | `medium` | APIRouter, Pydantic v2, Depends, async SQLAlchemy, OAuth2/JWT |
| `flutter-architect` | flutter | `flash` | `pro` | `medium` | Flutter data layer + UI; follows installed state/router packages |
| `flask-architect` | flask | `flash` | `pro` | `medium` | App factory, Blueprints, Flask-Login/JWT, Marshmallow/WTForms |
| `inertia-react-architect` | inertia-react | `flash` | `pro` | `medium` | Inertia.js + React server-driven pages, no React Router |
| `inertia-vue-architect` | inertia-vue | `flash` | `pro` | `medium` | Inertia.js + Vue 3 server-driven pages, no client-side router |
| `java-architect` | java | `flash` | `pro` | `medium` | Plain Java — records, domain objects, build tooling |
| `kotlin-architect` | kotlin | `flash` | `pro` | `medium` | Kotlin/JVM — Ktor, coroutines, null-safe domain types |
| `laravel-architect` | laravel | `flash` | `pro` | `medium` | Laravel idioms + Inertia props contract |
| `laravel-go-architect` | laravel-go | `flash` | `pro` | `medium` | Laravel for Go — handlers, models, migrations, policies, jobs + Inertia props contract |
| `laravel-rust-architect` | laravel-rust | `flash` | `pro` | `medium` | Laravel for Rust — handlers, models, migrations, policies, jobs + Inertia props contract |
| `nest-architect` | nestjs | `flash` | `pro` | `medium` | Convention skills carry per-domain depth |
| `nextjs-architect` | nextjs | `flash` | `pro` | `medium` | RSC/Client patterns well-defined by spec and convention skills |
| `node-architect` | nodejs | `flash` | `pro` | `medium` | Express/Fastify — implementation driven by clear Node.js idioms |
| `python-architect` | python | `flash` | `pro` | `medium` | Plain Python — CLI tools, pipelines, API clients |
| `react-architect` | react | `flash` | `pro` | `medium` | React conventions and state/routing skills |
| `rn-architect` | react-native | `flash` | `pro` | `medium` | Expo/bare + iOS/Android axes |
| `spring-boot-architect` | spring-boot | `flash` | `pro` | `medium` | Spring Boot — controllers, JPA, migrations, Spring Security |
| `swift-architect` | swift | `flash` | `pro` | `medium` | Plain Swift — SwiftPM packages, CLIs, Vapor/Hummingbird servers |
| `symfony-architect` | symfony | `flash` | `pro` | `medium` | Attribute routing, controllers-as-services, DI, Voters, Serializer, Messenger, Twig |
| `vue-architect` | vue | `flash` | `pro` | `medium` | Vue 3/2 detection + convention skills |
| `efcore-specialist` | aspnet-core | `flash` | — | `low` | EF Core Fluent API config, indexes, migration generation and verification |
| `django-migrations-specialist` | django | `flash` | — | `low` | Model fields/Meta indexes, makemigrations/sqlmigrate/migrate, migrate --check |
| `alembic-specialist` | fastapi | `flash` | — | `low` | SQLAlchemy 2.0 mapped classes, autogenerated Alembic revisions, upgrade + verify |
| `flask-migrate-specialist` | flask | `flash` | — | `low` | Flask-Migrate revision, upgrade, schema check |
| `artisan-specialist` | laravel | `flash` | — | `low` | Mechanical DB work: column types, indexes, factories |
| `doctrine-specialist` | symfony | `flash` | — | `low` | Doctrine entity mappings, generated migrations, fixtures, schema verification |

---

## Available Plugins (35 Native Antigravity Plugins)

| Plugin | Type | Stack / Technology |
|---|---|---|
| `sdlc` | Core | Pipeline orchestrator + 6 core agents (`/sdlc:start`, `/sdlc:plan`, `/sdlc:audit`, `/sdlc:discover`, `/sdlc:batch`, `/sdlc:doctor`, `/sdlc:list-stacks`, `/sdlc:status`, `/sdlc:security-init`, `/sdlc:check-init`) |
| `js-foundation` | Shared lib | TypeScript + npm patterns |
| `php-foundation` | Shared lib | PHP 8 conventions + Composer + PHPUnit/Pest |
| `java-foundation` | Shared lib | Java conventions + Maven/Gradle + JVM testing |
| `csharp-foundation` | Shared lib | C# conventions + dotnet CLI/NuGet + xUnit/Moq/FluentAssertions |
| `python-foundation` | Shared lib | Python conventions + pyproject/uv/ruff/mypy + pytest |
| `dart-foundation` | Shared lib | Dart 3 conventions + pub/lints + package:test |
| `swift-foundation` | Shared lib | Swift 6 conventions + SwiftPM/xcodebuild + Swift Testing/XCTest |
| `rust-foundation` | Shared lib | Rust conventions + Cargo/rustfmt/clippy + cargo test |
| `go-foundation` | Shared lib | Go conventions + modules/gofmt/vet/golangci-lint + table-driven tests |
| `nodejs-plugin` | Stack provider | Express / Fastify / Koa / Hapi / Hono / plain Node.js |
| `nestjs-plugin` | Stack provider | NestJS + TypeORM/Prisma/Mongoose |
| `nextjs-plugin` | Stack provider | Next.js App Router (full-stack) |
| `react-plugin` | Stack provider | React SPA (Vite/Webpack) |
| `vue-plugin` | Stack provider | Vue 3 SPA |
| `angular-plugin` | Stack provider | Angular 18-22 |
| `react-native-plugin` | Stack provider | React Native / Expo |
| `flutter-plugin` | Stack provider | Flutter (mobile / web / desktop) |
| `dart-plugin` | Stack provider | Plain Dart (CLI / package / shelf / dart_frog) |
| `apple-plugin` | Stack provider | Apple apps — iOS / iPadOS / macOS / watchOS (Swift + SwiftUI) |
| `swift-plugin` | Stack provider | Plain Swift (SwiftPM package / CLI / Vapor / Hummingbird) |
| `laravel-rust-plugin` | Stack provider | Laravel for Rust (`laravel-rust` crate) + bundled starter skills |
| `laravel-go-plugin` | Stack provider | Laravel for Go (`go.laravel.com`) + bundled starter skills |
| `inertia-vue-plugin` | Stack provider | Inertia.js + Vue 3 |
| `inertia-react-plugin` | Stack provider | Inertia.js + React |
| `laravel-plugin` | Stack provider | Laravel + Eloquent + Artisan + Boost MCP (`mcp_config.json`) |
| `symfony-plugin` | Stack provider | Symfony + Doctrine ORM + Twig / API Platform |
| `java-plugin` | Stack provider | Plain Java (Maven/Gradle) |
| `spring-boot-plugin` | Stack provider | Spring Boot REST + Spring Data JPA + Flyway/Liquibase |
| `kotlin-plugin` | Stack provider | Kotlin/JVM (Ktor / CLI / library) |
| `aspnet-core-plugin` | Stack provider | ASP.NET Core Web API + EF Core (.NET 6+) |
| `python-plugin` | Stack provider | Plain Python (CLI / library / scripts) |
| `django-plugin` | Stack provider | Django + DRF + migrations specialist |
| `fastapi-plugin` | Stack provider | FastAPI + SQLAlchemy 2.0 + Alembic specialist |
| `flask-plugin` | Stack provider | Flask + Flask-Migrate specialist |

---

## Local Overrides (`.agents/sdlc.local.yaml`)

Place `.agents/sdlc.local.yaml` at your project root to customize any pipeline setting without touching installed plugins:

```yaml
routing_mode: portable         # portable | inherit-pro | inherit-all (alias: inherit) | flash-only

post_pipeline_checks:
  - "composer test"
  - "php artisan route:list --json"

phase_command_overrides:
  qa: "php artisan test --coverage --min=80"

convention_skills_extra:
  - "local:custom-coding-standards"

aspect_execution: sequential   # or parallel-implement (experimental)
post_check_fix_attempts: 0     # 1 allows one minimal-diff fix pass after a failed post-check

skip_phases:
  - security

extra_phase_prompts:
  development: "Follow our internal-styleguide.md"

git:
  model: git-flow
  develop_branch: develop
```

---

## Validation & Contributing

Every plugin in this repository is verified against Antigravity's official strict validator and deterministic CI checks:

```bash
# Validate all 35 Antigravity plugins strictly (0 errors, 0 warnings)
for d in plugins/*/; do agy plugin validate "$d" --strict; done

# Run Antigravity lifecycle hook tests & runner tests
bash plugins/sdlc/hooks/test-antigravity-hooks.sh
bash plugins/sdlc/hooks/test-run-tool.sh

# Validate schemas, README drift, markdown links, and skill references
bash scripts/ci/validate-schemas.sh
bash scripts/ci/check-readme-drift.sh
bash scripts/ci/check-links.sh
bash scripts/ci/check-skill-refs.sh
```

See [ARCHITECTURE.md](ARCHITECTURE.md), [MODEL-ROUTING.md](MODEL-ROUTING.md), [HARNESS-DIFF.md](HARNESS-DIFF.md), and [CONTRIBUTING.md](CONTRIBUTING.md).

## Requirements

- **Google Antigravity** (App, IDE, Extensions, or `agy` CLI ≥ 1.5)
- `jq` — required for hook fast path, measured `transcript.jsonl` telemetry, stack caching, and run-scoped guards (falls back gracefully when absent)
- Git + GitHub CLI (`gh`) for PR creation in the `documentation` phase

## License

MIT — see [`LICENSE`](./LICENSE).
