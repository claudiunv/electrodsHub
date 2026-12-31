-- Protocol client for biomon-server: control requests (NNG req/rep) and data
-- stream (NNG pub/sub) with per-module signal state for the LÖVE UI.
local json = require("src.json")
local nng = require("src.nng")

local Client = {}
Client.__index = Client

Client.BAND_NAMES = { "delta", "theta", "alpha_low", "alpha_high", "beta_low", "beta_high", "gamma_low", "gamma_high" }

local BAND_SET = {}
for _, name in ipairs(Client.BAND_NAMES) do
  BAND_SET[name] = true
end

local function now_seconds()
  if love and love.timer and love.timer.getTime then
    return love.timer.getTime()
  end
  return os.time()
end

Client.now_seconds = now_seconds

local function new_module(id)
  return {
    module = id,
    kind = "eeg",
    device = "",
    online = false,
    state = "disconnected",
    skin_contact = false,
    poor_signal = 0,
    port = "",
    headset_id = "",
    message = "",
    req_url = "",
    pub_url = "",
    signals = {},
    attention = 0,
    meditation = 0,
    bands = {
      delta = 0, theta = 0, alpha_low = 0, alpha_high = 0,
      beta_low = 0, beta_high = 0, gamma_low = 0, gamma_high = 0,
    },
    blink = 0,
    blink_at = -10,
    raw = {},
    raw_at = -10,
    last_update = 0,
  }
end

function Client.new(opts)
  opts = opts or {}
  local self = setmetatable({}, Client)
  self.control_url = opts.control or "tcp://127.0.0.1:5555"
  self.data_url = opts.data or "tcp://127.0.0.1:5556"
  self.sub_sock = nil
  self.subscribed_prefix = opts.prefix or "biomon/"
  self.modules = {}
  self.order = {}
  self.selected = nil
  self.server_online = false
  self.server_message = "connecting..."
  self.server_name = ""
  self.server_version = ""
  self.log = {}
  self.next_refresh = 0
  self.last_raw_count = 0
  self.total_messages = 0
  return self
end

function Client:add_log(text)
  local entry = { at = now_seconds(), text = text }
  table.insert(self.log, 1, entry)
  while #self.log > 8 do
    table.remove(self.log)
  end
end

function Client:ensure_module(id)
  local m = self.modules[id]
  if not m then
    m = new_module(id)
    self.modules[id] = m
    self.order[#self.order + 1] = id
  end
  return m
end

function Client:module_list()
  local list = {}
  for _, id in ipairs(self.order) do
    list[#list + 1] = self.modules[id]
  end
  return list
end

function Client:selected_module()
  if self.selected and self.modules[self.selected] then
    return self.modules[self.selected]
  end
  if #self.order > 0 then
    return self.modules[self.order[1]]
  end
  return nil
end

function Client:select(id)
  if self.modules[id] then
    self.selected = id
  end
end

function Client:select_next()
  if #self.order == 0 then return end
  local idx = 1
  for i, id in ipairs(self.order) do
    if id == self.selected then idx = i break end
  end
  idx = idx + 1
  if idx > #self.order then idx = 1 end
  self.selected = self.order[idx]
end

function Client:send_request(req, send_timeout, recv_timeout)
  local reply, err = nng.request(self.control_url, json.encode(req), send_timeout or 500, recv_timeout or 3000)
  if not reply then
    self.server_online = false
    self.server_message = err or "request failed"
    return nil, self.server_message
  end
  local resp, jerr = json.decode(reply)
  if not resp then
    self.server_online = false
    self.server_message = "invalid JSON reply: " .. tostring(jerr)
    return nil, self.server_message
  end
  self.server_online = true
  self.server_message = ""
  return resp
end

function Client:apply_status(m, st)
  if type(st) ~= "table" then return end
  m.state = st.state or m.state
  m.skin_contact = st.skin_contact == true
  if type(st.poor_signal) == "number" then
    m.poor_signal = st.poor_signal
  end
  if type(st.port) == "string" and st.port ~= "" then
    m.port = st.port
  end
  if type(st.headset_id) == "string" then
    m.headset_id = st.headset_id
  end
  m.message = st.message or ""
end

function Client:apply_module_info(info)
  local m = self:ensure_module(info.module)
  m.kind = info.kind or m.kind
  m.device = info.device or m.device
  m.online = info.online == true
  m.state = info.state or m.state
  m.skin_contact = info.skin_contact == true
  if type(info.poor_signal) == "number" then
    m.poor_signal = info.poor_signal
  end
  m.port = info.port or m.port
  m.headset_id = info.headset_id or ""
  m.message = info.message or ""
  m.req_url = info.req_url or ""
  m.pub_url = info.pub_url or ""
  if type(info.signals) == "table" then
    m.signals = info.signals
  end
end

function Client:hello()
  local resp, err = self:send_request({ cmd = "hello" })
  if not resp then
    self:add_log("hello failed: " .. tostring(err))
    return nil
  end
  self.server_name = resp.server or "biomon-server"
  self.server_version = resp.version or ""
  self:add_log("connected to " .. self.server_name .. " " .. self.server_version)
  return resp
end

function Client:refresh_modules(send_timeout, recv_timeout)
  local resp, err = self:send_request({ cmd = "module.list" }, send_timeout or 300, recv_timeout or 2000)
  if not resp or not resp.ok then
    return nil, err or "module.list failed"
  end
  for _, info in ipairs(resp.modules or {}) do
    self:apply_module_info(info)
  end
  return resp
end

function Client:status(module_id)
  local resp, err = self:send_request({ cmd = "module.status", module = module_id }, 500, 3000)
  if not resp then
    self:add_log("status " .. module_id .. ": " .. tostring(err))
    return nil
  end
  if resp.status then
    local m = self:ensure_module(module_id)
    m.online = true
    self:apply_status(m, resp.status)
  end
  return resp
end

function Client:connect(module_id, port)
  local resp, err = self:send_request({ cmd = "module.connect", module = module_id, port = port or "" }, 500, 6000)
  if not resp then
    self:add_log("connect " .. module_id .. ": " .. tostring(err))
    return nil
  end
  local m = self:ensure_module(module_id)
  if resp.status then
    m.online = true
    self:apply_status(m, resp.status)
  end
  if resp.ok then
    self:add_log("connect " .. module_id .. ": ok")
  else
    self:add_log("connect " .. module_id .. " failed: " .. tostring(resp.error))
  end
  return resp
end

function Client:disconnect(module_id)
  local resp, err = self:send_request({ cmd = "module.disconnect", module = module_id }, 500, 4000)
  if not resp then
    self:add_log("disconnect " .. module_id .. ": " .. tostring(err))
    return nil
  end
  local m = self:ensure_module(module_id)
  if resp.status then
    m.online = true
    self:apply_status(m, resp.status)
  end
  if resp.ok then
    self:add_log("disconnect " .. module_id .. ": ok")
  else
    self:add_log("disconnect " .. module_id .. " failed: " .. tostring(resp.error))
  end
  return resp
end

function Client:open_sub()
  if self.sub_sock then return true end
  local sock, rc = nng.open_sub()
  if not sock then
    self:add_log("cannot open sub socket: " .. nng.error_text(rc))
    return false
  end
  nng.set_ms(sock, "reconnect-time-min", 50)
  nng.set_ms(sock, "reconnect-time-max", 250)
  nng.set_int(sock, "recv-buffer", 4096)
  local rcs = nng.subscribe(sock, self.subscribed_prefix)
  if rcs ~= 0 then
    nng.close(sock)
    self:add_log("cannot subscribe: " .. nng.error_text(rcs))
    return false
  end
  local rcd = nng.dial(sock, self.data_url, nng.FLAG_NONBLOCK)
  if rcd ~= 0 then
    nng.close(sock)
    self:add_log("cannot dial " .. self.data_url .. ": " .. nng.error_text(rcd))
    return false
  end
  self.sub_sock = sock
  return true
end

function Client:close()
  if self.sub_sock then
    nng.close(self.sub_sock)
    self.sub_sock = nil
  end
end

-- Close NNG sockets and stop NNG's background threads. Call only when the client
-- will not be used again (on application quit).
function Client:shutdown()
  self:close()
  nng.fini()
end

function Client:handle_message(text)
  local topic, payload_text = text:match("^(%S+)%s+(.*)$")
  if not topic then return end
  local payload, _ = json.decode(payload_text)
  if type(payload) ~= "table" then return end
  local mod_id, signal = topic:match("^biomon/([^/]+)/(.+)$")
  if not mod_id or not signal then return end
  local m = self:ensure_module(mod_id)
  local now = now_seconds()
  m.last_update = now
  m.online = true
  if signal == "status" then
    self:apply_status(m, payload)
    m.online = true
  elseif signal == "attention" then
    m.attention = tonumber(payload.v) or 0
  elseif signal == "meditation" then
    m.meditation = tonumber(payload.v) or 0
  elseif signal == "eeg" then
    for _, name in ipairs(Client.BAND_NAMES) do
      local v = payload[name]
      if type(v) == "number" then
        m.bands[name] = v
      end
    end
  elseif BAND_SET[signal] then
    m.bands[signal] = tonumber(payload.v) or 0
  elseif signal == "blink" then
    m.blink = tonumber(payload.v) or 0
    m.blink_at = now
  elseif signal == "raw" then
    local v = tonumber(payload.v)
    if v then
      m.raw[#m.raw + 1] = v
      if #m.raw > 256 then
        table.remove(m.raw, 1)
      end
      m.raw_at = now
      self.last_raw_count = self.last_raw_count + 1
    end
  elseif signal == "poor_signal" then
    m.poor_signal = tonumber(payload.v) or 0
  end
end

function Client:poll_data(max_messages)
  if not self.sub_sock then return 0 end
  local count = 0
  while count < (max_messages or 512) do
    local msg = nng.recv_nonblock(self.sub_sock)
    if not msg then break end
    count = count + 1
    self.total_messages = self.total_messages + 1
    self:handle_message(msg)
  end
  return count
end

function Client:update(_dt)
  self:poll_data(512)
  local t = now_seconds()
  if t >= self.next_refresh then
    self.next_refresh = t + 1.0
    local resp, err = self:refresh_modules(250, 1500)
    if not resp then
      self.server_online = false
      self.server_message = err or "server offline"
    end
  end
end

return Client
