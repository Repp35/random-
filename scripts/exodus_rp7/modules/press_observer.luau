--!strict
-- [[ press observer ]]

Game.pressObservers = setmetatable({}, { __mode = "k" })
Game.pressSerial = setmetatable({}, { __mode = "k" })
function Game.bindPressObserver(a)
  if Game.pressObservers[a] or type(a.SendPress) ~= "function" then return end
  Runtime.hook(
    a,
    "Deflect",
    function(self) AP.nativePress = self:IsAvailable(true) and { ability = self, ready = true, click = Game.lastClientClick(self) } or nil end,
    function(self)
      if AP.nativePress and AP.nativePress.ability == self then AP.nativePress = nil end
    end
  )
  local function ready(self)
    if mode == "match" and self == Game.observedAbility and self:IsAvailable(true) and not Game.inputBusy then Runtime.ballChanged(match.sample) end
  end
  if type(a.OnCooldownStopped) == "function" then Runtime.hook(a, "OnCooldownStopped", nil, ready) end
  if type(a.SetCooldown) == "function" then Runtime.hook(a, "SetCooldown", nil, ready) end
  local original, own = a.SendPress, rawget(a, "SendPress")
  local function finish(self, value, camera, ...)
    if running then
      if value == 1 then AP:observePress(self, clock()) end
      if value == 1 and Spam.state.ability == self and Spam.state.busy then
        S.spamCalls, S.calls = S.spamCalls + 1, S.calls + 1
        local now, state = clock(), Spam.state
        D.spamLastNativeGapMs = state.lastNativeAt and (now - state.lastNativeAt) * 1000 or nil
        D.spamMaxNativeGapMs = max(D.spamMaxNativeGapMs or 0, D.spamLastNativeGapMs or 0)
        state.lastNativeAt, D.lastSpamLocalRequestAt = now, now
      elseif value == 0 then
        S.nativeFakePresses = S.nativeFakePresses + 1
        D.lastNativeFakeAt = clock()
      end
    end
    if value == 1 and AP.attempt and AP.attempt.call == self.LastDeflectCallAt then AP.attempt.camera = camera end
    return ...
  end
  local wrapper = function(self, value, ...)
    Game.pressSerial[self] = (Game.pressSerial[self] or 0) + 1
    local camera = value == 1 and workspace.CurrentCamera and workspace.CurrentCamera.CFrame or nil
    return finish(self, value, camera, original(self, value, ...))
  end
  local ok, reason = pcall(function() a.SendPress = wrapper end)
  if ok then
    hooks[#hooks + 1] = { object = a, method = "SendPress", original = own, wrapper = wrapper }
  else
    D.hookError = tostring(reason)
  end
  Game.pressObservers[a] = ok and "hooked" or "native-call-observation"
  D.pressObservation = Game.pressObservers[a]
end
