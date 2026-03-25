# openclaw-cross-model-kick

**Break the deadlock when your AI agent's API quota runs out.**

When a Claude agent hits API rate limits (429), it can't set its own recovery timer — because it needs the very API that's exhausted to do so. This creates a deadlock: the agent is stuck, and no one kicks it back to life.

**Cross-Model Kick** solves this by using a different model (Gemini) as a watchdog. Gemini isn't affected by Claude's quota, so it monitors for recovery and automatically wakes the Claude agent when the quota resets.

```
Claude 429 → writes marker file → stops all work
                ↓
Gemini watchdog (every 30m) → marker exists? → 5h passed? → probe API
                ↓ (recovered)
Delete marker → notify user → trigger heartbeat → Claude resumes
```

## The Problem

Most AI agent frameworks have a critical blind spot with API quota exhaustion:

1. **Agent hits 429** (quota exhausted, resets in ~5 hours)
2. Agent tries to set a timer to wake itself up later
3. **But setting a timer requires an API call** — which also fails (429)
4. **Deadlock**: agent is permanently stuck until a human manually intervenes

This is especially painful for autonomous agents running overnight or during long sprints.

## The Solution

Use a **cross-model architecture** — a lightweight, unaffected model watches over the primary model:

| Component | Model | Role |
|-----------|-------|------|
| Primary agent | Claude (Opus/Sonnet) | Does the actual work |
| Watchdog | Gemini Flash | Monitors quota recovery, costs nearly nothing |

The watchdog runs on a separate model provider, so Claude's quota limits don't affect it at all.

## How It Works

### 1. Exhaustion Detection

When the Claude agent detects a 429 error, it:
- Writes a marker file (`claude-exhausted.json`) with timestamp and pending tasks
- Notifies the user once
- Stops all API calls immediately
- Does **not** attempt to set its own recovery timer

### 2. Watchdog Monitoring

A Gemini-powered cron job runs every 30 minutes:
- **Step 1**: Check if marker file exists → if not, `HEARTBEAT_OK` (nothing to do)
- **Step 2**: Check if 5 hours have passed since exhaustion → if not, `HEARTBEAT_OK` (don't waste API calls probing)
- **Step 3**: Send a lightweight probe to the Claude API (1 token, minimal cost)
- **Step 4**: If Claude responds → delete marker, notify user, trigger heartbeat wake

### 3. Automatic Resume

Once the watchdog confirms recovery:
- Deletes the exhaustion marker
- Triggers the main agent's heartbeat via webhook
- The agent wakes up, finds no marker file, and resumes pending tasks

## Setup Guide (OpenClaw)

### Prerequisites

- [OpenClaw](https://github.com/nicepkg/openclaw) installed and running
- A Claude model provider (via proxy, Anthropic API, etc.)
- A Gemini model provider (Google AI Studio, Vertex, or local proxy)
- Both providers configured in your OpenClaw config

### Step 1: Add the Watchdog Cron Job

```bash
openclaw cron add \
  --name "claude-quota-watchdog" \
  --agent main \
  --model "google-local/gemini-3-flash" \
  --every 30m \
  --session isolated \
  --no-deliver \
  --message "$(cat watchdog-prompt.md)"
```

Or use the install script:

```bash
./install.sh \
  --claude-api "http://127.0.0.1:8045/v1" \
  --claude-key "sk-your-key" \
  --claude-model "claude-sonnet-4-6" \
  --gateway-url "http://127.0.0.1:18789" \
  --gateway-token "your-gateway-token" \
  --gemini-model "google-local/gemini-3-flash" \
  --agent main \
  --telegram-target 123456789
```

### Step 2: Update Your Agent Instructions

Add the exhaustion handler to your agent's instruction file (e.g., `AGENTS.md`):

```markdown
### 429 — Quota Exhausted (Cross-Model Kick)

1. Write `memory/claude-exhausted.json`:
   ```json
   {
     "exhaustedAt": "ISO timestamp",
     "estimatedResumeAt": "ISO timestamp (+5h)",
     "agentId": "main",
     "pendingTasks": ["current task description"],
     "lastError": "429 quota exhausted"
   }
   ```
2. Notify user: "Claude quota exhausted, Gemini watchdog will auto-wake on recovery."
3. Stop all API calls. Reply HEARTBEAT_OK to heartbeats.
4. Do NOT set your own cron timer.
```

### Step 3: Add Heartbeat Guard

Add this as the **first check** in your heartbeat loop (e.g., `HEARTBEAT.md`):

```markdown
## Step 0: Claude Quota Check (Highest Priority)

Read `memory/claude-exhausted.json`. If file exists:
- Do NOT make any API calls or spawn subagents
- Reply HEARTBEAT_OK
- Gemini watchdog will handle recovery detection
```

## File Reference

```
openclaw-cross-model-kick/
├── README.md                 # This file
├── install.sh                # Automated installer
├── watchdog-prompt.md        # The Gemini watchdog prompt
├── patches/
│   ├── agents-429.md         # Drop-in patch for AGENTS.md (429 section)
│   └── heartbeat-guard.md    # Drop-in patch for HEARTBEAT.md (Step 0)
├── schema/
│   └── claude-exhausted.schema.json  # JSON schema for the marker file
└── examples/
    ├── openclaw-setup.md     # Full OpenClaw setup example
    └── test-recovery.sh      # Manual test script
```

## Customization

### Different Watchdog Models

Any model unaffected by your primary model's quota works:

```bash
# Google Gemini
--model "google/gemini-2.5-flash"

# OpenAI GPT
--model "openai/gpt-4o-mini"

# Local model (Ollama, etc.)
--model "ollama/llama3"
```

### Different Check Intervals

```bash
--every 15m   # More aggressive (higher cost)
--every 1h    # More conservative (lower cost)
--every 30m   # Default (recommended)
```

### Different Cooldown Periods

Edit the watchdog prompt's Step 2 threshold. Default is 5 hours (Claude's typical reset window). Adjust based on your provider's quota cycle.

### Non-OpenClaw Setups

The core pattern is framework-agnostic:

1. **Marker file**: Any JSON file your agent writes on 429
2. **Watchdog**: Any cron/scheduler running a different model that checks the marker
3. **Wake trigger**: Any mechanism to restart/resume your agent (webhook, CLI, signal)

See `examples/generic-setup.md` for a plain-cron + curl implementation.

## Cost

The watchdog is extremely cheap:
- **Gemini Flash**: ~$0.0001 per watchdog run (reads a file, maybe sends 1 probe)
- **48 runs/day** (every 30 min) = ~$0.005/day
- Only sends a Claude probe after 5-hour cooldown, so typically 0-1 probes per incident

## Why Not Just...

| Alternative | Problem |
|------------|---------|
| Set a cron timer before stopping | The cron-set API call itself may fail (429) |
| Use a local timer/sleep | Agent process may not persist; wastes compute |
| Just retry every heartbeat | Wastes tokens, may trigger additional rate limiting |
| Have the user manually restart | Defeats the purpose of autonomous agents |
| Use the same model for watchdog | Same quota = same deadlock |

## License

MIT
