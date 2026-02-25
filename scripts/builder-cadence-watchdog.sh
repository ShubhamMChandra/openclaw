#!/usr/bin/env bash
# Adjust builder cron cadence based on consecutive model failures.
# - default: 20m
# - degrade: 60m after >=3 consecutive errors
# - restore: 20m after first success
set -euo pipefail

ROOT_DIR="${OPENCLAW_ROOT:-$HOME/openclaw}"
COMPOSE_FILE="${OPENCLAW_COMPOSE_FILE:-$ROOT_DIR/docker-compose.yml}"
SERVICE_NAME="${OPENCLAW_SERVICE_NAME:-openclaw-gateway}"
OPENCLAW_HOME="${OPENCLAW_HOME:-$HOME/.openclaw}"
JOBS_JSON="$OPENCLAW_HOME/cron/jobs.json"
JOB_ID="${OPENCLAW_BUILDER_JOB_ID:-e3d8790b-4b0f-4f53-9a94-8bb32828afa9}"
FAST_MS="${OPENCLAW_BUILDER_FAST_MS:-1200000}"
SLOW_MS="${OPENCLAW_BUILDER_SLOW_MS:-3600000}"

STATE_DIR="$OPENCLAW_HOME/watchdog"
LOG_FILE="$STATE_DIR/builder-cadence-watchdog.log"
mkdir -p "$STATE_DIR"

log() {
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  printf '%s %s\n' "$ts" "$1" | tee -a "$LOG_FILE" >/dev/null
}

if [[ ! -f "$JOBS_JSON" ]]; then
  log "skip: jobs.json missing at $JOBS_JSON"
  exit 0
fi

if [[ ! -f "$COMPOSE_FILE" ]]; then
  log "skip: compose file missing at $COMPOSE_FILE"
  exit 0
fi

read_state() {
  jq -r --arg id "$JOB_ID" '
    .jobs[] | select(.id==$id) |
    [
      (.schedule.everyMs // 0),
      (.state.consecutiveErrors // 0),
      (.state.lastRunStatus // ""),
      (.enabled // false)
    ] | @tsv
  ' "$JOBS_JSON"
}

state_line="$(read_state || true)"
if [[ -z "$state_line" ]]; then
  log "skip: job not found id=$JOB_ID"
  exit 0
fi

IFS=$'\t' read -r current_every consecutive_errors last_status enabled <<< "$state_line"

if [[ "$enabled" != "true" ]]; then
  log "skip: job disabled id=$JOB_ID"
  exit 0
fi

new_every="$current_every"
reason=""

if [[ "$consecutive_errors" =~ ^[0-9]+$ ]] && (( consecutive_errors >= 3 )) && (( current_every != SLOW_MS )); then
  new_every="$SLOW_MS"
  reason="degrade_after_${consecutive_errors}_errors"
elif (( current_every == SLOW_MS )) && [[ "$last_status" == "ok" ]] && [[ "$consecutive_errors" =~ ^[0-9]+$ ]] && (( consecutive_errors == 0 )); then
  new_every="$FAST_MS"
  reason="restore_after_success"
fi

if (( new_every == current_every )); then
  log "ok: everyMs=$current_every consecutiveErrors=$consecutive_errors lastRunStatus=${last_status:-none}"
  exit 0
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
now_ms="$(python3 - <<'PY'
import time
print(int(time.time()*1000))
PY
)"

jq --arg id "$JOB_ID" --argjson every "$new_every" --argjson now "$now_ms" '
  .jobs |= map(if .id==$id then .schedule.everyMs=$every | .schedule.anchorMs=$now | .updatedAtMs=$now else . end)
' "$JOBS_JSON" > "$tmp"
mv "$tmp" "$JOBS_JSON"

cd "$ROOT_DIR"
env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" restart "$SERVICE_NAME" >/dev/null

log "updated: id=$JOB_ID everyMs=$current_every->$new_every reason=$reason consecutiveErrors=$consecutive_errors lastRunStatus=${last_status:-none}"
