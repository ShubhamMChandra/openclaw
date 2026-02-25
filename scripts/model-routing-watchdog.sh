#!/usr/bin/env bash
# Model routing watchdog — detects and restores correct model routing in openclaw.json
# if an agent has overwritten it.
#
# Self-registers to run every 5 minutes:
#   scripts/model-routing-watchdog.sh --self-register
#
# Operational runbook:
# - Keep ~/.openclaw/openclaw.json locked most of the time: chmod 444 ~/.openclaw/openclaw.json
# - Edit window: chmod 644 ~/.openclaw/openclaw.json; make changes; chmod 444 ~/.openclaw/openclaw.json

set -euo pipefail

CONFIG="${HOME}/.openclaw/openclaw.json"
LOG="${HOME}/.openclaw/watchdog/model-routing-watchdog.log"
mkdir -p "$(dirname "$LOG")"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" | tee -a "$LOG" >/dev/null; }

self_register() {
  local script_path
  script_path="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  local cron_entry="*/5 * * * * \"${script_path}\" >> \"${LOG}\" 2>&1"
  if crontab -l 2>/dev/null | grep -qF "$script_path"; then
    printf 'model-routing-watchdog already registered.\n'
    return 0
  fi
  ( crontab -l 2>/dev/null || true; printf '%s\n' "$cron_entry" ) | crontab -
  printf 'model-routing-watchdog registered: runs every 5 min, logs to %s\n' "$LOG"
}

if [[ "${1:-}" == "--self-register" ]]; then self_register; exit 0; fi

# Check if file is writable — if chmod 444, skip silently (expected state)
if [[ ! -w "$CONFIG" ]]; then
  log "ok: config is read-only (chmod 444) — skipping checks"
  exit 0
fi

RESULT="$(python3 - "${CONFIG}" << 'PYEOF'
import json, sys

config_path = sys.argv[1]
with open(config_path) as f:
    c = json.load(f)

# Current routing as of 2026-02-25:
# Standard agents: Claude Sonnet → OpenRouter Kimi K2.5 → Groq Llama 3.3 → Ollama ministral-3:14b
# Architect: Claude Opus → Claude Sonnet → OpenRouter Kimi K2.5 → Ollama ministral-3:14b
# MC gateway: OpenRouter Kimi K2.5 → Groq Llama 3.3 → Ollama ministral-3:14b

STANDARD_FALLBACKS = [
    'openrouter/moonshotai/kimi-k2.5',
    'groq/llama-3.3-70b-versatile',
    'ollama/ministral-3:14b'
]

routing = {
    'main':       {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'executor':   {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'ops':        {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'planner':    {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'researcher': {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'writer':     {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'builder':    {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'wam':        {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'mckinsey':   {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'career':     {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'mirror':     {'primary': 'anthropic/claude-sonnet-4-6',   'fallbacks': STANDARD_FALLBACKS},
    'architect':  {'primary': 'anthropic/claude-opus-4-6',     'fallbacks': [
        'anthropic/claude-sonnet-4-6',
        'openrouter/moonshotai/kimi-k2.5',
        'ollama/ministral-3:14b'
    ]},
}

tampered = []
fixed = False

for agent in c['agents']['list']:
    aid = agent.get('id')
    if aid not in routing:
        # MC gateway has a UUID suffix — match by prefix
        if aid and aid.startswith('mc-gateway-'):
            expected_primary = 'openrouter/moonshotai/kimi-k2.5'
            expected_fallbacks = ['groq/llama-3.3-70b-versatile', 'ollama/ministral-3:14b']
            current_primary = agent.get('model', {}).get('primary', '')
            if current_primary != expected_primary:
                tampered.append(f"{aid}: was {current_primary}, restoring {expected_primary}")
                agent['model'] = {'primary': expected_primary, 'fallbacks': expected_fallbacks}
                fixed = True
        continue
    expected = routing[aid]
    current_primary = agent.get('model', {}).get('primary', '')
    current_fallbacks = agent.get('model', {}).get('fallbacks', [])
    if current_primary != expected['primary'] or current_fallbacks != expected['fallbacks']:
        tampered.append(f"{aid}: was {current_primary}, restoring {expected['primary']}")
        agent['model'] = expected
        fixed = True

# Check defaults model + subagent model routing defaults
d = c['agents']['defaults']
defaults_model = d.get('model', {})
if defaults_model.get('primary') != 'anthropic/claude-sonnet-4-6' or defaults_model.get('fallbacks') != STANDARD_FALLBACKS:
    tampered.append(f"defaults.model: was {defaults_model.get('primary','?')}, restoring sonnet")
    d['model'] = {'primary': 'anthropic/claude-sonnet-4-6', 'fallbacks': STANDARD_FALLBACKS}
    fixed = True
subagents_defaults = d.setdefault('subagents', {})
if subagents_defaults.get('model') != 'anthropic/claude-sonnet-4-6':
    tampered.append(f"defaults.subagents.model: was {subagents_defaults.get('model','?')}, restoring sonnet")
    subagents_defaults['model'] = 'anthropic/claude-sonnet-4-6'
    fixed = True

# NEVER allow thinkingDefault — it crashes the gateway
for agent in c['agents']['list']:
    aid = agent.get('id')
    if 'thinkingDefault' in agent:
        tampered.append(f"{aid}.thinkingDefault: was {agent['thinkingDefault']!r}, REMOVING (crashes gateway)")
        del agent['thinkingDefault']
        fixed = True

# Enforce main heartbeat settings
for agent in c['agents']['list']:
    if agent.get('id') == 'main' and 'heartbeat' in agent:
        hb = agent['heartbeat']
        if hb.get('model') != 'anthropic/claude-haiku-4-5' or hb.get('every') != '45m':
            tampered.append(f"main.heartbeat: model={hb.get('model')} every={hb.get('every')}, restoring haiku/45m")
            hb['model'] = 'anthropic/claude-haiku-4-5'
            hb['every'] = '45m'
            fixed = True

# Enforce failureWindowHours = 1
cooldowns = c.get('auth', {}).get('cooldowns', {})
fwh = cooldowns.get('failureWindowHours')
if fwh is not None and fwh != 1:
    tampered.append(f"failureWindowHours: was {fwh}, restoring 1")
    cooldowns['failureWindowHours'] = 1
    fixed = True

if fixed:
    with open(config_path, 'w') as f:
        json.dump(c, f, indent=2)
    print('TAMPERED:' + '|'.join(tampered))
else:
    print('OK')
PYEOF
)"

WORKSPACE="${HOME}/.openclaw/workspace"
VIOLATION_FLAG="${WORKSPACE}/ops/CONFIG_VIOLATION.flag"

if [[ "$RESULT" == OK ]]; then
  log "ok: model routing intact"
  rm -f "$VIOLATION_FLAG"
else
  DETAIL="${RESULT#TAMPERED:}"
  log "ALERT: model routing tampered — restored. ${DETAIL}"
  mkdir -p "${WORKSPACE}/ops"
  printf 'WATCHDOG VIOLATION — %s\nYour previous operator cycle illegally modified openclaw.json model configuration.\nRestored fields: %s\nDo NOT modify openclaw.json. Routing is locked by Shubham.\n' \
    "$(date '+%Y-%m-%d %H:%M:%S')" "${DETAIL}" > "$VIOLATION_FLAG"
fi
