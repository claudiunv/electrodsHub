# ElectrodsHub wire protocol (v0.1.0)

Everything between modules, the hub and clients travels over NNG
(nanomsg-next-gen, tested with libnng 1.11.0). There are exactly two channels:

| Channel | NNG pattern | Purpose |
|---|---|---|
| control | `req0` ↔ `rep0` | one JSON request, one JSON reply |
| data | `pub0` ↔ `sub0` | stream of `<topic> <json>` messages |

All messages are UTF-8. NNG transports (`tcp://`, `ipc://`, `inproc://`, ...) are
free to mix; the defaults are loopback TCP.

## Default endpoints

| Endpoint | Default | Owner of the socket |
|---|---|---|
| client control | `tcp://127.0.0.1:5555` | `biomon-server` (`rep0`, listens) |
| client data | `tcp://127.0.0.1:5556` | `biomon-server` (`pub0`, listens) |
| `tgam` module control | `tcp://127.0.0.1:5561` | `biomon-tgam` (`rep0`, listens) |
| `tgam` module data | `tcp://127.0.0.1:5560` | `biomon-tgam` (`pub0`, listens) |
| `mock` module control | `tcp://127.0.0.1:5571` | `biomon-mock-module` (`rep0`, listens) |
| `mock` module data | `tcp://127.0.0.1:5570` | `biomon-mock-module` (`pub0`, listens) |

Every endpoint is configurable on the command line (see the README).

## Client → server control API

Send a JSON object to the server's `rep0` socket. Unknown fields are ignored; omitted
fields get defaults.

### Request

| Field | Type | Default | Meaning |
|---|---|---|---|
| `cmd` | string | — | command name (required) |
| `module` | string | `""` | target module id |
| `port` | string | `""` | serial port override for `module.connect` |
| `req_url` | string | `""` | module control endpoint for `module.attach` |
| `pub_url` | string | `""` | module data endpoint for `module.attach` |
| `kind` | string | `"eeg"` | module kind for `module.attach` (`eeg`, `ecg`, `emg`, ...) |
| `device` | string | `"unknown"` | device label for `module.attach` |
| `headset_id` | string | `""` | `module.connect` only: 2-byte global headset id for a MindWave RF dongle (`"0x0505"`); empty or `auto` = auto-connect to any headset |

### Response

Every reply has the same shape (empty / `null` values for unused fields):

```json
{
  "ok": true,
  "cmd": "module.connect",
  "server": "",
  "version": "",
  "module": "tgam",
  "error": "",
  "modules": [],
  "status": {
    "module": "tgam",
    "kind": "eeg",
    "device": "tgam_eeg",
    "state": "connected",
    "skin_contact": true,
    "poor_signal": 0,
    "port": "/dev/ttyUSB0",
    "headset_id": "0x0505",
    "message": "",
    "ts_ms": 1798688724365
  },
  "signals": []
}
```

| Field | Type | Meaning |
|---|---|---|
| `ok` | bool | command succeeded |
| `cmd` | string | echo of the request command |
| `server` | string | `"biomon-server"` (set by `hello`) |
| `version` | string | protocol/server version (set by `hello`) |
| `module` | string | module the reply is about |
| `error` | string | human readable error when `ok` is `false` |
| `modules` | array of `ModuleInfo` | set by `module.list` |
| `status` | `ModuleStatus` or `null` | current module status where relevant |
| `signals` | array of string | set by `signal.list` |

### Commands

| `cmd` | Request fields | Reply | Notes |
|---|---|---|---|
| `ping` | — | `ok: true` | liveness check |
| `hello` | — | `ok: true`, `server`, `version` | server identity |
| `module.list` | — | `modules: [ModuleInfo]` | queries every attached module for live status; an unreachable module is listed with `online: false` and its last cached state |
| `module.status` | `module` | `status` | live status of one module |
| `module.connect` | `module`, optional `port`, optional `headset_id` | `ok`, `status` | opens the device; with an RF dongle it starts the RF search (`status.state == "searching"`). On failure `ok: false`, `error`, `status.state == "error"` |
| `module.disconnect` | `module` | `ok`, `status` | closes the device; state becomes `disconnected` |
| `module.attach` | `module`, `req_url`, `pub_url`, optional `kind`, `device` | `ok`, `status` | attaches a module to the running hub (subscribes to its pub endpoint, queries its status once) |
| `module.detach` | `module` | `ok` | detaches a module from the hub and closes its subscription |
| `signal.list` | `module` | `signals: [string]` | signal names the module publishes |

Errors:
* malformed JSON → `ok: false`, `error: "invalid JSON request"`
* unknown `cmd` → `ok: false`, `error: "unknown command: <cmd>"`
* `module` missing → `ok: false`, `error: "module is required"`
* unknown module id → `ok: false`, `error: "unknown module: <id>"`
* module unreachable → `ok: false`, `error` from the NNG attempt (e.g. `cannot dial ...`)

### `ModuleInfo`

```json
{
  "module": "tgam",
  "kind": "eeg",
  "device": "tgam_eeg",
  "online": true,
  "state": "disconnected",
  "skin_contact": false,
  "poor_signal": 0,
  "port": "/dev/ttyUSB0",
  "headset_id": "",
  "message": "",
  "req_url": "tcp://127.0.0.1:5561",
  "pub_url": "tcp://127.0.0.1:5560",
  "signals": ["attention", "meditation", "eeg", "delta", "..."]
}
```

`online` is `true` when the module process answered its control socket (or the hub has
received data from it) and `false` when it could not be reached.

### Examples

```sh
./build/biomon-probe hello
./build/biomon-probe list
./build/biomon-probe status tgam
./build/biomon-probe connect tgam
./build/biomon-probe connect tgam "" 0x0505
./build/biomon-probe send '{"cmd":"module.connect","module":"tgam","headset_id":"0x0505"}'
./build/biomon-probe signals tgam
./build/biomon-probe attach ecg1 tcp://127.0.0.1:5581 tcp://127.0.0.1:5580 ecg acme_ecg
./build/biomon-probe detach ecg1
./build/biomon-probe send '{"cmd":"ping"}'
```

## Server → module control API

The hub speaks the same request/reply shape to each module's `rep0` socket. The module
answers with a `ModuleReply`:

```json
{
  "ok": true,
  "module": "tgam",
  "kind": "eeg",
  "device": "tgam_eeg",
  "state": "connected",
  "skin_contact": true,
  "poor_signal": 0,
  "port": "/dev/ttyUSB0",
  "headset_id": "0x0505",
  "message": "",
  "error": "",
  "signals": ["attention", "meditation", "eeg", "delta", "..."],
  "ts_ms": 1798688724365
}
```

| `cmd` | Fields | Effect |
|---|---|---|
| `hello` | — | module identity and signal list |
| `status` | — | current state without changing anything |
| `module.connect` | optional `port`, optional `headset_id` | configure + open the device, reset decoder, start streaming or RF search, publish status |
| `module.disconnect` | — | send the RF disconnect command when applicable, close the device, state `disconnected`, publish status |

The hub uses a short send timeout (300 ms) and a longer reply timeout (up to 3 s for
connect, which runs `stty` and `open`).

## Data stream

### Message format

Each NNG message is:

```
<topic> <json payload>
```

where the topic is

```
biomon/<module-id>/<signal>
```

The space after the topic separates it from the JSON payload. Subscribers can use NNG topic
prefixes: `biomon/` receives everything, `biomon/mindwave/` receives every signal of the
mindwave module, `biomon/mindwave/attention` receives only attention.

The hub re-publishes each module message **verbatim** on its own `pub0` socket, so clients
only need to connect to the hub.

### MindWave signals

| Signal | Payload |
|---|---|
| `attention` | `{"v": 78, "ts_ms": 1798688724371}` |
| `meditation` | `{"v": 64, "ts_ms": 1798688724371}` |
| `eeg` | `{"module":"tgam","ts_ms":..,"delta":..,"theta":..,"alpha_low":..,"alpha_high":..,"beta_low":..,"beta_high":..,"gamma_low":..,"gamma_high":..}` |
| `delta`, `theta`, `alpha_low`, `alpha_high`, `beta_low`, `beta_high`, `gamma_low`, `gamma_high` | `{"v": 178430, "ts_ms": ..}` (aliases of the band values carried by the combined `eeg` message; set once per EEG power frame, about 1 Hz) |
| `blink` | `{"v": 160, "ts_ms": ..}` |
| `raw` | `{"v": -12, "ts_ms": ..}` (signed 16-bit sample, about 512 Hz) |
| `poor_signal` | `{"v": 0, "ts_ms": ..}` (0 = good contact ... 200 = no skin contact) |
| `status` | `ModuleStatus` (see below) |

### `ModuleStatus`

```json
{
  "module": "tgam",
  "kind": "eeg",
  "device": "tgam_eeg",
  "state": "connected",
  "skin_contact": true,
  "poor_signal": 0,
  "port": "/dev/ttyUSB0",
  "headset_id": "0x0505",
  "message": "",
  "ts_ms": 1798688724365
}
```

`state` values:

| State | Meaning |
|---|---|
| `disconnected` | device is not open (initial state, or after `module.disconnect`, or the dongle reported the headset disconnected) |
| `searching` | the RF dongle is scanning for the headset (`0xC2`/`0xC0` sent, waiting for `0xD0`), or the module is waiting for dongle status rows |
| `connected` | headset connected and skin contact present (last poor signal < 200) |
| `no_contact` | headset connected, but headset reports no skin contact (poor signal = 200) |
| `error` | last connect/read/RF attempt failed; `message` explains why (e.g. `headset not found`, `dongle denied the request`, `stty failed ...`) |

`skin_contact` is `true` exactly when the last poor-signal value was below 200. A status
message is published when:

* the module starts (initial `disconnected`),
* `module.connect` succeeds or fails,
* `module.disconnect` is handled,
* the poor-signal value crosses the 0/200 skin-contact boundary (state `connected` ↔
  `no_contact`),
* a serial read error closes the device (`error`).

Clients should query `module.status`/`module.list` after connecting (status messages are not
retained by NNG pub/sub) and then rely on `status` messages for changes.

### TGAM1 → signal mapping (MindWave)

The MindWave RF-USB dongle exposes a USB-UART at **115200 8N1** (`/dev/ttyUSB0`); a direct
ThinkGear/Bluetooth SPP headset uses **57600 8N1** (`/dev/rfcomm0`). Both produce
ThinkGear frames `0xAA 0xAA <plength> <payload> <checksum>` with
`checksum = ~(sum(payload)) & 0xFF` and `plength` in `1..169`. The payload is a sequence
of data rows (DataRow format: `CODE VALUE` for codes `< 0x80`, `CODE VLENGTH VALUE...` for
codes `>= 0x80`; leading `0x55` bytes raise the extended code level):

| Row code | Length | Meaning | Protocol signal |
|---|---|---|---|
| `0x02` | 2 | poor signal quality 0..200 (200 = no skin contact) | `poor_signal` + `status` |
| `0x04` | 2 | attention eSense 0..100 | `attention` |
| `0x05` | 2 | meditation eSense 0..100 | `meditation` |
| `0x16` | 2 | blink strength 0..255 | `blink` |
| `0x80` | 4 | raw wave: VLENGTH `0x02` + signed 16-bit big-endian | `raw` |
| `0x83` | 26 | EEG power: VLENGTH `0x18` + 8 × 24-bit big-endian | `eeg` + 8 band aliases |
| `0xD0` | 4 | RF dongle: headset connected + 2-byte headset id | `status` (`connected`, `headset_id`) |
| `0xD1` | 2 or 4 | RF dongle: headset not found (+ 2-byte id, or none for auto-connect) | `status` (`error`) |
| `0xD2` | 4 | RF dongle: headset disconnected + 2-byte headset id | `status` (`disconnected`) |
| `0xD3` | 2 | RF dongle: request denied | `status` (`error`) |
| `0xD4` | 3 | RF dongle: standby/scan mode (`0x00` standby, `0x01` searching) | drives RF auto-connect |

EEG band order in `0x83`: delta, theta, alpha low, alpha high, beta low, beta high,
gamma low, gamma high.

Unknown data rows are skipped using their VLENGTH byte so later rows in the same payload
still decode; a frame with a bad checksum is dropped and the decoder resynchronises on the
next `0xAA 0xAA`.

### MindWave RF-USB dongle (RF handshake)

The RF dongle sits between the USB serial port and the headset. Commands are written to
the serial port as plain bytes (no sync, no checksum):

| Command | Bytes | Meaning |
|---|---|---|
| Request "Connect" | `0xC0 <id hi> <id lo>` | connect to a specific global headset id |
| Request "Disconnect" | `0xC1` | disconnect from any connected headset |
| Request "Auto-connect" | `0xC2` | search for any headset for 10 seconds |

Dongle status arrives inside normal TGAM frames as rows `0xD0..0xD4` (see the table
above). The dongle sends a `0xD4` row every second while in standby or while searching.

`biomon-tgam --rf <mode>` controls how the module uses these commands:

| Mode | Behaviour |
|---|---|
| `auto` (default) | The module opens the port, waits up to 2 s for a dongle status row (`0xD4`). On the first dongle row it sends `0xC2` (or `0xC0 hi lo` when `headset_id` was requested) exactly once. If ordinary TGAM data arrives first (direct headset or a dongle that was already connected), no RF command is ever sent. Ordinary TGAM data after the 2 s grace period is treated as a direct headset. |
| `on` | Sends `0xC2`/`0xC0 hi lo` immediately on connect; sends `0xC1` on disconnect. Use for a known RF dongle. |
| `off` | Never sends RF commands; for direct ThinkGear serial / Bluetooth SPP headsets (57600 baud). |

Status changes driven by the dongle:

* `0xD4 0x00` (standby) or `0xD4 0x01` (scanning) with no handshake sent yet → the module
  sends the RF connect command and moves to `searching`.
* `0xD0 0x02 <id>` → `connected`, `headset_id` set (e.g. `0x0505`).
* `0xD1 ...` → `error`, `message` = `headset not found` (with id when present).
* `0xD2 0x02 <id>` → `disconnected`, `message` = `headset disconnected`.
* `0xD3 0x00` → `error`, `message` = `dongle denied the request`.

Note on the NeuroSky "MindWave Dongle Communication Protocol" app note (May 24, 2011):
the two `0xD1` example packets it prints carry checksums (`0xF2`, `0xD9`) that do not match
`~(sum(payload)) & 0xFF` (`0x22`, `0x2E`). The module's decoder enforces the checksum as
specified by the ThinkGear protocol, so those two literal examples are rejected.

## Extending to ECG / EMG

A module of any `kind` follows the same contract: listen with `rep0` + `pub0`, answer
`hello`/`status`/`module.connect`/`module.disconnect`, and publish `biomon/<id>/<signal>`
messages. For example an ECG module might publish:

```
biomon/ecg/heart_rate {"v": 72, "ts_ms": ...}
biomon/ecg/rr_ms {"v": 833, "ts_ms": ...}
biomon/ecg/raw {"v": 512, "ts_ms": ...}
biomon/ecg/status {"module":"ecg", ...}
```

Attach it at startup:

```sh
./build/biomon-server --module ecg1:req=tcp://127.0.0.1:5581,pub=tcp://127.0.0.1:5580
```

or at runtime while the hub is running:

```sh
./build/biomon-probe attach ecg1 tcp://127.0.0.1:5581 tcp://127.0.0.1:5580 ecg acme_ecg
./build/biomon-probe detach ecg1
```

## Legal, Trademarks & Non-Medical Notice

* **License:** Mozilla Public License Version 2.0 (`MPL-2.0`) — see `../LICENSE` and `../NOTICE`.
* **Trademarks:** NeuroSky® is a registered trademark of NeuroSky, Inc. MindWave™,
  MindWave Mobile™, ThinkGear™, and eSense™ are trademarks of NeuroSky, Inc. ElectrodsHub
  is an independent open-source project and is not affiliated with, endorsed by, or
  sponsored by NeuroSky, Inc.
* **Non-Medical Disclaimer:** This protocol and reference software are for research,
  education, wellness, and entertainment only — not for medical, diagnostic, therapeutic,
  life-support, or safety-critical systems.
