#!/usr/bin/env bash
# Run a stack tool the way this project can actually run it — locally, or inside
# a running Docker Compose service — or skip silently when neither applies.
#
#   run-tool.sh [--cwd DIR] --lang <php|node|python|java|dotnet|dart|swift|rust|go|any>
#               [--service-hint NAME] [--quiet] [--probe] -- <command> [args…]
set -uo pipefail

# shellcheck source=_runner-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_runner-lib.sh"

cwd_override=""; lang=""; hint=""; quiet=false; probe=false
while [ $# -gt 0 ]; do
    case "$1" in
        --cwd)          cwd_override="${2:-}"; shift 2 ;;
        --lang)         lang="${2:-}"; shift 2 ;;
        --service-hint) hint="${2:-}"; shift 2 ;;
        --quiet)        quiet=true; shift ;;
        --probe)        probe=true; shift ;;
        --)             shift; break ;;
        *)              break ;;
    esac
done

[ -n "$lang" ] && [ $# -gt 0 ] || exit 0

if [ -n "$cwd_override" ] && [ -d "$cwd_override" ]; then
    root="$cwd_override"
else
    root=$(runner_project_root)
fi

applicable=false
runner_applicable "$lang" "$root" && applicable=true

runner_resolve "$lang" "$root" "$hint" "$@"
resolved=$?

if [ "$probe" = true ]; then
    runner_probe_json "$lang" "$applicable"
    exit 0
fi

[ "$resolved" -eq 0 ] || exit 0

if [ "$quiet" = true ]; then
    runner_exec "$root" "$@" >/dev/null 2>&1
    exit 0
fi
runner_exec "$root" "$@"
