#!/usr/bin/env bash
# Stop hook (subagent): measure a finished Antigravity subagent's token usage
# from its own transcriptPath (PLANNER_RESPONSE rows, deduped by step_index),
# price it from references/pricing.json, and append a "stop" row to _usage.jsonl.
#
# Only acts on subagent conversations of an active SDLC run (identified by
# dispatch_agent:/dispatch_label: in lastUserInput or a matching `start` row
# for conversationId in _usage.jsonl). Never blocks stop (always emits {"decision":"allow"}).
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_telemetry-lib.sh
. "${HOOK_DIR}/_telemetry-lib.sh"

PRICING="${SDLC_PRICING_FILE:-${HOOK_DIR}/../references/pricing.json}"

allow() { printf '{"decision":"allow"}\n'; exit 0; }

payload=$(cat 2>/dev/null) || allow
[ -n "$payload" ] || allow
tool=$(json_tool 2>/dev/null) || allow
[ "$(json_get "$payload" "hookEventName")" = "Stop" ] || allow

root=$(resolve_project_root "$payload")
slug=$(active_task_slug "$root") || allow
log=$(usage_log_path "$root" "$slug") || allow

conv_id=$(json_get "$payload" "conversationId")
[ -n "$conv_id" ] || allow

last_input=$(json_get "$payload" "lastUserInput")
agent_type=$(bare_agent "$(extract_trailer_field "$last_input" "dispatch_agent")")
dispatch_label=$(extract_trailer_field "$last_input" "dispatch_label")

# If trailer wasn't on lastUserInput (e.g. after a continuation turn), check _usage.jsonl start row
if [ -z "$agent_type" ] && [ -f "$log" ] && command -v jq >/dev/null 2>&1; then
    agent_type=$(jq -R 'fromjson? // empty' "$log" 2>/dev/null \
        | jq -rs --arg id "$conv_id" '[.[] | select(.event == "start" and .agent_id == $id) | .agent_type] | last // empty' 2>/dev/null)
fi
# Not a tracked SDLC subagent -> do nothing
[ -n "$agent_type" ] || [ -n "$dispatch_label" ] || allow

# Avoid duplicate stop rows if Stop already recorded this conversationId (unless continuation added turns)
transcript=$(json_get "$payload" "transcriptPath")
last_message=$(handoff_message_from_transcript "$transcript")
last_chars=${#last_message}
ts=$(now_iso)

# If no start row was written yet (e.g. SessionStart didn't have lastUserInput), emit one now so usage-report pairs cleanly
has_start=false
if [ -f "$log" ] && command -v jq >/dev/null 2>&1; then
    jq -R 'fromjson? // empty' "$log" 2>/dev/null \
        | jq -es --arg id "$conv_id" 'any(.[]; .event == "start" and .agent_id == $id)' >/dev/null 2>&1 \
        && has_start=true
fi
if [ "$has_start" = false ]; then
    parse_description "$dispatch_label"
    if [ "$tool" = jq ]; then
        srow=$(jq -cn --arg ts "$ts" --arg id "$conv_id" --arg at "${agent_type:-unknown}" \
            --arg d "$dispatch_label" --arg ph "$PARSED_PHASE" --arg as "$PARSED_ASPECT" --arg pa "$PARSED_PASS" \
            '{event:"start", ts:$ts, agent_id:$id, agent_type:$at,
              description:(if $d=="" then null else $d end),
              phase:(if $ph=="" then null else $ph end),
              aspect:(if $as=="" then null else $as end),
              pass:(if $pa=="" then null else $pa end)}')
        append_row "$log" "$srow"
    fi
fi

if [ -z "$transcript" ] || [ ! -f "$transcript" ]; then
    if [ "$tool" = jq ]; then
        row=$(jq -cn --arg ts "$ts" --arg id "$conv_id" --arg at "${agent_type:-unknown}" --argjson lc "$last_chars" \
            '{event:"stop", ts:$ts, agent_id:$id, agent_type:$at, model:null,
              input_tokens:null, output_tokens:null, cache_creation_input_tokens:0,
              cache_read_input_tokens:null, turns:null, cost_usd:null, pricing_note:null,
              last_message_chars:$lc, usage_source:"transcript_missing"}')
        append_row "$log" "$row"
    fi
    allow
fi

# Sum PLANNER_RESPONSE usage from Antigravity transcript.jsonl, deduped by step_index
if [ "$tool" = jq ]; then
    pricing_json=$(cat "$PRICING" 2>/dev/null || echo '{}')
    row=$(jq -c -R 'fromjson? // empty' "$transcript" 2>/dev/null \
        | jq -sc --arg ts "$ts" --arg id "$conv_id" --arg at "${agent_type:-unknown}" \
                 --argjson lc "$last_chars" --argjson pricing "$pricing_json" '
        [ .[] | select(.type == "PLANNER_RESPONSE" and ((.input_tokens // null) != null or (.output_tokens // null) != null)) ]
        | to_entries
        | map({key: ((.value.step_index // ("__line_" + (.key|tostring))) | tostring), value: .value})
        | reduce .[] as $e ({}; .[$e.key] = $e.value)
        | [ .[] ] as $msgs
        | {
            input:  ([$msgs[] | .input_tokens // 0] | add // 0),
            output: ([$msgs[] | .output_tokens // 0] | add // 0),
            cr:     ([$msgs[] | .cache_read_tokens // 0] | add // 0),
            turns:  ($msgs | length),
            model:  ([$msgs[] | .model // empty | select(. != "unknown" and . != "")] | last // "unknown")
          } as $u
        | ($u.model | ascii_downcase) as $m
        | ([ ($pricing.match // [])[] | . as $rule | select($m | test($rule.pattern; "i")) | .tier ] | first // null) as $tier
        | (if $tier != null then $pricing.tiers[$tier] else null end) as $p
        # Antigravity PLANNER_RESPONSE.input_tokens includes cache_read_tokens,
        # whereas _usage.jsonl stores uncached input_tokens (finalize-telemetry.sh sums in + cw + cr).
        | (($u.input - $u.cr) | if . < 0 then 0 else . end) as $uncached
        | {
            event: "stop", ts: $ts, agent_id: $id, agent_type: $at, model: $u.model,
            input_tokens: $uncached, output_tokens: $u.output,
            cache_creation_input_tokens: 0, cache_read_input_tokens: $u.cr,
            turns: $u.turns,
            cost_usd: (if $p == null then null else
                ((($uncached * $p.input
                  + $u.cr * $p.input * $p.cache_read_multiplier
                  + $u.output * $p.output) / 1000000) * 1000000 | round / 1000000) end),
            pricing_note: (if $p == null then "unknown model (quota-metered)" else null end),
            last_message_chars: $lc, usage_source: "measured"
          }' 2>/dev/null)
else
    row=$(python3 - "$transcript" "$PRICING" "$ts" "$conv_id" "${agent_type:-unknown}" "$last_chars" <<'PY' 2>/dev/null
import json, re, sys
path, pricing_path, ts, cid, at, last_chars = sys.argv[1:7]
msgs, idx = {}, 0
with open(path, encoding="utf-8", errors="replace") as fh:
    for line in fh:
        idx += 1
        try: e = json.loads(line)
        except Exception: continue
        if e.get("type") != "PLANNER_RESPONSE": continue
        if e.get("input_tokens") is None and e.get("output_tokens") is None: continue
        key = str(e.get("step_index", f"__line_{idx}"))
        msgs[key] = e
inp = sum(int(m.get("input_tokens") or 0) for m in msgs.values())
out = sum(int(m.get("output_tokens") or 0) for m in msgs.values())
cr = sum(int(m.get("cache_read_tokens") or 0) for m in msgs.values())
model = "unknown"
for m in msgs.values():
    if m.get("model"): model = m["model"]
try: pricing = json.load(open(pricing_path))
except Exception: pricing = {}
tier = None
for rule in pricing.get("match", []):
    if re.search(rule["pattern"], model.lower(), re.I):
        tier = rule["tier"]; break
p = pricing.get("tiers", {}).get(tier) if tier else None
cost = None
if p:
    uncached = max(0, inp - cr)
    cost = round((uncached * p["input"] + cr * p["input"] * p["cache_read_multiplier"] + out * p["output"]) / 1e6, 6)
else:
    uncached = max(0, inp - cr)
# Antigravity PLANNER_RESPONSE.input_tokens includes cache_read_tokens;
# _usage.jsonl stores uncached input_tokens (finalize-telemetry.sh sums in + cw + cr).
print(json.dumps({"event":"stop","ts":ts,"agent_id":cid,"agent_type":at,"model":model,
    "input_tokens":uncached,"output_tokens":out,"cache_creation_input_tokens":0,"cache_read_input_tokens":cr,
    "turns":len(msgs),"cost_usd":cost,"pricing_note":None if p else "unknown model (quota-metered)",
    "last_message_chars":int(last_chars),"usage_source":"measured"}, separators=(",",":")))
PY
)
fi

[ -n "${row:-}" ] && append_row "$log" "$row"
allow
