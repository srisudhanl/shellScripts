Now I have enough data to write the crash report.

# Crash Report — fcp-deploy-5d7b56db5c-nsvch

**Pod:** `fcp-deploy-5d7b56db5c-nsvch`
**Status:** Running
**Restarts:** 1
**Cluster:** `fleettrack@staging.gpstrack.in` | **Namespace:** `default`
**Generated:** Wed Aug 12 18:19:46 IST 2026

---

## Summary

The Node.js app server process exhausted its V8 heap and was killed by the OOM handler after approximately 2 hours of uptime. The heap was climbing to ~748 MB and the GC could no longer reclaim enough memory to satisfy new allocations, triggering a fatal `JavaScript heap out of memory` crash. High-frequency polling of `/auth/get_vehicle_live_stream` (586 completions in ~2.3 minutes of captured logs) combined with concurrent `/auth/get_vehicle_report` (63 calls), `/auth/get_all_alerts` (97 calls), and `/auth/paged/get_all_alerts` (37 calls) drove sustained memory growth that V8 could not reclaim through mark-compact GC.

## Root Cause

The Node.js process hit the default V8 heap limit with no `--max-old-space-size` override. GC output captured immediately before the crash shows the heap was fully saturated and GC was ineffective:

```
[1:0xe8b7000]  7376697 ms: Scavenge (interleaved) 747.8 (763.8) -> 746.9 (765.8) MB, pooled: 0 MB,
               3.22 / 0.00 ms (average mu = 0.271, current mu = 0.172) allocation failure;
[1:0xe8b7000]  7377156 ms: Mark-Compact (reduce) 748.9 (765.8) -> 747.1 (763.1) MB, pooled: 0 MB,
               387.77 / 0.00 ms (average mu = 0.221, current mu ...) 

FATAL ERROR: Ineffective mark-compacts near heap limit Allocation failed - JavaScript heap out of memory
```

Key indicators:
- **`mu = 0.172`** (mutator efficiency) — GC was spending 83% of CPU time collecting and only freeing ~1.8 MB per full mark-compact cycle. The heap was essentially unreclaimable.
- **Process uptime at crash: ~7377 seconds (~2.05 hours)** — the memory leak accumulated slowly before becoming fatal.
- The last application log line before GC output: `vehicle_controller | "Requesting vehicle report..."` — the `get_vehicle_report` call was in-flight at the moment of OOM.
- `/auth/get_vehicle_live_stream` fired 586 times in the ~2.3-minute log window (~4.2 req/sec sustained), likely holding large vehicle data sets across concurrent requests without adequate release.

## Affected API / Service

Primary pressure endpoints (by call count in the 2.3-minute window):

| Endpoint | Calls | Notes |
|---|---|---|
| `/auth/get_vehicle_live_stream` | 586 | ~4.2 req/sec; highest volume |
| `/auth/get_all_alerts` | 97 | Returns unbounded alert sets |
| `/auth/get_vehicle_list` | 135 | Full list responses |
| `/auth/get_vehicle_report` | 63 | In-flight at time of crash |
| `/auth/paged/get_all_alerts` | 37 | Pagination variant |
| `/bsj/webhook/alerts_v2` | 30 | Several took 1100–1620ms (large ADAS payloads with video/image file lists) |

The `vehicle_controller` was executing `get_vehicle_report` at the exact moment of OOM (last structured log line before the GC dump).

## Cascade Effects

- **Pod restarted once** (Restarts: 1) — Kubernetes OOMKilled and restarted the container, causing a service gap for all endpoints on this pod.
- **In-flight requests dropped** — all ~586+ concurrent live-stream pollers and any pending report/alert requests at the moment of kill received no response.
- **No DB connection drain logged** — no explicit connection pool exhaustion was logged in the captured window, but abrupt process termination without graceful shutdown may have left orphaned PostgreSQL/MongoDB connections depending on pool configuration.
- **Firebase token verification was already failing at high rate** (dozens of `firebase_verify_token_failed` per minute for mismatched `aud` claims — `gpstrack-2` tokens hitting a `fleettrack-app` project verifier) — these errors were not the crash cause but add CPU/async overhead that compounds memory pressure.

## Recommended Fix

**1. Set an explicit Node.js heap limit in the Deployment manifest:**
```yaml
# k8s deployment spec — containers[].args or command
args: ["--max-old-space-size=512"]
# Or via env var if using the node wrapper:
env:
  - name: NODE_OPTIONS
    value: "--max-old-space-size=512"
```
Match this to actual container memory limits (e.g. if `resources.limits.memory: 768Mi`, set `--max-old-space-size=512` to leave headroom for native/non-heap allocations). Without this, V8 defaults to a dynamic limit that can grow until the container is OOMKilled.

**2. Identify the object accumulation in `get_vehicle_live_stream` and `get_vehicle_report`:**
- Take a heap snapshot in staging under load (`node --inspect`, then `v8.writeHeapSnapshot()` in a diagnostic endpoint) and look for retained `VehicleData`/`AlertData` arrays or socket/SSE response objects that are not being released.
- Check whether the live-stream endpoint holds references (e.g. event emitters, intervals, cached results) across the ~2.05-hour window without clearing them.

**3. Add a liveness probe with memory threshold or use `--heapsnapshot-near-heap-limit=1` to capture a heap snapshot before OOM instead of crashing blind:**
```yaml
env:
  - name: NODE_OPTIONS
    value: "--max-old-space-size=512 --heapsnapshot-near-heap-limit=1"
```
This writes a `.heapsnapshot` file to disk before the fatal crash, giving you a concrete object graph to diagnose the root leak.

**4. Fix the Firebase `aud` mismatch for `gpstrack-2` tokens:** Users with `gpstrack-2` Firebase tokens are hitting the `fleettrack-app` project verifier and then falling through to the `gpstrack-1`/`gpstrack-2` fallback verifiers — every such request runs 2–3 JWT verifications instead of 1, adding async work and temporary object allocation pressure.

---

## Raw Log File
`/Users/srisudhan/workspace/shellScripts/crashed_pod_analysis/tmp_logs/fcp-deploy-5d7b56db5c-nsvch_2026-08-12_18-19-41.log`
