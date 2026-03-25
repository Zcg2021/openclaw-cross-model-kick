#!/usr/bin/env bash
set -euo pipefail

# Cross-Model Kick — Installer for OpenClaw
# Installs the Gemini watchdog cron job for Claude quota recovery

print_usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

Required:
  --claude-api URL         Claude API base URL (e.g. http://127.0.0.1:8045/v1)
  --claude-key KEY         Claude API key
  --gateway-url URL        OpenClaw gateway URL (e.g. http://127.0.0.1:18789)
  --gateway-token TOKEN    OpenClaw gateway auth token

Optional:
  --claude-model MODEL     Claude model to probe (default: claude-sonnet-4-6)
  --gemini-model MODEL     Gemini model for watchdog (default: google/gemini-2.5-flash)
  --agent AGENT            Agent ID (default: main)
  --workspace PATH         Agent workspace path (default: auto-detect from openclaw)
  --interval DURATION      Check interval (default: 30m)
  --cooldown HOURS         Hours to wait before probing (default: 5)
  --telegram-target ID     Telegram chat ID for notifications
  --notify-channel CH      Notification channel type (default: telegram)
  --dry-run                Print the cron command without executing

Example:
  ./install.sh \\
    --claude-api "http://127.0.0.1:8045/v1" \\
    --claude-key "sk-your-key" \\
    --gateway-url "http://127.0.0.1:18789" \\
    --gateway-token "your-token" \\
    --telegram-target 123456789
EOF
}

# Defaults
CLAUDE_MODEL="claude-sonnet-4-6"
GEMINI_MODEL="google/gemini-2.5-flash"
AGENT="main"
WORKSPACE=""
INTERVAL="30m"
COOLDOWN_HOURS="5"
TELEGRAM_TARGET=""
NOTIFY_CHANNEL="telegram"
DRY_RUN=false

# Parse args
while [[ $# -gt 0 ]]; do
  case $1 in
    --claude-api)     CLAUDE_API="$2"; shift 2 ;;
    --claude-key)     CLAUDE_KEY="$2"; shift 2 ;;
    --claude-model)   CLAUDE_MODEL="$2"; shift 2 ;;
    --gateway-url)    GATEWAY_URL="$2"; shift 2 ;;
    --gateway-token)  GATEWAY_TOKEN="$2"; shift 2 ;;
    --gemini-model)   GEMINI_MODEL="$2"; shift 2 ;;
    --agent)          AGENT="$2"; shift 2 ;;
    --workspace)      WORKSPACE="$2"; shift 2 ;;
    --interval)       INTERVAL="$2"; shift 2 ;;
    --cooldown)       COOLDOWN_HOURS="$2"; shift 2 ;;
    --telegram-target) TELEGRAM_TARGET="$2"; shift 2 ;;
    --notify-channel) NOTIFY_CHANNEL="$2"; shift 2 ;;
    --dry-run)        DRY_RUN=true; shift ;;
    -h|--help)        print_usage; exit 0 ;;
    *)                echo "Unknown option: $1"; print_usage; exit 1 ;;
  esac
done

# Validate required
for var in CLAUDE_API CLAUDE_KEY GATEWAY_URL GATEWAY_TOKEN; do
  if [[ -z "${!var:-}" ]]; then
    echo "Error: --$(echo $var | tr '[:upper:]' '[:lower:]' | tr '_' '-') is required"
    print_usage
    exit 1
  fi
done

# Auto-detect workspace
if [[ -z "$WORKSPACE" ]]; then
  WORKSPACE=$(openclaw config get agents.$AGENT.workspace 2>/dev/null || echo "")
  if [[ -z "$WORKSPACE" ]]; then
    echo "Error: Could not auto-detect workspace for agent '$AGENT'. Use --workspace."
    exit 1
  fi
fi

# Build notification instruction
NOTIFY_INSTRUCTION=""
if [[ -n "$TELEGRAM_TARGET" ]]; then
  NOTIFY_INSTRUCTION="b. Use the message tool to notify the user (channel: ${NOTIFY_CHANNEL}, target: ${TELEGRAM_TARGET}): \"Claude quota has recovered. Waking up agent to resume pending tasks.\""
else
  NOTIFY_INSTRUCTION="b. (No notification target configured — skip user notification)"
fi

# Build the prompt from template
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE="$SCRIPT_DIR/watchdog-prompt.md"

if [[ -f "$TEMPLATE" ]]; then
  PROMPT=$(cat "$TEMPLATE")
  PROMPT="${PROMPT//\{\{WORKSPACE\}\}/$WORKSPACE}"
  PROMPT="${PROMPT//\{\{COOLDOWN_HOURS\}\}/$COOLDOWN_HOURS}"
  PROMPT="${PROMPT//\{\{CLAUDE_API_BASE\}\}/$CLAUDE_API}"
  PROMPT="${PROMPT//\{\{CLAUDE_API_KEY\}\}/$CLAUDE_KEY}"
  PROMPT="${PROMPT//\{\{CLAUDE_MODEL\}\}/$CLAUDE_MODEL}"
  PROMPT="${PROMPT//\{\{GATEWAY_URL\}\}/$GATEWAY_URL}"
  PROMPT="${PROMPT//\{\{GATEWAY_TOKEN\}\}/$GATEWAY_TOKEN}"
  PROMPT="${PROMPT//\{\{NOTIFY_CHANNEL\}\}/$NOTIFY_CHANNEL}"
  PROMPT="${PROMPT//\{\{NOTIFY_TARGET\}\}/$TELEGRAM_TARGET}"
else
  echo "Warning: watchdog-prompt.md template not found at $TEMPLATE"
  echo "Using inline prompt."
  PROMPT="Check ${WORKSPACE}/memory/claude-exhausted.json. If missing: HEARTBEAT_OK. If exists and <${COOLDOWN_HOURS}h old: HEARTBEAT_OK. If >=${COOLDOWN_HOURS}h old: probe Claude at ${CLAUDE_API}/chat/completions with key ${CLAUDE_KEY}, model ${CLAUDE_MODEL}. If recovered: rm marker, curl -X POST ${GATEWAY_URL}/hooks/wake with token ${GATEWAY_TOKEN}. HEARTBEAT_OK."
fi

echo "=== Cross-Model Kick Installer ==="
echo ""
echo "  Agent:         $AGENT"
echo "  Workspace:     $WORKSPACE"
echo "  Watchdog model: $GEMINI_MODEL"
echo "  Check interval: $INTERVAL"
echo "  Cooldown:      ${COOLDOWN_HOURS}h"
echo "  Claude API:    $CLAUDE_API"
echo "  Gateway:       $GATEWAY_URL"
echo ""

if $DRY_RUN; then
  echo "[DRY RUN] Would execute:"
  echo ""
  echo "openclaw cron add \\"
  echo "  --name \"claude-quota-watchdog\" \\"
  echo "  --agent \"$AGENT\" \\"
  echo "  --model \"$GEMINI_MODEL\" \\"
  echo "  --every \"$INTERVAL\" \\"
  echo "  --session isolated \\"
  echo "  --no-deliver \\"
  echo "  --message \"\$(cat prompt.txt)\""
  echo ""
  echo "Prompt content:"
  echo "---"
  echo "$PROMPT"
  echo "---"
  exit 0
fi

# Check if watchdog already exists
EXISTING=$(openclaw cron list --json 2>/dev/null | python3 -c "
import sys, json
try:
    data = json.load(sys.stdin)
    jobs = data.get('jobs', data) if isinstance(data, dict) else data
    for j in (jobs if isinstance(jobs, list) else []):
        if j.get('name') == 'claude-quota-watchdog':
            print(j.get('id', ''))
            break
except: pass
" 2>/dev/null || echo "")

if [[ -n "$EXISTING" ]]; then
  echo "Watchdog cron job already exists (ID: $EXISTING)."
  read -p "Replace it? [y/N] " -n 1 -r
  echo
  if [[ $REPLY =~ ^[Yy]$ ]]; then
    openclaw cron delete "$EXISTING"
    echo "Deleted old watchdog."
  else
    echo "Aborted."
    exit 0
  fi
fi

# Create the cron job
openclaw cron add \
  --name "claude-quota-watchdog" \
  --agent "$AGENT" \
  --model "$GEMINI_MODEL" \
  --every "$INTERVAL" \
  --session isolated \
  --no-deliver \
  --message "$PROMPT"

echo ""
echo "Watchdog installed successfully!"
echo ""
echo "Next steps:"
echo "  1. Add the 429 handler to your agent instructions (see patches/agents-429.md)"
echo "  2. Add the heartbeat guard (see patches/heartbeat-guard.md)"
echo "  3. Test: ./examples/test-recovery.sh"
