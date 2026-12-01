#!/usr/bin/env bash
# Checks Kubernetes pods on staging, pulls logs from crashed pods,
# saves them to a temp file, asks Claude to read + analyze + write the report,
# and cleans up the temp file after.
# Each pod is analysed only once per unique restart count per day.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load .env from the same directory as the script if it exists
if [ -f "$SCRIPT_DIR/.env" ]; then
    set -a
    # shellcheck source=/dev/null
    source "$SCRIPT_DIR/.env"
    set +a
fi

TIMESTAMP="$(date '+%Y-%m-%d_%H-%M-%S')"
TODAY="$(date '+%Y-%m-%d')"
REPORTS_DIR="$SCRIPT_DIR/crash_reports"
TMP_DIR="$SCRIPT_DIR/tmp_logs"
LOG_FILE="$SCRIPT_DIR/pod_check.log"
ANALYSED_FILE="$SCRIPT_DIR/.analysed_pods"

mkdir -p "$REPORTS_DIR"
mkdir -p "$TMP_DIR"
touch "$ANALYSED_FILE"

# Remove entries older than 7 days to keep the file tidy
if [ -s "$ANALYSED_FILE" ]; then
    CUTOFF="$(date -d '7 days ago' '+%Y-%m-%d' 2>/dev/null || date -v-7d '+%Y-%m-%d')"
    while IFS= read -r entry; do
        entry_date="${entry##*:}"
        if [[ "$entry_date" > "$CUTOFF" || "$entry_date" == "$CUTOFF" ]]; then
            echo "$entry"
        fi
    done < "$ANALYSED_FILE" > "${ANALYSED_FILE}.tmp" && mv "${ANALYSED_FILE}.tmp" "$ANALYSED_FILE" || true
fi

# ── Logging — writes to both stdout and the log file ─────────────────────────
log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $*"
    echo "$msg"
    echo "$msg" >> "$LOG_FILE"
}

log "========================================================"
log "Run started"

# ── Config ────────────────────────────────────────────────────────────────────
SSH_HOST="${STAGING_HOST:?STAGING_HOST env var is not set}"
SSH_KEY="${STAGING_SSH_KEY:?STAGING_SSH_KEY env var is not set}"
NAMESPACE="default"
MAX_PODS=2

SSH_CMD="ssh -i $SSH_KEY -o StrictHostKeyChecking=no -o ConnectTimeout=15 $SSH_HOST"

# ── Step 1: Find crashed / restarting pods ────────────────────────────────────
log "Connecting to $SSH_HOST — listing pods in namespace: $NAMESPACE"

RAW_PODS=$($SSH_CMD kubectl get pods -n "$NAMESPACE" --no-headers 2>/dev/null) || {
    log "ERROR: Could not reach $SSH_HOST or kubectl failed"
    exit 1
}

log "kubectl response received — scanning for crashed pods"

CRASHED_PODS=$(echo "$RAW_PODS" | awk '
    $1 ~ /^kwatch/ { next }
    $3 ~ /CrashLoopBackOff|OOMKilled|Error/ { print $1, $3, $4; next }
    $4+0 > 0 { print $1, $3, $4 }
' | head -n "$MAX_PODS")

if [ -z "$CRASHED_PODS" ]; then
    log "All pods healthy with zero restarts — no reports written"
    log "Run finished"
    log "========================================================"
    exit 0
fi

log "Pods with crash history found:"
while IFS= read -r line; do
    log "  → $line"
done <<< "$CRASHED_PODS"

# ── Step 2 & 3: For each pod — pull logs into temp file, ask Claude to analyze ──
REPORTS_WRITTEN=0

while IFS= read -r line; do
    POD=$(echo "$line" | awk '{print $1}')
    STATUS=$(echo "$line" | awk '{print $2}')
    RESTARTS=$(echo "$line" | awk '{print $3}')

    ANALYSED_KEY="${POD}:${RESTARTS}:${TODAY}"

    if grep -qx "$ANALYSED_KEY" "$ANALYSED_FILE" 2>/dev/null; then
        log "Skipping $POD (restarts=$RESTARTS) — already analysed for this crash"
        continue
    fi

    REPORT_FILE="$REPORTS_DIR/${POD}_restarts${RESTARTS}_${TIMESTAMP}.md"
    TMP_LOG_FILE="$TMP_DIR/${POD}_${TIMESTAMP}.log"

    log "--- Processing pod: $POD ---"
    log "  Status:   $STATUS"
    log "  Restarts: $RESTARTS"
    log "  Log file: $TMP_LOG_FILE"
    log "  Report:   $REPORT_FILE"

    # Pull full logs from the crashed (previous) container into a temp file
    log "  Pulling logs into temp file..."
    $SSH_CMD kubectl logs -n "$NAMESPACE" "$POD" --previous 2>/dev/null \
        > "$TMP_LOG_FILE" \
        || echo "[no logs available — previous container logs not retained]" > "$TMP_LOG_FILE"

    LINE_COUNT=$(wc -l < "$TMP_LOG_FILE" | tr -d ' ')
    log "  Got $LINE_COUNT log lines → $TMP_LOG_FILE"

    # Ask Claude to read the temp log file, analyze it, and output the report to stdout.
    # The shell pipes stdout directly into the report file — no plan mode, no approval needed.
    log "  Sending to Claude for analysis..."

    PROMPT="You are analyzing Kubernetes pod crash logs from a Node.js/TypeScript server.

Pod name:  $POD
Status:    $STATUS
Restarts:  $RESTARTS
Cluster:   $SSH_HOST
Namespace: $NAMESPACE
Generated: $(date)

The full pod logs are saved at: $TMP_LOG_FILE

## How to find the real root cause — follow this order:

Step 1 — Find the crash type:
- Search for: FATAL ERROR, OOMKilled, heap out of memory, Segmentation fault, unhandledRejection
- Quote the exact fatal line.

Step 2 — Find the active_request_track dump (if present):
- Search for the string: active_request_track
- This section lists ALL in-flight HTTP requests at the moment of crash with their age in seconds.
- Count how many requests exist per endpoint (group by URL).
- The endpoint with the most stuck requests — especially if all are older than their timeout — is the ROOT CAUSE, not just a busy endpoint.
- Do NOT mistake high call frequency in access logs for root cause. Only stuck requests prove a leak.

Step 3 — Find EventEmitter or listener warnings:
- Search for: MaxListenersExceeded, setMaxListeners, listeners registered, EventEmitter
- If found, identify which event name is leaking and which file registers listeners per request.

Step 4 — Find GC stats:
- Search for: mark-compact, mu=, Scavenge, allocation failure
- Report the mu value (mutator efficiency). mu < 0.3 means GC is spending >70% of CPU collecting — classic leak signature.
- Calculate how much memory was reclaimed in the last GC cycle.

Step 5 — Identify cascade victims (secondary effects):
- Any endpoint stuck in active_request_track but NOT the top offender is a VICTIM of event loop starvation, not a cause.
- MongoDB/DB timeouts caused by event loop blockage are secondary — report them separately.

## Output ONLY the crash report markdown — no commentary, no plan, no preamble.
Start your response with the # heading and nothing else before it.

# Crash Report — $POD

**Pod:** \`$POD\`
**Status:** $STATUS
**Restarts:** $RESTARTS
**Cluster:** \`$SSH_HOST\` | **Namespace:** \`$NAMESPACE\`
**Generated:** $(date)

---

## Summary
2-3 sentences — what crashed and why. Name the specific endpoint and mechanism, not just \"OOM\".

## Root Cause
Detailed explanation. Quote the specific lines from the log that prove the cause.
If active_request_track is present: show the stuck request counts per endpoint.
If EventEmitter leak: show which file registers listeners per request.

## Affected API / Service
Which endpoint, controller, or background service triggered the issue.
Distinguish between the ROOT CAUSE endpoint vs endpoints that were CASCADE VICTIMS.

## Cascade Effects
What else broke as a result of this crash (other pods, DB connections, queues, etc.).

## Recommended Fix
Concrete code-level or config-level steps. No generic advice.

---

## Raw Log File
$TMP_LOG_FILE

Be direct. Only state what the logs prove — do not guess.
Output the markdown now — do not plan, do not ask for approval, just output it."

    echo "$PROMPT" | claude -p 2>/dev/null > "$REPORT_FILE" && {
        log "  Claude analysis complete"
    } || {
        # Fallback: write a minimal report if Claude fails
        cat > "$REPORT_FILE" <<EOF
# Crash Report — $POD

**Pod:** \`$POD\`
**Status:** $STATUS
**Restarts:** $RESTARTS
**Cluster:** \`$SSH_HOST\` | **Namespace:** \`$NAMESPACE\`
**Generated:** $(date)

---

## Analysis

Claude analysis failed. Check that the claude CLI is authenticated and working.

Raw logs are available at: $TMP_LOG_FILE

EOF
        log "  WARNING: Claude failed — minimal report written"
    }

    # Clean up temp log file
    rm -f "$TMP_LOG_FILE"
    log "  Temp log file removed: $TMP_LOG_FILE"

    echo "$ANALYSED_KEY" >> "$ANALYSED_FILE"
    log "  Marked as analysed: $ANALYSED_KEY"
    REPORTS_WRITTEN=$((REPORTS_WRITTEN + 1))

done <<< "$CRASHED_PODS"

log "Done — $REPORTS_WRITTEN report(s) written to $REPORTS_DIR"
log "Run finished"
log "========================================================"
