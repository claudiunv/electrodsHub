# ElectrodsHub LÖVE client

A [LÖVE](https://love2d.org/) 11.5 client (LuaJIT) for `biomon-server`.

> **Non-Medical Use:** For research, education, wellness, and entertainment only — not a
> medical device and not for clinical or safety-critical use. See `../../NOTICE`.

It talks NNG directly through LuaJIT FFI (`libnng`):

* control: `req0` -> `tcp://127.0.0.1:5555` (connect / disconnect / status / module list)
* data: `sub0` -> `tcp://127.0.0.1:5556`, subscribed to `biomon/`

## Run

Start the hub and a module first:

```sh
./build/biomon-server --verbose
./build/biomon-mock-module          # or ./build/biomon-tgam --port /dev/ttyUSB0
```

Then connect the module and start the client:

```sh
./build/biomon-probe connect mock
love clients/love
```

Or click **Connect** in the client after selecting a module.

## Files

| File | What |
|---|---|
| `conf.lua` | LÖVE window configuration |
| `main.lua` | LÖVE callbacks: creates the client, polls NNG in `love.update`, draws the UI |
| `src/nng.lua` | LuaJIT FFI binding for libnng (req/rep, sub, req timeout helpers) |
| `src/json.lua` | Small JSON encoder/decoder |
| `src/client.lua` | Protocol client: modules, signals, raw ring buffer, status updates |
| `src/ui.lua` | Canvas UI: sidebar, module status, gauges, EEG bands, blink, raw waveform, signal actions |

## Keys and mouse

| Input | Action |
|---|---|
| click module / `1`..`9` | select a module |
| `Tab` | select next module |
| **Connect** / `c` | send `module.connect` for the selected module |
| **Disconnect** / `d` | send `module.disconnect` for the selected module |
| `r` | refresh `module.list` |
| `Esc` | quit |

## Environment variables

| Variable | Default | Meaning |
|---|---|---|
| `BIOMON_CONTROL` | `tcp://127.0.0.1:5555` | control socket |
| `BIOMON_DATA` | `tcp://127.0.0.1:5556` | data socket |
| `BIOMON_PORT` | module default | serial port sent with `module.connect` |
| `BIOMON_SCREENSHOT` | unset | save a PNG here and quit after `BIOMON_SCREENSHOT_AT` seconds |
| `BIOMON_SCREENSHOT_AT` | `2.5` | delay before the screenshot |

## Displayed signals

* `attention`, `meditation` (0..100)
* EEG bands: `delta`, `theta`, `alpha_low`, `alpha_high`, `beta_low`, `beta_high`,
  `gamma_low`, `gamma_high`
* `blink` (counter + flash)
* `raw` (scrolling waveform, last 256 samples)
* `status`: module `state` (`disconnected` / `searching` / `connected` / `no_contact` /
  `error`), `skin_contact`, `poor_signal`, `port`, RF `headset_id`, `message`

The **Signal actions** panel demonstrates acting on the signals: attention grows and warms
the orb, meditation pulses the calm ring, a blink flashes, and attention/meditation ≥ 70
trigger `boost` / `shield` actions.

## Headless protocol test

`tests/lua_client_test.lua` exercises `src/json.lua`, `src/nng.lua` and `src/client.lua`
against a running server + mock module without opening a window:

```sh
cd clients/love
luajit ../../tests/lua_client_test.lua
```

## License & Trademarks

Licensed under **MPL-2.0** (`../../LICENSE`). NeuroSky®, MindWave™, MindWave Mobile™,
ThinkGear™, and eSense™ are trademarks of NeuroSky, Inc.; ElectrodsHub is an independent
project not affiliated with or endorsed by NeuroSky, Inc.
