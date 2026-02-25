#!/usr/bin/env bash
# Hourly spend watchdog — alerts via Slack when daily AI spend approaches or
# exceeds the configured budget.
#
# Self-registers into the user's crontab on first run:
#   scripts/spend-watchdog.sh --self-register
#
# Manual check:
#   scripts/spend-watchdog.sh [--dry-run]

set -euo pipefail

BUDGET_USD="${BUDGET_USD:-15}"
WARN_PCT="${WARN_PCT:-80}"
ROOT_DIR="${OPENCLAW_ROOT:-$HOME/openclaw}"
COMPOSE_FILE="${OPENCLAW_COMPOSE_FILE:-$ROOT_DIR/docker-compose.yml}"
SERVICE_NAME="${OPENCLAW_SERVICE_NAME:-openclaw-gateway}"

STATE_DIR="${HOME}/.openclaw/watchdog"
STATE_FILE="${STATE_DIR}/spend-watchdog.state"
WATCHDOG_LOG="${STATE_DIR}/spend-watchdog.log"

WORKSPACE="${HOME}/.openclaw/workspace"
PAUSE_FLAG="${WORKSPACE}/ops/BUDGET_PAUSE.flag"

mkdir -p "$STATE_DIR"

# ── Helpers ──────────────────────────────────────────────────────────────────

log() {
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  printf '%s %s\n' "$ts" "$1" | tee -a "$WATCHDOG_LOG" >/dev/null
}

load_state() {
  LAST_ALERT_EPOCH=0
  LAST_ALERT_LEVEL=""
  SPEND_BASELINE_DATE=""
  SPEND_BASELINE_USD="0.0000"
  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$STATE_FILE" || true
  fi
}

save_state() {
  cat > "$STATE_FILE" <<STATE
LAST_ALERT_EPOCH=${LAST_ALERT_EPOCH}
LAST_ALERT_LEVEL=${LAST_ALERT_LEVEL}
SPEND_BASELINE_DATE=${SPEND_BASELINE_DATE}
SPEND_BASELINE_USD=${SPEND_BASELINE_USD}
STATE
}

# ── Self-registration ─────────────────────────────────────────────────────────

self_register() {
  local script_path
  script_path="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  local cron_entry="0 * * * * OPENCLAW_ROOT=\"${ROOT_DIR}\" BUDGET_USD=\"${BUDGET_USD}\" WARN_PCT=\"${WARN_PCT}\" \"${script_path}\" >> \"${WATCHDOG_LOG}\" 2>&1"

  # Check if already registered
  if crontab -l 2>/dev/null | grep -qF "$script_path"; then
    printf 'spend-watchdog already registered in crontab.\n'
    return 0
  fi

  # Append to crontab
  ( crontab -l 2>/dev/null || true; printf '%s\n' "$cron_entry" ) | crontab -
  printf 'spend-watchdog registered: runs hourly, logs to %s\n' "$WATCHDOG_LOG"
}

# ── Main ──────────────────────────────────────────────────────────────────────

DRY_RUN=0
DO_RESET=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --self-register) self_register; exit 0 ;;
    --budget)   BUDGET_USD="$2"; shift 2 ;;
    --warn-pct) WARN_PCT="$2";   shift 2 ;;
    --dry-run)  DRY_RUN=1;       shift   ;;
    --reset)    DO_RESET=1;      shift   ;;
    *) printf 'Unknown arg: %s\n' "$1" >&2; exit 1 ;;
  esac
done

if [[ ! -f "$COMPOSE_FILE" ]]; then
  log "skip: compose file not found at $COMPOSE_FILE"
  exit 0
fi

load_state

TODAY=$(date -u +%Y-%m-%d)

# --reset: fetch current spend, record as baseline, clear pause flag, then exit
if (( DO_RESET == 1 )); then
  COST_JSON="$(
    cd "$ROOT_DIR" &&
      env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" \
        exec -T "$SERVICE_NAME" \
        node dist/index.js gateway usage-cost --days 1 --json 2>/dev/null \
    || echo '{}'
  )"
  SPENT="$(printf '%s' "$COST_JSON" | python3 -c "
import sys, json
d = json.load(sys.stdin)
today = '${TODAY}'
entries = d.get('daily', [])
total = sum(e.get('totalCost', 0) for e in entries if e.get('date', '') == today)
if total == 0:
    total = d.get('totals', {}).get('totalCost', 0)
print(f'{total:.4f}')
" 2>/dev/null || echo "0.0000")"
  SPEND_BASELINE_DATE="$TODAY"
  SPEND_BASELINE_USD="$SPENT"
  LAST_ALERT_EPOCH=0
  LAST_ALERT_LEVEL=""
  save_state
  rm -f "$PAUSE_FLAG"
  log "reset: baseline=\$${SPEND_BASELINE_USD} for ${TODAY}; pause flag cleared; budget window \$${BUDGET_USD} from now"
  printf 'Budget reset. Baseline: $%s. New $%s budget window starts now.\n' "$SPEND_BASELINE_USD" "$BUDGET_USD"
  exit 0
fi

# Check pause flag: if it contains today's date, stay paused; if stale, clear it
if [[ -f "$PAUSE_FLAG" ]]; then
  FLAG_DATE="$(cat "$PAUSE_FLAG" 2>/dev/null || true)"
  if [[ "$FLAG_DATE" == "$TODAY" ]]; then
    log "still paused (budget exceeded on ${TODAY}) — standing by until tomorrow"
    exit 0
  else
    log "pause flag is stale (${FLAG_DATE} != ${TODAY}) — clearing"
    rm -f "$PAUSE_FLAG"
  fi
fi

# Fetch daily spend via gateway RPC inside the container.
# JSON shape: { daily: [{date, totalCost, ...}], totals: {totalCost, ...} }
COST_JSON="$(
  cd "$ROOT_DIR" &&
    env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" \
      exec -T "$SERVICE_NAME" \
      node dist/index.js gateway usage-cost --days 1 --json 2>/dev/null \
  || echo '{}'
)"

SPENT="$(printf '%s' "$COST_JSON" | python3 -c "
import sys, json
d = json.load(sys.stdin)
today = '${TODAY}'
entries = d.get('daily', [])
total = sum(e.get('totalCost', 0) for e in entries if e.get('date', '') == today)
if total == 0:
    total = d.get('totals', {}).get('totalCost', 0)
print(f'{total:.4f}')
" 2>/dev/null || echo "0.0000")"

# Subtract today's baseline (from --reset) so spend is relative to reset point
if [[ "$SPEND_BASELINE_DATE" == "$TODAY" ]]; then
  SPENT="$(python3 -c "print(f'{max(0.0, float(\"${SPENT}\") - float(\"${SPEND_BASELINE_USD}\")):.4f}')")"
fi

WARN_THRESHOLD="$(python3 -c "print(f'{float(\"${BUDGET_USD}\") * float(\"${WARN_PCT}\") / 100:.4f}')")"
OVER_BUDGET="$(python3 -c "print(1 if float(\"${SPENT}\") >= float(\"${BUDGET_USD}\") else 0)")"
OVER_WARN="$(python3 -c "print(1 if float(\"${SPENT}\") >= float(\"${WARN_THRESHOLD}\") else 0)")"

log "check: spent=\$${SPENT} budget=\$${BUDGET_USD} warn_at=\$${WARN_THRESHOLD} over_warn=${OVER_WARN} over_budget=${OVER_BUDGET}"

if [[ "$OVER_BUDGET" != "1" && "$OVER_WARN" != "1" ]]; then
  save_state
  exit 0
fi

# Determine alert level and message
if [[ "$OVER_BUDGET" == "1" ]]; then
  LEVEL="over"
  MSG="🚨 *Daily AI spend OVER budget*: \$${SPENT} / \$${BUDGET_USD} limit. Pause tasks until tomorrow."
  # Write pause flag so operator cycle skips autonomous work for the rest of the day
  mkdir -p "$(dirname "$PAUSE_FLAG")"
  printf '%s' "$TODAY" > "$PAUSE_FLAG"
  log "budget exceeded — wrote pause flag: $PAUSE_FLAG"
else
  LEVEL="warn"
  MSG="⚠️ *Daily AI spend at ${WARN_PCT}%+ of budget*: \$${SPENT} / \$${BUDGET_USD}. Slow down."
fi

# Throttle: don't re-alert at the same level within 2 hours
NOW_EPOCH="$(date +%s)"
MIN_ALERT_GAP=7200
if [[ "$LEVEL" == "$LAST_ALERT_LEVEL" ]] && (( NOW_EPOCH - LAST_ALERT_EPOCH < MIN_ALERT_GAP )); then
  log "throttled: already alerted level=${LEVEL} ${LAST_ALERT_EPOCH}"
  save_state
  exit 0
fi

log "alert: ${MSG}"

if (( DRY_RUN == 1 )); then
  printf 'DRY RUN — would send: %s\n' "$MSG"
  exit 0
fi

# Send Slack alert via openclaw inside the container
cd "$ROOT_DIR"
env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" \
  exec -T "$SERVICE_NAME" \
  node dist/index.js message send --channel slack "$MSG" 2>/dev/null || \
  log "warn: Slack alert failed (message send error)"

LAST_ALERT_EPOCH="$NOW_EPOCH"
LAST_ALERT_LEVEL="$LEVEL"
save_state
