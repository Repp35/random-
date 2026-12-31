--!strict
-- [[ manual spam ]]

CONFIG.spamCps = 1000
CONFIG.spamMode = "CPS"
CONFIG.spamCpf = 17
CONFIG.spamMs = 1
task.spawn(function()
  local credit, lastMode, automaticClicks = 0, nil, {}
  local raid
  local function bossReady(a)
    local hook = Game.bossHook
    if
      not AP.enabled
      or not a
      or not a:IsOwnerAlive()
      or player:GetAttribute("BossDowned") == true
      or Game.frozenUntil()
      or not hook
      or type(hook.BallDistance) ~= "function"
      or not finite(hook.Speed)
      or hook.Speed <= 0
    then
      return false, "boss-inactive"
    end
    local distance = hook.BallDistance(player)
    local lead = (Game.apPing or ping) + jitter + Game.frameBudget()
    if not finite(distance) or distance < 0 or distance >= 10000 or distance > Game.range(player, nil, a) + hook.Speed * lead then return false, "boss-wait" end
    return true, "boss-incoming"
  end
  local function permitted(a, hint, revalidate)
    local state = Spam.state
    state.allowed = false
    if not running or Spam.manualEnabled or not Spam.enabled or not a or (revalidate and Game.blockAbility() ~= a) or Game.inputBusy then return false end
    local queue = Game.clickQueue(a)
    if not queue or #queue >= Game.clickLimit() - 1 then
      D.spamGateReason = "reserve-ap"
      return false
    end
    local ok, allowed, reason
    if hint then
      local stamp = workspace:GetAttribute("LastParryAt")
      if raid or Spam.opponentId or Spam.locked(a) or not finite(stamp)
        or (Spam.stoppedAt and stamp <= Spam.stoppedAt) or Game.nativePressGate(a, clock()) then return false end
      ok, allowed, reason = pcall(Spam.checkExchange, a, stamp, hint)
    else
      ok, allowed, reason = pcall(raid and bossReady or Spam.authorize, a)
    end
    D.spamGateReason = ok and reason or tostring(allowed)
    if not ok or not allowed then return false end
    state.ability, state.sample, state.allowed = a, match.sample, true
    return queue
  end
  local function sendInput(known, hint)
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
      ok, fired = pcall(Game.rp7Click, nil, false, hint)
      if known and ok and fired == false and known.LastDeflectCallAt == before then
        if not Spam.state.allowed or not permitted(known, hint, true) then return false end
        ok = pcall(known.Deflect, known)
        fired = ok and known.LastDeflectCallAt ~= before
      end
    end
    D.manualSpamStatus = ok and fired and CONFIG.clickMethod or "input-unavailable"
    return ok and fired == true
  end
  local function send(manual, hint)
    if not running or Spam.manualEnabled ~= manual then return false end
    if manual then return sendInput() end
    if not Spam.enabled then return false end
    local state, a = Spam.state, Game.blockAbility()
    if not hint and AP.hint and AP.hint.sent and match.sample and match.sample.targetId == AP.hint.by
      and match.sample.flightId == AP.hint.flight and not Spam.opponentId then
      state.allowed = false
      return false
    end
    local queue = permitted(a, hint)
    if not queue then return false end
    local before, token = S.spamCalls, queue[#queue] or Game.lastClientClick(a)
    S.spamAttempts, state.busy = S.spamAttempts + 1, true
    local ok, fired, current
    if CONFIG.clickMethod == "Nativo" then
      local last = a.LastDeflectCallAt
      ok = pcall(a.Deflect, a)
      state.busy = false
      current = Game.lastClientClick(a)
      fired = ok and (last ~= a.LastDeflectCallAt or current ~= token)
      D.manualSpamStatus = fired and "Nativo" or "input-unavailable"
    else
      ok, fired = pcall(sendInput, a, hint)
      state.busy = false
      current = Game.lastClientClick(a)
    end
    if current and current ~= token then
      state.lastSpamCall = a.LastDeflectCallAt
      if before == S.spamCalls then
        S.spamCalls, S.calls = before + 1, S.calls + 1
      end
    end
    D.spamming = state.allowed and (ok and fired or D.spamming) or false
    return ok and fired
  end
  function Spam.tryBlock(hint)
    if not hint or not running or not Spam.enabled or Spam.manualEnabled or Spam.opponentId
      or Spam.state.busy or hint.sent or hint.target ~= uid or hint.resolved then return end
    local now, current = clock(), CONFIG.spamMode
    if now - hint.at > CONFIG.targetPredictionMaxAge then return end
    local interval = current == "MS" and CONFIG.spamMs / 1000 or current == "CPS" and 1 / CONFIG.spamCps or 0
    if Spam.lastPreview and now - Spam.lastPreview < interval then return end
    if current == "Automático" and #automaticClicks >= Game.clickLimit() then return end
    local pending = Spam.state.pendingButton
    if pending and now - pending.at < CONFIG.nativeClickGap then return end
    if send(false, hint) or (Spam.state.pendingButton and Spam.state.pendingButton ~= pending) then
      hint.sent, Spam.lastPreview = true, now
      if current == "Automático" then automaticClicks[#automaticClicks + 1] = now end
      D.spamGateReason = "block-preview"
    end
  end
  while running do
    local dt = Run.Heartbeat:Wait()
    if not running then break end
    local currentMode = CONFIG.spamMode
    local manual = Spam.manualEnabled
    local enabled = manual or Spam.enabled
    local boss = enabled and not manual and child(workspace, "BossRaidState")
    raid = boss and boss:GetAttribute("Active") == true
    if raid and Spam.opponentId then Spam.stopExchange("boss-start") end
    Spam.checked = false
    if Spam.opponentId then
      if manual or not Spam.enabled then
        Spam.stopExchange("disabled")
      else
        local ok, allowed, reason = pcall(Spam.authorize, Game.blockAbility())
        if not ok or not allowed then
          D.spamGateReason = ok and reason or tostring(allowed)
          enabled = false
        end
      end
    end
    D.spamming = false
    if Spam.state then
      Spam.state.allowed, Spam.state.ability = false, nil
    end
    if currentMode ~= lastMode or not enabled then
      credit, lastMode = 0, currentMode
    end
    if enabled then
      if not manual and not raid and not Spam.opponentId and AP.hint then Spam.tryBlock(AP.hint) end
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
