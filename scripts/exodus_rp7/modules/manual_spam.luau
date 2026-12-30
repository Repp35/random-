--!strict
-- [[ manual spam ]]

CONFIG.spamCps = 1000
CONFIG.spamMode = "CPS"
CONFIG.spamCpf = 17
CONFIG.spamMs = 1
task.spawn(function()
  local credit, lastMode, automaticClicks = 0, nil, {}
  local function sendInput(known)
    local ok, fired
    if CONFIG.clickMethod == "Nativo" then
      local ability = known or Game.blockAbility()
      if not ability or type(ability.Deflect) ~= "function" then
        D.manualSpamStatus = "native-unavailable"
        return false
      end
      local before, last = ability.LastDeflectCallAt, Game.lastClientClick(ability)
      ok = pcall(ability.Deflect, ability)
      fired = ok and (ability.LastDeflectCallAt ~= before or Game.lastClientClick(ability) ~= last)
    else
      local before = known and known.LastDeflectCallAt
      ok, fired = pcall(Game.rp7Click, nil, false)
      if known and ok and fired == false and known.LastDeflectCallAt == before then
        ok = pcall(known.Deflect, known)
        fired = ok and known.LastDeflectCallAt ~= before
      end
    end
    D.manualSpamStatus = ok and fired and CONFIG.clickMethod or "input-unavailable"
    return ok and fired == true
  end
  local function send(manual)
    if not running or Spam.manualEnabled ~= manual then return false end
    if manual then return sendInput() end
    if not Spam.enabled then return false end
    local state, a = Spam.state, Game.blockAbility()
    local now = clock()
    local last = a and a.LastDeflectCallAt
    if
      not (
        a
        and a == state.ability
        and match.sample == state.sample
        and workspace:GetAttribute("GameBallTarget") == state.sample.targetId
        and workspace:GetAttribute("LastParryAt") == Spam.activeStamp
        and finite(last)
        and now - last < CONFIG.nativeClickGap
        and state.allowed
      )
    then
      local queue = Game.clickQueue(a)
      if not queue or #queue >= Game.clickLimit() - 1 then
        D.spamGateReason, state.allowed = "reserve-ap", false
        return false
      end
      local ok, allowed, reason = pcall(Spam.authorize, a)
      state.allowed = ok and allowed
      D.spamGateReason = ok and reason or tostring(allowed)
      if not state.allowed then return false end
      state.ability, state.sample = a, match.sample
    end
    local before, token = S.spamCalls, Game.lastClientClick(a)
    S.spamAttempts, state.busy = S.spamAttempts + 1, true
    local ok, fired = pcall(sendInput, a)
    state.busy = false
    local current = Game.lastClientClick(a)
    if current and current ~= token then
      state.lastSpamCall = a.LastDeflectCallAt
      if before == S.spamCalls then
        S.spamCalls, S.calls = before + 1, S.calls + 1
      end
    end
    D.spamming = ok and fired or D.spamming
    return ok and fired
  end
  while running do
    local dt = Run.Heartbeat:Wait()
    if not running then break end
    local currentMode = CONFIG.spamMode
    local manual = Spam.manualEnabled
    local enabled = manual or Spam.enabled
    D.spamming = false
    if Spam.state then
      Spam.state.allowed, Spam.state.ability = false, nil
    end
    if currentMode ~= lastMode or not enabled then
      credit, lastMode = 0, currentMode
    end
    if enabled then
      local count = 0
      if currentMode == "CPF" then
        count = CONFIG.spamCpf
      elseif currentMode == "Automático" then
        local now, limit = clock(), Game.clickLimit()
        while automaticClicks[1] and now - automaticClicks[1] >= 1 do
          table.remove(automaticClicks, 1)
        end
        local ability = Game.blockAbility()
        if ability and limit > 0 and #automaticClicks < limit and not Game.nativePressGate(ability, now) then
          if send(manual) then automaticClicks[#automaticClicks + 1] = now end
        end
      else
        local rate = currentMode == "MS" and 1000 / max(0.000001, CONFIG.spamMs) or CONFIG.spamCps
        credit = credit + max(dt, 0) * rate
        count = floor(credit)
        credit = credit - count
      end
      for _ = 1, count do
        if not running or Spam.manualEnabled ~= manual or CONFIG.spamMode ~= currentMode or (not manual and not Spam.enabled) then break end
        if not send(manual) and not manual and not Spam.state.allowed then break end
      end
    end
  end
end)
