--!strict
-- [[ scheduler ]]

-- scheduler
function Game.server() return workspace:GetServerTimeNow() end
function Game.frozenUntil()
  local untilAt = player:GetAttribute("IllusionFrozenUntil")
  return finite(untilAt) and untilAt > Game.server() and untilAt or nil
end
function Game.oldFlight(id)
  local current = workspace:GetAttribute("GameBallFlight")
  if not finite(id) or not finite(current) then return false end
  local behind = (current - id) % 4294967296
  return behind > 0 and behind < 2147483648
end
function Runtime.log() end
function Runtime.report(e)
  S.errors = S.errors + 1
  local detail = tostring(e)
  if D.lastError ~= detail then warn("[Auto Parry] " .. detail) end
  D.lastError = detail
end
function Runtime.track(c)
  connections[c] = true
  return c
end
function Runtime.bind(key, object, signal, callback)
  local old = bindings[key]
  if old and old.object == object and old.signal == signal then return end
  if old then
    connections[old.connection] = nil
    bindings[key] = nil
    local ok, err = pcall(old.connection.Disconnect, old.connection)
    if not ok then Runtime.report(err) end
  end
  if object and signal then bindings[key] = { object = object, signal = signal, connection = Runtime.track(signal:Connect(callback)) } end
end
function Runtime.flushWake()
  if queued and running then
    queued = false
    Runtime.wake()
  end
end
function Runtime.queue()
  if not running or queued then return end
  if busy then
    pending = true
    return
  end
  queued = true
  task.defer(Runtime.flushWake)
end
function Runtime.ballChanged(s)
  if not mode and s and s.targetId ~= uid then return end
  if s and s.targetId == uid and AP.enabled and not AP.simpleLatched and mode == "match" then
    Runtime.wake()
  else
    Runtime.queue()
  end
end
function Runtime.cancel()
  if timer then pcall(task.cancel, timer) end
  timer, timerAt = nil, INF
end
function Runtime.schedule(at)
  if not running or not finite(at) or (timer and timerAt <= at + 0.0005) then return end
  Runtime.cancel()
  timerAt = at
  local scheduledTimer
  scheduledTimer = task.delay(max(0, at - clock()), function()
    if timer ~= scheduledTimer then return end
    timer, timerAt = nil, INF
    if not running then return end
    Runtime.wake()
  end)
  timer = scheduledTimer
end
function Runtime.hook(object, method, before, after)
  local original, own = object[method], rawget(object, method)
  local function finish(self, ...)
    if running and after then after(self) end
    return ...
  end
  local wrapper = function(self, ...)
    if running and before then before(self) end
    return finish(self, original(self, ...))
  end
  local ok, reason = pcall(function() object[method] = wrapper end)
  if not ok then
    D.hookError = tostring(reason)
    return false
  end
  hooks[#hooks + 1] = { object = object, method = method, original = own, wrapper = wrapper }
  return true
end
Runtime.stop = function()
  if not running then return end
  if Spam.stopExchange then
    local ok, err = pcall(Spam.stopExchange, "stopped")
    if not ok then Runtime.report(err) end
  end
  if Runtime.setRecording then
    local ok, err = pcall(Runtime.setRecording, false)
    if not ok then Runtime.report(err) end
  end
  if Spam.cancelAutomatic then Spam.cancelAutomatic() end
  running, queued, D.spamming = false, false, false
  Spam.manualEnabled = false
  if Game.saveUiPositions then pcall(Game.saveUiPositions) end
  if Game.saveUiSettings then pcall(Game.saveUiSettings) end
  if Game.uiWindow then
    pcall(Game.uiWindow.Destroy, Game.uiWindow)
    Game.uiWindow = nil
  end
  if Runtime.updater and Runtime.updater ~= coroutine.running() then pcall(task.cancel, Runtime.updater) end
  Runtime.updater = nil
  Runtime.cancel()
  for i = #hooks, 1, -1 do
    local h = hooks[i]
    if h.object[h.method] == h.wrapper then pcall(function() h.object[h.method] = h.original end) end
  end
  for c in pairs(connections) do
    local ok, err = pcall(c.Disconnect, c)
    if not ok then Runtime.report(err) end
  end
  table.clear(hooks)
  table.clear(connections)
  table.clear(bindings)
  if CONFIG.muteSwordSounds then
    local ok, err = pcall(function()
      if player:GetAttribute("Setting_SwordSounds") == false then player:SetAttribute("Setting_SwordSounds", savedSwordSounds) end
    end)
    if not ok then Runtime.report(err) end
  end
  if Game.restoreCosmeticVFX then
    local ok, err = pcall(Game.restoreCosmeticVFX)
    if not ok then Runtime.report(err) end
  end
  D.ready, D.phase = false, "stopped"
  if env.AutoParryLabStop == Runtime.stop then
    env.AutoParryLabStop, env.AutoParryLabStats, env.AutoParryLabDiagnostics = nil, nil, nil
  end
end
function Game.record(b, now, manual)
  if now >= b.last then b.last = now end
end
