#!/usr/bin/env bash
# Nightly dependency allowlist re-validation reminder.
# - Scans review expiry dates in dependency-allowlist.json
# - Writes alert reports
# - Adds/removes a bounded blocker section in memory/overnight/blockers.md

set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

WORKSPACE_DIR="${OPENCLAW_WORKSPACE_DIR:-$HOME/.openclaw/workspace}"
ALLOWLIST_FILE="${OPENCLAW_ALLOWLIST_FILE:-$WORKSPACE_DIR/security/dependency-allowlist.json}"
REPORT_DIR="${OPENCLAW_REPORT_DIR:-$WORKSPACE_DIR/memory/overnight}"
BLOCKERS_FILE="${OPENCLAW_BLOCKERS_FILE:-$REPORT_DIR/blockers.md}"
ALERT_JSON="${REPORT_DIR}/dependency-review-alert.json"
ALERT_MD="${REPORT_DIR}/dependency-review-alert.md"
STATE_DIR="${HOME}/.openclaw/watchdog"
LOG_FILE="${STATE_DIR}/dependency-review-watchdog.log"

EXPIRY_WINDOW_DAYS="${OPENCLAW_REVIEW_WINDOW_DAYS:-7}"

mkdir -p "$STATE_DIR" "$REPORT_DIR"

NODE_BIN="${NODE_BIN:-}"
if [[ -z "$NODE_BIN" ]]; then
  if command -v node >/dev/null 2>&1; then
    NODE_BIN="$(command -v node)"
  elif [[ -x "/opt/homebrew/bin/node" ]]; then
    NODE_BIN="/opt/homebrew/bin/node"
  elif [[ -x "/usr/local/bin/node" ]]; then
    NODE_BIN="/usr/local/bin/node"
  else
    echo "FAIL: node executable not found for dependency-review-watchdog" >&2
    exit 1
  fi
fi

log() {
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  printf '%s %s\n' "$ts" "$1" | tee -a "$LOG_FILE" >/dev/null
}

if [[ ! -f "$ALLOWLIST_FILE" ]]; then
  log "skip: allowlist not found at $ALLOWLIST_FILE"
  exit 0
fi

analysis_json="$(
  "$NODE_BIN" - "$ALLOWLIST_FILE" "$EXPIRY_WINDOW_DAYS" <<'NODE'
const fs = require("fs");

const file = process.argv[2];
const windowDays = Number(process.argv[3] || "7");
const now = Date.now();
const windowMs = windowDays * 24 * 60 * 60 * 1000;
const generatedAt = new Date().toISOString();

const payload = JSON.parse(fs.readFileSync(file, "utf8"));
const approved = Array.isArray(payload.approved) ? payload.approved : [];

const dueSoon = [];
const expired = [];
const parseErrors = [];

for (const row of approved) {
  const id = row.id || row.name || "unknown";
  const expires = row.reviewExpires;
  if (!expires) continue;

  const ts = Date.parse(`${expires}T00:00:00Z`);
  if (Number.isNaN(ts)) {
    parseErrors.push({ id, reviewExpires: expires });
    continue;
  }

  const daysUntil = Math.ceil((ts - now) / (24 * 60 * 60 * 1000));
  const item = {
    id,
    ecosystem: row.ecosystem || "unknown",
    name: row.name || "unknown",
    reviewExpires: expires,
    daysUntilExpiry: daysUntil
  };

  if (ts < now) {
    expired.push(item);
  } else if (ts - now <= windowMs) {
    dueSoon.push(item);
  }
}

dueSoon.sort((a, b) => a.daysUntilExpiry - b.daysUntilExpiry);
expired.sort((a, b) => a.daysUntilExpiry - b.daysUntilExpiry);

const status = expired.length > 0 ? "expired" : dueSoon.length > 0 ? "due_soon" : "ok";

process.stdout.write(
  JSON.stringify({
    generatedAt,
    windowDays,
    totalApproved: approved.length,
    dueSoon,
    expired,
    parseErrors,
    status
  })
);
NODE
)"

printf '%s\n' "$analysis_json" > "$ALERT_JSON"

"$NODE_BIN" - "$ALERT_JSON" "$ALERT_MD" <<'NODE'
const fs = require("fs");

const jsonFile = process.argv[2];
const mdFile = process.argv[3];
const data = JSON.parse(fs.readFileSync(jsonFile, "utf8"));

const lines = [];
lines.push("# Dependency Review Alert");
lines.push("");
lines.push(`- Generated (UTC): ${data.generatedAt}`);
lines.push(`- Window: ${data.windowDays} days`);
lines.push(`- Total approved entries: ${data.totalApproved}`);
lines.push(`- Status: ${data.status}`);
lines.push("");

if (data.expired.length > 0) {
  lines.push("## Expired Reviews");
  for (const row of data.expired) {
    lines.push(`- ${row.id} (${row.ecosystem}/${row.name}) expired on ${row.reviewExpires} (${row.daysUntilExpiry} days)`);
  }
  lines.push("");
}

if (data.dueSoon.length > 0) {
  lines.push("## Due Within Window");
  for (const row of data.dueSoon) {
    lines.push(`- ${row.id} (${row.ecosystem}/${row.name}) expires on ${row.reviewExpires} (${row.daysUntilExpiry} days left)`);
  }
  lines.push("");
}

if (data.parseErrors.length > 0) {
  lines.push("## Parse Errors");
  for (const row of data.parseErrors) {
    lines.push(`- ${row.id}: invalid reviewExpires '${row.reviewExpires}'`);
  }
  lines.push("");
}

if (data.status === "ok") {
  lines.push("No entries require action.");
  lines.push("");
}

fs.writeFileSync(mdFile, `${lines.join("\n")}\n`);
NODE

tmp_file="$(mktemp)"
if [[ -f "$BLOCKERS_FILE" ]]; then
  awk '
    BEGIN { skip = 0 }
    /^<!-- DEP_REVIEW:START -->$/ { skip = 1; next }
    /^<!-- DEP_REVIEW:END -->$/ { skip = 0; next }
    skip == 0 { print }
  ' "$BLOCKERS_FILE" > "$tmp_file"
else
  : > "$tmp_file"
fi

status="$("$NODE_BIN" -e "const fs=require('fs');const d=JSON.parse(fs.readFileSync(process.argv[1],'utf8'));process.stdout.write(d.status);" "$ALERT_JSON")"
due_count="$("$NODE_BIN" -e "const fs=require('fs');const d=JSON.parse(fs.readFileSync(process.argv[1],'utf8'));process.stdout.write(String(d.dueSoon.length));" "$ALERT_JSON")"
expired_count="$("$NODE_BIN" -e "const fs=require('fs');const d=JSON.parse(fs.readFileSync(process.argv[1],'utf8'));process.stdout.write(String(d.expired.length));" "$ALERT_JSON")"
today="$(date +%F)"

if [[ "$status" != "ok" ]]; then
  {
    echo "<!-- DEP_REVIEW:START -->"
    echo "- [ ] Re-review dependency approvals (due<=${EXPIRY_WINDOW_DAYS}d: ${due_count}, expired: ${expired_count}) | priority: high | added: ${today}"
    echo "  - See: memory/overnight/dependency-review-alert.md"
    echo "<!-- DEP_REVIEW:END -->"
  } >> "$tmp_file"
fi

mv "$tmp_file" "$BLOCKERS_FILE"

log "status=${status} due_soon=${due_count} expired=${expired_count} window_days=${EXPIRY_WINDOW_DAYS}"
echo "dependency_review_watchdog status=${status} due_soon=${due_count} expired=${expired_count} window_days=${EXPIRY_WINDOW_DAYS}"
