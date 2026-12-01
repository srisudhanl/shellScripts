# GPS Server — Source Code Guide

---

## What This Server Does

The GPS server is the part of the system that physically talks to GPS tracking devices installed in vehicles. Each GPS device maintains a permanent TCP connection to this server and streams its location, speed, ignition state, and sensor readings as raw binary data. The GPS server decodes that binary data, saves it to the database, and forwards it to the app server. It also receives commands from the app server (like "lock the vehicle" or "set geofence") and delivers them back to the device over the same TCP connection. It does not handle any Flutter app traffic directly — that is the app server's job.

---

## How the Server Starts

File: `src/server.ts`

1. **Connect to MongoDB** — imports `mongoImports.ts` which registers all database models and connects.
2. **Run one-time services** — `one_time_service.ts` executes startup-only tasks.
3. **Start post-process service** — `post_process_service.ts` is loaded so it is ready to handle parsed GPS data.
4. **Start 40+ TCP servers** — one for each GPS device protocol. Examples:
   - `port_a_server` — Concox devices
   - `port_b_server`, `port_c_server` ... `port_zulu_server`
   - `portable_tracker_server`, `escort_fmb_server`, `rosmerta_server`, `atlanta_ais140_server`
   - Each one opens a dedicated TCP port and waits for device connections.
5. **Start HTTP API server** — `initApiServer()` opens an HTTP port for internal commands (not used by Flutter app).
6. **Connect GPS gateway** (old system, disabled in production) — `connectToGPSGateway()` connects to a legacy relay. Controlled by `ENABLE_OLD_GATEWAY_SYSTEM` flag.
7. **Start RabbitMQ** (if `ENABLE_RABBIT_MQ_SYSTEM` is true):
   - `gpsDataProducer.initInstance()` — ready to publish GPS data to app server.
   - `deviceCommandResponseProducer.initInstance()` — ready to publish device responses back to app server.
   - `deviceCommandConsumer.initInstance()` — starts listening for commands from app server.
8. **Start remote config** — `RemoteConfigConsumer.initRemoteConfig()` pulls live config updates.
9. **Global error handlers** — `process.on('uncaughtException')` and `process.on('unhandledRejection')` catch any unhandled errors and log them. Errors from hex parsing (out-of-bound reads) are silently ignored since they are expected for malformed device packets.

---

## The Multi-Protocol Architecture

GPS devices are made by dozens of different manufacturers. Each manufacturer uses a different binary format (called a **protocol**) for their data. There is no universal standard.

To handle this, the GPS server opens a separate TCP port for each device type. A Concox device connects to port A. A Teltonika FMB device connects to port B. A Rosmerta device connects to port R. And so on.

**Why separate ports?**  
Because when raw bytes arrive, there is no header saying "I am a Concox device." The server must already know the protocol to decode the bytes. By dedicating a port per protocol, the server knows which parser to use the moment bytes arrive.

**How a device connects:**

1. The GPS device is manufactured with a server IP and port hardcoded or configured via SMS.
2. On power-up, the device opens a TCP connection to that IP and port.
3. The GPS server's `net.createServer()` on that port accepts the connection.
4. The device is assigned a `socket.id` (a unique identifier for this connection).
5. The device sends periodic data packets (every 30–60 seconds, or on ignition events).
6. The server reads the raw bytes from `socket.data`, converts them to a hex string, and passes them to the matching parser.
7. The connection stays open permanently. The device and server exchange data on the same socket for hours or days.

---

## How GPS Data Flows

When a vehicle moves, this is what happens from the device to the database:

```
GPS Device (physical hardware in vehicle)
    │  sends raw binary bytes over TCP
    ▼
BaseServer.socket.data event fires
    │  converts bytes to hex string
    ▼
Parser (e.g. port_a_parser.ts)
    │  decodes hex → structured object: { deviceId, lat, lng, speed, ignition, timestamp, ... }
    ▼
PostProcess.asyncProcessParsedData(parsed)
    │
    ├─ Checks: is data valid? is it a duplicate? is it historical?
    │
    ├─ GpsMongo.insertMany(parsed)         → saves to MongoDB (full GPS history)
    │
    ├─ LastGpsMongo.findOneAndUpdate(...)  → updates last known position
    │
    ├─ Round-robin ID assigned             → distributes to alert servers evenly
    │
    └─ globalEventController.emit(gpsData, gpsPair)
            │
            ▼
       gpsDataProducer picks it up
            │  publishes to RabbitMQ (fanout exchange)
            ▼
       App server receives it
            │  serves it to Flutter app on /auth/get_vehicle_live_stream
```

**Historical data:** If the device was in a dead zone and uploads old packets when it reconnects, `isHistoricalData = true`. The server saves it to GPS history but does NOT overwrite the last known position. That prevents a vehicle's current location from jumping back to where it was hours ago.

---

## How Device Commands Flow

When a user taps "send command" in the Flutter app:

```
App server receives POST /api/send_cmd
    │  emits deviceCommand on its Global Event Controller
    ▼
App server's Device Command Producer
    │  publishes to RabbitMQ (routing key: deviceCommand)
    ▼
GPS server's Device Command Consumer receives the message
    │  emits deviceCommand on GPS server's Global Event Controller
    ▼
The correct TCP server is listening for deviceCommand events
    │  writes command bytes down the TCP socket to the physical device
    ▼
GPS Device receives command bytes
    │  processes the command (e.g. locks engine relay)
    │  sends back an acknowledgement over the same TCP socket
    ▼
GPS server TCP server reads the response bytes
    │  parses them
    │  emits deviceCommandResponse on GPS server's Global Event Controller
    ▼
Device Command Response Producer picks it up
    │  publishes to RabbitMQ (routing key: deviceCommandResponse)
    ▼
App server's Device Command Response Consumer receives it
    │  emits deviceCommandResponse on app server's Global Event Controller
    ▼
The HTTP handler's listener fires
    │  sends response back to Flutter app
```

---

## RabbitMQ in the GPS Server

**RabbitMQ** is a message queue — a post office between the GPS server and the app server. Neither server calls the other directly. They both talk through RabbitMQ.

The GPS server has three RabbitMQ roles:

### 1. GPS Data Producer
**File:** `src/service/rabbitmq/gpsdata_producer.ts`

- After post-processing, publishes parsed GPS data to RabbitMQ.
- Uses a **fanout exchange** (`fleettrackFanoutExchange2`) — this broadcasts to all subscribers, not just one.
- The app server and alert servers all receive every GPS update.

### 2. Device Command Consumer
**File:** `src/service/rabbitmq/device_command_consumer.ts`

- Subscribed to routing key `deviceCommand`.
- When the app server publishes a command, this consumer receives it.
- Emits `deviceCommand` on the GPS server's local Global Event Controller.
- The TCP server that manages that device's connection listens for this event and writes the command bytes to the device.

### 3. Device Command Response Producer
**File:** `src/service/rabbitmq/device_command_response_producer.ts`

- Listens for `deviceCommandResponse` events on the GPS server's Global Event Controller.
- When a device sends back a response, this producer publishes it to RabbitMQ (routing key: `deviceCommandResponse`).
- The app server's consumer receives it and completes the HTTP request.

---

## The Dormant Bug in api_controller.ts

**File:** `src/functions/api_controller.ts`

This file contains the same dangerous pattern that crashed the app server — but it is currently **commented out**. Look at this code:

```ts
// globalEventController.emit(GlobalEventType.deviceCommand, data);   ← COMMENTED OUT
// globalEventController.on(GlobalEventType.deviceCommandResponse, ...); ← COMMENTED OUT

globalEventController.emit(GlobalEventType.apiCommand, data);           // ← active
globalEventController.on(GlobalEventType.apiCommandResponse, ...);      // ← active, adds listener per request
```

The active lines use `apiCommand` and `apiCommandResponse` events. Currently, **nothing in the codebase emits `apiCommandResponse`**. So when a command is sent through this path:
- The listener is registered.
- Nothing ever fires it.
- The 15s timeout fires, cleans up the listener, and returns a timeout error.

This is safe only because there is no traffic on `apiCommandResponse`. The moment any code starts emitting that event under load, this will crash identically to the app server crash — same pattern, same result.

The risk is invisible right now because:
- The dangerous `deviceCommandResponse` lines are commented out.
- But the per-request `.on(...)` call is still there for `apiCommandResponse`.
- `setMaxListeners(0)` suppresses any warning.

**This needs to be fixed before `apiCommandResponse` gets any consumers.**

---

## The Global Event Controller

**File:** `src/functions/global_event_controller.ts`

This is an **identical copy** of the app server's `global_event_controller.ts`. Same code, same `setMaxListeners(0)`, same event names.

It is a single shared **EventEmitter** for the entire GPS server. Think of it as an internal intercom system — any part of the GPS server can post a message, and any part that is listening gets it instantly.

It exists so that the TCP servers (which receive raw device data) and the RabbitMQ producers/consumers (which talk to the outside world) do not need to know about each other directly. They just emit and listen on this shared intercom.

**The `setMaxListeners(0)` line** disables Node.js's built-in warning that fires when too many listeners pile up on one event. That warning is a safety net — disabling it removes the only automatic signal of a listener leak.

---

## File Map

| File / Directory | What it does |
|---|---|
| `src/server.ts` | Entry point — starts all TCP servers, RabbitMQ, API server |
| `src/server/base_server.ts` | Base TCP socket server — used by all 40+ device servers |
| `src/server/port_a_server.ts` ... `port_zulu_server.ts` | One TCP server per GPS device protocol |
| `src/parser/` | 40+ parsers — each converts one device's binary format to a structured object |
| `src/service/post_process_service.ts` | Saves parsed GPS data to DB, emits to RabbitMQ |
| `src/service/post_process_util.ts` | Helper calculations for post-processing (odometer, geofence, etc.) |
| `src/service/rabbitmq/gpsdata_producer.ts` | Publishes GPS data to app server via RabbitMQ |
| `src/service/rabbitmq/device_command_consumer.ts` | Receives commands from app server via RabbitMQ |
| `src/service/rabbitmq/device_command_response_producer.ts` | Publishes device responses back to app server via RabbitMQ |
| `src/service/rabbitmq/base_rabbit_mq.ts` | Base class for all RabbitMQ producers/consumers (shared with app server) |
| `src/functions/global_event_controller.ts` | Singleton EventEmitter for internal GPS server communication |
| `src/functions/api_controller.ts` | HTTP handler for internal API — contains the dormant bug |
| `src/functions/api_routes.ts` | HTTP routes for the internal API server |
| `src/functions/log_service.ts` | Structured logging |
| `src/functions/my_constant.ts` | Feature flags — `ENABLE_RABBIT_MQ_SYSTEM`, `ENABLE_OLD_GATEWAY_SYSTEM`, etc. |
| `src/functions/mongoImports.ts` | MongoDB connection and model registration |
| `src/functions/current_config.ts` | Environment config (ports, DB URLs, feature flags) |
| `src/mongo_models/gps_data_model.ts` | MongoDB model for full GPS history |
| `src/mongo_models/last_gps_data_model.ts` | MongoDB model for last known position per device |
| `src/service/remote_config/remote_config_consumer.ts` | Pulls live config from RabbitMQ — enables per-device logging without restart |
| `src/gps_gateway_controller.ts` | Old gateway relay system — disabled in production |
