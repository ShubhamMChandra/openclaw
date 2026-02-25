#!/usr/bin/env bash
set -euo pipefail

WORKSPACE_ROOT="${WORKSPACE_ROOT:-/home/node/.openclaw/workspace}"
USAGE_FILE="${WORKSPACE_ROOT}/.state/claude-assist-usage.json"
AUTH_BLOCKER_FILE="${WORKSPACE_ROOT}/.state/claude-assist-auth-blocker.json"
LOG_FILE="${WORKSPACE_ROOT}/reports/claude-assist-log.md"
MAX_DAILY_CALLS="${CLAUDE_BUILD_HELPER_MAX_DAILY_CALLS:-20}"
MAX_BUDGET_USD="${CLAUDE_BUILD_HELPER_MAX_BUDGET_USD:-5.00}"
MODEL="${CLAUDE_BUILD_HELPER_MODEL:-sonnet}"
LOCAL_TZ="${CLAUDE_BUILD_HELPER_TZ:-America/Chicago}"

usage() {
  cat <<'EOF'
Usage: claude-build-helper <task-file> <output-file> [task-label]

Runs Claude Code in non-interactive mode for a single build task.
- task-file: workspace-relative or absolute path to task input
- output-file: workspace-relative or absolute path to artifact output
- task-label: optional human-readable label for logs
EOF
}

now_iso() {
  TZ="$LOCAL_TZ" date -u +"%Y-%m-%dT%H:%M:%SZ"
}

resolve_workspace_path() {
  local raw="$1"
  node -e '
const path = require("node:path");
const raw = process.argv[1];
const root = process.argv[2];
const resolved = path.isAbsolute(raw) ? path.resolve(raw) : path.resolve(root, raw);
process.stdout.write(resolved);
' "$raw" "$WORKSPACE_ROOT"
}

assert_workspace_path() {
  local resolved="$1"
  if [[ "$resolved" != "$WORKSPACE_ROOT" && "$resolved" != "$WORKSPACE_ROOT/"* ]]; then
    echo "BLOCKER: path outside workspace denied: $resolved"
    exit 2
  fi
}

read_usage_count() {
  local day="$1"
  node -e '
const fs = require("node:fs");
const usageFile = process.argv[1];
const day = process.argv[2];
let data = { byDate: {} };
try {
  if (fs.existsSync(usageFile)) {
    data = JSON.parse(fs.readFileSync(usageFile, "utf8"));
  }
} catch {}
const count = Number(data?.byDate?.[day]?.count || 0);
process.stdout.write(String(Number.isFinite(count) ? count : 0));
' "$USAGE_FILE" "$day"
}

write_usage_success() {
  local day="$1"
  node -e '
const fs = require("node:fs");
const usageFile = process.argv[1];
const day = process.argv[2];
const now = process.argv[3];
let data = { byDate: {} };
try {
  if (fs.existsSync(usageFile)) {
    data = JSON.parse(fs.readFileSync(usageFile, "utf8"));
  }
} catch {}
if (!data.byDate || typeof data.byDate !== "object") data.byDate = {};
const current = Number(data.byDate?.[day]?.count || 0);
const next = Number.isFinite(current) ? current + 1 : 1;
data.byDate[day] = { count: next, updatedAt: now };
data.updatedAt = now;
fs.mkdirSync(require("node:path").dirname(usageFile), { recursive: true });
fs.writeFileSync(usageFile, JSON.stringify(data, null, 2));
process.stdout.write(String(next));
' "$USAGE_FILE" "$day" "$(now_iso)"
}

should_emit_auth_blocker() {
  local day="$1"
  node -e '
const fs = require("node:fs");
const path = process.argv[1];
const day = process.argv[2];
let data = {};
try {
  if (fs.existsSync(path)) data = JSON.parse(fs.readFileSync(path, "utf8"));
} catch {}
const last = data?.lastDate || "";
process.stdout.write(last === day ? "0" : "1");
' "$AUTH_BLOCKER_FILE" "$day"
}

mark_auth_blocker_emitted() {
  local day="$1"
  local now="$2"
  node -e '
const fs = require("node:fs");
const path = process.argv[1];
const day = process.argv[2];
const now = process.argv[3];
fs.mkdirSync(require("node:path").dirname(path), { recursive: true });
fs.writeFileSync(path, JSON.stringify({ lastDate: day, updatedAt: now }, null, 2));
' "$AUTH_BLOCKER_FILE" "$day" "$now"
}

append_log() {
  local status="$1"
  local label="$2"
  local task_path="$3"
  local output_path="$4"
  local duration="$5"
  local detail="$6"
  mkdir -p "$(dirname "$LOG_FILE")"
  {
    echo "## $(now_iso)"
    echo "- label: ${label}"
    echo "- task: ${task_path}"
    echo "- output: ${output_path}"
    echo "- status: ${status}"
    echo "- duration_sec: ${duration}"
    echo "- detail: ${detail}"
    echo
  } >>"$LOG_FILE"
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi

if [[ "$#" -lt 2 || "$#" -gt 3 ]]; then
  usage
  exit 1
fi

TASK_INPUT="$1"
OUTPUT_INPUT="$2"
TASK_LABEL="${3:-unspecified-task}"

if ! command -v claude >/dev/null 2>&1; then
  append_log "error" "$TASK_LABEL" "$TASK_INPUT" "$OUTPUT_INPUT" "0" "claude CLI unavailable"
  echo "BLOCKER: claude CLI unavailable in runtime"
  exit 3
fi

TODAY="$(TZ="$LOCAL_TZ" date +%F)"

AUTH_STATUS="$(claude auth status 2>/dev/null || true)"
if ! printf '%s' "$AUTH_STATUS" | grep -q '"loggedIn"[[:space:]]*:[[:space:]]*true'; then
  EMIT="$(should_emit_auth_blocker "$TODAY")"
  if [[ "$EMIT" == "1" ]]; then
    mark_auth_blocker_emitted "$TODAY" "$(now_iso)"
    append_log "blocked" "$TASK_LABEL" "$TASK_INPUT" "$OUTPUT_INPUT" "0" "claude auth missing"
    echo "BLOCKER: claude auth unavailable; skipped helper (noted today)"
  else
    echo "BLOCKER: claude auth unavailable; skipped helper"
  fi
  exit 9
fi

TASK_PATH="$(resolve_workspace_path "$TASK_INPUT")"
OUTPUT_PATH="$(resolve_workspace_path "$OUTPUT_INPUT")"
assert_workspace_path "$TASK_PATH"
assert_workspace_path "$OUTPUT_PATH"

if [[ ! -f "$TASK_PATH" ]]; then
  append_log "error" "$TASK_LABEL" "$TASK_PATH" "$OUTPUT_PATH" "0" "task file missing"
  echo "BLOCKER: task file does not exist: $TASK_PATH"
  exit 4
fi

mkdir -p "$(dirname "$OUTPUT_PATH")" "$(dirname "$USAGE_FILE")" "$(dirname "$LOG_FILE")"

CURRENT_COUNT="$(read_usage_count "$TODAY")"
if (( CURRENT_COUNT >= MAX_DAILY_CALLS )); then
  append_log "blocked" "$TASK_LABEL" "$TASK_PATH" "$OUTPUT_PATH" "0" "daily cap reached"
  echo "BLOCKER: claude assist daily cap reached (${CURRENT_COUNT}/${MAX_DAILY_CALLS})"
  exit 5
fi

TASK_CONTENT="$(cat "$TASK_PATH")"
if [[ -z "$TASK_CONTENT" ]]; then
  append_log "blocked" "$TASK_LABEL" "$TASK_PATH" "$OUTPUT_PATH" "0" "empty task file"
  echo "BLOCKER: task file is empty: $TASK_PATH"
  exit 6
fi

PROMPT=$(cat <<EOF
You are helping OpenClaw builder with one bounded build task.

Rules:
- Use only the task content below.
- Return only the artifact body for the output file at ${OUTPUT_PATH}.
- Match the output to the target file type (code/config/script/data) inferred from the output file path and task intent.
- Prefer executable/operational output over narrative notes when the task allows.
- Do not include commentary, rationale, or markdown fences unless explicitly required by the task.
- If the task is impossible as written, return a concise blocker note beginning with "BLOCKER:".

Task label: ${TASK_LABEL}
Task file: ${TASK_PATH}

Task content:
${TASK_CONTENT}
EOF
)

START_EPOCH="$(date +%s)"
if ! OUTPUT="$(claude -p "$PROMPT" \
  --output-format text \
  --permission-mode dontAsk \
  --tools "" \
  --max-budget-usd "$MAX_BUDGET_USD" \
  --model "$MODEL" 2>&1)"; then
  DURATION="$(( $(date +%s) - START_EPOCH ))"
  FIRST_LINE="$(printf "%s\n" "$OUTPUT" | head -n 1 | tr -d '\r')"
  append_log "error" "$TASK_LABEL" "$TASK_PATH" "$OUTPUT_PATH" "$DURATION" "$FIRST_LINE"
  echo "BLOCKER: claude invocation failed: $FIRST_LINE"
  exit 7
fi

if [[ -z "$OUTPUT" ]]; then
  DURATION="$(( $(date +%s) - START_EPOCH ))"
  append_log "error" "$TASK_LABEL" "$TASK_PATH" "$OUTPUT_PATH" "$DURATION" "empty output"
  echo "BLOCKER: claude returned empty output"
  exit 8
fi

printf "%s\n" "$OUTPUT" >"$OUTPUT_PATH"
DURATION="$(( $(date +%s) - START_EPOCH ))"
NEW_COUNT="$(write_usage_success "$TODAY")"
append_log "success" "$TASK_LABEL" "$TASK_PATH" "$OUTPUT_PATH" "$DURATION" "ok"

echo "SUCCESS: claude assist completed"
echo "OUTPUT_PATH: $OUTPUT_PATH"
echo "DURATION_SEC: $DURATION"
echo "DAILY_USAGE: $NEW_COUNT/$MAX_DAILY_CALLS"
