# Full OpenClaw Setup Example

This walks through a complete setup of Cross-Model Kick for an OpenClaw installation.

## Prerequisites

Your `openclaw.json` should have both providers configured:

```json5
{
  "providers": {
    // Your Claude provider (via proxy, direct API, etc.)
    "google-local": {
      "type": "openai",
      "baseUrl": "http://127.0.0.1:8045/v1",
      "apiKey": "sk-your-key"
    },
    // Your Gemini provider
    "google": {
      "type": "google",
      "apiKey": "AIza..."
    }
  }
}
```

## Step-by-Step

### 1. Install the watchdog

```bash
cd openclaw-cross-model-kick

./install.sh \
  --claude-api "http://127.0.0.1:8045/v1" \
  --claude-key "sk-your-key" \
  --claude-model "claude-sonnet-4-6" \
  --gateway-url "http://127.0.0.1:18789" \
  --gateway-token "your-gateway-auth-token" \
  --gemini-model "google/gemini-2.5-flash" \
  --agent main \
  --telegram-target 123456789
```

### 2. Patch AGENTS.md

Open your agent's instruction file and find the 429 error handling section. Replace it with the content from `patches/agents-429.md`.

### 3. Patch HEARTBEAT.md

Add the content from `patches/heartbeat-guard.md` as the **very first step** (Step 0) in your heartbeat loop, before any existing steps.

### 4. Verify

```bash
# List cron jobs — you should see claude-quota-watchdog
openclaw cron list

# Run the test script
./examples/test-recovery.sh /path/to/your/agent/workspace

# Or manually trigger the watchdog
openclaw cron run <watchdog-job-id>
```

### 5. Monitor

The watchdog runs silently every 30 minutes. When it detects recovery:
- Deletes the marker file
- Sends a Telegram notification
- Triggers the main agent's heartbeat via `/hooks/wake`

You can check watchdog run history:
```bash
openclaw cron runs --id <watchdog-job-id>
```

## Architecture Diagram

```
┌──────────────┐     429 error      ┌───────────────────────┐
│ Claude Agent │ ──────────────────► │ claude-exhausted.json │
│ (main)       │                    │ (marker file)          │
└──────────────┘                    └───────────────────────┘
       ▲                                     │
       │ /hooks/wake                         │ read every 30m
       │                                     ▼
┌──────────────┐     probe API      ┌───────────────────────┐
│   OpenClaw   │ ◄───────────────── │  Gemini Watchdog      │
│   Gateway    │                    │  (cron job)            │
└──────────────┘                    └───────────────────────┘
                                             │
                                             │ on recovery:
                                             │ 1. delete marker
                                             │ 2. notify user
                                             │ 3. POST /hooks/wake
                                             ▼
                                    ┌───────────────────────┐
                                    │ Claude Agent resumes  │
                                    │ pending tasks         │
                                    └───────────────────────┘
```
