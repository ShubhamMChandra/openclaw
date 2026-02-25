#!/usr/bin/env bash
set -euo pipefail

OPENCLAW_HOME="${OPENCLAW_HOME:-$HOME/.openclaw}"
TARGET_MIN="${TARGET_MIN:-8}"
TARGET_MAX="${TARGET_MAX:-15}"
LOCAL_TZ="${LOCAL_TZ:-America/Chicago}"
OUT_JSON=""
OUT_MD=""
PRINT_JSON=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target-min) TARGET_MIN="$2"; shift 2 ;;
    --target-max) TARGET_MAX="$2"; shift 2 ;;
    --tz) LOCAL_TZ="$2"; shift 2 ;;
    --out-json) OUT_JSON="$2"; shift 2 ;;
    --out-md) OUT_MD="$2"; shift 2 ;;
    --no-print) PRINT_JSON=0; shift ;;
    *)
      echo "Unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

REPORT_JSON="$({
python3 - "$OPENCLAW_HOME" "$TARGET_MIN" "$TARGET_MAX" "$LOCAL_TZ" <<'PY'
import json
import sys
import glob
import os
import time
from datetime import datetime, timezone, timedelta
from zoneinfo import ZoneInfo

openclaw_home = sys.argv[1]
target_min = float(sys.argv[2])
target_max = float(sys.argv[3])
local_tz = ZoneInfo(sys.argv[4])

now_ms = time.time() * 1000
start_30 = now_ms - 30 * 60 * 1000
start_60 = now_ms - 60 * 60 * 1000
start_12h = now_ms - 12 * 60 * 60 * 1000

now_local = datetime.now(local_tz)
day_start_local = now_local.replace(hour=0, minute=0, second=0, microsecond=0)
next_day_local = day_start_local + timedelta(days=1)

day_start_utc_ms = day_start_local.astimezone(timezone.utc).timestamp() * 1000
hours_left = max(0.0, (next_day_local - now_local).total_seconds() / 3600.0)

files = glob.glob(os.path.join(openclaw_home, 'agents', '**', '*.jsonl'), recursive=True)

rows = []
for fp in files:
    try:
        with open(fp, 'r', encoding='utf-8', errors='ignore') as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                except Exception:
                    continue
                if obj.get('type') != 'message':
                    continue
                msg = obj.get('message') or {}
                ts = msg.get('timestamp')
                if not isinstance(ts, (int, float)):
                    continue
                usage = msg.get('usage') or {}
                cost = ((usage.get('cost') or {}).get('total'))
                toks = usage.get('totalTokens')
                try:
                    cost = float(cost)
                except Exception:
                    cost = 0.0
                try:
                    toks = float(toks)
                except Exception:
                    toks = 0.0
                if cost <= 0:
                    continue
                provider = str(msg.get('provider') or obj.get('provider') or 'unknown')
                model = str(msg.get('model') or obj.get('modelId') or 'unknown')
                role = str(msg.get('role') or '')
                rows.append({
                    'ts': ts,
                    'cost': cost,
                    'tokens': toks,
                    'provider': provider,
                    'model': model,
                    'role': role,
                    'file': fp,
                })
    except Exception:
        continue

cost_30 = sum(r['cost'] for r in rows if r['ts'] >= start_30)
cost_60 = sum(r['cost'] for r in rows if r['ts'] >= start_60)
cost_today = sum(r['cost'] for r in rows if r['ts'] >= day_start_utc_ms)
cost_12h = sum(r['cost'] for r in rows if r['ts'] >= start_12h)
paid_12h = sum(1 for r in rows if r['ts'] >= start_12h)

burn_30_h = cost_30 / 0.5 if cost_30 > 0 else 0.0
burn_60_h = cost_60
# Weighted toward recent burn, but damped to avoid overreacting to one spike.
effective_burn_h = max(burn_60_h, burn_30_h * 0.75)
projected_night = cost_today + (effective_burn_h * hours_left)

hourly = {}
for r in rows:
    if r['ts'] < start_12h:
        continue
    h = datetime.fromtimestamp(r['ts'] / 1000, tz=timezone.utc).strftime('%Y-%m-%d %H:00 UTC')
    hourly[h] = hourly.get(h, 0.0) + r['cost']

by_provider_today = {}
by_model_today = {}
by_session_60 = {}
for r in rows:
    if r['ts'] >= day_start_utc_ms:
        by_provider_today[r['provider']] = by_provider_today.get(r['provider'], 0.0) + r['cost']
        key = f"{r['provider']}/{r['model']}"
        by_model_today[key] = by_model_today.get(key, 0.0) + r['cost']
    if r['ts'] >= start_60:
        s = by_session_60.get(r['file'], {'usd': 0.0, 'turns': 0, 'tokens': 0.0})
        s['usd'] += r['cost']
        s['turns'] += 1
        s['tokens'] += r['tokens']
        by_session_60[r['file']] = s

sorted_sessions_60 = sorted(
    [{'sessionFile': k, **v, 'avgTokens': (v['tokens'] / v['turns']) if v['turns'] else 0.0} for k, v in by_session_60.items()],
    key=lambda x: x['usd'],
    reverse=True,
)[:10]

# status bands for optimization mode
if projected_night > target_max * 1.15 or burn_30_h > target_max / 2:
    status = 'critical'
elif projected_night > target_max or burn_30_h > target_max / 3:
    status = 'pressure'
elif projected_night < target_min * 0.6:
    status = 'low'
else:
    status = 'ok'

out = {
    'generatedAt': datetime.now(timezone.utc).isoformat(),
    'timezone': str(local_tz),
    'targetBandUsd': {'min': target_min, 'max': target_max},
    'window': {
        'cost30mUsd': round(cost_30, 6),
        'cost60mUsd': round(cost_60, 6),
        'cost12hUsd': round(cost_12h, 6),
        'burnRate30mUsdPerHour': round(burn_30_h, 6),
        'burnRate60mUsdPerHour': round(burn_60_h, 6),
        'effectiveBurnUsdPerHour': round(effective_burn_h, 6),
    },
    'today': {
        'costUsd': round(cost_today, 6),
        'hoursRemainingLocalDay': round(hours_left, 3),
        'projectedNightUsd': round(projected_night, 6),
        'paidTurnsLast12h': paid_12h,
        'avgTokensPerPaidTurnLast12h': round((sum(r['tokens'] for r in rows if r['ts'] >= start_12h) / paid_12h), 2) if paid_12h else 0.0,
    },
    'status': status,
    'hourlySpendLast12hUtc': [{'hour': h, 'usd': round(hourly[h], 6)} for h in sorted(hourly)],
    'byProviderToday': [{'provider': k, 'usd': round(v, 6)} for k, v in sorted(by_provider_today.items(), key=lambda kv: kv[1], reverse=True)],
    'byModelToday': [{'model': k, 'usd': round(v, 6)} for k, v in sorted(by_model_today.items(), key=lambda kv: kv[1], reverse=True)[:12]],
    'topSessionsLast60m': sorted_sessions_60,
}

print(json.dumps(out, indent=2))
PY
})"

if [[ -n "$OUT_JSON" ]]; then
  mkdir -p "$(dirname "$OUT_JSON")"
  printf '%s\n' "$REPORT_JSON" > "$OUT_JSON"
fi

if [[ -n "$OUT_MD" ]]; then
  mkdir -p "$(dirname "$OUT_MD")"
  python3 - "$OUT_MD" <<'PY' <<<"$REPORT_JSON"
import json,sys
out_path=sys.argv[1]
obj=json.load(sys.stdin)
lines=[]
lines.append('# Spend Optimizer Report')
lines.append('')
lines.append(f"- Generated: {obj['generatedAt']}")
lines.append(f"- Timezone: {obj['timezone']}")
lines.append(f"- Target band: ${obj['targetBandUsd']['min']} - ${obj['targetBandUsd']['max']}")
lines.append(f"- Status: {obj['status']}")
lines.append('')
lines.append('## Current burn')
lines.append(f"- 30m spend: ${obj['window']['cost30mUsd']}")
lines.append(f"- 60m spend: ${obj['window']['cost60mUsd']}")
lines.append(f"- 30m burn/hr: ${obj['window']['burnRate30mUsdPerHour']}")
lines.append(f"- 60m burn/hr: ${obj['window']['burnRate60mUsdPerHour']}")
lines.append(f"- Effective burn/hr: ${obj['window']['effectiveBurnUsdPerHour']}")
lines.append('')
lines.append('## Today projection')
lines.append(f"- Spent today: ${obj['today']['costUsd']}")
lines.append(f"- Hours remaining: {obj['today']['hoursRemainingLocalDay']}")
lines.append(f"- Projected tonight: ${obj['today']['projectedNightUsd']}")
lines.append('')
lines.append('## Top sessions (last 60m)')
if obj['topSessionsLast60m']:
  for s in obj['topSessionsLast60m']:
    lines.append(f"- ${s['usd']:.4f} | {s['turns']} turns | avg tokens {s['avgTokens']:.1f} | {s['sessionFile']}")
else:
  lines.append('- none')
with open(out_path,'w',encoding='utf-8') as f:
  f.write('\n'.join(lines)+'\n')
PY
fi

if [[ "$PRINT_JSON" -eq 1 ]]; then
  printf '%s\n' "$REPORT_JSON"
fi
