# App Server — Source Code Guide

---

## What This Server Does

The app server is the main backend that the Flutter mobile app talks to. When a user opens the fleet tracking app, checks vehicle locations, downloads reports, or sends a remote command to a GPS device — all of that goes through this server. It is a Node.js HTTP server built with Express. It also connects to RabbitMQ (a message queue) to send commands to GPS devices and receive their responses. It runs as 6 identical copies (pods) on Kubernetes in production.

---

## How the Server Starts

File: `src/app/app_server.ts`

1. **Load config** — reads environment (production vs staging), port number, and database URLs from `my_secret/current_config`.
2. **Start TensorFlow** — `initTensorFlowPlayground()` runs an optional ML module.
3. **Set up middleware** — Express layers that run on every request, in order:
   - **Compression** — shrinks the HTTP response to save bandwidth.
   - **Body parser** — reads JSON and form data from the request body (up to 10 MB).
   - **CORS** — allows the Flutter app (running from a different origin) to call this server.
   - **RequestTracker** — records every in-flight request so we can see what is stuck at any moment. This is what produces the `active_request_track` dump in crash logs.
   - **Double-send prevention** — wraps `res.send` to silently ignore a second call. Prevents "headers already sent" errors.
   - **Response time logger** — measures how long each request took. If it takes more than 3 seconds, logs it as a slow API. `/api/send_cmd` is excluded from this check because it intentionally waits up to 15 seconds.
4. **Register routes** — four groups of URL handlers are attached: `productionRoutes`, `adminRoutes`, `apiRoutes`, `erpRoutes`.
5. **Start listening** — `app.listen(port)` opens the HTTP port.
6. **Connect RabbitMQ** (production only) — starts `deviceCommandProducer` and `deviceCommandResponseConsumer` so the server can send/receive GPS device commands via the message queue.
7. **Remote config** — starts `RemoteConfigConsumer` which pulls live configuration updates without a restart.

---

## How an HTTP Request Flows

Think of Express middleware as a series of checkpoints. Every request passes through all of them before reaching the actual handler.

```
Flutter App
    │
    ▼
[1] Compression middleware      — decompresses incoming, will compress outgoing
[2] Body parser                 — parses JSON body into req.body
[3] CORS                        — adds headers to allow cross-origin calls
[4] RequestTracker              — logs request start; marks it done when response is sent
[5] Double-send guard           — wraps res.send
[6] Response time logger        — starts a timer
    │
    ▼
Route handler (e.g. DeviceCommandController.ioSendCmd)
    │
    ▼
res.json(result)                — sends response back to Flutter app
[6] Response time logger fires  — logs elapsed ms
[4] RequestTracker removes it   — marks request as complete
```

---

## How Send Command Works

This is the full journey when a user taps "Send Command" in the Flutter app (e.g. to lock a vehicle or set a parameter on the GPS device).

**File:** `src/app/service/rabbitmq/device_command_controller.ts`  
**Route:** `POST /api/send_cmd`

1. **Flutter app** sends a POST request with `command` and `gpsData` (which includes `deviceId`).
2. **ApiCredentials middleware** checks the token. If invalid, returns 401.
3. **`ioSendCmd`** runs:
   - Registers a listener on the **Global Event Controller** for the `deviceCommandResponse` event.
   - Emits a `deviceCommand` event on the Global Event Controller.
4. **Device Command Producer** is listening for `deviceCommand` events. It picks this up and publishes the command to **RabbitMQ** (exchange: `fleettrackDirectExchange2`, routing key: `deviceCommand`).
5. **GPS server** has a `deviceCommandConsumer` subscribed to that routing key. It receives the message and emits `deviceCommand` internally.
6. **The matching TCP server** on the GPS server receives this internal event and writes the command bytes down the TCP socket to the physical GPS device.
7. **The GPS device** processes the command and sends a response back over the same TCP connection.
8. **GPS server TCP server** reads the response bytes, parses them, and emits `deviceCommandResponse` internally.
9. **Device Command Response Producer** on the GPS server picks up this event and publishes it back to **RabbitMQ** (routing key: `deviceCommandResponse`).
10. **App server's `deviceCommandResponseConsumer`** receives the message and emits `deviceCommandResponse` on the Global Event Controller.
11. **The listener registered in step 3** fires. It checks if `data.deviceId` matches the request's `deviceId`. If yes, it sends `res.json(result)` back to the Flutter app.
12. **If no response comes within 15 seconds** — a `setTimeout` fires, sends a timeout error to Flutter, and removes the listener.

---

## The Bug — Why It Crashes

**File:** `src/app/service/rabbitmq/device_command_controller.ts`

**The analogy:** Imagine a radio station (the Global Event Controller) that broadcasts every device response to all radios tuned in. Every `/api/send_cmd` request adds one new radio. Normally, each radio switches off after 15 seconds. But if the station is so busy broadcasting (344 radios all receiving the same signal) that it never has a quiet moment, the timer to switch off the radios never gets a chance to run. So the radios pile up forever.

**What actually happens in code:**

Every call to `/api/send_cmd` runs this:
```ts
globalEventController.on(GlobalEventType.deviceCommandResponse, emitDataToResponse);
```

This adds **one new listener** to the EventEmitter for every single request. It is never removed immediately — it relies on a `setTimeout` to clean up after 15 seconds.

The cleanup never runs because:
- 344 requests are stuck → 344 listeners on the same event.
- Every time ANY device sends a response, Node.js calls **all 344 listener functions** one by one.
- Most return early (`data.deviceId != deviceId`), but they still take time.
- The GC (garbage collector) also kicks in every ~388ms and freezes the event loop.
- Together, these leave no room in the event loop for `setTimeout` callbacks to run.
- So listeners never get removed. Each one holds a closure over `res`, `gpsData`, `result`, `deviceId` — all stuck in memory.
- After 78 minutes, 344 closures have eaten 748 MB of heap. GC can't free any of it because all objects are still referenced. The process is killed.

**The key evidence in the crash log:**

| Metric | Value |
|---|---|
| Stuck `/api/send_cmd` requests | 344 |
| Share of all stuck requests | 87% |
| Oldest stuck request | 78 minutes |
| Requests younger than 15s timeout | 0 — the timeout never fired for any of them |

---

## The Global Event Controller

**File:** `src/app/service/rabbitmq/global_event_controller.ts`

The **Global Event Controller** is a single shared **EventEmitter** — a built-in Node.js object that works like a notice board. Any part of the code can post a notice (emit an event), and any part that is watching (has registered a listener) gets notified instantly.

It is a singleton — created once and exported. Every file that imports it gets the same instance. This is intentional: it lets the HTTP handler and the RabbitMQ consumer communicate without knowing about each other directly.

**Events it carries:**

| Event name | Who emits | Who listens |
|---|---|---|
| `deviceCommand` | HTTP handler (send_cmd) | RabbitMQ producer (forwards to GPS server) |
| `deviceCommandResponse` | RabbitMQ consumer (response from GPS server) | HTTP handler (responds to Flutter app) |
| `gpsData` | Post-process service | Socket server (sends to live clients) |
| `apiCommand` | GPS server API controller | (no consumer currently) |
| `apiCommandResponse` | GPS server API controller | (no consumer currently) |

**Why `setMaxListeners(0)` is dangerous:**

Node.js has a built-in safety feature: if more than 10 listeners are registered on the same event, it prints a warning like:

```
MaxListenersExceededWarning: Possible EventEmitter memory leak detected.
11 deviceCommandResponse listeners added.
```

This warning exists precisely to catch the bug described above. `setMaxListeners(0)` disables this warning completely, removing the only automatic signal that something is wrong.

---

## RabbitMQ in the App Server

**RabbitMQ** is a message queue — a middleman that lets two separate server processes communicate without being directly connected. Think of it as a post office: the sender drops a letter, the post office holds it, the receiver picks it up when ready.

### Device Command Producer
**File:** `src/app/service/rabbitmq/device_command_producer.ts`

- Listens for `deviceCommand` events on the Global Event Controller.
- When one fires, wraps it in an `IEventMail` envelope and publishes it to RabbitMQ.
- Exchange: `fleettrackDirectExchange2` (direct exchange — delivers to specific routing key only).
- Routing key: `deviceCommand`.
- GPS server is subscribed to this routing key and picks it up.

### Device Command Response Consumer
**File:** `src/app/service/rabbitmq/device_command_response_consumer.ts`

- Subscribed to routing key `deviceCommandResponse`.
- When the GPS server publishes a device's response, this consumer receives it.
- Emits `deviceCommandResponse` on the Global Event Controller.
- That triggers all the listener functions registered by `/api/send_cmd` handlers.

### Why all 6 app server instances receive every response

Each consumer creates a queue with a unique name:
```ts
this.queueName = `${this.routingKey}_${new Date().toISOString()}`;
```

The queue is also `exclusive: true` — it belongs only to this instance.

On a **direct exchange**, RabbitMQ delivers a message to every queue bound to the routing key. Since each of the 6 instances has its own uniquely named queue, all 6 receive every device response.

The instance that handled the original HTTP request has the `deviceId` in its listener. The other 5 instances receive the message, their listeners check `data.deviceId`, find no match, and return early. No cross-instance coordination is needed.

---

## File Map

| File | What it does |
|---|---|
| `src/app/app_server.ts` | Entry point — starts Express, middleware, routes, RabbitMQ |
| `src/app/routes/api_routes.ts` | Defines all `/api/*` and `/gsheet/*` URL routes |
| `src/app/routes/production_routes.ts` | Auth-gated routes for the main Flutter app |
| `src/app/routes/admin_routes.ts` | Admin-only routes |
| `src/app/service/rabbitmq/device_command_controller.ts` | Handles `POST /api/send_cmd` — **the crashing code** |
| `src/app/service/rabbitmq/global_event_controller.ts` | Singleton EventEmitter shared across the app |
| `src/app/service/rabbitmq/device_command_producer.ts` | Forwards device commands to GPS server via RabbitMQ |
| `src/app/service/rabbitmq/device_command_response_consumer.ts` | Receives device responses from GPS server via RabbitMQ |
| `src/app/service/rabbitmq/base_rabbit_mq.ts` | Base class for all RabbitMQ producers/consumers |
| `src/app/util/request_tracker.ts` | Tracks all in-flight HTTP requests — produces `active_request_track` dump |
| `src/app/service/log_service.ts` | Structured logging to files and console |
| `src/app/service/one_time_service.ts` | Runs startup tasks once on boot |
| `src/app/service/remote_config/remote_config_consumer.ts` | Pulls live config updates via RabbitMQ |
| `src/app/functions/vehicle_controller.ts` | Handles vehicle data endpoints |
| `src/app/functions/user_controller.ts` | Handles user and auth endpoints |
| `src/app/mongo_imports.ts` | Connects to MongoDB and registers all Mongoose models |
| `src/app/my_secret/current_config.ts` | Environment config (DB URLs, ports, feature flags) |
