#!/usr/bin/env bash
# Auto-restart OpenClaw gateway after sustained model failure bursts.
# This script uses local Docker logs only and does not require a model API call.

set -euo pipefail

ROOT_DIR="${OPENCLAW_ROOT:-$HOME/openclaw}"
COMPOSE_FILE="${OPENCLAW_COMPOSE_FILE:-$ROOT_DIR/docker-compose.yml}"
SERVICE_NAME="${OPENCLAW_SERVICE_NAME:-openclaw-gateway}"

WINDOW_MINUTES="${OPENCLAW_WATCH_WINDOW_MINUTES:-12}"
FAIL_THRESHOLD="${OPENCLAW_WATCH_FAIL_THRESHOLD:-6}"
MIN_RESTART_GAP_SECONDS="${OPENCLAW_WATCH_MIN_RESTART_GAP_SECONDS:-1200}" # 20m

STATE_DIR="${HOME}/.openclaw/watchdog"
STATE_FILE="${STATE_DIR}/state.env"
WATCHDOG_LOG="${STATE_DIR}/watchdog.log"

mkdir -p "$STATE_DIR"

log() {
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  printf '%s %s\n' "$ts" "$1" | tee -a "$WATCHDOG_LOG" >/dev/null
}

load_state() {
  LAST_RESTART_EPOCH=0
  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$STATE_FILE" || true
  fi
}

save_state() {
  cat > "$STATE_FILE" <<EOF
LAST_RESTART_EPOCH=${LAST_RESTART_EPOCH}
EOF
}

count_matches() {
  local pattern="$1"
  local input="$2"
  if [[ -z "$input" ]]; then
    echo 0
    return
  fi
  printf '%s\n' "$input" | grep -Eic "$pattern" || true
}

if [[ ! -f "$COMPOSE_FILE" ]]; then
  log "skip: compose file not found: $COMPOSE_FILE"
  exit 0
fi

load_state
NOW_EPOCH="$(date +%s)"
SECONDS_SINCE_LAST_RESTART=$((NOW_EPOCH - LAST_RESTART_EPOCH))

RECENT_LOGS="$(
  cd "$ROOT_DIR" &&
    env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" \
      logs --since "${WINDOW_MINUTES}m" --no-color "$SERVICE_NAME" 2>/dev/null || true
)"

FAIL_COUNT="$(count_matches 'All models failed|No available auth profile|API rate limit reached|temporarily overloaded|failed before reply|session file locked' "$RECENT_LOGS")"
SUCCESS_COUNT="$(count_matches 'delivered reply to user|isError=false' "$RECENT_LOGS")"

if (( FAIL_COUNT < FAIL_THRESHOLD )); then
  log "ok: fail_count=${FAIL_COUNT} success_count=${SUCCESS_COUNT} (threshold=${FAIL_THRESHOLD}, window=${WINDOW_MINUTES}m)"
  exit 0
fi

if (( SECONDS_SINCE_LAST_RESTART < MIN_RESTART_GAP_SECONDS )); then
  log "throttled: fail_count=${FAIL_COUNT} but last restart ${SECONDS_SINCE_LAST_RESTART}s ago (< ${MIN_RESTART_GAP_SECONDS}s)"
  exit 0
fi

# Avoid restart churn when the bot is still delivering some successful replies.
# Force restart if failures are very high, even with occasional successes.
if (( SUCCESS_COUNT > 0 && FAIL_COUNT < FAIL_THRESHOLD * 2 )); then
  log "defer: fail_count=${FAIL_COUNT} success_count=${SUCCESS_COUNT}; still seeing successful replies"
  exit 0
fi

log "restart: fail_count=${FAIL_COUNT} success_count=${SUCCESS_COUNT}; restarting ${SERVICE_NAME}"
cd "$ROOT_DIR"
env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" restart "$SERVICE_NAME" >/dev/null
LAST_RESTART_EPOCH="$NOW_EPOCH"
save_state
log "restart complete"
