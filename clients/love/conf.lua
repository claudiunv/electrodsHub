function love.conf(t)
  t.identity = "biomon-love"
  t.version = "11.5"
  t.window.title = "ElectrodsHub Client (Non-Medical)"
  t.window.width = 1180
  t.window.height = 760
  t.window.resizable = true
  t.window.minwidth = 900
  t.window.minheight = 620
  t.modules.joystick = false
  t.modules.physics = false
  t.modules.video = false
  t.modules.touch = false
end
