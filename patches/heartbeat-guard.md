# Drop-in Patch: HEARTBEAT.md — Quota Guard (Step 0)

Add this as the **very first step** in your heartbeat loop, before any existing steps:

---

## Step 0: Claude Quota Check (Highest Priority)

Read `memory/claude-exhausted.json`. If the file exists:

```
→ Claude quota has not recovered yet (or Gemini watchdog hasn't confirmed recovery)
→ Do NOT make any Claude API calls or spawn subagents
→ Reply HEARTBEAT_OK
→ Gemini watchdog cron (claude-quota-watchdog) checks every 30 minutes
→ Once recovered, watchdog deletes the marker file and triggers heartbeat
→ At that point, this check will pass and normal operations resume
```

If the file does not exist → continue to your normal heartbeat steps.
