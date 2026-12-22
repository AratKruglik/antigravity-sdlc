#!/usr/bin/env bash
# PreToolUse(run_command|read_file|view_file|write_file|write_to_file|edit_file|replace_file_content)
# hook: enforce irreversible-action deny rules, secret-read blocking, dynamic sdlc-deny-rules.json
# patterns, and read-only confinement for security-analyst and business-analyst subagents.
#
# Active when:
#   - Subagent dispatch_agent is security-analyst or business-analyst (even without run marker), OR
#   - A fresh .agents/.sdlc-run-active.json exists in the workspace, OR
#   - .agents/sdlc-deny-rules.json exists with "enforce_always": true (written by /sdlc:security-init).
#
# Antigravity PreToolUse output: {"decision":"deny","reason":"..."} or {"decision":"allow"}.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
tool=$(json_tool 2>/dev/null) || allow

deny() {
    local reason="$1"
    if [ "$tool" = jq ]; then
        jq -cn --arg r "$reason" '{decision:"deny", reason:$r}'
    else
        python3 -c 'import json,sys; print(json.dumps({"decision":"deny","reason":sys.argv[1]}, separators=(",",":")))' "$reason"
    fi
    exit 0
}

[ "$(json_get "$payload" "hookEventName")" = "PreToolUse" ] || allow

root=$(resolve_project_root "$payload")
tool_name=$(json_get "$payload" "toolCall.name")
last_input=$(json_get "$payload" "lastUserInput")
dispatch_agent=$(bare_agent "$(extract_trailer_field "$last_input" "dispatch_agent")")

deny_rules_file="${root}/.agents/sdlc-deny-rules.json"
armed=false
if fresh_state_json "$root" >/dev/null 2>&1; then
    armed=true
elif [ -f "$deny_rules_file" ]; then
    if [ "$(json_get "$(cat "$deny_rules_file" 2>/dev/null)" "enforce_always")" = "true" ]; then
        armed=true
    fi
fi

get_read_path() {
    local p
    p=$(json_get "$payload" "toolCall.args.Path")
    [ -n "$p" ] || p=$(json_get "$payload" "toolCall.args.path")
    [ -n "$p" ] || p=$(json_get "$payload" "toolCall.args.AbsolutePath")
    printf '%s' "$p"
}

get_write_path() {
    local p
    p=$(json_get "$payload" "toolCall.args.Path")
    [ -n "$p" ] || p=$(json_get "$payload" "toolCall.args.path")
    [ -n "$p" ] || p=$(json_get "$payload" "toolCall.args.TargetFile")
    printf '%s' "$p"
}

get_command() {
    local c
    c=$(json_get "$payload" "toolCall.args.CommandLine")
    [ -n "$c" ] || c=$(json_get "$payload" "toolCall.args.command")
    printf '%s' "$c"
}

normalize_rel_path() {
    local p="$1" r="$2"
    p="${p//\\//}"
    r="${r//\\//}"
    r="${r%/}"
    if [ -n "$r" ]; then
        case "$p" in
            "${r}/"*) p="${p#"${r}/"}" ;;
        esac
    fi
    while true; do
        case "$p" in
            ./*) p="${p#./}" ;;
            *) break ;;
        esac
    done
    printf '%s' "$p"
}

check_env_read() {
    local fpath="$1" base="${1##*/}"
    base="${base##*\\}"
    case "$base" in
        .env.example|.env.sample|.env.template|.env.dist) return 0 ;;
        .env|.env.local|.env.*.local|.env.production|.env.development|.env.staging)
            deny "[sdlc-safety-guard] Reading '${base}' is blocked by SDLC safety policy to prevent secret exfiltration into model context. Inspect '.env.example' for variable names instead."
            ;;
    esac
}

check_env_cmd() {
    local cmd="$1"
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$cmd" <<'PY'
import re, sys
cmd = sys.argv[1]
reader_re = re.compile(
    r'(^|[;&|\s(])(cat|head|tail|less|more|grep|egrep|fgrep|rg|awk|sed|base64|xxd|strings|cp|python|python3|node|php|ruby|perl|source|\.)\s|<',
)
env_re = re.compile(
    r'(^|[^A-Za-z0-9._-])(?:[^\s"\'`;|&()<>]*/)?\.env(?:\.local|\.production|\.development|\.staging|\.[A-Za-z0-9_-]+\.local)?($|[^A-Za-z0-9._-])'
)
if reader_re.search(cmd) and env_re.search(cmd):
    sys.exit(1)
sys.exit(0)
PY
        if [ $? -ne 0 ]; then
            deny "[sdlc-safety-guard] Shell command referencing a '.env' file is blocked by SDLC safety policy to prevent secret exfiltration. Inspect '.env.example' instead."
        fi
    else
        local norm
        norm=$(printf '%s' "$cmd" | tr '\n\t' '  ')
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])(cat|head|tail|less|more|grep|egrep|fgrep|rg|awk|sed|base64|xxd|strings|cp|python|python3|node|php|ruby|perl|source|\.)[[:space:]]|<' \
           && printf '%s' "$norm" | grep -Eq '(^|[^A-Za-z0-9._-])([^[:space:]"'\'';|&()<>]*/)?\.env(\.local|\.production|\.development|\.staging|\.[A-Za-z0-9_-]+\.local)?($|[^A-Za-z0-9._-])'; then
            deny "[sdlc-safety-guard] Shell command referencing a '.env' file is blocked by SDLC safety policy to prevent secret exfiltration. Inspect '.env.example' instead."
        fi
    fi
}

check_readonly_command() {
    local agent="$1" cmd="$2"
    if command -v python3 >/dev/null 2>&1; then
        local reason
        reason=$(python3 - "$cmd" <<'PY'
import re, shlex, sys

cmd = sys.argv[1]

# Tokenize respecting single/double quotes and backslash escapes outside single quotes.
segments = []
buf = []
in_sq = False
in_dq = False
esc = False
i = 0
n = len(cmd)

def reject(msg):
    print(msg)
    sys.exit(1)

while i < n:
    ch = cmd[i]
    nxt = cmd[i + 1] if i + 1 < n else ""
    if in_sq:
        buf.append(ch)
        if ch == "'":
            in_sq = False
        i += 1
        continue
    if esc:
        buf.append(ch)
        esc = False
        i += 1
        continue
    if ch == "\\":
        buf.append(ch)
        esc = True
        i += 1
        continue
    if ch == "$" and nxt == "(":
        reject("command substitution '$()' is forbidden")
    if ch == "`":
        reject("backtick command substitution is forbidden")
    if in_dq:
        buf.append(ch)
        if ch == '"':
            in_dq = False
        i += 1
        continue
    if ch == "'":
        in_sq = True
        buf.append(ch)
        i += 1
        continue
    if ch == '"':
        in_dq = True
        buf.append(ch)
        i += 1
        continue
    if ch == ">":
        reject("output redirection '>'/'>>' is forbidden")
    if ch in ("<", ">") and nxt == "(":
        reject("process substitution is forbidden")
    if ch in (";", "\n"):
        segments.append("".join(buf))
        buf = []
        i += 1
        continue
    if ch == "|":
        segments.append("".join(buf))
        buf = []
        i += 2 if nxt == "|" else 1
        continue
    if ch == "&" and nxt == "&":
        segments.append("".join(buf))
        buf = []
        i += 2
        continue
    if ch == "&":
        reject("backgrounding '&' is forbidden")
    buf.append(ch)
    i += 1

if in_sq or in_dq or esc:
    reject("unterminated quote or escape")
segments.append("".join(buf))

allowed_cmds = {
    "rg", "grep", "egrep", "fgrep", "find", "ls", "tree", "wc", "head", "tail",
    "cat", "sed", "awk", "cut", "sort", "uniq", "tr", "file", "stat", "readlink",
    "realpath", "pwd", "dirname", "basename", "jq", "true", "echo", "printf",
}
allowed_git = {
    "diff", "show", "log", "status", "ls-files", "rev-parse", "merge-base",
    "grep", "blame", "symbolic-ref", "branch",
}
allowed_branch_flags = {
    "--list", "--show-current", "-l", "-a", "-r", "-v", "-vv",
    "--contains", "--no-color", "--merged", "--no-merged", "--all", "--remotes",
}

for seg in segments:
    seg = seg.strip()
    if not seg:
        continue
    try:
        toks = shlex.split(seg, posix=True)
    except ValueError:
        reject("unparseable shell segment")
    if not toks:
        continue
    prog = toks[0]
    args = toks[1:]
    if "/" in prog or "=" in prog:
        reject(f"command '{prog}' is not in the read-only allowlist")
    if prog == "git":
        if not args:
            reject("bare 'git' is not allowed")
        sub = args[0]
        if sub not in allowed_git:
            reject(f"'git {sub}' is not in the read-only allowlist")
        sub_args = args[1:]
        if sub in ("diff", "show", "log"):
            for a in sub_args:
                if a == "--output" or a.startswith("--output=") or a == "--ext-diff":
                    reject(f"'git {sub} {a}' is forbidden")
        if sub == "branch":
            for a in sub_args:
                if not a.startswith("-"):
                    # Allow filter args immediately after --contains/--merged/--no-merged
                    continue
                if a not in allowed_branch_flags and not a.startswith(("--contains=", "--merged=", "--no-merged=")):
                    reject(f"'git branch {a}' is not read-only")
            # Reject bare branch creation/deletion/rename (non-flag arg without preceding filter flag)
            i_a = 0
            while i_a < len(sub_args):
                a = sub_args[i_a]
                if a in ("--contains", "--merged", "--no-merged"):
                    i_a += 2
                    continue
                if a.startswith("-"):
                    i_a += 1
                    continue
                reject(f"'git branch {a}' may modify branches")
        continue
    if prog not in allowed_cmds:
        reject(f"command '{prog}' is not in the read-only allowlist")
    if prog == "sed":
        for a in args:
            if a in ("-i", "--in-place", "-f", "--file") or a.startswith(("-i", "--in-place=", "--file=")):
                reject("'sed' in-place/file-script flags are forbidden")
            if re.match(r'^-[a-zA-Z]*i', a):
                reject("'sed -i' is forbidden")
    elif prog == "awk":
        for a in args:
            if a in ("-f", "--file", "-i", "--include", "--load") or a.startswith(("--file=", "--include=", "--load=")):
                reject("'awk' script-file/load flags are forbidden")
            if re.search(r'\bsystem\s*\(|\bgetline\b|\bclose\s*\(|>>?\s*["\']|\|\s*["\']', a):
                reject("'awk' command execution or file redirection is forbidden")
    elif prog == "find":
        for a in args:
            if a in ("-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf", "-fls"):
                reject(f"'find {a}' is forbidden")
    elif prog == "sort":
        for a in args:
            if a in ("-o", "--output") or a.startswith(("-o", "--output=")):
                reject("'sort -o' is forbidden")
    elif prog == "rg":
        for a in args:
            if a == "--pre" or a.startswith("--pre="):
                reject("'rg --pre' is forbidden")
    elif prog == "uniq":
        pos = [a for a in args if not a.startswith("-")]
        if len(pos) >= 2:
            reject("'uniq' output file argument is forbidden")

sys.exit(0)
PY
)
        if [ $? -ne 0 ]; then
            deny "[sdlc-safety-guard] Read-only confinement for '${agent}': ${reason:-mutating command blocked}."
        fi
    else
        # Conservative fallback without python3
        if printf '%s' "$cmd" | grep -Eq '>|\$\(|`|(^|[;&|[:space:]])(tee|dd|rm|mv|cp|chmod|chown|touch|mkdir|perl|python|python3|node|ruby|php|bash|sh)([[:space:]]|$)|sed[[:space:]]+-i|find[[:space:]].*-(delete|exec)'; then
            deny "[sdlc-safety-guard] Read-only confinement for '${agent}': only read-only inspection commands are allowed."
        fi
    fi
}

check_dynamic_rules() {
    [ -f "$deny_rules_file" ] || return 0
    local mode="$1" target="$2"
    if command -v python3 >/dev/null 2>&1; then
        local hit
        hit=$(python3 - "$deny_rules_file" "$mode" "$target" "$root" <<'PY'
import fnmatch, json, re, sys

rules_path, mode, target, root = sys.argv[1:5]
try:
    data = json.load(open(rules_path, encoding="utf-8"))
except Exception:
    sys.exit(0)
rules = data.get("rules")
if not isinstance(rules, list):
    sys.exit(0)

if mode == "read_file":
    norm = target.replace("\\", "/")
    r = root.replace("\\", "/").rstrip("/")
    if r and norm.startswith(r + "/"):
        rel = norm[len(r) + 1:]
    else:
        rel = norm
    while rel.startswith("./"):
        rel = rel[2:]
    base = rel.rsplit("/", 1)[-1]
    for rule in rules:
        if not isinstance(rule, str):
            continue
        m = re.fullmatch(r'read_file\((.+)\)', rule.strip())
        if not m:
            continue
        pat = m.group(1).strip()
        if fnmatch.fnmatch(base, pat) or fnmatch.fnmatch(rel, pat):
            print(rule)
            sys.exit(1)
elif mode == "command":
    norm = re.sub(r'\s+', ' ', target.replace("\n", " ").replace("\t", " ")).strip()
    segs = [s.strip() for s in re.split(r'\s*(?:\|\||&&|[;|])\s*', norm) if s.strip()]
    for rule in rules:
        if not isinstance(rule, str):
            continue
        m = re.fullmatch(r'command\((.+)\)', rule.strip())
        if not m:
            continue
        spec = m.group(1).strip()
        if spec.startswith("regex:"):
            rx = spec[len("regex:"):]
            try:
                if re.search(rx, norm):
                    print(rule)
                    sys.exit(1)
            except re.error:
                continue
        else:
            for seg in segs:
                if seg == spec or seg.startswith(spec + " "):
                    print(rule)
                    sys.exit(1)
sys.exit(0)
PY
)
        if [ $? -ne 0 ]; then
            deny "[sdlc-safety-guard] Blocked by .agents/sdlc-deny-rules.json rule: ${hit}."
        fi
    elif [ "$tool" = jq ]; then
        local rule
        while IFS= read -r rule; do
            [ -n "$rule" ] || continue
            case "$mode:$rule" in
                read_file:read_file\(*\))
                    local pat="${rule#read_file(}"
                    pat="${pat%)}"
                    local rel base
                    rel=$(normalize_rel_path "$target" "$root")
                    base="${rel##*/}"
                    # shellcheck disable=SC2254
                    case "$base" in $pat) deny "[sdlc-safety-guard] Blocked by .agents/sdlc-deny-rules.json rule: ${rule}." ;; esac
                    # shellcheck disable=SC2254
                    case "$rel" in $pat) deny "[sdlc-safety-guard] Blocked by .agents/sdlc-deny-rules.json rule: ${rule}." ;; esac
                    ;;
                command:command\(regex:*\))
                    local rx="${rule#command(regex:}"
                    rx="${rx%)}"
                    local norm
                    norm=$(printf '%s' "$target" | tr '\n\t' '  ' | sed -E 's/[[:space:]]+/ /g')
                    if printf '%s' "$norm" | grep -Eq "$rx" 2>/dev/null; then
                        deny "[sdlc-safety-guard] Blocked by .agents/sdlc-deny-rules.json rule: ${rule}."
                    fi
                    ;;
                command:command\(*\))
                    local pfx="${rule#command(}"
                    pfx="${pfx%)}"
                    local norm
                    norm=$(printf '%s' "$target" | tr '\n\t' '  ' | sed -E 's/[[:space:]]+/ /g')
                    if printf '%s' "$norm" | grep -Eq "(^|[;&|][[:space:]]*)${pfx}([[:space:]]|\$)" 2>/dev/null; then
                        deny "[sdlc-safety-guard] Blocked by .agents/sdlc-deny-rules.json rule: ${rule}."
                    fi
                    ;;
            esac
        done < <(jq -r '.rules[]? | strings' "$deny_rules_file" 2>/dev/null)
    fi
}

# ── 1. Read-only confinement for security-analyst / business-analyst ─────────
if [ "$dispatch_agent" = "security-analyst" ] || [ "$dispatch_agent" = "business-analyst" ]; then
    case "$tool_name" in
        read_file|view_file)
            fpath=$(get_read_path)
            check_env_read "$fpath"
            ;;
        edit_file|replace_file_content)
            deny "[sdlc-safety-guard] '${dispatch_agent}' is report-only and cannot edit source or existing files via '${tool_name}'."
            ;;
        write_file|write_to_file)
            fpath=$(get_write_path)
            rel=$(normalize_rel_path "$fpath" "$root")
            case "/${rel}/" in
                *"/../"*) deny "[sdlc-safety-guard] Path traversal is forbidden for '${dispatch_agent}': '${fpath}'." ;;
            esac
            if [ -z "$rel" ] || [ "${rel#/}" != "$rel" ]; then
                deny "[sdlc-safety-guard] '${dispatch_agent}' may only write its designated report path inside the workspace, not '${fpath}'."
            fi
            if [ "$dispatch_agent" = "security-analyst" ]; then
                if ! printf '%s' "$rel" | grep -Eq '^docs/plans/[^/]+/04-security\.md$'; then
                    deny "[sdlc-safety-guard] 'security-analyst' may only write docs/plans/*/04-security.md, not '${rel}'."
                fi
            else
                if ! printf '%s' "$rel" | grep -Eq '^(docs/plans/[^/]+/01-business-analysis\.md|openspec/changes/.+)$'; then
                    deny "[sdlc-safety-guard] 'business-analyst' may only write docs/plans/*/01-business-analysis.md or openspec/changes/*, not '${rel}'."
                fi
            fi
            ;;
        run_command)
            cmd=$(get_command)
            [ -n "$cmd" ] || allow
            check_env_cmd "$cmd"
            check_readonly_command "$dispatch_agent" "$cmd"
            ;;
    esac
fi

[ "$armed" = true ] || allow

# ── 2. Armed safety checks (active run or enforce_always deny rules) ─────────
case "$tool_name" in
    read_file|view_file)
        fpath=$(get_read_path)
        check_env_read "$fpath"
        check_dynamic_rules "read_file" "$fpath"
        ;;
    run_command)
        cmd=$(get_command)
        [ -n "$cmd" ] || allow

        check_env_cmd "$cmd"

        # Normalize whitespace for matching
        norm=$(printf '%s' "$cmd" | tr '\n\t' '  ' | sed -E 's/[[:space:]]+/ /g')

        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+reset[[:space:]].*--hard'; then
            deny "[sdlc-safety-guard] 'git reset --hard' is irreversible and blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+checkout[[:space:]]+(--[[:space:]]|\.[[:space:]]*($|[;&|]))'; then
            deny "[sdlc-safety-guard] 'git checkout --' / 'git checkout .' discards uncommitted work and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+clean[[:space:]]'; then
            deny "[sdlc-safety-guard] 'git clean' permanently deletes untracked files and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+restore[[:space:]]'; then
            deny "[sdlc-safety-guard] 'git restore' discards working tree changes and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+stash[[:space:]]+(drop|clear)'; then
            deny "[sdlc-safety-guard] 'git stash drop/clear' permanently drops stashed changes and is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+push[[:space:]].*(--force([[:space:]]|=|$)|-f([[:space:]]|$)|[[:space:]]\+[^[:space:]]+)'; then
            deny "[sdlc-safety-guard] Force-pushing is blocked by SDLC safety policy."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])gh[[:space:]]+pr[[:space:]]+merge([[:space:]]|$)'; then
            deny "[sdlc-safety-guard] 'gh pr merge' is blocked: merging PRs is reserved for a human reviewer."
        fi
        if printf '%s' "$norm" | grep -Eq '(^|[;&|[:space:]])gh[[:space:]]+api[[:space:]].*/merge([[:space:]"'\'']|$)'; then
            deny "[sdlc-safety-guard] Merging via 'gh api' is blocked: merging PRs is reserved for a human reviewer."
        fi

        check_dynamic_rules "command" "$cmd"
        ;;
esac

allow
