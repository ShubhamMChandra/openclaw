#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="${OPENCLAW_ROOT:-$HOME/openclaw}"
COMPOSE_FILE="${OPENCLAW_COMPOSE_FILE:-$ROOT_DIR/docker-compose.yml}"
SERVICE_NAME="${OPENCLAW_SERVICE_NAME:-openclaw-gateway}"
OPENCLAW_HOME="${OPENCLAW_HOME:-$HOME/.openclaw}"

CONFIG_JSON="$OPENCLAW_HOME/openclaw.json"
SESSIONS_JSON="$OPENCLAW_HOME/agents/main/sessions/sessions.json"
JOBS_JSON="$OPENCLAW_HOME/cron/jobs.json"

STATE_DIR="$OPENCLAW_HOME/watchdog"
STATE_FILE="$STATE_DIR/spend-optimizer.state"
LOG_FILE="$STATE_DIR/spend-optimizer-watchdog.log"
REPORT_JSON="$OPENCLAW_HOME/workspace/memory/overnight/spend-optimizer.json"
REPORT_MD="$OPENCLAW_HOME/workspace/memory/overnight/spend-optimizer.md"
STATUS_MD="$OPENCLAW_HOME/workspace/reports/spend-optimizer-status.md"

TARGET_MIN="${TARGET_MIN:-8}"
TARGET_MAX="${TARGET_MAX:-15}"
LOCAL_TZ="${LOCAL_TZ:-America/Chicago}"
DM_KEY="agent:main:slack:direct:u0agv90jnrf"
BUILDER_JOB_ID="${OPENCLAW_BUILDER_JOB_ID:-e3d8790b-4b0f-4f53-9a94-8bb32828afa9}"
SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES_RAW="${SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES:-0}"
SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES_NORMALIZED="$(printf '%s' "$SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES_RAW" | tr '[:upper:]' '[:lower:]')"

case "${SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES_NORMALIZED}" in
  1|true|yes|on) SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES=1 ;;
  *) SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES=0 ;;
esac

mkdir -p "$STATE_DIR" "$(dirname "$REPORT_JSON")" "$(dirname "$STATUS_MD")"

log() {
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  printf '%s %s\n' "$ts" "$1" | tee -a "$LOG_FILE" >/dev/null
}

load_state() {
  MODE="normal"
  LAST_CHANGE_EPOCH=0
  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$STATE_FILE" || true
  fi
}

save_state() {
  cat > "$STATE_FILE" <<STATE
MODE=${MODE}
LAST_CHANGE_EPOCH=${LAST_CHANGE_EPOCH}
STATE
}

DRY_RUN=0
FORCE_MAINT=0
FORCE_NORMAL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --force-maintenance) FORCE_MAINT=1; shift ;;
    --force-normal) FORCE_NORMAL=1; shift ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

if [[ ! -f "$CONFIG_JSON" || ! -f "$SESSIONS_JSON" || ! -f "$JOBS_JSON" ]]; then
  log "skip: missing required files config/sessions/jobs"
  exit 0
fi

# 1) compute spend projections
MONITOR_JSON="$($ROOT_DIR/scripts/spend-monitor.sh --target-min "$TARGET_MIN" --target-max "$TARGET_MAX" --tz "$LOCAL_TZ" --out-json "$REPORT_JSON" --out-md "$REPORT_MD")"
STATUS="$(printf '%s' "$MONITOR_JSON" | jq -r '.status // "ok"')"
PROJECTED="$(printf '%s' "$MONITOR_JSON" | jq -r '.today.projectedNightUsd // 0')"
TODAY_COST="$(printf '%s' "$MONITOR_JSON" | jq -r '.today.costUsd // 0')"
BURN30="$(printf '%s' "$MONITOR_JSON" | jq -r '.window.burnRate30mUsdPerHour // 0')"

# 2) session hygiene + anti-runaway DM rotation
HYGIENE_JSON="$(python3 - "$SESSIONS_JSON" "$DM_KEY" "$OPENCLAW_HOME" <<'PY'
import json,sys,uuid,time,datetime,shutil
from pathlib import Path

sessions_path=Path(sys.argv[1])
dm_key=sys.argv[2]
openclaw_home=Path(sys.argv[3])

store=json.loads(sessions_path.read_text())
stripped=0
rotated=False
reason=''

override_fields=[
 'authProfileOverride','authProfileOverrideSource','authProfileOverrideCompactionCount',
 'providerOverride','modelOverride','modelProvider','model','fallbackOverride',
 'fallbackNoticeSelectedModel','fallbackNoticeActiveModel','fallbackNoticeReason'
]
for k,v in list(store.items()):
    if not isinstance(v,dict):
        continue
    for f in override_fields:
        if f in v:
            stripped+=1
            v.pop(f,None)

dm=store.get(dm_key)
if isinstance(dm,dict):
    ratio=0.0
    total=dm.get('totalTokens')
    ctx=dm.get('contextTokens')
    if isinstance(total,(int,float)) and isinstance(ctx,(int,float)) and ctx>0:
        ratio=total/ctx

    sid=dm.get('sessionId')
    last_big=0
    if sid:
        sf=openclaw_home/'agents'/'main'/'sessions'/f'{sid}.jsonl'
        if sf.exists():
            lines=sf.read_text(encoding='utf-8',errors='ignore').splitlines()[-120:]
            for line in lines:
                try:o=json.loads(line)
                except: continue
                if o.get('type')!='message': continue
                m=o.get('message') or {}
                if m.get('role')!='assistant': continue
                t=((m.get('usage') or {}).get('totalTokens'))
                if isinstance(t,(int,float)) and t>20000:
                    last_big+=1

    if ratio>=0.65 or last_big>=2:
        old_id=dm.get('sessionId')
        new_id=str(uuid.uuid4())
        dm['sessionId']=new_id
        dm['sessionFile']=f'/home/node/.openclaw/agents/main/sessions/{new_id}.jsonl'
        dm['updatedAt']=int(time.time()*1000)
        rotated=True
        reason=f'ratio={ratio:.3f},big_turns={last_big}'

        ts=datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
        qdir=openclaw_home/'backups'/f'spend-opt-rotate-{ts}'
        qdir.mkdir(parents=True,exist_ok=True)
        if old_id:
            old_file=openclaw_home/'agents'/'main'/'sessions'/f'{old_id}.jsonl'
            if old_file.exists():
                shutil.copy2(old_file,qdir/f'{old_id}.jsonl.pre')

        new_file=openclaw_home/'agents'/'main'/'sessions'/f'{new_id}.jsonl'
        hdr={'type':'session','version':3,'id':new_id,'timestamp':datetime.datetime.utcnow().replace(microsecond=0).isoformat()+'Z','cwd':'/home/node/.openclaw/workspace'}
        new_file.write_text(json.dumps(hdr)+'\n',encoding='utf-8')

sessions_path.write_text(json.dumps(store,indent=2)+'\n',encoding='utf-8')
print(json.dumps({'stripped':stripped,'rotated':rotated,'reason':reason}))
PY
)"

ROTATED="$(printf '%s' "$HYGIENE_JSON" | jq -r '.rotated')"
ROTATE_REASON="$(printf '%s' "$HYGIENE_JSON" | jq -r '.reason')"
STRIPPED="$(printf '%s' "$HYGIENE_JSON" | jq -r '.stripped')"

# 3) determine desired mode
DESIRED_MODE="normal"
if [[ "$FORCE_MAINT" -eq 1 ]]; then
  DESIRED_MODE="maintenance"
elif [[ "$FORCE_NORMAL" -eq 1 ]]; then
  DESIRED_MODE="normal"
else
  awk_check="$(awk -v st="$STATUS" -v p="$PROJECTED" -v max="$TARGET_MAX" 'BEGIN{ if(st=="pressure" || st=="critical" || p>max) print 1; else print 0 }')"
  if [[ "$awk_check" == "1" ]]; then
    DESIRED_MODE="maintenance"
  fi
fi

load_state
CHANGED=0
NOW_EPOCH="$(date +%s)"

if [[ "$DESIRED_MODE" != "$MODE" ]]; then
  CHANGED=1
fi
if [[ "$FORCE_MAINT" -eq 1 || "$FORCE_NORMAL" -eq 1 ]]; then
  CHANGED=1
fi

# also restart when we rotated DM session
if [[ "$ROTATED" == "true" ]]; then
  CHANGED=1
fi

if [[ "$CHANGED" -eq 1 ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "dry-run: mode $MODE -> $DESIRED_MODE | status=$STATUS projected=$PROJECTED rotated=$ROTATED stripped=$STRIPPED"
  elif [[ "$SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES" -ne 1 ]]; then
    MODE="$DESIRED_MODE"
    LAST_CHANGE_EPOCH="$NOW_EPOCH"
    save_state
    log "skip apply: config writes disabled (set SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES=1 to enable) | mode=$MODE status=$STATUS projected=$PROJECTED burn30=$BURN30 rotated=$ROTATED stripped=$STRIPPED"
  else
    python3 - "$CONFIG_JSON" "$JOBS_JSON" "$DESIRED_MODE" "$BUILDER_JOB_ID" <<'PY'
import json,sys,time
config_path=sys.argv[1]
jobs_path=sys.argv[2]
mode=sys.argv[3]
builder_job_id=sys.argv[4]

cfg=json.load(open(config_path))
jobs=json.load(open(jobs_path))

if mode=='maintenance':
    qwen_max=700
    or_max=500
    oa_max=400
    heartbeat_every='120m'
    builder_every_ms=3600000
else:
    qwen_max=1200
    or_max=900
    oa_max=700
    heartbeat_every='75m'
    builder_every_ms=1200000

# routing authority from config
defaults=cfg['agents']['defaults']
defaults['model']={'primary':'ollama/qwen3:14b','fallbacks':['openrouter/anthropic/claude-sonnet-4.5','openai/gpt-5.2']}
defaults.setdefault('subagents',{})['model']='ollama/qwen3:14b'
defaults.setdefault('subagents',{})['thinking']='low'
defaults['contextTokens']=32000
defaults['bootstrapMaxChars']=8000
defaults['bootstrapTotalMaxChars']=24000
cp=defaults.setdefault('contextPruning',{})
cp['mode']='cache-ttl'
cp['ttl']='5m'
cp['keepLastAssistants']=2
cp['minPrunableToolChars']=3000
cp['softTrim']={'maxChars':800,'headChars':250,'tailChars':250}
cp.setdefault('hardClear',{})['enabled']=True
cp.setdefault('hardClear',{})['placeholder']='[Old tool result content cleared]'
comp=defaults.setdefault('compaction',{})
comp['mode']='safeguard'
comp['reserveTokensFloor']=12000
comp['keepRecentTokens']=9000
comp.setdefault('memoryFlush',{})['enabled']=True
comp.setdefault('memoryFlush',{})['softThresholdTokens']=2000
models=defaults.setdefault('models',{})
models.setdefault('ollama/qwen3:14b',{}).setdefault('params',{})['maxTokens']=qwen_max
models.setdefault('openrouter/anthropic/claude-sonnet-4.5',{}).setdefault('params',{})['maxTokens']=or_max
models.setdefault('openai/gpt-5.2',{}).setdefault('params',{})['maxTokens']=oa_max

for a in cfg['agents']['list']:
    if a.get('id') in ('executor','main','ops','planner','researcher','writer','builder'):
        a['model']={'primary':'ollama/qwen3:14b','fallbacks':['openrouter/anthropic/claude-sonnet-4.5','openai/gpt-5.2']}
    if a.get('id')=='main':
        hb=a.setdefault('heartbeat',{})
        hb['every']=heartbeat_every
        hb['model']='ollama/qwen3:14b'
        hb['suppressToolErrorWarnings']=False

# builder cadence toggle
now_ms=int(time.time()*1000)
for job in jobs.get('jobs',[]):
    if job.get('id')==builder_job_id:
        sch=job.setdefault('schedule',{})
        if sch.get('kind')=='every':
            sch['everyMs']=builder_every_ms
            sch['anchorMs']=now_ms
            job['updatedAtMs']=now_ms

with open(config_path,'w') as f:
    json.dump(cfg,f,indent=2)
    f.write('\n')
with open(jobs_path,'w') as f:
    json.dump(jobs,f,indent=2)
    f.write('\n')
PY

    (cd "$ROOT_DIR" && env -u OPENCLAW_GATEWAY_TOKEN docker compose -f "$COMPOSE_FILE" restart "$SERVICE_NAME" >/dev/null)
    MODE="$DESIRED_MODE"
    LAST_CHANGE_EPOCH="$NOW_EPOCH"
    save_state
    log "applied: mode=$MODE status=$STATUS projected=$PROJECTED burn30=$BURN30 rotated=$ROTATED stripped=$STRIPPED reason=$ROTATE_REASON"
  fi
else
  MODE="$DESIRED_MODE"
  save_state
  log "ok: mode=$MODE status=$STATUS projected=$PROJECTED burn30=$BURN30 rotated=$ROTATED stripped=$STRIPPED"
fi

cat > "$STATUS_MD" <<MD
# Spend Optimizer Status

- Updated: $(date -u +"%Y-%m-%dT%H:%M:%SZ")
- Mode: ${DESIRED_MODE}
- Spend status: ${STATUS}
- Today spend: \$${TODAY_COST}
- Projected tonight: \$${PROJECTED}
- 30m burn/h: \$${BURN30}
- Session overrides stripped: ${STRIPPED}
- DM rotated: ${ROTATED}
- Rotation reason: ${ROTATE_REASON:-none}
- Config writes enabled: ${SPEND_OPTIMIZER_ALLOW_CONFIG_WRITES}
- Policy: maintenance mode slows builder cadence and lowers token ceilings; no hard-stop cap.
MD

echo "mode=${DESIRED_MODE} status=${STATUS} projected=${PROJECTED} burn30=${BURN30} rotated=${ROTATED}"
