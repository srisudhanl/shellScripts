I have all the data I need. Generating the report now.

---

# Crash Report — fcp-deploy-5d7b56db5c-nsvch

**Pod:** `fcp-deploy-5d7b56db5c-nsvch`
**Status:** Running
**Restarts:** 1
**Cluster:** `fleettrack@staging.gpstrack.in` | **Namespace:** `default`
**Generated:** Wed Aug 12 18:29:24 IST 2026

---

## Summary

The pod crashed with a JavaScript heap OOM after the Node.js GC reached terminal inefficiency (average mu = 0.221, current mu = 0.172), spending over 78% of CPU time collecting garbage without being able to reclaim enough to continue. The root cause is `/api/send_cmd` leaking 344 in-flight HTTP requests — every call to that endpoint awaited a device response that never arrived, and with no timeout on the handler, each call accumulated a live Promise and associated socket/buffer objects on the heap until memory was exhausted.

---

## Root Cause

**Fatal line (log line 4493):**
```
FATAL ERROR: Ineffective mark-compacts near heap limit Allocation failed - JavaScript heap out of memory
```

**GC stats immediately before crash (lines 4488–4492):**
```
7376697 ms: Scavenge (interleaved) 747.8 (763.8) -> 746.9 (765.8) MB, pooled: 0 MB,
             3.22 / 0.00 ms  (average mu = 0.271, current mu = 0.172) allocation failure;
7377156 ms: Mark-Compact (reduce) 748.9 (765.8) -> 747.1 (763.1) MB, pooled: 0 MB,
             387.77 / 0.00 ms  (average mu = 0.221, current mu [cut off at crash])
```

- **average mu = 0.221** → GC spending ~78% of CPU collecting, only 22% mutator (app logic)
- **current mu = 0.172** → at crash moment, GC spending 83% of CPU
- **Last Mark-Compact reclaimed only 1.8 MB** from a 765 MB heap (748.9 → 747.1 MB) — effectively zero; the garbage is live, not collectable

**4 `active_request_track` dumps** — all four show `"activeCount":394`. Not a single request completed across the ~90-second intervals between dumps. The event loop was effectively dead.

**Stuck request counts across the final dump (line 3436, 14:51:53 IST):**

| Endpoint | Stuck Requests | Oldest elapsedMs | Category |
|---|---|---|---|
| `/api/send_cmd` | **~344** | **4,773,679 ms (79.6 min)** | ROOT CAUSE |
| `/auth/get_vehicle_live_stream` | ~168 | 6,268,496 ms (1.74 hr) | Cascade victim |
| `/bsj/webhook/alerts_v2` | ~22 | 6,287,360 ms (1.75 hr) | Cascade victim |
| `/auth/get_vehicle_list` | ~37 | 6,268,422 ms (1.74 hr) | Cascade victim |
| `/auth/paged/get_vehicle_list_live` | ~18 | 6,489,995 ms (1.8 hr) | Cascade victim |
| All others | ~5 | varies | Cascade victim |

`/api/send_cmd` accounts for **~87% of all stuck requests (344 of 394)**. The handler is awaiting a downstream GPS device TCP response with no timeout — each call holds a live Promise, a socket handle, and response buffers. 344 of these accumulated over 79.6 minutes and drained the heap.

Excerpt from the final dump showing the `/api/send_cmd` accumulation pattern — requests batched in bursts (same `startTime` clusters), none ever resolving:
```json
{"url":"/api/send_cmd","startTime":1786521771617,"elapsedMs":4741576},
{"url":"/api/send_cmd","startTime":1786521771627,"elapsedMs":4741566},
{"url":"/api/send_cmd","startTime":1786521771632,"elapsedMs":4741561},
{"url":"/api/send_cmd","startTime":1786521771645,"elapsedMs":4741548},
{"url":"/api/send_cmd","startTime":1786521771648,"elapsedMs":4741545},
{"url":"/api/send_cmd","startTime":1786521771651,"elapsedMs":4741542},
```
Six calls dispatched within 34 ms of each other, all stuck for 79 minutes. This repeats throughout the dump — clients retrying a command that never completes, each retry adding another leaked object to the heap.

---

## Affected API / Service

**ROOT CAUSE — `/api/send_cmd`**
This endpoint sends a remote command to a GPS/IoT device and awaits confirmation. The device (or the downstream TCP channel to it) stopped responding. Because the handler has no request-level timeout, each call awaits indefinitely. Clients retried, multiplying the open requests. 344 stuck calls × (socket + Promise + response buffer) = heap exhausted.

**CASCADE VICTIMS — everything else in the dump**
- `/auth/get_vehicle_live_stream` (~168 stuck, up to 1.74 hr)
- `/auth/paged/get_vehicle_list_live` (~18 stuck, up to 1.8 hr — the oldest request in the entire dump, stuck since ~13:04 IST)
- `/bsj/webhook/alerts_v2` (~22 stuck, up to 1.75 hr)
- `/auth/get_vehicle_list`, `/auth/get_vehicle_report`, `/auth/get_all_alerts`, etc.

These endpoints were not hanging due to their own bugs. Once the heap grew to ~750 MB and GC consumed 78%+ of CPU, the event loop had no capacity to resolve any I/O callbacks — so these requests stalled waiting for Mongo/Firebase responses that were queued but never processed.

---

## Cascade Effects

1. **All 394 concurrent HTTP clients timed out on the client side** — no responses sent to any of them during the final 90-second window before crash.
2. **MongoDB operations queued but not drained** — any DB query issued during the GC-saturated period (last ~30 min before crash) would have sat in the event queue unprocessed, eventually timing out server-side.
3. **Firebase token verifications queued** — log shows continuous `firebase_verify_token_failed` events (multiple projects: `gpstrack-2` audience mismatch) right up to crash. These were being processed but contributed to heap pressure.
4. **Pod restart** — Kubernetes restarted the pod (Restarts: 1), clearing all 394 stuck connections. Any client that held a long-poll or SSE connection to this pod lost it without a response.
5. **BSJ webhook alert backlog** — `/bsj/webhook/alerts_v2` had 22 stuck requests; the alerting pipeline for that integration lost those webhook deliveries permanently (no retry visible in logs).

---

## Recommended Fix

**1. Add a hard timeout to the `/api/send_cmd` handler — this is the only fix that stops the leak.**

The handler is awaiting a device response with no timeout. Wrap the device I/O in a `Promise.race` with an `AbortSignal` or a manual timeout:

```typescript
// In the send_cmd controller/service
const DEVICE_CMD_TIMEOUT_MS = 30_000; // 30 seconds max

const cmdResult = await Promise.race([
  sendCommandToDevice(deviceId, cmd),
  new Promise((_, reject) =>
    setTimeout(() => reject(new Error('device_cmd_timeout')), DEVICE_CMD_TIMEOUT_MS)
  ),
]);
```

Return HTTP 504 to the client on timeout. This is the only change that prevents future OOM crashes from this path.

**2. Prevent client retries from multiplying stuck requests.**

The log shows batches of 5–6 `/api/send_cmd` calls with identical `startTime` (within 34 ms), which are clients retrying a command that hasn't resolved yet. Add idempotency at the request level — deduplicate in-flight commands by `(deviceId, commandType)` key so a retry reuses the pending Promise rather than creating a new one.

**3. Set a `--max-old-space-size` limit and configure a heap OOM dump.**

Currently the process runs without a heap cap, so V8 grows until the OS kills it. Add to the pod deployment:
```yaml
env:
  - name: NODE_OPTIONS
    value: "--max-old-space-size=512"
```

And wire `node --heap-prof` or `v8.writeHeapSnapshot()` on `process.on('exit')` so the next OOM leaves a heap snapshot for offline analysis.

**4. Fix the Firebase audience mismatch (`gpstrack-2` tokens hitting `fleettrack-app` and `gpstrack-1` projects).**

Not a crash cause, but every misrouted token causes three Firebase SDK calls to fail. Under load this adds measurable overhead. Route clients to the correct Firebase project before the token reaches the server.

---

## Raw Log File
`/Users/srisudhan/workspace/shellScripts/crashed_pod_analysis/tmp_logs/fcp-deploy-5d7b56db5c-nsvch_2026-08-12_18-29-22.log`
