---
name: security-init
description: "Materialize .agents/security-patterns.yaml, .agents/sdlc-security-guidance.md, deny rules in .agents/settings.json, and safety-guard hook config. Safe to re-run. Not for: code audits (use /sdlc:audit)."
disable-model-invocation: true
---

# /sdlc:security-init

One-time (re-runnable) command that writes stack-specific security rules into `.agents/security-patterns.yaml` and `.agents/sdlc-security-guidance.md`, adds irreversible-action deny rules to `.agents/settings.json`, and arms `.agents/sdlc-deny-rules.json` for Antigravity's native `sdlc` `PreToolUse` `safety-guard.sh` hook.

Run this command once per project, after installing a new stack plugin, when changing the project's detected stack, or when upgrading `antigravity-sdlc` (re-running regenerates only the managed blocks).

## Prerequisites

- The `sdlc` plugin is installed (its `hooks.json` registers `safety-guard.sh` on `PreToolUse` for `run_command` and `read_file`).
- The current directory is a project root (`.agents/` is created if absent).

## Arguments

- `--dry-run`: print what would be written without modifying any files.

## Execution (script-first)

Run one `run_command` call and **print its output verbatim** (do not paraphrase or drop the `/sdlc:` prefix). Managed-block idempotency, rule deduplication by `rule_name`, skip-without-markers warnings, deny-rule merging, and hook verification are all implemented in the script:

```bash
bash "${PLUGIN_ROOT:-$HOME/.gemini/config/plugins/sdlc}/scripts/security-init.sh" --repo . [--dry-run]
```

Development checkout fallback: `bash plugins/sdlc/scripts/security-init.sh --repo . --dev-root .`. You never merge YAML yourself; the algorithm below documents what the script does and is the fallback only when `jq` is missing (exit 3).

## Algorithm

### 1. Detect active stack plugins

Same detection logic as `/sdlc:list-stacks` — find all installed `stack.md` files and evaluate their `detect` rules against the current working directory. Collect the winning plugin(s). Always include:

- `sdlc` core (base patterns apply to every project)
- Every matching language foundation plugin across all 9 foundations (`js-foundation`, `php-foundation`, `python-foundation`, `java-foundation`, `csharp-foundation`, `dart-foundation`, `swift-foundation`, `rust-foundation`, `go-foundation`), resolved from `catalog.json` when available with a built-in stack-to-foundation fallback map

### 2. Collect security-patterns fragments

For each active plugin (`sdlc` core first, then matched foundations sorted alphabetically and deduplicated, then matched stack plugins by descending priority):

- Read `~/.gemini/config/plugins/{plugin_name}/security-patterns.yaml` if it exists.
- Parse the `patterns:` array.
- Tag each rule with its source plugin name (written as a comment in the output).
- De-duplicate by `rule_name` (first occurrence wins — higher-priority plugin wins).

### 3. Merge into `.agents/security-patterns.yaml`

The target file uses a **managed block** delimited by:

```yaml
# >>> sdlc-marketplace managed (do not edit inside this block) >>>
# <<< sdlc-marketplace managed <<<
```

- **If the file does not exist:** create it with only the managed block containing all collected rules.
- **If the file exists and contains the managed block:** replace only the content between the markers. Preserve everything outside the markers (user's custom rules above or below).
- **If the file exists WITHOUT the managed block markers:** do not modify the file and print a skip warning.

### 4. Materialize `.agents/sdlc-security-guidance.md`

Derive stack-specific security guidance from the `security phase` `phase_prompts_injection` section of each active stack's `stack.md`, wrapped in the managed-block markers:

```markdown
<!-- >>> sdlc-marketplace managed (do not edit inside this block) >>> -->
<!-- <<< sdlc-marketplace managed <<< -->
```

The `security-analyst` agent reads `.agents/security-patterns.yaml` and `.agents/sdlc-security-guidance.md` automatically during `/sdlc:start` and `/sdlc:audit`. If a stack's `stack.md` has no `security` injection block, skip that stack silently.

### 4b. Add deny rules to `.agents/settings.json` and arm `.agents/sdlc-deny-rules.json`

Write `.agents/sdlc-deny-rules.json` (`{"enforce_always": true, "rules": [...]}`) as the **active workspace runtime guard** enforced by `hooks/safety-guard.sh` on every session in this workspace — not only during an active `/sdlc:start` run — and record the missing rules from `references/deny-rules.json` in `permissions.deny` of the project's committed `.agents/settings.json` (created if absent) for team-auditable deny rules (note: native Antigravity CLI user settings live at `~/.gemini/antigravity-cli/settings.json`):

- reading secrets: `read_file(.env)`, `read_file(.env.local)`, `read_file(.env.*.local)`, `read_file(.env.production)`, `read_file(.env.development)`, `read_file(.env.staging)` (`.env.example` stays readable so agents can learn config keys);
- discarding uncommitted work: `command(git reset --hard)`, `command(git checkout --)`, `command(git checkout .)`, `command(git stash drop)`, `command(git clean)`, `command(git restore)`;
- rewriting shared history: `command(git push --force)`, `command(git push -f)`, `command(git push +)`;
- merging, which stays with a human: `command(gh pr merge)`, `command(gh api merge)`.

Rules the project already has are kept in place and never reordered; only missing ones are appended, so a re-run is a no-op. A `settings.json` that is not valid JSON is left alone with a warning. To opt out of one rule, move its exact pattern to `permissions.ask` (or `allow`): a re-run skips any pattern already there.

Command-text rules are complemented by Antigravity's terminal sandbox (`commandExecutionPolicy: sandbox`) for OS-level file and network isolation.

### 5. Verify Antigravity safety-guard hook

Check that `sdlc/hooks.json` registers `safety-guard.sh` on `PreToolUse`. Report active enforcement status for both the `PreToolUse` hook and `security-analyst` context files.

### 6. Print summary verbatim

Print the script's summary output verbatim without paraphrasing command names.

## --dry-run mode

In dry-run mode, print the full content that WOULD be written to each file without modifying anything. Clearly mark output as `[DRY RUN]`.
