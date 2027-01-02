--!strict
-- [[ click method ]]

CONFIG.clickMethod = "Nativo"

-- input
local UIS = game:GetService("UserInputService")
function Game.rp7FireConnections(instance, signalName)
  if not instance or type(getconnections) ~= "function" then return false end
  local fired = false
  local ok = pcall(function()
    local signal = instance[signalName]
    if not signal then return end
    for _, connection in pairs(getconnections(signal)) do
      if type(connection.Fire) == "function" then
        if pcall(connection.Fire, connection) then fired = true end
      end
    end
  end)
  return ok and fired
end
function Game.rp7BlockButtons()
  local client = Game.client
  local ability = client and client.Abilities and client.Abilities[1]
  local first, second = Game.blockFirst, Game.blockSecond
  if
    Game.buttonsEpoch == spamEpoch
    and Game.buttonsAbility == ability
    and (not first or first:IsDescendantOf(player))
    and (not second or second:IsDescendantOf(player))
  then
    return first, second
  end
  Game.buttonsEpoch, Game.buttonsAbility = spamEpoch, ability
  local interface = ability and ability.Interface
  first, second = interface and interface.UIAbilityButton, interface and interface.MobileUIAbilityButton
  local pg = child(player, "PlayerGui")
  if not first or not first:IsDescendantOf(player) then first = path(pg, CONFIG.blockButtonPath) end
  if not second or not second:IsDescendantOf(player) then second = path(pg, CONFIG.mobileBlockButtonPath) end
  Game.blockFirst, Game.blockSecond = first, second
  return first, second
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
  local method = origin ~= "spam" and CONFIG.apClickMethod or CONFIG.clickMethod
  if origin == "button-retry" then method = "Nativo" end
  if method == "Nativo otimizado" then
    ok, fired = Game.inputAttempt("Deflect nativo otimizado", Game.optimizedNativeClick, a)
  elseif method == "Nativo" then
    ok, fired = Game.inputAttempt("Deflect nativo", a.Deflect, a)
    fired = ok and changed()
  else
    local prepared = origin == nil and AP.prepared or nil
    ok, fired = Game.inputAttempt("RP7 button", Game.rp7Click, changed, false, prepared)
    if
      (origin == nil or origin == "release")
      and ok
      and fired == false
      and not changed()
      and AP:pressReady(a, origin == "release")
      and not Game.nativePressGate(a, clock())
    then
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
  D.matchTransport = CONFIG.clickMethod == "Button" and "RP7 button" or CONFIG.clickMethod
  D.requestedCps = CONFIG.spamCps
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
  if finite(last) and now - last < CONFIG.nativeClickGap then return "native-spacing" end
  local clicks = Game.clickQueue(a)
  if type(clicks) ~= "table" then return "native-queue-unavailable" end
  if #clicks >= Game.clickLimit() then return "native-capacity" end
end
function Game.optimizedNativeClick(a)
  if not a or type(a.Deflect) ~= "function" then return false, "native-unavailable" end
  local now = clock()
  if finite(a.LastDeflectCallAt) and now - a.LastDeflectCallAt < CONFIG.nativeClickGap then return false, "native-spacing" end
  local queue = Game.clickQueue(a)
  if not queue then return false, "native-queue-unavailable" end
  if #queue >= Game.clickLimit() then return false, "native-capacity" end
  local previous = Game.lastClientClick(a)
  a:Deflect()
  if Game.lastClientClick(a) == previous then return false, "input-unobserved" end
  return true
end
function AP:clickReadyAt(a)
  if not a then return (self.lastClickAt or -INF) + CONFIG.trainGap end
  return finite(a.LastDeflectCallAt) and a.LastDeflectCallAt + CONFIG.nativeClickGap or -INF
end
function Game.deflect(a, origin, fierce)
  if mode == "training" then
    local now = clock()
    if now < AP:clickReadyAt(nil) then return false, "ap-click-gap" end
    if not Game.rp7Click(nil, false) then return false, "button-unavailable" end
    AP.lastClickAt = now
    return true
  end
  if origin ~= "spam" and (Spam.opponentId or Spam.manualEnabled or Spam.state.busy) then return false, "spam-active" end
  if not running or not a or Game.blockAbility() ~= a then return false end
  if Game.frozenUntil() then return false, "illusion-frozen" end
  if origin == "release" and not AP.releaseReady() then return false, "release-unconfirmed" end
  if origin == "fierce" then
    if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match) or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
    return AP:useFierce(match, a, fierce, "miss")
  end
  if origin == "illusion" then
    if not a:IsOwnerAlive() or not a:IsAvailable(true) then return false end
  elseif origin ~= "spam" and not AP:pressReady(a, origin == "prediction" or origin == "release") then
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
    AP:observePress(a, clock(), true)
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
