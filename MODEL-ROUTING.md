# Model Routing Analysis

> **Google Antigravity Live Model Lineup (verified 2026-12-19 against `antigravity.google/docs/models.md`):**
>
> | Antigravity Model / Tier | Thinking Levels | Context | Plan Availability | Role in `antigravity-sdlc` |
> |---|---|---|---|---|
> | **Gemini Neon** (`gemini-4-neon`) | `Low`, `Medium` (default), `High`, **`Extra` (`xhigh`)** | 512K | Paid Pro, Ultra, Team, Enterprise | Flagship reasoning: `business-analyst` (`High`), `security-analyst` (`XHigh`), `product-researcher` (`High`), Dev `[pass:plan]` (`High`) |
> | **Gemini Carbon** (`gemini-4-carbon`) | `Low`, `Medium`, `High` | 512K | Paid Pro, Ultra, Enterprise | Sibling frontier model (Enterprise Orchestrator planner) |
> | **Gemini Helium** (`gemini-helium`, released 2026-12-18) | `Low`, `Medium`, `High` (default), **`Extra` (`xhigh`)** | 512K | **All plans** (default on Free, Plus, Pro trial) | Latest fast subagent execution model: Dev `[pass:implement]` (`Medium`), `qa-engineer` (`Medium`), DB specialists (`Low`) |
> | **Gemini Hydrogen** (`gemini-4-hydrogen`) | `Low`, `Medium`, `High`, `Extra` | 512K | **All plans** | Earlier fast execution sibling (Enterprise Orchestrator executor) |
> | **`pro` / `flash` / `flash_lite`** (portable aliases) | Managed by harness | — | **All plans** | Default `routing_mode: portable` tiers in `agents/*.md` frontmatter and `invoke_subagent` (`pro` → Neon/Carbon, `flash` → Helium/Hydrogen, `flash_lite` → `document-writer`) |
> | **Orchestrator** (`Orchestrator (Neon)` / `(Carbon)`) | Planner + Executor pair | 512K | Paid Pro, Ultra, Enterprise | Single-agent conversations; **not** recommended for `/sdlc:start` parent sessions (adds double Planner→Executor roundtrips on mechanical wakeups) |
> | **Claude Opus 5.5 / Sonnet 5.5** (partner models) | Thinking | — | Paid Pro (non-trial), Ultra, Enterprise | Priced automatically in `references/pricing.json` if selected |
>
> **Why `pro` / `flash` / `flash_lite` appear everywhere:** Google Antigravity's `invoke_subagent` `Model` field **only** accepts 4 abstract tier aliases — `"inherit" | "flash_lite" | "flash" | "pro"`. They are **not** legacy Gemini Pro/Flash model names; the Antigravity harness maps each alias to the live lineup available on your plan (and falls back automatically on plans without `Gemini Neon`/`Carbon`, e.g. to `Gemini Helium`/`Hydrogen`).
>
> **Routing modes (`routing_mode` in `.agents/sdlc.local.yaml` or `SDLC_ROUTING_MODE`):**
> - **`portable` (default):** passes universal `invoke_subagent` `Model` aliases (`pro` / `flash` / `flash_lite`) across Free, Plus, trial, and paid plans; the harness handles automatic fallback when frontier models are unavailable.
> - **`inherit-pro`:** maps `pro`-tier dispatches (`business-analyst`, `security-analyst`, Dev `[pass:plan]`, and escalations) to `inherit` so paid-plan users pass their exact session model and effort (e.g. `Gemini Neon` at `High` or `XHigh`) while keeping `flash` and `flash_lite` cheap.
> - **`inherit-all` (alias: `inherit`):** maps **every** phase (`pro`, `flash`, `flash_lite`) to `inherit` — use when you want every subagent on your current session model instead of harness tier aliases.
> - **`flash-only`:** caps `pro` (including escalated dispatches) to `flash`, keeping `flash_lite` unchanged — explicit fallback for plans without `pro` access or strict quota conservation.
> - **`/swarm` & CLI `--model` / `--effort`:** exact per-worker model+effort strings apply only to `/swarm` or CLI `--model`/`--effort` flags, not `invoke_subagent`'s `Model` field.
>
> **Parent session recommendation:** select **`Gemini Helium (Medium/High)`** (or `Gemini Neon (Low)`) for routine `/sdlc:start` runs instead of `Orchestrator (Neon)` to avoid wasteful double Planner→Executor roundtrips on mechanical orchestrator wakeups. Use `Gemini Neon` (`High` or `XHigh`) with `routing_mode: inherit-pro` for `/sdlc:audit` or high-assurance runs.
>
> ---

How subagents in this marketplace are assigned to models, why the previous assignment went
stale, and what changed as a result.

Companion to `model-analis.md` (research notes, Ukrainian) at the repo root, which is the
source for the model-capability claims cited here. This document is the part that applies to
*this* codebase.

---

## 1. Summary

The marketplace routes 37 agents across three model tiers. That routing was calibrated when
Pro cost **5×** Flash per input token. Under the live Gemini 4 lineup (`plugins/sdlc/references/pricing.json`),
`pro` / `Gemini Neon` costs **4.17×** `flash` / `Gemini Helium` per input token ($2.50 vs $0.60)
and **5×** per output token ($15.00 vs $3.00).

The headline routing change remains: **the development phase runs its two passes on different
tiers** — planning on `pro` (`model_plan`), implementation on `flash` (`model`). The leverage is
in the small, human-gated planning pass, while bulk implementation against an approved spec runs
at `flash` rates.

---

## 2. Current Gemini 4 reference economics

Single source of truth: [`plugins/sdlc/references/pricing.json`](plugins/sdlc/references/pricing.json) (updated 2026-12-19, USD per MTok; on fixed-quota plans these serve as a relative cost-weight index):

| Tier / Model | Input | Cached input (`0.10×`) | Output | Input ratio vs `flash` |
|---|---|---|---|---|
| `pro` / `Gemini Neon` | $2.50 | $0.25 | $15.00 | **4.17×** |
| `flash` / `Gemini Helium` / `Hydrogen` | $0.60 | $0.06 | $3.00 | 1.00× |
| `flash_lite` | $0.15 | $0.015 | $0.60 | 0.25× |

*(Legacy Claude calibration before the Gemini 4 port used `$5/$25` Opus, `$3/$15` Sonnet, and `$1/$5` Haiku; `claude-opus` and `claude-sonnet` remain priced in `pricing.json` if selected.)*

Moving all architects back onto `pro` would multiply the largest token line in the pipeline
(~250K input for a medium feature) by >4×. Instead, keeping bulk implementation on `flash` while
running only the small, human-gated planning pass on `pro` (plus declarative upward escalation on
risk signals in §8) captures nearly all the quality benefit at a fraction of the cost.

---

## 3. Defects found

Each is reproducible by reading the cited file.

### D1 — Telemetry priced Pro at the previous generation's rate ✅ fixed

`pipeline-orchestrator/SKILL.md` step 3d-1 computed `cost_usd` from `opus: input $15/MTok,
cached $1.50, output $75`. Meanwhile `README.md` → "Estimated cost for a medium feature" was
already computed at $5/$25 — verified arithmetically on all five rows (BA `40K×$5 + 3K×$25 =
$0.275` against a stated `~$0.28`; Dev `$0.87` ✓; QA `$0.375` ✓; Docs `$0.025` ✓; total
`$1.82` against `~$1.84` ✓).

Telemetry therefore inflated every Pro phase by 3×. The cached-input figure gave it away
independently: cached input is 10% of base input for every tier, which held for Flash ($0.30)
and Flash-Lite ($0.10) but not for the stale Pro row ($1.50 against a $5 base).

**Fixed:** pricing table corrected, with a note that it must stay in sync with `README.md`.

### D2 — Handoff budget compared characters against a token threshold ✅ fixed

Step 3d-1 set `compact_handoff_violation: true` when the summary exceeded `3000 chars`, and
labelled that "≈ 3K-token target". But the same step estimates tokens as `chars / 4`, and every
agent contract states its budget in tokens — ≤2K for `business-analyst`, `qa-engineer`,
`security-analyst`; ≤3K for `developer`. 2K tokens is roughly 8000 characters.

The threshold was about 4× too tight, so a fully compliant agent tripped the violation flag on
every run. That matters more than it looks: this counter is the pipeline's only sensor for
model verbosity drift, and newer models default to longer responses and narrate progress more
in agentic sessions. A sensor that fires constantly reports nothing.

**Fixed:** the comparison now converts to tokens first (`chars / 4 > 3000`).

### D3 — `caps.max_total_cost_usd` was declared but never enforced ✅ fixed

The field existed in `schemas/workflow.schema.json` and in two recipes (`hotfix.yaml` $0.60,
`docs-only.yaml` $0.10), with no enforcement anywhere in the orchestrator or hooks.

The hotfix cap was also unreachable. That recipe runs dev + qa + security, which at correct
prices is ~$1.52 standard / ~$1.11 intro — the $0.60 cap sat about 2.5× below a normal run, so
implementing it as written would have aborted every hotfix.

**Fixed:** enforcement added as step 3d-3 (running total checked after each phase, user is
asked whether to continue, never a silent abort). Caps recalibrated as runaway guards rather
than routine blockers: hotfix $2.50, docs-only $0.20.

### D4 — `docs/cost-baseline.md` was read but never existed ✅ fixed

`/sdlc:doctor` step 4 parses this file for `avg_cost_per_medium_run_usd`, `p90`, and
`cache_hit_ratio`. The file was absent, so every cost claim in the repo rested on estimates
with nothing to check them against.

Note that `docs/` is gitignored — it is a per-project working area (plans, telemetry), not
tracked documentation. A baseline file committed here would never reach a user's project
anyway, which is likely why it was never created.

**Fixed:** the scaffold ships as a plugin template at
`plugins/sdlc/templates/cost-baseline.md` — with the `json summary` block doctor expects,
marked "not yet baselined", plus instructions for aggregating `_telemetry.json` across runs —
and `/sdlc:doctor` step 4 now seeds `<repo>/docs/cost-baseline.md` from it when absent. That
seed is the command's only write, and it never overwrites an existing file.

### D5 — The stated enforcement guarantee was false ✅ fixed

`README.md` claimed without qualification: *"The pipeline guarantees that tier is actually used
— regardless of the session-level default model."*

Google Antigravity resolves a subagent's model in the order **per-invocation parameter →
frontmatter → `SDLC_ROUTING_MODE` → session model**. Both enforcement layers write one of
the first two, so that environment variable *alone* never overrides them (it selects `routing_mode`:
`portable` | `inherit-pro` | `inherit-all` | `flash-only`).

**Corrected in v2.0.0.** This section previously stated the reverse order —
`SDLC_ROUTING_MODE` first — and so did README, SKILL, doctor and the hook header.
The real override is **`SDLC_MODEL_FORCE=1`**, which makes the harness ignore the
dispatch parameter and every agent's `model:` frontmatter. An organization
`availableModels` allowlist can likewise cause a value to be skipped in favour of the
inherited model.

This is the trap flagged in `model-analis.md` §5, and it was unchecked anywhere in the repo.

**Fixed:** `/sdlc:doctor` reports `routing_mode` (`portable` / `inherit-pro` / `inherit-all` /
`flash-only`) with its source (`env` / `config` / `default`) and warns only when `SDLC_MODEL_FORCE=1`
is active; the guarantee in `README.md` and `SKILL.md` carries the condition.

### D6 — Tier vocabulary was narrower than the tool accepts ✅ fixed

Previously `enforce-agent-model.sh` only recognized legacy Claude tier names (`opus|sonnet|haiku`).
In Antigravity, `invoke_subagent.Subagents[].Model` accepts **`pro | flash | flash_lite | inherit`**
exclusively.

**Fixed:** `normalize_portable_tier()` accepts the Antigravity portable aliases (`pro`, `flash`,
`flash_lite`, `inherit`) and still maps legacy frontmatter names (`opus`/`sonnet`/`haiku`) if
encountered.

### D7 — Telemetry omits the orchestrator's own consumption ✅ documented

`phases[]` meters subagent spawns only. The orchestrator itself — a ~1000-line skill body,
stack-profile globbing and parsing, workflow resolution and schema validation, and the
approval-gate exchanges — runs on the session model and is invisible. `total_cost_usd` is a
floor, not a bill.

Metering it properly is not possible from inside the skill.

**Documented:** telemetry now carries `cost_scope: "subagent_phases_only"`, with the same
caveat repeated in `docs/cost-baseline.md`, so the number cannot be silently misread as a
total.

### D8 — Off-roster project-local agents could silently replace a phase agent ✅ fixed

Observed live: a project shipping its own `.agents/agents/{tester,reviewer,...}.md` had two
pipeline phases dispatch `tester` and `reviewer` instead of `qa-engineer` and
`security-analyst`. Neither name is declared by any plugin in this marketplace — the
orchestrator improvised, because nothing enforced that `subagent_type` must come from
`EFFECTIVE_PROFILE.agents_per_phase`. The hook's `.md not found — skipping model check`
warning was not the bug; it was the only signal that this had happened, since the two
dispatches also dropped the `description: "Phase N/total: ..."` contract (ruling out a
description-pattern gate) and used legacy background dispatch (`run_in_background`, skipping Step 3d artifact
validation and 3d-1 telemetry for both phases).

**Fixed:**

- The orchestrator writes a run marker (`.agents/.sdlc-run-active.json`, Step 2) listing the
  resolved agent roster for the run, and deletes it at Step 5 / on abort.
- `enforce-agent-model.sh` denies `subagent_type`s that resolve to a **project- or
  user-local** agent (`.agents/agents/*.md` or `~/.gemini/config/agents/*.md`) not present in that
  roster, while a marker is active. Plugin agents and built-ins (`general-purpose`,
  `Explore`, ...) are untouched — the deny is scoped to local agents only, since architects
  legitimately spawn built-ins via `superpowers:requesting-code-review` and
  `superpowers:subagent-driven-development`.
- A deliberate override is available: `agent_overrides` in `.agents/sdlc.local.yaml` adds a
  project-local agent to the roster for a named phase.
- Step 3c now dispatches `subagent_type` qualified as `{plugin_name}:{agent_name}` (e.g.
  `sdlc:qa-engineer`), closing the name collision between a plugin's bare agent name and a
  same-named project-local agent, and restates that `description` must follow the
  `Phase N/total: {phase_name}{pass_marker}` contract exactly. Google Antigravity's own docs
  confirm the collision is real, not hypothetical: *"Project and user `.agents/agents/`
  definitions override same-named plugin agents"* — a bare `developer` dispatch in a
  project with `.agents/agents/developer.md` resolves to the local file, full stop.
  Because of this, the hook's local-agent probe fires **only for unqualified
  dispatches** — a qualified `plugin:agent` name cannot resolve to a local file, so
  checking it against local agents would produce false-positive denies of legitimate
  plugin agents whose bare name happens to collide (verified: `sdlc:developer` allowed
  even with a colliding local `developer.md` present). Step 3c also drops the
  "retry with the bare name on error" fallback that an earlier draft of this fix had —
  a bare-name retry after a qualified-dispatch error would reintroduce the exact
  collision this fix closes, since the roster's qualified entry (`sdlc:developer`)
  must not be read as authorizing the bare form.
- `/sdlc:doctor` reports local-agent/profile name collisions and a stale (>6h) run marker.

See `pipeline-orchestrator/SKILL.md` Step 2, Step 3c, and Hard Rules; `enforce-agent-model.sh`
for the deny rule; `doctor.md` Step 6.

---

## 4. Routing changes

### 4.1 Development phase: split the two passes

The development phase already ran two passes with a human approval gate between them —
Pass 1 writes an implementation plan, the user approves it, Pass 2 implements. Both passes
resolved the same `model:` field, so the `opusplan` structure was there while the benefit was
not.

Planning and implementation have opposite economics. Planning is small-output work whose
result passes human review and then governs everything downstream; a bad plan costs a full
implementation cycle plus the QA and security passes that follow it. Implementation is
high-volume execution against an approved spec — exactly Flash's job.

**Change:** a new optional frontmatter field `model_plan:` is resolved for the planning pass,
falling back to `model:` when absent. All 19 development-phase agents (18 stack architects plus
the vanilla `developer`) now declare `model_plan: pro` alongside `model: flash`. Database
specialists are untouched — they run in a separate `database` phase with no planning pass.

Three places must agree or the change silently does nothing:

1. **Agent frontmatter** — `model_plan:` (optional; falls back to `model:`).
2. **Orchestrator** — step 3b-3 resolves `model_plan` for Pass 1, `model` for Pass 2, and
   step 3c stamps a pass marker into `dispatch_label` / `Role`.
3. **`enforce-agent-model.sh`** — reads that marker and enforces the matching field.

The hook is the part that is easy to miss. It sees only `toolCall.args`, so without the marker it
would read `model:`, find `flash`, and rewrite the `pro` planning dispatch back down —
undoing the split with no visible symptom. `dispatch_label` / `Role` is orchestrator-controlled and
therefore the reliable channel; matching on prompt content would be fragile.

Marker format: `[pass:plan]` / `[pass:implement]`, appended to the existing label with a single leading space.

### 4.2 Security review: raised to `effort: xhigh`

`security-analyst` moved from `effort: high` to `xhigh`. It is the one agent whose failures are
silent — a missed vulnerability produces no error, no failing test, and no signal anywhere in
the pipeline — and it processes a small token volume (~40K in), so the extra reasoning applies
to a cheap line.

### 4.3 Frontend: guidance, not a bigger model

Six frontend architects run on `flash/medium`. The obvious move — raise them to `pro` for
better-looking UI — is the wrong one. Raw generation converges on generic AI aesthetics
regardless of tier; that is a distributional property, not a capability gap, and a larger model
does not fix it.

**Change:** `frontend-design` (official Anthropic plugin) added as an optional external
dependency, following the pattern already used for `security-guidance`, and referenced from
the convention skills of the seven frontend-capable stack profiles. It is `policy: warn` — the
pipeline runs without it, with a note that visual quality regresses.

Project-specific style rules (palette, spacing, an explicit "no generic AI aesthetics") belong
in the project's own `AGENTS.md / GEMINI.md` and are out of scope for the marketplace.

---

## 5. What was deliberately not changed

**Database specialists stay on Flash.** Moving the six migration agents to Flash-Lite saves about
$0.11 per run. They generate column types, indexes, foreign keys, and cascade rules — a wrong
cascade is a production incident. The trade is not close enough to be worth measuring.

**No Flash-Lite "repo-scout" pre-pass.** Adding a cheap read-only agent to digest the codebase so
the Flash architect reads less is superficially attractive and contradicts an earlier finding
of this project's own — recorded in the dynamic-workflows design note under `docs/plans/`, a
gitignored working area and therefore not readable from a checkout: *"the dominant cost driver
in this architecture is the per-phase subagent spawn… the efficiency win comes overwhelmingly
from removing unnecessary spawns, not from clever routing."* Adding a spawn to save cached
input tokens runs the wrong way.

**No cleanup of self-verification instructions.** Newer Pro models verify their own work and
can over-verify when prompted to do it again, so standing instructions like "include a final
verification step" or "use a subagent to verify" are a token-bloat risk. Checked by grep across
all `plugins/**/*.md`: no such instructions exist. The two matches in
`batch-pipeline/SKILL.md` concern auto-approving the development gate in background runs and
are unrelated. No exposure.

**`business-analyst` stays at `effort: high`.** Its work is requirements elicitation, not deep
code reasoning; `xhigh` buys less here than it does in security review.

---

## 6. An API constraint worth knowing

**`model` can be varied per dispatch. `effort` cannot.**

The original plan called for the development planning pass to run at `effort: xhigh` alongside
`model_plan: pro`, keeping the implementation pass at `medium`. This is not implementable.
`effort` is read by the harness from agent frontmatter and has no per-invocation override —
`invoke_subagent` exposes `TypeName`, `Role`, `Model` (`inherit | flash_lite | flash | pro`),
`Prompt`, and `Workspace`, and nothing else. Both passes use the same agent file, so they
necessarily share one `effort` value.

Options considered: split each architect into two agent files (19 → 38 files, duplicated stack
knowledge — rejected), or raise the whole agent to `high` (also raises the expensive
implementation pass — rejected). Development architects stay at `medium` for both passes.

Related ladder constraints, for anyone tuning `effort` further:

- Thinking cannot be disabled at `effort` ≥ `xhigh` (the request fails).
- Thinking is on by default on current `pro` models and counts toward `max_tokens`.
- Available levels depend on the model — `xhigh`/`max` are not universal.

One more operational limit, relevant to `/sdlc:batch`: concurrent subagent ceilings per session
(e.g. up to 20 workers in `/swarm`). Batch fans out one worker per task, and each runs a full
multi-phase pipeline, so the ceiling is reachable on large batches.

---

## 7. Cost impact (Gemini 4 reference rates)

Estimated cost for a medium feature under [`plugins/sdlc/references/pricing.json`](plugins/sdlc/references/pricing.json) (`pro`/`Neon` `$2.50/$15.00`, `flash`/`Helium` `$0.60/$3.00`, `flash_lite` `$0.15/$0.60`, cache read `0.10×`). **These are estimates, not measurements** — see `docs/cost-baseline.md`.

| Phase | Tier | Assumed Volume (in / out) | Cached (~60% hit) | Cold (no cache) |
|---|---|---|---|---|
| BA | `pro`/`high` | 40K / 3K | ~$0.09 | ~$0.15 |
| Dev — plan | `pro` | 80K / 4K | ~$0.15 | ~$0.26 |
| Dev — implement | `flash`/`medium` | 250K / 8K | ~$0.09 | ~$0.17 |
| QA *(+ optional `[pass:acceptance]`)* | `flash`/`medium` | 100K / 5K | ~$0.04 | ~$0.08 |
| Security | `pro`/`xhigh` | 40K / 6K | ~$0.14 | ~$0.19 |
| Docs | `flash_lite`/`low` | 20K / 1K | <$0.01 | <$0.01 |
| **Core 6-row subtotal** | | | **~$0.52** | **~$0.85** |
| **Typical medium feature** *(incl. acceptance pass & variance)* | | | **~$0.55–$0.75** | **~$1.10** |

The two-pass split (`pro` plans, `flash` implements) costs more than running planning on `flash`, and it is a deliberate trade: one avoided rework cycle on a medium feature costs more than the planning delta. Adding `[pass:acceptance]` only when `COMPLEXITY != small` and reusing idle subagents via `send_message` offset the extra spawn overhead.

Two figures carry real uncertainty and are marked with `~`:

- **Dev plan pass.** Assumed 80K in / 4K out; actual volumes vary with repository size.
- **Security at `xhigh`.** Thinking tokens bill at the output rate (`$15.00`/MTok on `pro`/`Neon`); the row assumes output roughly doubles (6K vs 3K).

Populating `docs/cost-baseline.md` from measured runs replaces both estimates.

**Opting out.** If the planning uplift is not wanted, `model_plan: flash` (or deleting the field) in an architect's frontmatter reverts that agent to single-tier behaviour with no other changes.

---

## 8. Complexity & risk escalation — ✅ Implemented

Model tier is no longer strictly static per agent. Deterministic upward-only escalation is now **implemented** via:

1. **Declarative `escalation:` rules in `recipes/*.yaml`:** evaluated deterministically against the BA compact summary's `COMPLEXITY:` line, `security_critical_paths` (from approved development plan files), and `critical > 0` (from `04-security.md`).
2. **Upward-only enforcement in `hooks/enforce-agent-model.sh`:** when a recipe escalation rule fires, the orchestrator passes the escalated `Model` (respecting `routing_mode: inherit-pro`) **and** stamps `escalated_model:` + `escalation_reason:` into `=== PER-CALL CONTEXT ===`; `enforce-agent-model.sh` permits upward escalation to `pro` (never downgrades).
3. **Post-dev dynamic skip-check (`scripts/post-dev-skip-check.sh`):** on prospective runs (`diff_scope == "prospective"`), runs once after `development` finishes; if `skip_security == true` and `security` has not run yet, skips `security` under rule `lightweight-no-db` and records it in `skip_rules_applied` (leaving `qa` running).

*(The BA `COMPLEXITY:` signal also continues to drive declarative `when:` phase gating — including skipping `[pass:acceptance]` on `small` tasks.)*

---

## 9. Verification

- **Hook** — `bash -n plugins/sdlc/hooks/enforce-agent-model.sh`, then feed synthetic
  `PreToolUse` payloads: `[pass:plan]` → `pro`; `[pass:implement]` → unchanged `flash`;
  `document-writer` with a requested `pro` → corrected to `flash_lite`; a plan pass on an agent
  without `model_plan` → falls back to `model`.
- **Schema** — validate `hotfix.yaml` and `docs-only.yaml` against
  `schemas/workflow.schema.json`.
- **Doctor** — run `/sdlc:doctor`; with `SDLC_ROUTING_MODE` set alone it must report
  the value as informational and **not** warn, since that variable no longer overrides the
  two layers. Set `SDLC_MODEL_FORCE=1` and confirm the override warning
  appears.
- **End to end** — run `/sdlc:start` on a small feature and check
  `docs/plans/{slug}/_telemetry.json`: Pro phase costs down ~3× against the old table, no
  `compact_handoff_violation` on compliant summaries, and `pro` on the plan pass with `flash`
  on the implement pass in `docs/plans/_model-enforcement.log`.

---

## 10. v2.0.0 — measured telemetry supersedes these estimates

Every cost figure in this document was derived from assumed token volumes: early `invoke_subagent`
results carried no usage data, so the orchestrator estimated tokens as `chars / 4`. Section 7's
table is that arithmetic, and the two rows it flags as uncertain (the Dev plan pass, Security
at `xhigh`) were never measurable at all.

As of v2.0.0 they are measured. Hooks read each finished subagent's own `transcript.jsonl`, dedupe by
`step_index`, and price the result from `references/pricing.json`; `usage-report.sh` attributes
each dispatch to its phase, aspect and pass. `docs/plans/{slug}/_telemetry.json` now carries
real numbers, and `docs/cost-baseline.md` aggregates fully-measured runs.

**Treat this document as the reasoning, and your own baseline as the numbers.** Where the two
disagree, the baseline is right: it was measured on your codebase, and this table was estimated
for one that is not yours.

Three consequences for routing decisions:

- **`maxTurns` values are unmeasured.** Architects 120, database specialists and QA 60, BA and
  security 80, docs 30 were chosen from phase shape, not data. Telemetry now records real turn
  counts per dispatch, so these should be recalibrated downward wherever the distribution says
  they can be — a ceiling nobody ever reaches bounds nothing.
- **Nested cost was previously invisible.** A phase agent spawning subagents or skills spends
  real quota that no earlier version could see. It now lands in `nested_cost_usd`,
  separate from `total_cost_usd` so `cost_scope` stays truthful. Expect the true per-run figure
  to exceed every estimate in §7 for that reason alone.
- **Security's tiering rests on a job that changed.** `pro/xhigh` was justified by security
  being the phase whose failures nothing else catches. That still holds, but the agent is now
  **report-only**: it finds and prescribes, and the development architect applies the fix under
  a minimal-diff contract on its own `model:` tier, followed by a QA verify rerun. The expensive
  reasoning is spent on detection, and the mechanical edit runs at `flash` — which is the right
  split, and was not possible while one agent did both.
