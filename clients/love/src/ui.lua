-- Canvas UI for the biomonitoring LÖVE client.
local Client = require("src.client")

local ui = {}

local COLORS = {
  bg = { 0.063, 0.075, 0.102 },
  panel = { 0.102, 0.122, 0.169 },
  panel2 = { 0.133, 0.157, 0.212 },
  border = { 0.231, 0.271, 0.349 },
  text = { 0.902, 0.914, 0.937 },
  muted = { 0.541, 0.576, 0.651 },
  green = { 0.290, 0.871, 0.502 },
  orange = { 0.984, 0.749, 0.141 },
  red = { 0.973, 0.443, 0.443 },
  blue = { 0.376, 0.647, 0.980 },
  purple = { 0.753, 0.518, 0.988 },
  teal = { 0.267, 0.843, 0.812 },
}

local BAND_LABELS = {
  { key = "delta", label = "delta" },
  { key = "theta", label = "theta" },
  { key = "alpha_low", label = "alpha low" },
  { key = "alpha_high", label = "alpha high" },
  { key = "beta_low", label = "beta low" },
  { key = "beta_high", label = "beta high" },
  { key = "gamma_low", label = "gamma low" },
  { key = "gamma_high", label = "gamma high" },
}

local state = {
  hits = {},
  buttons = {},
}

function ui.init(_client)
  state.hits = {}
end

local function set_color(c, a)
  love.graphics.setColor(c[1], c[2], c[3], a or 1)
end

local function panel(x, y, w, h, color)
  love.graphics.setColor(0, 0, 0, 0)
  set_color(color or COLORS.panel)
  love.graphics.rectangle("fill", x, y, w, h, 8, 8)
end

local function outline(x, y, w, h, color)
  set_color(color or COLORS.border)
  love.graphics.setLineWidth(1)
  love.graphics.rectangle("line", x, y, w, h, 8, 8)
end

local function text(font, str, x, y, color, limit_w)
  set_color(color or COLORS.text)
  if limit_w then
    local _, wrapped = font:getWrap(str, limit_w)
    for i, line in ipairs(wrapped) do
      love.graphics.print(line, font, x, y + (i - 1) * font:getHeight())
      if i >= 2 then break end
    end
  else
    love.graphics.print(str, font, x, y)
  end
end

local function right_text(font, str, x, y, color)
  set_color(color or COLORS.text)
  love.graphics.print(str, font, x - font:getWidth(str), y)
end

local function state_color(st)
  if st == "connected" then return COLORS.green end
  if st == "no_contact" then return COLORS.orange end
  if st == "searching" then return COLORS.blue end
  if st == "error" then return COLORS.red end
  return COLORS.muted
end

local function badge(font, label, x, y, color)
  local w = font:getWidth(label) + 14
  local h = font:getHeight() + 6
  love.graphics.setColor(color[1], color[2], color[3], 0.18)
  love.graphics.rectangle("fill", x, y, w, h, 6, 6)
  set_color(color)
  love.graphics.rectangle("line", x, y, w, h, 6, 6)
  love.graphics.print(label, font, x + 7, y + 3)
  return w
end

local function bar(x, y, w, h, frac, color)
  if frac < 0 then frac = 0 end
  if frac > 1 then frac = 1 end
  set_color(COLORS.panel2)
  love.graphics.rectangle("fill", x, y, w, h, 4, 4)
  if frac > 0 then
    set_color(color)
    love.graphics.rectangle("fill", x, y, math.max(2, w * frac), h, 4, 4)
  end
end

local function fmt_int(v)
  if type(v) ~= "number" then return "-" end
  return string.format("%d", v)
end

local function band_fraction(v)
  if type(v) ~= "number" or v <= 0 then return 0 end
  -- EEG power values span several orders of magnitude; use a log10 scale up to 1e6.
  local f = math.log(v) / math.log(1e6)
  if f < 0 then f = 0 end
  if f > 1 then f = 1 end
  return f
end

local function draw_sidebar(client, fonts, h)
  local w = 300
  panel(10, 10, w - 20, h - 20, COLORS.panel)
  text(fonts.title, "ELECTRODS HUB", 24, 22)
  text(fonts.small, "EEG / ECG / EMG (non-medical)", 24, 50, COLORS.muted)

  -- server card
  local sy = 72
  panel(22, sy, w - 44, 58, COLORS.panel2)
  local sc = client.server_online and COLORS.green or COLORS.red
  love.graphics.setColor(sc[1], sc[2], sc[3], 1)
  love.graphics.circle("fill", 36, sy + 16, 5)
  text(fonts.bold, client.server_online and "server online" or "server offline", 48, sy + 6, sc)
  text(fonts.small, client.control_url, 32, sy + 28, COLORS.muted)
  text(fonts.small, client.data_url, 32, sy + 42, COLORS.muted)

  -- modules
  local my = 144
  text(fonts.bold, "Modules", 24, my, COLORS.muted)
  text(fonts.small, "1..9 / Tab / click", 176, my + 2, COLORS.muted)
  my = my + (22)

  state.hits.modules = {}
  local item_h = 62
  if #client.order == 0 then
    text(fonts.normal, "no modules", 24, my + 4, COLORS.muted)
  end
  for i, id in ipairs(client.order) do
    local m = client.modules[id]
    local y = my + (i - 1) * (item_h + 6)
    if y + item_h > h - 150 then break end
    local selected = client.selected == id
    panel(22, y, w - 44, item_h, selected and COLORS.panel2 or COLORS.panel)
    outline(22, y, w - 44, item_h, selected and COLORS.blue or COLORS.border)
    text(fonts.bold, m.module, 32, y + 7)
    local stc = state_color(m.state)
    local st_badge = badge(fonts.small, m.state, w - 32 - (fonts.small:getWidth(m.state) + 14), y + 6, stc)
    local online_txt = m.online and "online" or "offline"
    text(fonts.small, online_txt, 32, y + 30, m.online and COLORS.green or COLORS.muted)
    text(fonts.small, m.device ~= "" and m.device or m.kind, 32, y + 43, COLORS.muted)
    state.hits.modules[#state.hits.modules + 1] = { id = id, x = 22, y = y, w = w - 44, h = item_h }
  end

  -- log
  local ly = h - 138
  text(fonts.bold, "Log", 24, ly, COLORS.muted)
  local shown = 0
  for _, entry in ipairs(client.log) do
    if shown >= 5 then break end
    text(fonts.small, entry.text, 24, ly + 20 + shown * 17, COLORS.text, w - 50)
    shown = shown + (1)
  end
end

local function draw_gauge(label, value, min_v, max_v, x, y, w, h, color, fonts)
  panel(x, y, w, h, COLORS.panel2)
  text(fonts.normal, label, x + 12, y + 8, COLORS.muted)
  right_text(fonts.title, fmt_int(value), x + w - 12, y + 4, color)
  local frac = 0
  if type(value) == "number" then
    frac = (value - min_v) / (max_v - min_v)
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
  end
  bar(x + 12, y + 42, w - 24, 12, frac, color)
end

local function lerp(a, b, t)
  return a + (b - a) * t
end

-- Demonstrates acting on the signals: attention grows an orb, meditation pulses a
-- calm ring, a blink flashes.
local function draw_actions(m, fonts, x, y, w, h)
  panel(x, y, w, h, COLORS.panel2)
  text(fonts.bold, "Signal actions", x + 12, y + 6, COLORS.muted)
  local now = Client.now_seconds()
  local att = type(m.attention) == "number" and math.max(0, math.min(100, m.attention)) or 0
  local med = type(m.meditation) == "number" and math.max(0, math.min(100, m.meditation)) or 0
  local blinking = (now - m.blink_at) < 0.35

  local cx = x + 44
  local cy = y + 48
  -- calm ring: pulses faster with meditation
  local pulse = 2 * math.sin(now * (1.5 + med / 20))
  love.graphics.setColor(COLORS.purple[1], COLORS.purple[2], COLORS.purple[3], 0.35 + 0.65 * (med / 100))
  love.graphics.setLineWidth(2)
  love.graphics.circle("line", cx, cy, 22 + pulse)

  -- focus orb: grows and warms with attention
  local radius = 5 + att * 0.14
  local cr = lerp(COLORS.blue[1], COLORS.orange[1], att / 100)
  local cg = lerp(COLORS.blue[2], COLORS.orange[2], att / 100)
  local cb = lerp(COLORS.blue[3], COLORS.orange[3], att / 100)
  love.graphics.setColor(cr, cg, cb, 0.9)
  love.graphics.circle("fill", cx, cy, radius)
  love.graphics.setLineWidth(1)

  -- blink flash
  if blinking then
    love.graphics.setColor(COLORS.orange[1], COLORS.orange[2], COLORS.orange[3], 0.8)
    love.graphics.circle("line", cx, cy, radius + 8)
  end

  local tx = x + 140
  local action = "idle"
  local ac = COLORS.muted
  if blinking then
    action = "BLINK -> flash"
    ac = COLORS.orange
  elseif att >= 70 then
    action = "FOCUS -> boost"
    ac = COLORS.orange
  elseif med >= 70 then
    action = "CALM -> shield"
    ac = COLORS.purple
  end
  text(fonts.bold, "action: " .. action, tx, y + 10, ac)
  text(fonts.small, string.format("attention %d%% grows the orb; attention >= 70 triggers boost", att), tx, y + 33, COLORS.muted)
  text(fonts.small, string.format("meditation %d%% pulses the ring; meditation >= 70 triggers shield", med), tx, y + 49, COLORS.muted)
end

local function draw_raw(samples, x, y, w, h)
  local n = #samples
  if n < 2 then
    return
  end
  local peak = 512
  for i = 1, n do
    local a = math.abs(samples[i])
    if a > peak then peak = a end
  end
  local mid = y + h / 2
  local sx = w / (n - 1)
  local sy = (h / 2 - 2) / peak
  local pts = {}
  for i = 1, n do
    pts[#pts + 1] = x + (i - 1) * sx
    pts[#pts + 1] = mid - samples[i] * sy
  end
  set_color(COLORS.teal)
  love.graphics.setLineWidth(1.5)
  love.graphics.line(pts)
  -- zero line
  love.graphics.setColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 0.5)
  love.graphics.setLineWidth(1)
  love.graphics.line(x, mid, x + w, mid)
  love.graphics.setLineWidth(1)
end

local function draw_module(client, m, fonts, x, y, w, h)
  state.hits.connect = nil
  state.hits.disconnect = nil
  if not m then
    text(fonts.title, "No module selected", x + 10, y + 10, COLORS.muted)
    return
  end

  -- header
  text(fonts.title, m.module, x, y, COLORS.text)
  local hx = x + fonts.title:getWidth(m.module) + 14
  hx = hx + (badge(fonts.small, m.online and "online" or "offline", hx, y + 6, m.online and COLORS.green or COLORS.muted) + 8)
  hx = hx + (badge(fonts.small, m.state, hx, y + 6, state_color(m.state)) + 8)
  text(fonts.small, m.device, x, y + 32, COLORS.muted)

  -- buttons
  local bw, bh = 104, 30
  local bx = x + w - bw * 2 - 10
  local by = y + 2
  panel(bx, by, bw, bh, COLORS.panel2)
  outline(bx, by, bw, bh, COLORS.green)
  text(fonts.bold, "Connect", bx + 18, by + 6, COLORS.green)
  state.hits.connect = { x = bx, y = by, w = bw, h = bh }

  panel(bx + bw + 8, by, bw, bh, COLORS.panel2)
  outline(bx + bw + 8, by, bw, bh, COLORS.red)
  text(fonts.bold, "Disconnect", bx + bw + 16, by + 6, COLORS.red)
  state.hits.disconnect = { x = bx + bw + 8, y = by, w = bw, h = bh }

  -- status chips
  local cy = y + 60
  local cx = x
  cx = cx + (badge(fonts.normal, "state: " .. m.state, cx, cy, state_color(m.state)) + 8)
  cx = cx + (badge(fonts.normal, m.skin_contact and "skin contact: YES" or "skin contact: NO", cx, cy, m.skin_contact and COLORS.green or COLORS.red) + 8)
  cx = cx + (badge(fonts.normal, "poor signal: " .. fmt_int(m.poor_signal), cx, cy, m.poor_signal >= 200 and COLORS.red or (m.poor_signal > 0 and COLORS.orange or COLORS.green)) + 8)
  if m.port ~= "" then
    cx = cx + (badge(fonts.normal, "port: " .. m.port, cx, cy, COLORS.muted) + 8)
  end
  if m.headset_id ~= "" then
    badge(fonts.normal, "headset: " .. m.headset_id, cx, cy, COLORS.teal)
  end
  if m.message ~= "" then
    text(fonts.small, m.message, x, cy + 30, COLORS.red, w)
  end

  -- attention & meditation
  local gy = cy + 50
  local gw = (w - 20) / 2
  draw_gauge("Attention", m.attention, 0, 100, x, gy, gw, 64, COLORS.blue, fonts)
  draw_gauge("Meditation", m.meditation, 0, 100, x + gw + 20, gy, gw, 64, COLORS.purple, fonts)

  -- signal actions demo
  draw_actions(m, fonts, x, gy + 76, w, 74)

  -- EEG bands
  local by2 = gy + 160
  local band_h = 22
  text(fonts.bold, "EEG power bands", x, by2, COLORS.muted)
  by2 = by2 + (22)
  for i, b in ipairs(BAND_LABELS) do
    local v = m.bands[b.key]
    local row_y = by2 + (i - 1) * band_h
    text(fonts.small, b.label, x, row_y + 3, COLORS.text)
    local bar_x = x + 100
    local bar_w = w - 100 - 86
    bar(bar_x, row_y + 2, bar_w, 14, band_fraction(v), COLORS.teal)
    right_text(fonts.small, fmt_int(v), x + w, row_y + 3, COLORS.muted)
  end

  -- blink + raw
  local ry = by2 + #BAND_LABELS * band_h + 8
  local now = Client.now_seconds()
  local blinking = (now - m.blink_at) < 0.35
  local bc = blinking and COLORS.orange or COLORS.panel2
  love.graphics.setColor(bc[1], bc[2], bc[3], blinking and 1 or 0.8)
  love.graphics.circle("fill", x + 12, ry + 16, 8)
  text(fonts.bold, "Blink: " .. fmt_int(m.blink), x + 28, ry + 6, blinking and COLORS.orange or COLORS.muted)

  local raw_count = #m.raw
  text(fonts.small, string.format("Raw data (512 Hz)  samples=%d  last=%s", raw_count, raw_count > 0 and fmt_int(m.raw[raw_count]) or "-"), x, ry + 28, COLORS.muted)

  local chart_y = ry + 48
  local chart_h = h - chart_y
  if chart_h < 60 then chart_h = 60 end
  panel(x, chart_y, w, chart_h, COLORS.panel2)
  draw_raw(m.raw, x + 6, chart_y + 6, w - 12, chart_h - 12)
  outline(x, chart_y, w, chart_h, COLORS.border)
end

function ui.draw(client, fonts)
  local w, h = love.graphics.getDimensions()
  love.graphics.clear(COLORS.bg[1], COLORS.bg[2], COLORS.bg[3], 1)
  draw_sidebar(client, fonts, h)
  local sx = 320
  local m = client:selected_module()
  draw_module(client, m, fonts, sx, 16, w - sx - 16, h - 32)
end

local function inside(hit, x, y)
  return hit and x >= hit.x and x <= hit.x + hit.w and y >= hit.y and y <= hit.y + hit.h
end

function ui.mousepressed(client, x, y)
  if state.hits.modules then
    for _, hit in ipairs(state.hits.modules) do
      if inside(hit, x, y) then
        client:select(hit.id)
        return
      end
    end
  end
  local m = client:selected_module()
  if not m then return end
  if inside(state.hits.connect, x, y) then
    client:connect(m.module, client.default_port or "")
  elseif inside(state.hits.disconnect, x, y) then
    client:disconnect(m.module)
  end
end

function ui.update(_dt)
  -- reserved for animations
end

return ui
