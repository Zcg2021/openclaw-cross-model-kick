# Generic Setup (Without OpenClaw)

The cross-model kick pattern works with any agent framework. Here's a plain cron + curl implementation.

## 1. Agent-side: Write Marker on 429

In your agent's error handler, write a JSON marker file when quota is exhausted:

```python
# Python example
import json
from datetime import datetime, timedelta, timezone

def on_quota_exhausted(error, pending_tasks):
    now = datetime.now(timezone.utc)
    marker = {
        "exhaustedAt": now.isoformat(),
        "estimatedResumeAt": (now + timedelta(hours=5)).isoformat(),
        "agentId": "main",
        "pendingTasks": pending_tasks,
        "lastError": str(error)
    }
    with open("memory/claude-exhausted.json", "w") as f:
        json.dump(marker, f, indent=2)

    # Stop all API calls after this
    raise SystemExit("Quota exhausted. Watchdog will handle recovery.")
```

## 2. Watchdog: System Cron + Gemini API

```bash
# Add to crontab: */30 * * * * /path/to/watchdog.sh
```

```bash
#!/usr/bin/env bash
# watchdog.sh — Gemini-powered Claude quota recovery checker

MARKER="/path/to/agent/memory/claude-exhausted.json"
CLAUDE_API="http://127.0.0.1:8045/v1"
CLAUDE_KEY="sk-your-key"
CLAUDE_MODEL="claude-sonnet-4-6"
COOLDOWN_HOURS=5
RESUME_COMMAND="systemctl restart my-agent"  # or whatever wakes your agent

# Step 1: Check marker
if [[ ! -f "$MARKER" ]]; then
  exit 0  # Nothing to do
fi

# Step 2: Check cooldown
EXHAUSTED_AT=$(python3 -c "
import json, sys
from datetime import datetime, timezone
with open('$MARKER') as f:
    data = json.load(f)
t = datetime.fromisoformat(data['exhaustedAt'].replace('Z', '+00:00'))
elapsed = (datetime.now(timezone.utc) - t).total_seconds() / 3600
print(f'{elapsed:.1f}')
")

if (( $(echo "$EXHAUSTED_AT < $COOLDOWN_HOURS" | bc -l) )); then
  exit 0  # Too early, don't probe
fi

# Step 3: Probe Claude API
RESPONSE=$(curl -s -m 10 "$CLAUDE_API/chat/completions" \
  -H "Authorization: Bearer $CLAUDE_KEY" \
  -H "Content-Type: application/json" \
  -d "{\"model\":\"$CLAUDE_MODEL\",\"max_tokens\":1,\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}]}")

if echo "$RESPONSE" | grep -q '"choices"'; then
  # Step 4: Recovered!
  rm "$MARKER"

  # Notify (adapt to your notification method)
  echo "Claude quota recovered at $(date -u)" | mail -s "Agent Recovery" you@example.com

  # Wake the agent
  eval "$RESUME_COMMAND"
fi
```

## 3. Alternative: Use Any Cheap Model as Watchdog

Instead of a bash script, you can use any LLM API that's not rate-limited:

```bash
# Use Gemini to do the checking (unnecessary for this simple logic,
# but useful if your recovery logic is more complex)
curl -s "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=$GEMINI_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "contents": [{"parts": [{"text": "Is this Claude API response a success or rate limit? Response: '"$RESPONSE"'"}]}]
  }'
```

## Key Principle

The pattern is simple:
1. **Primary model fails** → write a marker file (no API needed)
2. **Different model** (or plain cron) → periodically check the marker
3. **On recovery** → delete marker → wake primary agent

The "different model" can be anything: Gemini, GPT, a local LLM, or even a plain bash script with `curl`. The point is it must not share the same quota as your primary model.
