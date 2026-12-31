# ElectrodsHub

A decentralised biosignal gateway built in [Blood](https://github.com/anomalyco/blood)
on top of **nanomsg-next-gen (NNG)**.

> **Non-Medical & High-Risk Use Disclaimer:** ElectrodsHub and compatible consumer biosignal
> headsets are intended solely for **research, education, wellness, and entertainment**.
> They are **not medical devices** and must not be used for clinical diagnosis, patient
> monitoring, life-support systems, safety-critical controls, military or nuclear
> applications, or any environment where software or sensor failure could cause personal
> injury or death. See [NOTICE](NOTICE).

`biomon-server` is a small NNG hub: hardware modules attach over NNG (serial port, stream
decoder, hardware control), and any number of clients (a LÖVE game, a CLI probe, future
dashboards) consume the decoded signals and control the modules over the same transport.

The first hardware module (`biomon-tgam`) speaks the TGAM1 serial protocol and is compatible
with **NeuroSky® MindWave™** headsets: either via the **RF-USB dongle** (USB serial
`/dev/ttyUSB0`, 115200 8N1, RF connect/disconnect and dongle/headset status rows) or via
direct Bluetooth SPP (57600 8N1). The hub protocol is built for EEG, ECG and EMG modules
alike: each module advertises its `kind` (`eeg`, `ecg`, `emg`), its device identifier and
its signal list.

## Architecture

```
   TGAM1 + RF-USB dongle (115200 8N1)         future ECG / EMG modules
   or TGAM1 BT SPP headset (57600 8N1)                  | serial, ADC, ...
                  | USB serial (/dev/ttyUSB0)            |
                  v                                        v
      +---------------------+      +---------------------+
      |  biomon-tgam        |      |  any module speaking|
      |  - stty 115200 8N1  |      |  the module protocol|
      |  - TGAM1 + RF dongle|      |  (docs/protocol.md) |
      |  - NNG rep: control |      +---------------------+
      |  - NNG pub: signals |
      +---------------------+
                  |  pub/sub + req/rep (NNG)
                  v
      +------------------------------------------------------------+
      |                         biomon-server                      |
      |  - rep0  tcp://127.0.0.1:5555   client control (req/rep)   |
      |  - pub0  tcp://127.0.0.1:5556   client data    (pub/sub)   |
      |  - sub0  -> every module pub endpoint  (tcp/ipc/inproc/...)|
      |  - req0  -> every module rep endpoint                      |
      |  - module registry, status cache, verbatim re-publish      |
      +------------------------------------------------------------+
                             ^
                             |  NNG req/rep (control) + sub (data)
                             |
              +--------------+-------------------+
              |                                  |
      +------------------+      +------------------+
      | LÖVE 11.5 client |      | biomon-probe CLI |
      | LuaJIT FFI→libnng|      | one-shot commands|
      +------------------+      | or watch stream  |
                                +------------------+
```

Why a hub instead of a mesh: a client only needs one control socket and one data socket,
gets every module multiplexed on one stream, and modules stay independent processes that can
be started, restarted, or absent at any time (the hub reconnects automatically and still
answers with cached status, `online: false`).

## Repository layout

| Path | What |
|---|---|
| `workspace.blood` | Blood workspace (`pkgs/*`, `apps/*`) |
| `LICENSE` | Mozilla Public License Version 2.0 (MPL-2.0) |
| `NOTICE` | Trademark attribution, non-affiliation, non-medical disclaimer, third-party notices |
| `pkgs/nng/` | Blood FFI binding over libnng: pub/sub, req/rep, listen/dial, options, messages |
| `pkgs/protocol/` | Wire protocol: topics, JSON message types, constants, encode helpers |
| `pkgs/tgam/` | Clean-room TGAM1 byte-stream decoder + frame builder |
| `pkgs/serial/` | Serial port setup (`stty`) and non-blocking open |
| `pkgs/mock/` | Synthetic TGAM1-framed EEG generator for testing without hardware |
| `pkgs/module/` | Shared module runtime: NNG control socket, pub socket, state machine, publishing |
| `apps/server/` | `biomon-server` — the hub |
| `apps/tgam/` | `biomon-tgam` — TGAM1 serial/RF-dongle EEG module |
| `apps/mock-module/` | `biomon-mock-module` — synthetic EEG test module (`device: "synthetic_eeg_mock"`) |
| `apps/probe/` | `biomon-probe` — CLI client for control commands and stream watching |
| `clients/love/` | LÖVE 11.5 client: visualises signals, connects/disconnects modules |
| `tests/` | Lua client test + Python end-to-end tests (mock, PTY TGAM, RF dongle, LÖVE screenshot) |
| `docs/protocol.md` | Full wire protocol specification |

## Requirements

* **Blood 0.0.28+** (`blood --version`) with its standard library
* **libnng** development files (`libnng.so`, `/usr/include/nng/nng.h`) — tested with NNG 1.11.0
* Optional: **LÖVE 11.5** and **LuaJIT** for the client, **Python 3** for integration tests
* Optional: a TGAM1-compatible headset (such as NeuroSky® MindWave™ or MindWave Mobile™); without one use `biomon-mock-module`

## Build

```sh
make build
```

This runs:

```sh
blood build apps/server      -o build/biomon-server
blood build apps/tgam        -o build/biomon-tgam
blood build apps/mock-module -o build/biomon-mock-module
blood build apps/probe       -o build/biomon-probe
```

## Quick start (no headset, mock module)

Terminal 1 — the hub (defaults: control `tcp://127.0.0.1:5555`, data `tcp://127.0.0.1:5556`):

```sh
./build/biomon-server --verbose
```

Terminal 2 — a synthetic EEG mock module:

```sh
./build/biomon-mock-module
```

Terminal 3 — probe the control socket and watch the stream:

```sh
./build/biomon-probe list
./build/biomon-probe connect mock
./build/biomon-probe watch biomon/mock/ --seconds 3
./build/biomon-probe disconnect mock
```

Modules can also be attached to a running hub at runtime:

```sh
./build/biomon-probe attach mock tcp://127.0.0.1:5571 tcp://127.0.0.1:5570 eeg synthetic_eeg_mock
./build/biomon-probe detach mock
```

Sample output:

```
$ ./build/biomon-probe connect mock
{
  "ok": true,
  "cmd": "module.connect",
  "module": "mock",
  "error": "",
  "status": {
    "module": "mock",
    "kind": "eeg",
    "device": "synthetic_eeg_mock",
    "state": "connected",
    "skin_contact": true,
    "poor_signal": 0,
    "port": "mock://synthetic",
    ...
  },
  ...
}

$ ./build/biomon-probe watch biomon/mock/ --seconds 1
biomon/mock/poor_signal {"v":0,"ts_ms":...}
biomon/mock/attention {"v":68,"ts_ms":...}
biomon/mock/meditation {"v":74,"ts_ms":...}
biomon/mock/raw {"v":33,"ts_ms":...}
biomon/mock/eeg {"module":"mock","ts_ms":...,"delta":178430,...}
...
```

### LÖVE client

With the server and mock module running (and `connect mock` done), start:

```sh
love clients/love
```

The client opens a sub socket on `tcp://127.0.0.1:5556`, polls module status on
`tcp://127.0.0.1:5555` and shows:

* module list with **online/offline** and **state** (`connected`, `no_contact`, `searching`, `disconnected`, `error`)
* **skin contact** (YES/NO), poor-signal level, serial port and RF **headset id**
* **attention** and **meditation** gauges
* the eight **EEG power bands**: delta, theta, alpha low, alpha high, beta low, beta high,
  gamma low, gamma high
* **blink** counter/flash and the **raw waveform**
* a small *signal actions* demo (attention grows/warms an orb, meditation pulses a ring,
  blink flashes, attention/meditation ≥ 70 trigger actions)

Controls: click a module (or `1..9`, `Tab`), **Connect** (`c`), **Disconnect** (`d`),
refresh (`r`), `Esc` to quit.

Environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `BIOMON_CONTROL` | `tcp://127.0.0.1:5555` | server control socket |
| `BIOMON_DATA` | `tcp://127.0.0.1:5556` | server data socket |
| `BIOMON_PORT` | module default | serial port sent with `module.connect` |
| `BIOMON_SCREENSHOT` | unset | if set, save a PNG screenshot then quit (used by tests) |
| `BIOMON_SCREENSHOT_AT` | `2.5` | seconds before the screenshot |

See `clients/love/README.md` for the client file layout.

## With a TGAM1-compatible headset (NeuroSky® MindWave™ / MindWave Mobile™)

The `biomon-tgam` module supports both hardware variants:

| Variant | Serial device | Speed | RF handling |
|---|---|---|---|
| **RF-USB dongle** (default, e.g. MindWave™ RF) | `/dev/ttyUSB0` (USB serial, e.g. CH340/CP210x) | 115200 8N1 | `biomon-tgam` drives the dongle over USB serial and runs the RF handshake: sends `0xC2` auto-connect (or `0xC0 <id>`), reads `0xD0..0xD4` dongle/headset status rows |
| Direct Bluetooth SPP headset (e.g. MindWave Mobile™) | `/dev/rfcomm0` | 57600 8N1 | None - start the module with `--rf off` |

### Using the RF-USB dongle (115200 baud)

Plug the RF-USB dongle into a USB port. Linux exposes it as a serial
device, usually `/dev/ttyUSB0`:

```sh
ls -l /dev/ttyUSB0
# optional: grant access to your user
sudo usermod -aG dialout "$USER"    # then log out / in
```

Power the headset on, then start the hub and the hardware module:

```sh
./build/biomon-server --verbose
./build/biomon-tgam --port /dev/ttyUSB0          # 115200 baud and --rf auto are the defaults
```

Open the RF link and read data (another terminal):

```sh
./build/biomon-probe list
./build/biomon-probe connect tgam
./build/biomon-probe status tgam
./build/biomon-probe watch biomon/tgam/ --seconds 5
./build/biomon-probe disconnect tgam
```

`module.connect` starts the RF handshake:

1. The module opens `/dev/ttyUSB0` (`stty -F /dev/ttyUSB0 115200 raw -echo cs8 -cstopb -parenb -crtscts`,
   non-blocking read/write).
2. In the default `--rf auto` mode it waits for the dongle's status rows (`0xD4 0x01 0x00`
   standby, once per second). As soon as a dongle row arrives it sends `0xC2` (auto-connect,
   search any headset) and reports `state: searching`.
3. When the dongle finds the headset it sends `0xD0 0x02 <id hi> <id lo>`; the module reports
   `state: connected` and `headset_id: 0x0505` (the 2-byte global headset id).
4. The headset's TGAM rows then flow as signals (`attention`, `meditation`, `eeg`, bands,
   `blink`, `raw`, `poor_signal`, `status`). `poor_signal == 200` switches the state to
   `no_contact` and `skin_contact: false`; `0xD2` (headset disconnected) moves to
   `disconnected` with `message: "headset disconnected"`.
5. `disconnect` sends `0xC1` to the dongle and closes the port.

To request a specific headset id instead of auto-connect:

```sh
./build/biomon-probe connect tgam "" 0x0505
# or raw JSON:
./build/biomon-probe send '{"cmd":"module.connect","module":"tgam","headset_id":"0x0505"}'
```

The module then sends `0xC0 0x05 0x05` and reports `searching for headset 0x0505`.

RF mode selection (`--rf`):

| Mode | Behaviour |
|---|---|
| `auto` (default) | Detect the dongle from `0xD4` status rows, then send the RF connect command once. If ordinary TGAM data arrives first, it behaves as a direct headset and never sends RF commands. |
| `on` | Always send `0xC2`/`0xC0` on connect and `0xC1` on disconnect. |
| `off` | Never send RF commands (direct serial / Bluetooth SPP headset). |

### Direct Bluetooth SPP headset (57600 baud)

```sh
sudo rfcomm bind 0 <MAC-ADDRESS> 1     # -> /dev/rfcomm0
./build/biomon-tgam --port /dev/rfcomm0 --baud 57600 --rf off
```

`module.connect` accepts an optional port override that is forwarded to the module:

```sh
./build/biomon-probe connect tgam /dev/ttyUSB0
```

### Troubleshooting

* **`stty failed for /dev/ttyUSB0: No such file or directory`** - the dongle is not
  plugged in or has a different device name; check `ls /dev/ttyUSB*` and `dmesg`.
* **`stty failed ... Permission denied`** - add your user to the `dialout` group.
* **State stays `searching`** - the dongle is scanning: make sure the headset is powered
  on (steady LED, fresh AAA battery, sensor arm lowered), close to the dongle and not
  paired/connected to another dongle.
* **State `no_contact` / `skin_contact: false`** - the headset is connected but the
  forehead sensor / ear clip does not make skin contact (poor signal 200).
* **State `searching` forever with a direct headset** - use `--rf off`.
* **`dongle denied the request`** - the dongle refused the command (it was already
  connected to another headset); try `disconnect` first.

### Module command line

```
biomon-tgam [--id tgam] [--port /dev/ttyUSB0] [--baud 115200]
             [--rf auto|on|off]
             [--req tcp://127.0.0.1:5561] [--pub tcp://127.0.0.1:5560]
biomon-mock-module [--id mock] [--port mock://synthetic]
                    [--req tcp://127.0.0.1:5571] [--pub tcp://127.0.0.1:5570]
```

### Hub command line

```
biomon-server [--control tcp://127.0.0.1:5555] [--data tcp://127.0.0.1:5556]
               [--module <id>:req=<url>,pub=<url>]... [--verbose]
```

Default modules when `--module` is not given: `tgam` (req 5561 / pub 5560,
`device: "tgam_eeg"`) and `mock` (req 5571 / pub 5570, `device: "synthetic_eeg_mock"`).

## Signals published by a TGAM1 EEG module

All topics are `biomon/<module>/<signal>`; the payload is JSON.

| Topic (`biomon/<module>/...`) | Payload | Source (TGAM row) |
|---|---|---|
| `attention` | `{"v":0..100,"ts_ms":..}` | `0x04` |
| `meditation` | `{"v":0..100,"ts_ms":..}` | `0x05` |
| `eeg` | all eight bands in one object | `0x83` |
| `delta` | `{"v":n,"ts_ms":..}` | `0x83` band 0 |
| `theta` | `{"v":n,"ts_ms":..}` | `0x83` band 1 |
| `alpha_low` | `{"v":n,"ts_ms":..}` | `0x83` band 2 |
| `alpha_high` | `{"v":n,"ts_ms":..}` | `0x83` band 3 |
| `beta_low` | `{"v":n,"ts_ms":..}` | `0x83` band 4 |
| `beta_high` | `{"v":n,"ts_ms":..}` | `0x83` band 5 |
| `gamma_low` | `{"v":n,"ts_ms":..}` | `0x83` band 6 |
| `gamma_high` | `{"v":n,"ts_ms":..}` | `0x83` band 7 |
| `blink` | `{"v":0..255,"ts_ms":..}` | `0x16` |
| `raw` | `{"v":-2048..2047,"ts_ms":..}` | `0x80` |
| `poor_signal` | `{"v":0..200,"ts_ms":..}` (200 = no skin contact) | `0x02` |
| `status` | `ModuleStatus` object (state, skin_contact, poor_signal, port, headset_id, message, ...) | derived |

`status.state` is one of `disconnected`, `searching`, `connected`, `no_contact`, `error`.
`status.headset_id` carries the 2-byte RF headset id reported by the dongle (e.g. `"0x0505"`).

Note on TGAM multi-byte rows: `0x80` (raw) is `0x80 0x02 hi lo` and `0x83` (EEG power) is
`0x83 0x18` followed by 24 bytes; the VLENGTH byte is part of the row (see
[docs/protocol.md](docs/protocol.md)).

Full details, control commands and response shapes are in [docs/protocol.md](docs/protocol.md).

## Adding another module (ECG / EMG)

A module is any process that speaks the module protocol:

1. Open a `rep0` socket and listen on its control URL; answer `hello`, `status`,
   `module.connect`, `module.disconnect` with a JSON `ModuleReply`.
2. Open a `pub0` socket and listen on its data URL; publish `<topic> <json>` messages under
   `biomon/<id>/...` (e.g. `biomon/ecg/heart_rate`, `biomon/emg/rms`).
3. Set `kind` to `ecg` or `emg`, `device` to the hardware name, and list your signals.
4. Attach it to the hub:

   ```sh
   ./build/biomon-server --module ecg1:req=tcp://127.0.0.1:5581,pub=tcp://127.0.0.1:5580
   ```

   or attach it to a running hub:

   ```sh
   ./build/biomon-probe attach ecg1 tcp://127.0.0.1:5581 tcp://127.0.0.1:5580 ecg acme_ecg
   ```

In Blood, reuse `pkgs/nng`, `pkgs/protocol` and `pkgs/module` (`module.Runtime` already
handles the control/status/connect/disconnect plumbing and publishing).

## Tests

```sh
make test          # blood check + blood test + blood lint
make integration   # end-to-end: mock, TGAM over a PTY, RF dongle, Lua client, LÖVE screenshot
```

* `blood test` runs 86 unit tests across `nng`, `tgam`, `protocol`, `serial`, `module`,
  `mock`, `server`, `biomon-tgam`, `mock-module` and `probe`.
* `tests/integration_test.py` starts the built binaries and checks the real TCP/PTY paths:
  * `mock_e2e`: runtime `module.attach`/`detach`, control commands, all topics, simulated
    skin-contact loss and recovery, two concurrent clients, disconnect stops data
  * `tgam_pty`: real TGAM1 frames over a pseudo terminal with `--rf off` (direct mode)
  * `tgam_dongle`: emulated RF-USB dongle at 115200 over a pseudo terminal - standby
    `0xD4`, RF auto-connect `0xC2`, headset id `0xD0`, data stream, disconnect `0xC1`,
    request by headset id `0xC0`, not found `0xD1`, request denied `0xD3`, headset
    disconnected `0xD2`
  * `tgam_dongle_on`: `--rf on` sends `0xC2` without waiting for a standby row
  * `lua_client`: the LÖVE client's Lua protocol layer against the live server
  * `love_smoke`: launches the LÖVE UI and captures a screenshot
* `tests/lua_client_test.lua` can be run standalone from `clients/love` with
  `luajit ../../tests/lua_client_test.lua` while a server + mock module are running.

## Notes about the Blood implementation

* Blood 0.0.28 has no NNG package in its catalog, so `pkgs/nng` declares the needed C symbols in
  an `extern service` and links `libnng` through `Ffi { symbols: ["nng_*"], common: Link { libs: ["nng"] } }`.
  `nng_socket` is a `@repr(C)` struct with one `u32` field, passed by value with `move`.
* Only the program's entry `main` (or a test) can `provide { std.Unsafe }`; apps therefore run
  their whole loop inside `provide { std.sys.Host, std.Unsafe, std.os.Libc, nng.Nng } { ... }`,
  and library helpers declare `needs { ..., std.Unsafe }`. `std.os.Libc` is used for
  `fcntl(O_NONBLOCK)` on the serial port so it can be read and written non-blocking.
* `nng_recvmsg`/`nng_recv` only write the message out-pointer on success. Blood asserts an out
  `MutPtr` is non-null after an FFI call, so `nng.recv` seeds it with a non-null sentinel and
  ignores it unless the call returned 0.
* The TGAM decoder, mock generator, protocol codec and serial helpers are pure Blood and are
  covered by `blood test`; the NNG FFI is exercised with `inproc://` transports in tests.
* The LÖVE client holds an extra `dlopen("libnng.so")` reference and calls `nng_fini()` on quit.
  LuaJIT unloads `ffi.load` libraries when the Lua state closes, which can unmap libnng while
  NNG background threads are still running and crash the process at exit; the extra reference
  keeps it mapped and `nng_fini()` stops the threads cleanly.
* TGAM multi-byte rows were corrected to the official ThinkGear™ format during the RF work:
  `0x80` and `0x83` rows include their VLENGTH byte (`0x80 0x02 hi lo`, `0x83 0x18 <24 bytes>`).

## License, Trademarks & Disclaimers

* **License:** ElectrodsHub is licensed under the **Mozilla Public License Version 2.0
  (`MPL-2.0`)** — see [LICENSE](LICENSE) and [NOTICE](NOTICE).
* **Trademarks & Non-Affiliation:** NeuroSky® is a registered trademark of NeuroSky, Inc.
  MindWave™, MindWave Mobile™, ThinkGear™, and eSense™ are trademarks of NeuroSky, Inc.
  ElectrodsHub is an independent open-source project and is **not affiliated with, endorsed
  by, or sponsored by NeuroSky, Inc.** All product names are used solely for descriptive
  hardware-compatibility reference. No proprietary NeuroSky® SDK code, drivers, graphics, or
  documentation are bundled with this project.
* **Non-Medical & Safety Notice:** This software is not a medical device and is not cleared
  for clinical, diagnostic, therapeutic, life-support, military, nuclear, or safety-critical
  use.
