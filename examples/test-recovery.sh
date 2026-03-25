#!/usr/bin/env bash
set -euo pipefail

# Test the cross-model kick recovery flow
# Usage: ./test-recovery.sh [workspace-path]

WORKSPACE="${1:-$(pwd)/../../clawd}"

if [[ ! -d "$WORKSPACE/memory" ]]; then
  echo "Error: $WORKSPACE/memory does not exist."
  echo "Usage: ./test-recovery.sh /path/to/agent/workspace"
  exit 1
fi

MARKER="$WORKSPACE/memory/claude-exhausted.json"

echo "=== Cross-Model Kick Recovery Test ==="
echo ""

# Test 1: Simulate exhaustion that happened 6 hours ago (should trigger recovery)
echo "--- Test 1: Simulate recovered quota (6h ago) ---"
SIX_HOURS_AGO=$(python3 -c "
from datetime import datetime, timedelta, timezone
t = datetime.now(timezone.utc) - timedelta(hours=6)
print(t.strftime('%Y-%m-%dT%H:%M:%SZ'))
")
ESTIMATED=$(python3 -c "
from datetime import datetime, timedelta, timezone
t = datetime.now(timezone.utc) - timedelta(hours=1)
print(t.strftime('%Y-%m-%dT%H:%M:%SZ'))
")

cat > "$MARKER" <<EOF
{
  "exhaustedAt": "$SIX_HOURS_AGO",
  "estimatedResumeAt": "$ESTIMATED",
  "agentId": "main",
  "pendingTasks": ["test task - should be resumed"],
  "lastError": "429 quota exhausted (test)"
}
EOF

echo "  Created marker: exhaustedAt=$SIX_HOURS_AGO"
echo "  File: $MARKER"
echo ""
echo "  Now run: openclaw cron run <watchdog-job-id>"
echo "  Expected: Watchdog probes Claude API → detects recovery → deletes marker → triggers wake"
echo ""
read -p "  Press Enter after watchdog completes (or Ctrl+C to skip)..." _

if [[ -f "$MARKER" ]]; then
  echo "  RESULT: Marker still exists — watchdog did NOT delete it"
  echo "  (This could mean Claude API is actually still down, or watchdog didn't run)"
else
  echo "  RESULT: Marker deleted — recovery flow worked!"
fi

echo ""

# Test 2: Simulate recent exhaustion (should NOT probe)
echo "--- Test 2: Simulate recent exhaustion (1h ago — should NOT probe) ---"
ONE_HOUR_AGO=$(python3 -c "
from datetime import datetime, timedelta, timezone
t = datetime.now(timezone.utc) - timedelta(hours=1)
print(t.strftime('%Y-%m-%dT%H:%M:%SZ'))
")
RESUME=$(python3 -c "
from datetime import datetime, timedelta, timezone
t = datetime.now(timezone.utc) + timedelta(hours=4)
print(t.strftime('%Y-%m-%dT%H:%M:%SZ'))
")

cat > "$MARKER" <<EOF
{
  "exhaustedAt": "$ONE_HOUR_AGO",
  "estimatedResumeAt": "$RESUME",
  "agentId": "main",
  "pendingTasks": ["test task - should NOT be resumed yet"],
  "lastError": "429 quota exhausted (test)"
}
EOF

echo "  Created marker: exhaustedAt=$ONE_HOUR_AGO (recent)"
echo ""
echo "  Now run: openclaw cron run <watchdog-job-id>"
echo "  Expected: Watchdog sees <5h elapsed → replies HEARTBEAT_OK → does NOT probe"
echo ""
read -p "  Press Enter after watchdog completes (or Ctrl+C to skip)..." _

if [[ -f "$MARKER" ]]; then
  echo "  RESULT: Marker still exists — correct! Watchdog skipped (too early)"
else
  echo "  RESULT: Marker was deleted — ERROR! Watchdog should NOT have probed yet"
fi

# Cleanup
echo ""
read -p "Clean up test marker file? [Y/n] " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Nn]$ ]]; then
  rm -f "$MARKER"
  echo "Cleaned up."
fi

echo ""
echo "=== Test complete ==="
