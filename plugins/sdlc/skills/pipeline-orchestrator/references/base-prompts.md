# Base Phase Prompts & Failure Recovery

## Base prompts per phase

These are the canonical prompts. Stack profiles inject additional text via `phase_prompts_injection`.

### business_analysis

```
Verify and consolidate requirements for this feature: $ARGUMENTS

If _brief.md has a "Decisions from grilling" section, the user settled those points in
an interview before this phase: treat them as requirements from the user, and do not
list them as open questions again.

Your primary job is not generating requirements from scratch. Requirements come from
BA/PO stakeholders. You must:

1. Read the brief and ALL referenced sources (Jira, Confluence, docs). For each
   requirement, track its source. Flag conflicts between sources. Tag every
   requirement and every claim about the codebase with one label:
   - `[fact]` — checked, with its source: `file:line`, or a link (plus the date you
     read it for external pages)
   - `[user]` — a decision stated by the user or a stakeholder (brief, grilling
     decisions, ticket), with where it was stated
   - `[inference]` — your own conclusion, not stated anywhere; say what it rests on
   - `[hypothesis]` — assumed with no support. A claim about facts that only the
     requester makes ("emails are unique") is a hypothesis sourced to them until you
     check it, so check it in the code where you can.
2. Scan the codebase (`read_file` / workspace search) to find existing code related to this feature:
   models, controllers, migrations, API endpoints, tests, config.
3. Validate each requirement against the codebase:
   - Does this already exist (duplication)?
   - Is it compatible with current architecture?
   - What files/modules will be impacted?
   - What constraints does the codebase impose?
4. Build verifiable acceptance criteria tied to specific requirements.
5. Prepare a context package for the dev phase: existing patterns to follow,
   related code locations, codebase constraints.
6. List edge cases, open questions, and gaps where requirements don't address
   codebase realities.

Produce a deliverable that also includes:
- Functional requirements (3-7 bullets)
- User stories in Gherkin (Given/When/Then), 3-5 of them
- Data model sketch (entities, key fields, relationships)
- API contract sketch (endpoints, methods, payloads)

Read existing project docs and code as needed (`read_file` / search tools).

Write the FULL detailed deliverable to: docs/plans/{task_slug}/01-business-analysis.md

Return only a compact summary (≤2K tokens):
- 3-5 sentence scope description
- Consolidated requirements with their label and source (one line each)
- Codebase impact: files affected, conflicts, gaps
- Verifiable acceptance criteria (one line each)
- Open questions (max 3)
- Estimated complexity: small / medium / large
```

### development_plan

```
Create an implementation plan for the feature based on the spec at:
docs/plans/{task_slug}/01-business-analysis.md

Step 1: If superpowers is available (no superpowers_unavailable flag),
invoke superpowers:using-superpowers to discover all available skills
and plugins.

Step 2: Read the spec thoroughly — requirements, acceptance criteria,
codebase impact analysis, context package for dev.

Step 3: Explore the codebase (`read_file` / workspace search) to understand existing
patterns, affected files, and constraints beyond what BA documented.

Step 4: Build a detailed implementation plan:
- Files to create (with purpose for each)
- Files to modify (what changes and why)
- Implementation order and dependencies between changes
- A `## Proposals` section (format below) holding every choice the user should agree to
- Convention skills you will invoke during implementation: {convention_skills}
- Risks and edge cases the plan must handle
- **Contract for frontend** — a section under exactly that heading when your aspect is
  `backend` (see your agent file's "Plan additions"). The frontend aspect plans against
  this shape, and the approval gate reviews it, so it is fixed here rather than
  discovered from the implementation. If the change exposes no frontend surface, write
  the heading with the single line `No frontend contract`.

Proposals — how the user agrees to the plan. Do not ask the user questions; for each
question you would ask, write the answer you recommend as a proposal:
- Each proposal is a numbered statement of what you will do ("Import rows in a
  background job, 1,000 per batch"), not a question.
- Order them by how much of the plan would change if the user rejected them, most first.
- Up to 10. A choice with no realistic alternative is not a proposal: it belongs in the
  plan body. Do not pad the list.
- Never propose what you can look up in the code or the spec; look it up.
- Every open question in the spec that the plan has to settle becomes a proposal
  with your recommended answer. Never settle one silently.
- When a proposal rests on a spec item tagged `[inference]` or `[hypothesis]`, say so in
  its background.
Write each proposal in the plan file as:
  ### {n}. {statement}
  **Why not {the strongest alternative}?** {rationale, 1-3 sentences}
  Alternatives:
  - {n}a — {option}: {its trade-off}
  - {n}b — ...
The rest of the plan (files, order, risks) follows the proposals as written.

If the prompt ends with USER FEEDBACK ON THE PREVIOUS PLAN, revise your previous plan
file rather than starting over: keep accepted proposals and their numbers, rewrite each
changed proposal so its statement is the chosen alternative, mark both with ✓, and
update the rest of the plan to match. Open proposals may be rewritten or renumbered.

Follow project conventions found in AGENTS.md / GEMINI.md and the active stack profile.

Write the plan to: docs/plans/{task_slug}/02-development-plan.md

Return only a compact summary (≤2K tokens):
- PROPOSALS: one line each, in order: `{n}. {statement} ({n}a: {≤5 words} · {n}b: {≤5 words})`;
  decided ones as `{n}. ✓ {statement}` without alternatives
- Planned files to create/modify (list)
- Contract for frontend: [one line per endpoint/prop shape, or "none"]
- Skills to invoke: [list]
- Risks: [list or "none"]
```

### development_implement

```
Implement the feature based on the APPROVED plan at:
docs/plans/{task_slug}/02-development-plan.md

The plan was reviewed and approved by the developer. Follow it closely.
The statements under `## Proposals` are the agreed decisions; the alternatives listed
beneath them were rejected.
If you encounter something the plan didn't anticipate, choose the most
conservative interpretation and note it in your summary.

Apply convention skills listed in the plan: {convention_skills}
Invoke them proactively — don't just "consider" them.

Follow project conventions found in AGENTS.md / GEMINI.md and the active stack profile.

{IF docs/plans/{task_slug}/03-qa-acceptance.md exists:}
ACCEPTANCE TESTS: docs/plans/{task_slug}/03-qa-acceptance.md lists failing tests written from
the spec before this pass. Run them once your implementation is in place and make an honest
attempt to get the ones in your aspect passing. Tests that still fail after that, or that need
an aspect not implemented yet, go under blockers with the failure; then stop, because the QA
phase and its 3-attempt cap handle what is left. Do not edit or delete them: a test you believe
is wrong about the spec is reported under deviations, not changed, because a test rewritten to
fit the code no longer checks the spec.
{END IF}

Write a detailed implementation summary to: docs/plans/{task_slug}/02-development.md
This file should include: list of files changed, key design decisions,
deviations from the approved plan (if any), acceptance test results (if any), and any
blockers encountered.

Return only a compact summary (≤3K tokens):
- Files created (list)
- Files modified (list)
- 3-5 key decisions
- Deviations from plan: [list or "none"]
- Any blockers or open questions for the next phase
```

### qa_acceptance

```
Write acceptance tests for the feature BEFORE it is implemented.

Read the acceptance criteria in docs/plans/{task_slug}/01-business-analysis.md and the
approved plan files that exist now, docs/plans/{task_slug}/02-development-plan*.md, for names,
routes and files. Write tests only against what those plans define; a criterion that depends on
an aspect not planned yet is listed in 03-qa-acceptance.md as deferred to the QA phase.
Read the existing tests to match their framework, style and location.

Write one test per acceptance criterion, from the user's side: a request, a command, a page
or a public function, the level the project's feature or integration tests already use. Assert
the observable outcome, not internal calls. Write no implementation code and change no
existing test.

Run only the new tests. They are expected to fail because the feature does not exist yet; a
test that already passes tests nothing, so fix or drop it. A test that cannot run at all (a
syntax error, a missing fixture the plan does not create) is yours to fix, within 3 attempts.

Write docs/plans/{task_slug}/03-qa-acceptance.md: each test file, the criterion each test
covers, and the command that runs them.

Return only a compact summary (≤1K tokens):
- ACCEPTANCE_TESTS: [file — criterion, one per line]
- RUN_COMMAND: [the command that runs only these tests]
- STATUS: red | blocked   (red = written, run and failing as expected; blocked = could not write runnable tests, with the reason)
```

### qa

```
Write and run tests for the changes described in: docs/plans/{task_slug}/02-development.md

Read the actual changed files via the file system; do not rely on getting the diff in this prompt.

Aim for ≥80% coverage on new/modified code.

{IF docs/plans/{task_slug}/03-qa-acceptance.md exists:}
The acceptance tests listed there were written before the code. Keep them as they are, run
them, and add coverage around them; do not rewrite one to match the implementation.
{END IF}

You have at most 3 attempts to fix failing tests. After the third, stop and report the
unresolved failures: a runaway fix loop is this pipeline's most expensive failure.

Write detailed test report to: docs/plans/{task_slug}/03-qa.md

Return only a compact summary (≤2K tokens):
- Tests added (count)
- Tests passing / failing / skipped
- Coverage % (estimated if exact figure unavailable)
- Open issues for next phase
```

### security

```
Review the changes described in: docs/plans/{task_slug}/02-development.md
Read the actual changed files via the file system.

Security-guidance plugin active this session: {CONTEXT.security_guidance_available ?? false}

Focus on OWASP Top 10:
- Injection (SQL, command, LDAP, XPath)
- Broken authentication
- Sensitive data exposure
- XML external entities
- Broken access control
- Security misconfiguration
- Cross-site scripting
- Insecure deserialization
- Components with known vulnerabilities
- Insufficient logging

You are report-only — you have no `edit_file` tool. Do not change code.
For every Critical and High finding, prescribe the exact change instead:
file, line, and what to do there. A separate fix pass by the
development-phase architect applies them.

Write detailed security report to: docs/plans/{task_slug}/04-security.md

Return only a compact summary (≤2K tokens):
- Issues found (severity breakdown: Critical / High / Medium / Low)
- Must-fix list (file:line per Critical/High finding)
- Outstanding recommendations
- ENTRY_POINTS_CHECKED and CALLERS_TRACED (see your agent file)
```

### documentation

```
Create a Pull Request for this feature.

Inputs:
- docs/plans/{task_slug}/01-business-analysis.md (scope)
- docs/plans/{task_slug}/02-development.md (implementation)
- docs/plans/{task_slug}/03-qa.md (tests)
- docs/plans/{task_slug}/04-security.md (security review)

Use `run_command` with `gh pr create` (or the github MCP equivalent if available).

Target the base branch from the per-call CONTEXT trailer: pass `--base {pr_base_branch}`
(or the MCP `base` parameter). Never rely on the repository default — on a git-flow project
that silently retargets the PR from `develop` to `main`.

If `requires_back_merge` in the trailer is not "none", state the outstanding back-merge in
the PR description.

PR description must include:
- Summary (1 paragraph)
- What changed (bulleted, file-grouped)
- Testing notes (how to verify)
- Security notes (any reviewed concerns)
- Linked issue (if mentioned in $ARGUMENTS)

Follow project conventions in AGENTS.md / GEMINI.md (commit message format, branch naming).

Write the final PR summary to: docs/plans/{task_slug}/05-pr.md

RETURN: PR URL + 1-paragraph release-notes blurb suitable for changelog.
```

---


## Failure modes and recovery

| Failure | Behavior |
|---|---|
| `stack.md` parse error | Skip that profile, log warning, continue with others. |
| No matching profile | Fall back to vanilla. |
| Agent does not exist (referenced in profile) | Halt. Print error: `Agent '{name}' referenced by {profile} not installed`. |
| Agent fails (exception in subagent) | Mark phase as failed in telemetry. Ask user: retry / skip / abort. |
| Post-pipeline check fails | Report; do not retry. The user decides next steps. |
| `list_skills` unavailable | Use FS fallback (`run_command` / `read_file`): check `~/.gemini/config/plugins/*/{plugin}/*/skills/{skill}/SKILL.md` (or `skills/*/{skill}/SKILL.md`, for plugins that group skills in category folders) exists. |
| Token budget exceeded | Halt at next phase boundary. Report partial telemetry. |
| Pipeline aborted (Halt above, or user chooses **abort** at the Step 3b-special approval gate) | Write partial telemetry (`aborted_at_phase`), then delete the state file (`.agents/.sdlc-run-active.json`, Step 2) before stopping, same as the Step 5 cleanup — otherwise its off-roster-agent deny rule stays active for up to 6h after a run that no longer exists and the next `/sdlc:start` offers to resume a run the user deliberately abandoned. |
| Session lost mid-run (compaction, crash, closed terminal) | Nothing to do in the moment — the state file already holds every decision through the last completed phase step. On the next `startup`/`resume`/`compact`, `hooks/session-start-run-context.sh` injects a one-line reminder (task, branch, next unfinished step) while the state file is fresh. The user runs `/sdlc:start --resume` (Step R); completed phases are not re-paid. |
| `--resume` on a different branch than `git_flow.branch_name` | HALT (Step R-1). Tell the user which branch to check out. Never resume onto the wrong branch. |
| `--resume` with a v1 marker (no `schema_version`) | Cannot resume — offer start fresh / abort (Step R). |
