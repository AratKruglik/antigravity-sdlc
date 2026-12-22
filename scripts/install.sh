#!/usr/bin/env bash
# Antigravity SDLC Installer — installs or links SDLC core + stack plugins with
# automatic dependency resolution and optional auto-detection of project stack.
#
# Usage:
#   ./scripts/install.sh --auto [TARGET_REPO] [--mode agy|copy|link|workspace] [--plugins-path PATH] [--dry-run]
#   ./scripts/install.sh <plugin1> [plugin2 ...] [--mode agy|copy|link|workspace] [--plugins-path PATH] [--dry-run]
#   ./scripts/install.sh --all [--mode agy|copy|link|workspace] [--plugins-path PATH] [--dry-run]
#   ./scripts/install.sh --list
#
# Modes:
#   agy       (default) Install via `agy plugin install <dir>` if `agy` is on PATH,
#             otherwise copy into ~/.gemini/config/plugins/<name>/.
#   copy      Copy plugin folders directly into ~/.gemini/config/plugins/<name>/.
#   link      Register plugins in ~/.gemini/config/plugins.json (zero-copy; git pull updates all).
#   workspace Register plugins in <TARGET_REPO>/.agents/plugins.json (team-shareable via VCS;
#             use --plugins-path PATH to specify a repo-relative or submodule path).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CATALOG="${REPO_ROOT}/catalog.json"
DETECT_SCRIPT="${REPO_ROOT}/plugins/sdlc/scripts/detect-stack.sh"

usage() {
    sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
}

require_jq() {
    if ! command -v jq >/dev/null 2>&1; then
        echo "Error: jq is required. Install with: brew install jq | apt-get install jq" >&2
        exit 1
    fi
}

mode="agy"
auto_mode=false
all_mode=false
list_mode=false
dry_run=false
target_repo="."
plugins_path=""
requested=()

while [ $# -gt 0 ]; do
    case "$1" in
        --auto)
            auto_mode=true
            if [ $# -gt 1 ] && [ "${2#-}" = "$2" ]; then
                target_repo="$2"; shift 2
            else
                shift
            fi
            ;;
        --all)          all_mode=true; shift ;;
        --list)         list_mode=true; shift ;;
        --mode)         mode="${2:-agy}"; shift 2 ;;
        --repo)         target_repo="${2:-.}"; shift 2 ;;
        --plugins-path) plugins_path="${2:-}"; shift 2 ;;
        --dry-run)      dry_run=true; shift ;;
        -h|--help)      usage; exit 0 ;;
        -*)             echo "Unknown flag: $1" >&2; usage >&2; exit 2 ;;
        *)              requested+=("$1"); shift ;;
    esac
done

require_jq

if [ "$list_mode" = true ]; then
    echo "Available Antigravity SDLC plugins (from catalog.json):"
    echo
    jq -r '.plugins[] | "  \(.type | .[0:5] | ascii_upcase)\t\(.name)\t\(.displayName)\tdeps=\(.dependencies | join(",") | if .=="" then "-" else . end)"' "$CATALOG" \
        | column -t -s $'\t' 2>/dev/null \
        || jq -r '.plugins[] | "  [\(.type)] \(.name) — \(.displayName)"' "$CATALOG"
    exit 0
fi

if [ "$all_mode" = true ]; then
    while IFS= read -r p; do
        [ -n "$p" ] && requested+=("$p")
    done < <(jq -r '.plugins[].name' "$CATALOG")
elif [ "$auto_mode" = true ]; then
    target_abs="$(cd "$target_repo" 2>/dev/null && pwd -P)" || {
        echo "Error: target repository not accessible: $target_repo" >&2; exit 1
    }
    echo "🔍 Detecting project stack in: ${target_abs}"
    detect_json=$(bash "$DETECT_SCRIPT" --repo "$target_abs" --plugins-root "${REPO_ROOT}/plugins")
    requested+=("sdlc")
    while IFS= read -r src; do
        [ -n "$src" ] || continue
        plugin_name="${src%%/*}"
        [ -n "$plugin_name" ] && requested+=("$plugin_name")
    done < <(jq -r '
        [ (.active_profiles | to_entries[] | select(.value != null) | .value.source),
          (.primary_profile.source // empty) ] | unique[]' <<<"$detect_json")
    echo "🎯 Matched stack plugins: ${requested[*]}"
fi

if [ "${#requested[@]}" -eq 0 ]; then
    echo "Error: specify plugin names, --auto [repo], or --all (see --help)." >&2
    exit 2
fi

# Resolve transitive dependencies from catalog.json (always includes sdlc)
resolved_json=$(jq -cn --argjson req "$(printf '%s\n' "${requested[@]}" | jq -R . | jq -sc .)" \
    --slurpfile cat "$CATALOG" '
    ($cat[0].plugins | map({key: .name, value: .}) | from_entries) as $by_name
    | def resolve($queue; $seen):
        if ($queue | length) == 0 then $seen
        else
          ($queue[0]) as $cur
          | ($queue[1:]) as $rest
          | if ($seen | index($cur)) != null then resolve($rest; $seen)
            elif ($by_name[$cur] == null) then error("Unknown plugin: " + $cur)
            else
              ($by_name[$cur].dependencies // []) as $deps
              | resolve($deps + $rest; $seen + [$cur])
            end
        end;
    resolve(["sdlc"] + $req; [])
    | map($by_name[.])
    | sort_by((if .type == "core" then 0 elif .type == "foundation" then 1 else 2 end), .name)
    | map(.name)
')

resolved=()
while IFS= read -r p; do
    [ -n "$p" ] && resolved+=("$p")
done < <(jq -r '.[]' <<<"$resolved_json")

echo "📦 Plugins to activate (${#resolved[@]} — dependencies auto-resolved):"
for p in "${resolved[@]}"; do
    echo "   • ${p}"
done
echo

if [ "$all_mode" = true ] || [ "${#resolved[@]}" -gt 12 ]; then
    echo "⚠️  Warning: activating ${#resolved[@]} plugins may exceed Antigravity's 20,000-token customization budget." >&2
    echo "   For minimal token overhead, prefer: ./scripts/install.sh --auto /path/to/repo or explicit stack selection." >&2
    echo >&2
fi

install_via_agy_or_copy() {
    local use_agy="$1"
    local global_dir="${HOME}/.gemini/config/plugins"
    for p in "${resolved[@]}"; do
        local src="${REPO_ROOT}/plugins/${p}"
        if [ "$use_agy" = true ] && command -v agy >/dev/null 2>&1; then
            if [ "$dry_run" = true ]; then
                echo "[DRY RUN] agy plugin install ${src}"
            else
                echo "→ agy plugin install ${p}"
                agy plugin install "$src"
            fi
        else
            local dst="${global_dir}/${p}"
            if [ "$dry_run" = true ]; then
                echo "[DRY RUN] rsync -a --delete ${src}/ ${dst}/"
            else
                mkdir -p "$global_dir"
                rsync -a --delete "${src}/" "${dst}/"
                echo "→ Installed ${p} to ${dst}"
            fi
        fi
    done
}

register_plugins_json() {
    local target_file="$1"
    local entry_path="$2"
    local new_entry
    new_entry=$(jq -cn --arg path "$entry_path" --argjson inc "$resolved_json" \
        '{path: $path, include_only: $inc}')

    if [ "$dry_run" = true ]; then
        echo "[DRY RUN] Would update ${target_file} with entry:"
        printf '%s\n' "$new_entry" | jq .
        return 0
    fi

    mkdir -p "$(dirname "$target_file")"
    if [ -f "$target_file" ] && jq -e 'type == "object"' "$target_file" >/dev/null 2>&1; then
        local tmp
        tmp=$(mktemp "${TMPDIR:-/tmp}/agy-plugins-json.XXXXXX")
        jq --arg path "$entry_path" --argjson entry "$new_entry" '
            .entries = (([(.entries // [])[] | select(.path != $path)]) + [$entry])
        ' "$target_file" > "$tmp" && mv "$tmp" "$target_file"
    else
        jq -cn --argjson entry "$new_entry" '{entries: [$entry]}' > "$target_file"
    fi
    echo "✅ Registered ${#resolved[@]} plugins in ${target_file}"
}

case "$mode" in
    agy)
        install_via_agy_or_copy true
        ;;
    copy)
        install_via_agy_or_copy false
        ;;
    link)
        register_plugins_json "${HOME}/.gemini/config/plugins.json" "${REPO_ROOT}/plugins"
        ;;
    workspace)
        target_abs="$(cd "$target_repo" 2>/dev/null && pwd -P)" || {
            echo "Error: target repository not accessible: $target_repo" >&2; exit 1
        }
        ws_plugins_path="${REPO_ROOT}/plugins"
        if [ -n "$plugins_path" ]; then
            ws_plugins_path="$plugins_path"
        else
            rel_plugins=""
            if command -v python3 >/dev/null 2>&1; then
                rel_plugins=$(python3 -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "${REPO_ROOT}/plugins" "$target_abs" 2>/dev/null || true)
            fi
            if [ -n "$rel_plugins" ]; then
                case "$rel_plugins" in
                    ../../..|../../../*)
                        echo "⚠️  Warning: .agents/plugins.json contains a machine-specific absolute path (${REPO_ROOT}/plugins)." >&2
                        echo "   Pass --plugins-path <relative-or-submodule-path> before committing for team portability." >&2
                        ;;
                    *)
                        ws_plugins_path="$rel_plugins"
                        ;;
                esac
            else
                echo "⚠️  Warning: .agents/plugins.json contains a machine-specific absolute path (${REPO_ROOT}/plugins)." >&2
                echo "   Pass --plugins-path <relative-or-submodule-path> before committing for team portability." >&2
            fi
        fi
        register_plugins_json "${target_abs}/.agents/plugins.json" "$ws_plugins_path"
        ;;
    *)
        echo "Error: unknown mode '$mode' (expected: agy | copy | link | workspace)" >&2
        exit 2
        ;;
esac

echo
echo "✅ Done! Next steps in Antigravity:"
echo "   1. Run /sdlc:security-init   (once per project — sets up deny rules & security patterns)"
echo "   2. Run /sdlc:check-init      (once per project — writes .agents/sdlc-check.sh for CI)"
echo "   3. Run /sdlc:doctor          (verifies plugins, stack, git flow, routing, and safety)"
echo "   4. Run /sdlc:start \"<your feature>\""
