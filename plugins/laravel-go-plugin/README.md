# laravel-go-plugin

[Laravel for Go](https://github.com/laravel/go) stack provider for the [SDLC Marketplace](../../README.md).

## Detection

Active when the project root has a `go.mod` that requires `go.laravel.com`. The framework's own repository (`module go.laravel.com`) does not match.

| Aspect | Owner |
|---|---|
| backend | `laravel-go-architect` (this plugin, priority 100) |
| frontend | `inertia-react-plugin` (priority 175) for `@inertiajs/react`, `inertia-vue-plugin` for `@inertiajs/vue3`; none for API-only apps |

There is no separate database phase: the architect writes migrations and factories with the backend change.

## Project skills take precedence

Starter-kit applications ship their own agent skills in `.agents/skills/` (primary in Antigravity), and teams may also have legacy project skills in `.claude/skills/` as an optional fallback. Project-local skills always take precedence over this plugin's bundled copies:

1. List `.agents/skills/*/SKILL.md` (and `.claude/skills/*/SKILL.md` if present as an optional legacy fallback) in the project root.
2. Where a project skill and a `laravel-go-plugin:*` skill cover the same topic, follow the project skill and its scripts.
3. Use this plugin's skills only for what the project does not cover.
4. `AGENTS.md` / `GEMINI.md` override the starter-kit defaults.

The rule is written into the development (backend and frontend), QA phase prompts and into `laravel-go-architect`.

## Agent

| Agent | Model | Role |
|---|---|---|
| `laravel-go-architect` | Sonnet / medium (Opus for the plan) | Handlers, routes, middleware, models, migrations, validation, policies, jobs, workflows, events; writes the Inertia props contract for the frontend |

## Skills

The eight skills of the official `laravel/go` starter, unchanged except for the path of the docs lookup script (see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the source commit and the MIT license):

| Skill | Use |
|---|---|
| `writing-laravel-go-apps` | Any backend code; locates the docs bundled with the installed module (`scripts/docs-path.sh`) |
| `database-and-models` | Models, relationships, queries, migrations, factories |
| `validation-and-input` | Request bodies, query strings, uploads, custom rules |
| `auth-and-authorization` | Login flows, guards, policies |
| `queues-and-workflows` | Jobs, workflows, events, listeners, scheduling |
| `testing-laravel-go-apps` | HTTP feature tests, fakes, job and listener tests |
| `inertia-frontend` | Inertia v3 + React pages (read by the frontend phase) |
| `upgrading-laravel-go` | Framework upgrades only |

Plain Go conventions come from [`go-foundation`](../go-foundation).

To refresh the skills, copy `.agents/skills/` from a newer `laravel/go` commit, re-apply the script path change (`.agents/skills/writing-laravel-go-apps/scripts/docs-path.sh` → `sh ${PLUGIN_ROOT:-$HOME/.gemini/config/plugins/laravel-go-plugin}/skills/writing-laravel-go-apps/scripts/docs-path.sh`) and update the commit in `THIRD_PARTY_NOTICES.md`.

## Hooks

- **PostToolUse:** `gofmt -w` on every edited `.go` file (`vendor/`, `*.pb.go`, `*_gen.go` skipped).
- **PreToolUse:** protects `.golangci.yml` / `.yaml` / `.toml` / `.json` during a run.
- **Stop:** `go vet ./...` once after `laravel-go-architect`.

All run through `sdlc`'s `run-tool.sh --lang go` (local toolchain first, then a running Docker Compose service) and need `sdlc` 2.6.0.

## Post-pipeline checks

`gofmt -l .` must print nothing, `go vet ./...`, `go test ./...` — advisory.

## Installation

```
./scripts/install.sh laravel-go-plugin
./scripts/install.sh inertia-react-plugin   # for the Inertia + React frontend
```

`go-foundation` and `sdlc` are pulled automatically.
