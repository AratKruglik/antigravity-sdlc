#!/usr/bin/env bash
# PostToolUse(edit_file|write_file|replace_file_content|write_to_file) shared formatter hook.
#
# Invoked from stack plugin hooks.json:
#   format-file.sh --lang <lang> --ext <pipe-globs> [--exclude <pipe-globs>]
#                  [--service-hint <hint>] --mode <node|java|kotlin|swift|rust|dotnet|cmd>
#                  [-- <cmd args with {file}>]
#
# Always emits {} and exits 0. Suppresses formatter stdout/stderr.
set -uo pipefail

done_ok() { printf '{}\n'; exit 0; }

lang="any"
ext=""
exclude=""
hint=""
mode=""
cmd_raw=()

while [ $# -gt 0 ]; do
    case "$1" in
        --lang)         [ $# -ge 2 ] || done_ok; lang="$2"; shift 2 ;;
        --ext)          [ $# -ge 2 ] || done_ok; ext="$2"; shift 2 ;;
        --exclude)      [ $# -ge 2 ] || done_ok; exclude="$2"; shift 2 ;;
        --service-hint) [ $# -ge 2 ] || done_ok; hint="$2"; shift 2 ;;
        --mode)         [ $# -ge 2 ] || done_ok; mode="$2"; shift 2 ;;
        --)             shift; cmd_raw=("$@"); break ;;
        *)              shift ;;
    esac
done

[ -n "$ext" ] && [ -n "$mode" ] || done_ok

payload=$(cat 2>/dev/null) || done_ok
[ -n "$payload" ] || done_ok

f=""; w=""; conv_id=""; call_id=""; step_idx=""
if command -v jq >/dev/null 2>&1; then
    {
        IFS= read -r -d '' f || true
        IFS= read -r -d '' w || true
        IFS= read -r -d '' conv_id || true
        IFS= read -r -d '' call_id || true
        IFS= read -r -d '' step_idx || true
    } < <(printf '%s' "$payload" | jq -j '
        [
            (.toolCall.args.Path // .toolCall.args.path // .toolCall.args.AbsolutePath // .toolCall.args.TargetFile // ""),
            (.cwd // .workspacePaths[0] // ""),
            (.conversationId // ""),
            (.toolCall.id // ""),
            (if .stepIdx == null then "" else (.stepIdx | tostring) end)
        ] | map(tostring) | join("\u0000") + "\u0000"
    ' 2>/dev/null) || true
elif command -v python3 >/dev/null 2>&1; then
    {
        IFS= read -r -d '' f || true
        IFS= read -r -d '' w || true
        IFS= read -r -d '' conv_id || true
        IFS= read -r -d '' call_id || true
        IFS= read -r -d '' step_idx || true
    } < <(printf '%s' "$payload" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
if not isinstance(d, dict):
    sys.exit(0)
tc = d.get("toolCall") if isinstance(d.get("toolCall"), dict) else {}
args = tc.get("args") if isinstance(tc.get("args"), dict) else {}
ws = d.get("workspacePaths") if isinstance(d.get("workspacePaths"), list) else []
def s(v):
    return "" if v is None or v is False else str(v)
f = args.get("Path") or args.get("path") or args.get("AbsolutePath") or args.get("TargetFile") or ""
w = d.get("cwd") or (ws[0] if ws else "") or ""
conv_id = d.get("conversationId") or ""
call_id = tc.get("id") or ""
step_idx = d.get("stepIdx")
out = [s(f), s(w), s(conv_id), s(call_id), "" if step_idx is None else str(step_idx)]
sys.stdout.write("\0".join(out) + "\0")
' 2>/dev/null) || true
else
    done_ok
fi

[ -n "$f" ] || done_ok
if [ -z "$w" ] || [ ! -d "$w" ]; then
    w="$PWD"
fi
w="${w%/}"
[ -n "$w" ] || w="/"

matches_globs() {
    local target="$1" globs="$2" pat
    local -a pats=()
    IFS='|' read -r -a pats <<< "$globs"
    for pat in "${pats[@]}"; do
        [ -n "$pat" ] || continue
        # shellcheck disable=SC2254
        case "$target" in $pat) return 0 ;; esac
    done
    return 1
}

matches_globs "$f" "$ext" || done_ok
if [ -n "$exclude" ] && matches_globs "$f" "$exclude"; then
    done_ok
fi

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_TOOL="${HOOK_DIR}/run-tool.sh"
[ -f "$RUN_TOOL" ] || done_ok

hash_key() {
    local raw="$1" h=""
    if command -v sha1sum >/dev/null 2>&1; then
        h=$(printf '%s' "$raw" | sha1sum 2>/dev/null | cut -d' ' -f1)
    elif command -v shasum >/dev/null 2>&1; then
        h=$(printf '%s' "$raw" | shasum -a 1 2>/dev/null | cut -d' ' -f1)
    else
        h=$(printf '%s' "$raw" | cksum 2>/dev/null | tr ' ' '_')
    fi
    printf '%s' "$h" | tr -cd 'A-Za-z0-9_'
}

# Cross-plugin deduplication when a tool call identity (id or stepIdx) is present.
# Include command args for `cmd` mode so distinct tools on the same language (e.g.
# laravel pint vs symfony php-cs-fixer) do not suppress each other.
if [ -n "$call_id" ] || [ -n "$step_idx" ]; then
    dedup_scope="${mode}|${lang}"
    if [ "$mode" = "cmd" ] && [ "${#cmd_raw[@]}" -gt 0 ]; then
        dedup_scope="${dedup_scope}|${cmd_raw[*]}"
    fi
    dedup_id="${conv_id}|${call_id:-step_${step_idx}}|${dedup_scope}|${f}"
    key=$(hash_key "$dedup_id")
    if [ -n "$key" ]; then
        dedup_dir="${TMPDIR:-/tmp}/sdlc-fmt-dedup"
        if mkdir -p "$dedup_dir" 2>/dev/null; then
            if [ $((RANDOM % 20)) -eq 0 ]; then
                find "$dedup_dir" -maxdepth 1 -mindepth 1 -type d -mmin +60 -exec rm -rf {} + 2>/dev/null || true
            fi
            if ! mkdir "$dedup_dir/$key" 2>/dev/null; then
                done_ok
            fi
        fi
    fi
fi

case "$mode" in
    node)
        if [ -f "$w/package.json" ]; then
            if grep -q '"prettier"' "$w/package.json" 2>/dev/null; then
                bash "$RUN_TOOL" --cwd "$w" --lang node --quiet -- npx --no-install prettier --write "$f" >/dev/null 2>&1 || true
            fi
            if grep -q '"eslint"' "$w/package.json" 2>/dev/null; then
                bash "$RUN_TOOL" --cwd "$w" --lang node --quiet -- npx --no-install eslint --fix "$f" >/dev/null 2>&1 || true
            fi
            if grep -q '"@biomejs/biome"' "$w/package.json" 2>/dev/null; then
                bash "$RUN_TOOL" --cwd "$w" --lang node --quiet -- npx --no-install biome check --write "$f" >/dev/null 2>&1 || true
            fi
        fi
        ;;
    java)
        if [ -f "$w/pom.xml" ] && grep -q 'spotless' "$w/pom.xml" 2>/dev/null; then
            bash "$RUN_TOOL" --cwd "$w" --lang java --quiet -- ./mvnw -q spotless:apply -Dspotless.check.skip=true >/dev/null 2>&1 || true
        fi
        if [ -f "$w/build.gradle.kts" ] && grep -q 'spotless' "$w/build.gradle.kts" 2>/dev/null; then
            bash "$RUN_TOOL" --cwd "$w" --lang java --quiet -- ./gradlew -q spotlessApply >/dev/null 2>&1 || true
        fi
        if [ -f "$w/build.gradle" ] && grep -q 'spotless' "$w/build.gradle" 2>/dev/null; then
            bash "$RUN_TOOL" --cwd "$w" --lang java --quiet -- ./gradlew -q spotlessApply >/dev/null 2>&1 || true
        fi
        ;;
    kotlin)
        if grep -qs 'spotless' "$w/build.gradle.kts" "$w/build.gradle"; then
            bash "$RUN_TOOL" --cwd "$w" --lang java --quiet -- ./gradlew -q spotlessApply >/dev/null 2>&1 || true
        elif grep -qs 'ktlint' "$w/build.gradle.kts" "$w/build.gradle"; then
            bash "$RUN_TOOL" --cwd "$w" --lang java --quiet -- ./gradlew -q ktlintFormat >/dev/null 2>&1 || true
        elif [ -f "$w/pom.xml" ] && grep -q 'spotless' "$w/pom.xml" 2>/dev/null; then
            bash "$RUN_TOOL" --cwd "$w" --lang java --quiet -- ./mvnw -q spotless:apply -Dspotless.check.skip=true >/dev/null 2>&1 || true
        fi
        ;;
    swift)
        if [ -f "$w/.swift-format" ]; then
            bash "$RUN_TOOL" --cwd "$w" --lang swift --quiet -- swift format --in-place "$f" >/dev/null 2>&1 || true
        elif [ -f "$w/.swiftformat" ]; then
            bash "$RUN_TOOL" --cwd "$w" --lang swift --quiet -- swiftformat "$f" >/dev/null 2>&1 || true
        fi
        ;;
    rust)
        e=$(sed -n 's/^edition[[:space:]]*=[[:space:]]*"\([0-9]*\)".*/\1/p' "$w/Cargo.toml" 2>/dev/null | head -n 1 || true)
        if [ -n "$e" ]; then
            bash "$RUN_TOOL" --cwd "$w" --lang rust --quiet -- rustfmt --edition "$e" "$f" >/dev/null 2>&1 || true
        else
            bash "$RUN_TOOL" --cwd "$w" --lang rust --quiet -- rustfmt "$f" >/dev/null 2>&1 || true
        fi
        ;;
    dotnet)
        rel_f="${f#"$w"/}"
        bash "$RUN_TOOL" --cwd "$w" --lang dotnet --quiet -- dotnet format --include "$rel_f" >/dev/null 2>&1 || true
        ;;
    cmd)
        [ "${#cmd_raw[@]}" -gt 0 ] || done_ok
        cmd_args=()
        for a in "${cmd_raw[@]}"; do
            if [ "$a" = "{file}" ]; then
                cmd_args+=("$f")
            else
                cmd_args+=("$a")
            fi
        done
        run_flags=(--cwd "$w" --lang "$lang")
        if [ -n "$hint" ]; then
            run_flags+=(--service-hint "$hint")
        fi
        run_flags+=(--quiet --)
        bash "$RUN_TOOL" "${run_flags[@]}" "${cmd_args[@]}" >/dev/null 2>&1 || true
        ;;
    *)
        ;;
esac

done_ok
