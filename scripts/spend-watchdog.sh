#!/usr/bin/env bash
# Daily spend watchdog — alerts via Slack when daily AI spend approaches or
# exceeds the configured budget.
#
# Usage: scripts/spend-watchdog.sh [--budget 20] [--warn-pct 80]
#   --budget N     Daily budget in USD (default: 20)
#   --warn-pct N   Alert when spend reaches N% of budget (default: 80)
#
# Designed to run as an openclaw cron task or from crontab:
#   openclaw cron add "0 * * * *" "bash ~/.openclaw/workspace/scripts/spend-watchdog.sh"

set -euo pipefail

BUDGET_USD="${BUDGET_USD:-20}"
WARN_PCT="${WARN_PCT:-80}"

# Parse CLI flags
while [[ $# -gt 0 ]]; do
  case "$1" in
    --budget) BUDGET_USD="$2"; shift 2 ;;
    --warn-pct) WARN_PCT="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 1 ;;
  esac
done

# Require openclaw CLI
if ! command -v openclaw &>/dev/null; then
  echo "openclaw not found in PATH" >&2
  exit 1
fi

# Pull today's cost via gateway RPC.
# JSON shape: { daily: [{date, totalCost, ...}], totals: {totalCost, ...} }
TODAY=$(date -u +%Y-%m-%d)
COST_JSON=$(openclaw gateway usage-cost --days 1 --json 2>/dev/null || echo '{}')

# Sum all daily entries matching today (there should only be one for --days 1)
SPENT=$(printf '%s' "$COST_JSON" | python3 -c "
import sys, json
d = json.load(sys.stdin)
today = '$(date -u +%Y-%m-%d)'
entries = d.get('daily', [])
total = sum(e.get('totalCost', 0) for e in entries if e.get('date', '') == today)
# Fall back to totals if no daily entries matched
if total == 0:
    total = d.get('totals', {}).get('totalCost', 0)
print(f'{total:.4f}')
" 2>/dev/null || echo "0.0000")

WARN_THRESHOLD=$(awk "BEGIN{printf \"%.4f\", $BUDGET_USD * $WARN_PCT / 100}")

printf 'Daily spend watchdog: $%s / $%s (warn at $%s)\n' \
  "$SPENT" "$BUDGET_USD" "$WARN_THRESHOLD"

# Compare as floats via awk
OVER_BUDGET=$(awk "BEGIN{print ($SPENT + 0) >= ($BUDGET_USD + 0) ? 1 : 0}")
OVER_WARN=$(awk "BEGIN{print ($SPENT + 0) >= ($WARN_THRESHOLD + 0) ? 1 : 0}")

if [[ "$OVER_BUDGET" == "1" ]]; then
  MSG="🚨 *Daily AI spend OVER budget*: \$${SPENT} / \$${BUDGET_USD} limit. Consider pausing until tomorrow."
elif [[ "$OVER_WARN" == "1" ]]; then
  MSG="⚠️ *Daily AI spend at ${WARN_PCT}%+ of budget*: \$${SPENT} / \$${BUDGET_USD}. Slowing down recommended."
else
  # Under warn threshold — exit silently (no noise on healthy days)
  exit 0
fi

printf '%s\n' "$MSG"

# Send alert via openclaw if a Slack channel is configured
if openclaw channels status 2>/dev/null | grep -q "slack"; then
  openclaw message send --channel slack "$MSG" 2>/dev/null || true
fi
