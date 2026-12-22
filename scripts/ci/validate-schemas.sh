#!/usr/bin/env bash
# Validates every declarative artefact in antigravity-sdlc against schemas/:
#
#   plugins/*/stack.md frontmatter   -> schemas/stack.schema.json
#   plugins/*/plugin.json            -> schemas/plugin.schema.json
#   plugins/sdlc/recipes/*.yaml      -> schemas/workflow.schema.json
#   catalog.json                     -> name, version, plugins[]
#
# Run: bash scripts/ci/validate-schemas.sh
set -uo pipefail

# shellcheck source=scripts/ci/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

require_tool jq "Install with: brew install jq | apt-get install jq"
require_tool node "Install Node.js 20+ — ajv-cli runs on it."

YAML_BACKEND=""
if command -v yq >/dev/null 2>&1 && yq --version 2>&1 | grep -qiE 'mikefarah|version v4'; then
    YAML_BACKEND="mikefarah"
elif command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' >/dev/null 2>&1; then
    YAML_BACKEND="pyyaml"
elif command -v yq >/dev/null 2>&1; then
    YAML_BACKEND="kislyuk"
else
    printf 'ERROR: a YAML-to-JSON converter is required. Install mikefarah yq v4 (brew install yq) or python3-yaml (pip install pyyaml).\n' >&2
    exit 2
fi

yaml_to_json() {
    case "$YAML_BACKEND" in
        mikefarah)
            yq -o=json '.' "$@"
            ;;
        pyyaml)
            python3 -c '
import json, sys, yaml
if len(sys.argv) > 1:
    with open(sys.argv[1], "r", encoding="utf-8") as fh:
        data = yaml.safe_load(fh)
else:
    data = yaml.safe_load(sys.stdin)
json.dump(data, sys.stdout, default=str)
sys.stdout.write("\n")
' "$@"
            ;;
        kislyuk)
            yq '.' "$@"
            ;;
    esac
}

if command -v ajv >/dev/null 2>&1; then
    AJV=(ajv)
else
    AJV=(npx --yes -p ajv-cli@5 -p ajv-formats@3 ajv)
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/sdlc-schema-check.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

indent() { sed 's|^|      |'; }

validate_group() {
    local label="$1" schema="$2" dir="$3" output count
    if ! compgen -G "$dir/*.json" >/dev/null; then
        report fail "$label: no documents found to validate"
        return
    fi
    count=$(find "$dir" -name '*.json' | wc -l | tr -d ' ')
    if output=$("${AJV[@]}" validate --spec=draft2020 -c ajv-formats \
        -s "$REPO_ROOT/schemas/$schema" -d "$dir/*.json" --all-errors 2>&1); then
        report ok "$label: $count document(s) valid against $schema"
    else
        report fail "$label: invalid against $schema"
        printf '%s\n' "$output" | grep -v ' valid$' | indent
    fi
}

STACK_DIR="$WORK/stack"
mkdir -p "$STACK_DIR"
for f in "$REPO_ROOT"/plugins/*/stack.md; do
    [ -e "$f" ] || continue
    plugin=$(basename "$(dirname "$f")")
    if ! frontmatter "$f" | yaml_to_json > "$STACK_DIR/$plugin.json" 2>"$WORK/yq.err"; then
        report fail "stack.md ($plugin): frontmatter is not parseable YAML"
        indent < "$WORK/yq.err"
        rm -f "$STACK_DIR/$plugin.json"
        continue
    fi
    if [ ! -s "$STACK_DIR/$plugin.json" ] || [ "$(jq -r 'type' "$STACK_DIR/$plugin.json")" != "object" ]; then
        report fail "stack.md ($plugin): frontmatter block missing or not a mapping"
        rm -f "$STACK_DIR/$plugin.json"
    fi
done
validate_group "stack profiles" stack.schema.json "$STACK_DIR"

PLUGIN_DIR="$WORK/plugin"
mkdir -p "$PLUGIN_DIR"
for f in "$REPO_ROOT"/plugins/*/plugin.json; do
    [ -e "$f" ] || continue
    plugin=$(basename "$(dirname "$f")")
    if jq -e . "$f" >/dev/null 2>&1; then
        cp "$f" "$PLUGIN_DIR/$plugin.json"
    else
        report fail "plugin.json ($plugin): not valid JSON"
    fi
done
validate_group "plugin manifests" plugin.schema.json "$PLUGIN_DIR"

WORKFLOW_DIR="$WORK/workflow"
mkdir -p "$WORKFLOW_DIR"
for f in "$REPO_ROOT"/plugins/sdlc/recipes/*.yaml; do
    [ -e "$f" ] || continue
    recipe=$(basename "$f" .yaml)
    if ! yaml_to_json "$f" > "$WORKFLOW_DIR/$recipe.json" 2>"$WORK/yq.err"; then
        report fail "recipe ($recipe): not parseable YAML"
        indent < "$WORK/yq.err"
        rm -f "$WORKFLOW_DIR/$recipe.json"
    fi
done
validate_group "workflow recipes" workflow.schema.json "$WORKFLOW_DIR"

CATALOG="$REPO_ROOT/catalog.json"
if jq -e '.name and .version and (.plugins | type == "array") and (.plugins | length == 35)' "$CATALOG" >/dev/null 2>&1; then
    report ok "catalog.json: name, version and all 35 plugins[] present"
else
    report fail "catalog.json: missing name, version or expected 35 plugins[]"
fi

summary "validate-schemas"
