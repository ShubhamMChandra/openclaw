#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="${OPENCLAW_ROOT:-$HOME/openclaw}"
COMPOSE_FILE="${OPENCLAW_COMPOSE_FILE:-$ROOT_DIR/docker-compose.yml}"
SERVICE_NAME="${OPENCLAW_SERVICE_NAME:-openclaw-gateway}"
OPENCLAW_HOME="${OPENCLAW_HOME:-$HOME/.openclaw}"
SESSIONS_JSON="$OPENCLAW_HOME/agents/main/sessions/sessions.json"
SESSIONS_DIR="$OPENCLAW_HOME/agents/main/sessions"
DM_KEY="agent:main:slack:direct:u0agv90jnrf"

STATE_DIR="$OPENCLAW_HOME/watchdog"
STATE_FILE="$STATE_DIR/dm-session-watchdog.state"
WATCHDOG_LOG="$STATE_DIR/dm-session-watchdog.log"
BACKUP_ROOT="$OPENCLAW_HOME/backups"
BUILDER_CADENCE_GUARD="${OPENCLAW_BUILDER_CADENCE_GUARD:-$ROOT_DIR/scripts/builder-cadence-watchdog.sh}"

TOKEN_RATIO_THRESHOLD="0.82"
ERROR_WINDOW_MINUTES="10"
ERROR_THRESHOLD="2"
MIN_ROTATE_GAP_SECONDS="900"

mkdir -p "$STATE_DIR" "$BACKUP_ROOT"

log() {
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  printf '%s %s\n' "$ts" "$1" | tee -a "$WATCHDOG_LOG" >/dev/null
}

run_builder_cadence_guard() {
  if [[ -x "$BUILDER_CADENCE_GUARD" ]]; then
    "$BUILDER_CADENCE_GUARD" >/dev/null 2>&1 || true
  fi
}

load_state() {
  STREAK=0
  LAST_ROTATE_EPOCH=0
  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$STATE_FILE" || true
  fi
}

save_state() {
  cat > "$STATE_FILE" <<STATE
STREAK=${STREAK}
LAST_ROTATE_EPOCH=${LAST_ROTATE_EPOCH}
STATE
}

DRY_RUN=0
FORCE_TRIGGER=0
for arg in "$@"; do
  if [[ "$arg" == "--dry-run" ]]; then
    DRY_RUN=1
  elif [[ "$arg" == "--force" ]]; then
    FORCE_TRIGGER=1
  fi
done

if [[ ! -f "$SESSIONS_JSON" ]]; then
  log "skip: sessions.json missing at $SESSIONS_JSON"
  exit 0
fi

if [[ ! -f "$COMPOSE_FILE" ]]; then
  log "skip: compose file missing at $COMPOSE_FILE"
  exit 0
fi

load_state

DM_METRICS="$(jq -r --arg k "$DM_KEY" '
  [
    .[$k].sessionId // "",
    ((.[$k].totalTokens // 0) | tostring),
    ((.[$k].contextTokens // 0) | tostring),
    (.[$k].authProfileOverride // ""),
    (.[$k].model // ""),
    (.[$k].modelProvider // "")
  ] | @tsv' "$SESSIONS_JSON")"
IFS=$'\t' read -r DM_SESSION_ID TOTAL_TOKENS CONTEXT_TOKENS AUTH_OVERRIDE _DM_MODEL _DM_PROVIDER <<EOF
$DM_METRICS
EOF

TOTAL_TOKENS="${TOTAL_TOKENS:-0}"
CONTEXT_TOKENS="${CONTEXT_TOKENS:-0}"
AUTH_OVERRIDE="${AUTH_OVERRIDE:-}"

RATIO=0
if [[ "$CONTEXT_TOKENS" =~ ^[0-9]+$ ]] && [[ "$TOTAL_TOKENS" =~ ^[0-9]+$ ]] && (( CONTEXT_TOKENS > 0 )); then
  RATIO=$(awk -v t="$TOTAL_TOKENS" -v c="$CONTEXT_TOKENS" 'BEGIN { printf "%.4f", (t/c) }')
fi

ABOVE_THRESHOLD=$(awk -v r="$RATIO" -v th="$TOKEN_RATIO_THRESHOLD" 'BEGIN { print (r >= th) ? 1 : 0 }')
if (( ABOVE_THRESHOLD == 1 )); then
  STREAK=$((STREAK + 1))
else
  STREAK=0
fi

RECENT_LOGS="$({
  cd "$ROOT_DIR"
  env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" logs --since "${ERROR_WINDOW_MINUTES}m" --no-color "$SERVICE_NAME" 2>/dev/null || true
})"

ERROR_COUNT=$(
  printf '%s\n' "$RECENT_LOGS" | grep -Eic \
    'No tool call found|session file locked|failed before reply|Context overflow|prompt too large|Prompt tokens limit exceeded|requires more credits' \
    || true
)

COOLDOWN_PIN=0
if [[ -n "$AUTH_OVERRIDE" ]]; then
  MODELS_OUT="$({
    cd "$ROOT_DIR"
    env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" exec -T "$SERVICE_NAME" node dist/index.js models 2>/dev/null || true
  })"
  if printf '%s\n' "$MODELS_OUT" | grep -Fqi "$AUTH_OVERRIDE" && printf '%s\n' "$MODELS_OUT" | grep -F "$AUTH_OVERRIDE" | grep -qi '\[cooldown'; then
    COOLDOWN_PIN=1
  fi
fi

TRIGGER=0
REASONS=()
if (( STREAK >= 2 )); then
  TRIGGER=1
  REASONS+=("token_ratio_streak=${STREAK}")
fi
if (( ERROR_COUNT >= ERROR_THRESHOLD )); then
  TRIGGER=1
  REASONS+=("error_burst=${ERROR_COUNT}/${ERROR_WINDOW_MINUTES}m")
fi
if (( COOLDOWN_PIN == 1 )); then
  TRIGGER=1
  REASONS+=("cooldown_pin=${AUTH_OVERRIDE}")
fi
if (( FORCE_TRIGGER == 1 )); then
  TRIGGER=1
  REASONS+=("forced")
fi

if (( TRIGGER == 0 )); then
  log "ok: ratio=${RATIO} streak=${STREAK} errors=${ERROR_COUNT} cooldown_pin=${COOLDOWN_PIN}"
  save_state
  run_builder_cadence_guard
  exit 0
fi

NOW_EPOCH="$(date +%s)"
if (( NOW_EPOCH - LAST_ROTATE_EPOCH < MIN_ROTATE_GAP_SECONDS )); then
  log "throttled: trigger=${REASONS[*]} last_rotate=${LAST_ROTATE_EPOCH}"
  save_state
  run_builder_cadence_guard
  exit 0
fi

TS="$(date +%Y%m%d-%H%M%S)"
BKP_DIR="$BACKUP_ROOT/dm-watchdog-$TS"
mkdir -p "$BKP_DIR"
cp "$SESSIONS_JSON" "$BKP_DIR/sessions.json.pre"

if [[ -n "$DM_SESSION_ID" ]] && [[ -f "$SESSIONS_DIR/${DM_SESSION_ID}.jsonl" ]]; then
  cp "$SESSIONS_DIR/${DM_SESSION_ID}.jsonl" "$BKP_DIR/dm-session-${DM_SESSION_ID}.jsonl.pre"
fi

if (( DRY_RUN == 1 )); then
  log "dry-run: would_rotate reasons=${REASONS[*]} backup=$BKP_DIR"
  save_state
  run_builder_cadence_guard
  exit 0
fi

python3 - <<'PY'
import json, time, uuid
from pathlib import Path
sessions_path = Path('/Users/shubhamc/.openclaw/agents/main/sessions/sessions.json')
key = 'agent:main:slack:direct:u0agv90jnrf'

store = json.loads(sessions_path.read_text())
entry = store.get(key)
if not isinstance(entry, dict):
    raise SystemExit(f'missing session key {key}')
new_id = str(uuid.uuid4())
entry['sessionId'] = new_id
entry['sessionFile'] = f'/home/node/.openclaw/agents/main/sessions/{new_id}.jsonl'
entry['updatedAt'] = int(time.time() * 1000)
for fld in [
    'authProfileOverride', 'authProfileOverrideSource', 'authProfileOverrideCompactionCount',
    'providerOverride', 'modelOverride', 'modelProvider', 'model',
    'fallbackNoticeSelectedModel', 'fallbackNoticeActiveModel', 'fallbackNoticeReason',
    'systemPromptReport', 'inputTokens', 'outputTokens', 'totalTokens', 'totalTokensFresh',
    'cacheRead', 'cacheWrite', 'compactionCount', 'memoryFlushCompactionCount', 'memoryFlushAt'
]:
    entry.pop(fld, None)
store[key] = entry
sessions_path.write_text(json.dumps(store, indent=2) + '\n')
print(new_id)
PY

cd "$ROOT_DIR"
env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" restart "$SERVICE_NAME" >/dev/null

LAST_ROTATE_EPOCH="$NOW_EPOCH"
STREAK=0
save_state
log "rotated: reasons=${REASONS[*]} backup=$BKP_DIR"
run_builder_cadence_guard
