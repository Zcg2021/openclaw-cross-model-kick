# Drop-in Patch: AGENTS.md — 429 Quota Exhausted (Cross-Model Kick)

Replace your existing 429 handler section in AGENTS.md with this:

---

### 429 — Quota Exhausted (Cross-Model Kick)

Claude quota exhaustion creates a deadlock: agent can't set its own recovery timer because the API is down. Solution: write a marker file, let a Gemini watchdog detect recovery and wake you up.

1. **Parse reset time** — Extract `quotaResetDelay` or `quotaResetTimeStamp`
2. **Record state** — Update `memory/quota-state.json`:
```json
{
  "errorType": "429",
  "active": true,
  "resumeAt": "2026-02-27T16:30:00Z",
  "lastError": "claude-sonnet-4-6 exhausted at 14:12",
  "pendingTasks": ["task description here"]
}
```
3. **Write exhaustion marker** — Create `memory/claude-exhausted.json`:
```json
{
  "exhaustedAt": "ISO timestamp (now)",
  "estimatedResumeAt": "ISO timestamp (now + cooldown period)",
  "agentId": "main",
  "pendingTasks": ["task description here"],
  "lastError": "429 quota exhausted"
}
```
4. **Notify user once** — "Quota exhausted, estimated recovery at HH:MM. Gemini watchdog will auto-wake on recovery."
5. **Stop all activity** — No new sub-agents, HEARTBEAT_OK during cooldown
6. **Do NOT set cron wake-up** — Gemini `claude-quota-watchdog` cron will detect recovery and kick heartbeat
7. **On wake-up (kicked by Gemini)** — `claude-exhausted.json` has been deleted by watchdog → read `quota-state.json` → set `active: false` → resume `pendingTasks` → notify user
