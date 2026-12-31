-- Standalone test for the LÖVE client's protocol layer (src/json.lua, src/nng.lua,
-- src/client.lua) against a running biomon-server + mock module.
--
-- Run from clients/love with:
--   luajit ../../tests/lua_client_test.lua
-- Environment: BIOMON_CONTROL, BIOMON_DATA (default tcp://127.0.0.1:5555/:5556)
package.path = "./?.lua;" .. package.path

local json = require("src.json")
local Client = require("src.client")

local failures = 0
local checks = 0

local function check(cond, label, detail)
  checks = checks + 1
  if cond then
    print(string.format("ok   %s", label))
  else
    failures = failures + 1
    print(string.format("FAIL %s%s", label, detail and (" (" .. tostring(detail) .. ")") or ""))
  end
end

local function eq(got, want, label)
  check(got == want, label, "got " .. tostring(got) .. ", want " .. tostring(want))
end

-- ---------------------------------------------------------------------------
-- JSON
-- ---------------------------------------------------------------------------
local obj = { cmd = "module.connect", module = "mock", port = "/dev/rfcomm0", n = 42, flag = true, list = { 1, 2, 3 } }
local enc = json.encode(obj)
local dec, jerr = json.decode(enc)
check(dec ~= nil, "json decode succeeds", jerr)
eq(dec and dec.cmd, "module.connect", "json roundtrip cmd")
eq(dec and dec.n, 42, "json roundtrip number")
eq(dec and dec.flag, true, "json roundtrip bool")
eq(dec and #dec.list, 3, "json roundtrip array")

local tricky = "quote:\" backslash:\\ newline:\n tab:\t unicode:é⚡"
local tdec, terr = json.decode(json.encode({ s = tricky }))
check(tdec ~= nil, "json decode escapes", terr)
eq(tdec and tdec.s, tricky, "json escapes roundtrip")

local nnull, nerr = json.decode("{\"a\":null,\"b\":1}")
eq(nnull and nnull.b, 1, "json null field")
eq(nnull and nnull.a, nil, "json null becomes nil")

local bad, berr = json.decode("{not json")
check(bad == nil and berr ~= nil, "json rejects malformed input")

-- ---------------------------------------------------------------------------
-- Client against a live server + mock module
-- ---------------------------------------------------------------------------
local control = os.getenv("BIOMON_CONTROL") or "tcp://127.0.0.1:5555"
local data = os.getenv("BIOMON_DATA") or "tcp://127.0.0.1:5556"
local c = Client.new({ control = control, data = data })

local hello = c:hello()
check(hello ~= nil and hello.ok == true, "hello", c.server_message)
eq(c.server_name, "biomon-server", "server name")
eq(c.server_version, "0.1.0", "server version")

local list = c:refresh_modules()
check(list ~= nil and list.ok == true, "module.list")
check(c.modules["mock"] ~= nil, "mock module listed")
check(c:open_sub(), "sub socket opened")

local resp = c:connect("mock")
check(resp ~= nil and resp.ok == true, "module.connect mock", resp and resp.error)
eq(c.modules["mock"].state, "connected", "mock state connected after connect")
check(c.modules["mock"].skin_contact == true, "mock skin contact true after connect")

local deadline = Client.now_seconds() + 5
while Client.now_seconds() < deadline do
  c:poll_data(512)
  local m = c.modules["mock"]
  if m and m.attention > 0 and #m.raw >= 25 and m.bands.delta > 0 and m.blink > 0 then
    break
  end
end
local m = c.modules["mock"]
check(m.attention >= 0 and c.total_messages > 0, "received data messages", "messages=" .. c.total_messages)
check(#m.raw > 0, "received raw samples", "raw=" .. #m.raw)
check(#m.raw <= 256, "raw history is capped at 256", "raw=" .. #m.raw)
check(m.bands.delta > 0, "received delta band", "delta=" .. tostring(m.bands.delta))
check(m.bands.theta > 0, "received theta band")
check(m.bands.alpha_low > 0, "received alpha_low band")
check(m.bands.alpha_high > 0, "received alpha_high band")
check(m.bands.beta_low > 0, "received beta_low band")
check(m.bands.beta_high > 0, "received beta_high band")

-- status via control channel
local st = c:status("mock")
check(st ~= nil and st.ok == true, "module.status")
check(st and st.status and st.status.state == "connected", "status state connected")

-- synthetic status update for skin loss (handled purely by the client parser)
c:handle_message('biomon/mock/status {"module":"mock","kind":"eeg","device":"synthetic_eeg_mock","state":"no_contact","skin_contact":false,"poor_signal":200,"port":"mock://synthetic","headset_id":"0x0505","message":"","ts_ms":1}')
eq(m.state, "no_contact", "status event updates state")
check(m.skin_contact == false, "status event updates skin_contact")
eq(m.poor_signal, 200, "status event updates poor_signal")
eq(m.headset_id, "0x0505", "status event updates headset_id")

-- synthetic raw flood caps history
for i = 1, 300 do
  c:handle_message('biomon/mock/raw {"v":' .. i .. ',"ts_ms":1}')
end
eq(#m.raw, 256, "raw history capped after flood")
eq(m.raw[#m.raw], 300, "raw history keeps newest sample")
eq(m.raw[1], 45, "raw history dropped oldest samples")

-- synthetic eeg and individual band events
c:handle_message('biomon/mock/eeg {"module":"mock","ts_ms":1,"delta":11,"theta":22,"alpha_low":33,"alpha_high":44,"beta_low":55,"beta_high":66,"gamma_low":77,"gamma_high":88}')
eq(m.bands.gamma_high, 88, "eeg event updates all bands")
c:handle_message('biomon/mock/theta {"v":222,"ts_ms":1}')
eq(m.bands.theta, 222, "individual band event updates band")

local dresp = c:disconnect("mock")
check(dresp ~= nil and dresp.ok == true, "module.disconnect mock", dresp and dresp.error)
eq(c.modules["mock"].state, "disconnected", "mock state disconnected after disconnect")

c:close()

print(string.format("lua_client_test: %d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
