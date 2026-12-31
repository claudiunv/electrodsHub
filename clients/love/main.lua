-- Biomonitoring LÖVE client.
--
-- Connects to biomon-server over NNG (control: req/rep, data: pub/sub) and shows the
-- selected module's attention, meditation, EEG power bands, blink, raw waveform and
-- connection / skin-contact status.
--
-- Environment variables:
--   BIOMON_CONTROL  control url (default tcp://127.0.0.1:5555)
--   BIOMON_DATA     data url    (default tcp://127.0.0.1:5556)
--   BIOMON_PORT     port passed to module.connect (default: module default)
local Client = require("src.client")
local ui = require("src.ui")

local client
local fonts = {}
local screenshot_path = nil
local screenshot_at = nil
local elapsed = 0

function love.load(_args)
  love.graphics.setBackgroundColor(0.063, 0.075, 0.102)
  fonts.small = love.graphics.newFont(12)
  fonts.normal = love.graphics.newFont(14)
  fonts.bold = love.graphics.newFont(15)
  fonts.title = love.graphics.newFont(22)

  local control = os.getenv("BIOMON_CONTROL") or "tcp://127.0.0.1:5555"
  local data = os.getenv("BIOMON_DATA") or "tcp://127.0.0.1:5556"
  client = Client.new({ control = control, data = data })
  client.default_port = os.getenv("BIOMON_PORT") or ""
  client:open_sub()
  client:hello()
  client:refresh_modules()
  if #client.order > 0 then
    -- Prefer a module that is already streaming, otherwise show the first one.
    local pick = client.order[1]
    for _, id in ipairs(client.order) do
      local m = client.modules[id]
      if m.online and (m.state == "connected" or m.state == "no_contact") then
        pick = id
        break
      end
    end
    client:select(pick)
  end
  ui.init(client)

  screenshot_path = os.getenv("BIOMON_SCREENSHOT")
  if screenshot_path then
    screenshot_at = tonumber(os.getenv("BIOMON_SCREENSHOT_AT") or "2.5")
  end
end

function love.update(dt)
  client:update(dt)
  ui.update(dt)
  if screenshot_path then
    elapsed = elapsed + dt
    if elapsed >= screenshot_at then
      local path = screenshot_path
      screenshot_path = nil
      love.graphics.captureScreenshot(function(imageData)
        local filedata = imageData:encode("png")
        local f = io.open(path, "wb")
        if f then
          f:write(filedata:getString())
          f:close()
        end
        love.event.quit()
      end)
    end
  end
end

function love.draw()
  ui.draw(client, fonts)
end

function love.mousepressed(x, y, button)
  if button == 1 then
    ui.mousepressed(client, x, y)
  end
end

function love.keypressed(key)
  local m = client:selected_module()
  if key == "escape" then
    love.event.quit()
  elseif key == "tab" then
    client:select_next()
  elseif key == "r" then
    client:refresh_modules()
  elseif key == "c" and m then
    client:connect(m.module, client.default_port)
  elseif key == "d" and m then
    client:disconnect(m.module)
  else
    local n = tonumber(key)
    if n and client.order[n] then
      client:select(client.order[n])
    end
  end
end

function love.quit()
  if client then
    client:shutdown()
  end
end
