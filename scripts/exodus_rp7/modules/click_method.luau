--!strict
-- [[ click method ]]

CONFIG.clickMethod = "Button"

-- input
local UIS = game:GetService("UserInputService")
local virtualInput
do
  local ok, service = pcall(game.GetService, game, "VirtualInputManager")
  if ok then virtualInput = service end
end
function Game.desktopInput()
  if Game.input and Game.input.InputMethod == 1 then return true end
  if Game.input and (Game.input.InputMethod == 2 or Game.input.InputMethod == 3) then return false end
  return UIS.KeyboardEnabled and (not UIS.TouchEnabled or UIS:GetLastInputType() == Enum.UserInputType.Keyboard)
end
local virtualKeys = {
  Zero = 0x30,
  One = 0x31,
  Two = 0x32,
  Three = 0x33,
  Four = 0x34,
  Five = 0x35,
  Six = 0x36,
  Seven = 0x37,
  Eight = 0x38,
  Nine = 0x39,
  Space = 0x20,
  Tab = 0x09,
  Return = 0x0D,
  Backspace = 0x08,
  LeftShift = 0xA0,
  RightShift = 0xA1,
  LeftControl = 0xA2,
  RightControl = 0xA3,
  LeftAlt = 0xA4,
  RightAlt = 0xA5,
  Insert = 0x2D,
  Delete = 0x2E,
  Home = 0x24,
  End = 0x23,
  PageUp = 0x21,
  PageDown = 0x22,
  Left = 0x25,
  Up = 0x26,
  Right = 0x27,
  Down = 0x28,
  Semicolon = 0xBA,
  Equals = 0xBB,
  Comma = 0xBC,
  Minus = 0xBD,
  Period = 0xBE,
  Slash = 0xBF,
  Backquote = 0xC0,
  LeftBracket = 0xDB,
  BackSlash = 0xDC,
  RightBracket = 0xDD,
  Quote = 0xDE,
}
local function virtualKey(key)
  local name = key.Name
  if name:match("^[A-Z]$") then return string.byte(name) end
  local f = tonumber(name:match("^F(%d+)$"))
  if f and f >= 1 and f <= 24 then return 0x6F + f end
  local n = tonumber(name:match("^Keypad(%d)$"))
  if n then return 0x60 + n end
  return virtualKeys[name]
end
function Game.desktopKey(a)
  local function valid(key)
    return typeof(key) == "EnumItem"
      and key.EnumType == Enum.KeyCode
      and key ~= Enum.KeyCode.Unknown
      and not key.Name:match("^Button")
      and not key.Name:match("^DPad")
  end
  local function choose(bind)
    if type(bind) ~= "table" then return nil end
    if valid(bind.Key) then return bind.Key end
    if valid(bind.AlternateKey) then return bind.AlternateKey end
  end
  if type(a.GetKeybindBySlotID) == "function" then
    local ok, value = pcall(a.GetKeybindBySlotID, a)
    if ok and choose(value) then return choose(value) end
  end
  if Game.keybinds then
    local ok, value = pcall(Game.keybinds.Get, Game.keybinds, "Blocking")
    if ok then return choose(value) end
  end
end
function Game.keyboardPress(a, previous)
  if UIS:GetFocusedTextBox() then return false, "keyboard-text-focused" end
  local key = Game.desktopKey(a)
  D.desktopKey = key and key.Name or nil
  if not key then return false, "keyboard-unbound" end
  if UIS:IsKeyDown(key) then return false, "keyboard-already-held" end
  local sent, failure
  if virtualInput then
    sent, failure = pcall(function() virtualInput:SendKeyEvent(true, key, false, game) end)
    if sent then
      D.keyboardBackend = "VirtualInputManager"
      task.wait()
      pcall(function() virtualInput:SendKeyEvent(false, key, false, game) end)
    end
  end
  if not sent then
    local press, release = env.keypress or keypress, env.keyrelease or keyrelease
    local vk = virtualKey(key)
    if type(press) == "function" and type(release) == "function" and vk then
      sent, failure = pcall(press, vk)
      if sent then
        D.keyboardBackend = "keypress/keyrelease"
        task.wait()
        pcall(release, vk)
      end
    end
  end
  if not sent then
    D.keyboardError = tostring(failure or "keyboard API unavailable")
    return false, "keyboard-api-unavailable"
  end
  local deadline = clock() + 0.07
  while running and Game.lastClientClick(a) == previous and clock() < deadline do
    task.wait()
  end
  D.keyboardError = nil
  return true
end
function Game.matchTouchTap(a, previous)
  local event = child(RS, "TouchTap")
  if not event or not event:IsA("BindableEvent") then return false, "touch-tap-unavailable" end
  if UIS:GetFocusedTextBox() then return false, "keyboard-text-focused" end
  local before = a.LastDeflectCallAt
  event:Fire()
  D.keyboardBackend = "native TouchTap"
  local deadline = clock() + 0.07
  while running and Game.lastClientClick(a) == previous and a.LastDeflectCallAt == before and clock() < deadline do
    task.wait()
  end
  if Game.lastClientClick(a) ~= previous then return true end
  if a.LastDeflectCallAt ~= before then return false, "native-input-declined" end
  return false, "native-input-unobserved"
end
function Game.rp7FireConnections(instance, signalName)
  if not instance or type(getconnections) ~= "function" then return false end
  local fired = false
  local ok = pcall(function()
    local signal = instance[signalName]
    if not signal then return end
    for _, connection in pairs(getconnections(signal)) do
      if type(connection.Fire) == "function" then
        if pcall(function() connection:Fire() end) then fired = true end
      end
    end
  end)
  return ok and fired
end
function Game.rp7BlockButtons()
  local pg = child(player, "PlayerGui")
  return path(pg, "HUD/MobileSmall/Block/Detection"), path(pg, "Interface/MobileUI/Buttons/Jump/BLOCK/Button")
end
function Game.rp7Click(observed, allowRemote, prepared)
  local state = Spam.state
  local ability = state.busy and not observed and state.ability
  local token = ability and Game.lastClientClick(ability)
  local before = ability and ability.LastDeflectCallAt
  local pending = state.pendingButton
  if ability and pending then
    if pending.ability == ability and pending.token == token and pending.before == before then
      if clock() - pending.at < CONFIG.nativeClickGap then return nil end
      state.pendingButton = nil
      return false
    end
    state.pendingButton = nil
  end
  local function result(sent)
    if sent and ability and ability.LastDeflectCallAt == before and Game.lastClientClick(ability) == token then
      if finite(before) and clock() - before < CONFIG.nativeClickGap then return nil end
      state.pendingButton = { ability = ability, token = token, before = before, at = clock() }
      return nil
    end
    return sent
  end
  local anime, phantom
  if prepared and prepared.first and prepared.first:IsDescendantOf(player) then
    anime = prepared.first
    if prepared.second and prepared.second:IsDescendantOf(player) then phantom = prepared.second end
  elseif prepared and not prepared.first and prepared.second and prepared.second:IsDescendantOf(player) then
    phantom = prepared.second
  else
    anime, phantom = Game.rp7BlockButtons()
  end
  if anime then
    local down = Game.rp7FireConnections(anime, "MouseButton1Down")
    if down then
      Game.rp7FireConnections(anime, "MouseButton1Up")
      return result(true)
    end
  end
  if phantom then return result(Game.rp7FireConnections(phantom, "MouseButton1Down")) end
  return false
end
function Game.inputAttempt(name, callback, ...)
  D.inputRoute = name
  local ok, result, reason = pcall(callback, ...)
  if not ok then
    D.inputRouteError = name .. ": " .. tostring(result)
  elseif result == false then
    D.inputRouteError = name .. ": " .. tostring(reason)
  else
    D.inputRouteError = nil
  end
  return ok, result, reason
end
function Game.inputFallbacks(a, previous, origin)
  local chat = Game.chatInput or game:GetService("TextChatService"):FindFirstChild("ChatInputBarConfiguration")
  Game.chatInput = chat
  if UIS:GetFocusedTextBox() or (chat and chat.IsFocused) then return false, "keyboard-text-focused" end
  if not running or mode ~= "match" or Game.blockAbility() ~= a or not a:IsOwnerAlive() or Game.frozenUntil() or not AP:inputTargetReady(origin) then
    return false, "button-gate"
  end
  local before = a.LastDeflectCallAt
  local function changed() return a.LastDeflectCallAt ~= before or Game.lastClientClick(a) ~= previous end
  local ok, fired
  if CONFIG.clickMethod == "Nativo" then
    ok, fired = Game.inputAttempt("Deflect nativo", a.Deflect, a)
    fired = ok and changed()
  else
    local prepared = origin == nil and AP.prepared or nil
    ok, fired = Game.inputAttempt("RP7 button", Game.rp7Click, changed, false, prepared)
    if origin == nil and ok and fired == false and not changed() and AP:pressReady(a) and not Game.nativePressGate(a, clock()) then
      ok, fired = Game.inputAttempt("Deflect nativo (sem botão)", a.Deflect, a)
      fired = ok and changed()
    end
  end
  if not ok or not fired then return false, "input-unavailable" end
  if changed() then return true end
  return false, "button-input-unobserved"
end
function Game.resolveTransport()
  local a = Game.blockAbility()
  D.transportReady = a ~= nil and type(a.Deflect) == "function" and type(a.SendPress) == "function" and Game.clickQueue(a) ~= nil
  if D.transportReady then Game.bindPressObserver(a) end
  D.matchTransport, D.requestedCps = "RP7 button", CONFIG.spamCps
  return D.transportReady
end
function Game.clickQueue(a)
  if not a then return nil end
  if type(a.ClickInstances) == "table" then return a.ClickInstances end
  if type(a.ClickTimestamps) == "table" then return a.ClickTimestamps end
  return nil
end
function Game.lastClientClick(a)
  local q = Game.clickQueue(a)
  return type(q) == "table" and q[#q] or nil
end
function Game.nativePressGate(a, now)
  local last = a.LastDeflectCallAt
  if finite(last) and now - last < CONFIG.serverClickGap then return "native-spacing" end
  local clicks = Game.clickQueue(a)
  if type(clicks) ~= "table" then return "native-queue-unavailable" end
  if #clicks >= Game.clickLimit() then return "native-capacity" end
end
function AP:clickReadyAt(a)
  if not a then return (self.lastClickAt or -INF) + CONFIG.trainGap end
  return finite(a.LastDeflectCallAt) and a.LastDeflectCallAt + CONFIG.serverClickGap or -INF
end
function Game.deflect(a, origin, fierce)
  if mode == "training" then
    local now = clock()
    if now < AP:clickReadyAt(nil) then return false, "ap-click-gap" end
    if not Game.rp7Click(nil, false) then return false, "button-unavailable" end
    AP.lastClickAt = now
    return true
  end
  if not running or not a or Game.blockAbility() ~= a then return false end
  if Game.frozenUntil() then return false, "illusion-frozen" end
  if origin == "fierce" then
    if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match) or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
    return AP:useFierce(match, a, fierce, "miss")
  end
  if origin == "illusion" then
    if not a:IsOwnerAlive() or not a:IsAvailable(true) then return false end
  elseif origin ~= "spam" and not AP:pressReady(a, origin == "prediction") then
    return false
  end
  if Game.inputBusy then return false, "input-busy" end
  local gate = Game.nativePressGate(a, clock())
  if gate then
    D.lastPressGateReason = gate
    return false, gate
  end
  local previous = Game.lastClientClick(a)
  if origin == "spam" then
    S.spamAttempts = S.spamAttempts + 1
  else
    local now = clock()
    if now < AP:clickReadyAt(a) then
      D.lastPressGateReason = "ap-click-gap"
      return false, "ap-click-gap"
    end
  end
  local wasReady = a:IsAvailable(true)
  local beforeCalls = S.spamCalls
  Game.inputBusy = true
  local ok, result, failure = pcall(Game.inputFallbacks, a, previous, origin)
  Game.inputBusy = false
  if not ok or not result then
    AP.nativePress = nil
    local reason = ok and failure or "native-call-error"
    D.lastPressGateReason = reason
    if not ok then Runtime.report(result) end
    return false, reason
  end
  if origin ~= "spam" and D.decisionReadyAt then D.inputDelayMs = (clock() - D.decisionReadyAt) * 1000 end
  local current = Game.lastClientClick(a)
  local admitted = current ~= nil and current ~= previous
  if admitted and wasReady and (not AP.attempt or AP.attempt.call ~= a.LastDeflectCallAt) then
    AP.nativePress = { ability = a, ready = true, click = previous }
    AP:observePress(a, clock())
    AP.nativePress = nil
  end
  if admitted and origin == "spam" and S.spamCalls == beforeCalls then
    S.spamCalls, S.calls = S.spamCalls + 1, S.calls + 1
  end
  if admitted and origin ~= "spam" then AP.lastClickAt = a.LastDeflectCallAt or clock() end
  if not admitted then return false, "input-declined" end
  return true
end
function Game.parryConfirm()
  Spam.defense = nil
  S.serverParryEvents = S.serverParryEvents + 1
  if Spam.state.ability then S.spamServerParryEvents = S.spamServerParryEvents + 1 end
  local a = Game.blockAbility()
  if a then
    if confirm(match, clock()) then S.confirmations = S.confirmations + 1 end
    AP.attempt, AP.missReceipt = nil, nil
    D.missLockout = false
  end
  Runtime.queue()
end
function Game.clashHit(position, by, speed, flightId)
  local s = match.sample
  if
    not running
    or not AP.enabled
    or mode ~= "match"
    or not s
    or s.targetId ~= by
    or by == uid
    or not finite(by)
    or not vector(position)
    or not finite(speed)
    or speed <= 0
    or (flightId ~= nil and flightId ~= (s.flightId + 1) % 4294967296)
    or not Game.fresh(s, clock(), Game.server())
  then
    return
  end
  match.hit = { at = clock(), position = position, by = by, speed = speed, flight = s.flightId }
  Game.returnSignal()
end
