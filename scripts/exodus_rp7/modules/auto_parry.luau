--!strict
-- [[ auto parry ]]

CONFIG.apWindowFactorMax = 0.4
CONFIG.apPrecision = 100
function AP:observePress(a, now)
  if Spam.state.busy then return end
  local call = a.LastDeflectCallAt
  if not finite(call) or (self.attempt and self.attempt.call == call) then return end
  local press = self.nativePress
  if not press or press.ability ~= a or Game.lastClientClick(a) == press.click then return end
  if not press.ready then return end
  if self:missed(a) then self:recover() end
  self.lastClickAt = call
  self.attempt = {
    ability = a,
    character = player.Character,
    call = call,
    flightId = match.sample and match.sample.flightId,
    untilAt = call + self:window(),
    camera = workspace.CurrentCamera and workspace.CurrentCamera.CFrame or nil,
  }
end
function AP:missed(a)
  local receipt = self.missReceipt
  return receipt ~= nil and receipt.ability == a and receipt.character == player.Character
end
function AP:rearm(flight, at)
  local shot = match.shot
  if shot and (shot.confirmed or shot.at > at or (flight and shot.flightId ~= flight)) then return end
  if shot then release(match, shot) end
  match.spent, self.targetLatched = false, false
  if flight then
    if match.blockedFlight == flight then match.blockedFlight = nil end
    if match.fierceFlight == flight then match.fierceFlight = nil end
  end
  D.rearmedFlight = flight
end
function AP:recover()
  local receipt = self.missReceipt
  self.missReceipt, D.missLockout = nil, false
end
function AP:observeWindow(a, now)
  local receipt, window = self.missReceipt, self.attempt
  if receipt and (receipt.ability ~= a or receipt.character ~= player.Character or a:IsAvailable(true)) then self:recover() end
  if not window then return end
  if window.ability ~= a or window.character ~= player.Character or (match.sample and window.flightId ~= match.sample.flightId) then
    self.attempt = nil
    return
  end
  if a:IsAvailable(true) then
    if now >= window.untilAt then self.attempt = nil end
    return
  end
  if now < window.untilAt then return end
  if now < window.untilAt + Game.windowAllowance() + self:padding() then return end
  self.attempt = nil
  if self:missed(a) then return end
  self.missReceipt = {
    source = "window-expired",
    ability = a,
    character = player.Character,
    flightId = window.flightId,
    at = now,
    flightStamp = match.sample and match.sample.serverTime or -INF,
    attempted = false,
    nonfatal = true,
  }
  match.spent, D.missLockout, D.missSource = true, true, "window-expired"
end
function AP:padding() return ping * 2 + jitter * 2 + max(Game.frameBudget() * 2, 0.035) end
function AP:window()
  local speed = Game.rep and Game.rep.syncData and Game.rep.syncData.Speed
  return Game.deflectWindow(finite(speed) and speed or (match.sample and match.sample.speed or Game.baseSpeed or 16))
end
function AP:reserve(at, stamp)
  local shot = reserve(match, at, stamp)
  shot.flightId = match.sample.flightId
  return shot
end
function Game.targetConfirmed(f, id)
  local s = f.sample
  if
    not s
    or s.pendingFrom ~= nil
    or s.targetId ~= id
    or workspace:GetAttribute("GameBallTarget") ~= id
    or s.flightId ~= workspace:GetAttribute("GameBallFlight")
    or (s.contact and clock() - s.receivedAt > 0.075)
    or not Game.fresh(s, clock(), Game.server())
    or not ball
    or ball ~= Game.currentBall()
  then
    return false
  end
  local data = child(workspace, "BallData")
  return data ~= nil and data:GetAttribute("Frozen") ~= true
end
function AP:targetConfirmed(f) return Game.targetConfirmed(f, uid) end
function AP:useFierce(f, a, fierce, reason)
  local s = f.sample
  if
    not running
    or mode ~= "match"
    or f ~= match
    or not s
    or not f.red
    or f.fierceUsedFlight == s.flightId
    or Game.blockAbility() ~= a
    or not a:IsOwnerAlive()
    or not self:targetConfirmed(f)
    or AP.pendingPull(clock())
    or type(fierce) ~= "table"
    or type(fierce.ActivateAndBlock) ~= "function"
    or not fierce:IsOwnerAlive()
    or not fierce:IsAvailable(false)
  then
    return false
  end
  if Game.deflectWindow(s.speed, false, true) <= 0 then return false end
  f.fierceFlight, f.fierceUsedFlight = s.flightId, s.flightId
  if self.missReceipt then self.missReceipt.attempted = true end
  local ok, err = pcall(fierce.ActivateAndBlock, fierce)
  if not ok then
    f.fierceFlight = nil
    Runtime.report(err)
    return false
  end
  lastManual, lastManualClick = a.LastDeflectCallAt, Game.lastClientClick(a)
  D.lastFierceReason, D.lastFierceFlight = reason, s.flightId
  return true
end
function AP:rescueEvidence(a, now)
  local receipt = self.missReceipt
  return self:missed(a) and not receipt.attempted and a:IsOwnerAlive() and (receipt.source == "window-expired" or receipt.nonfatal == true)
end
function AP:pressReady(a, predicted)
  local reason
  if not running or not a or Game.blockAbility() ~= a or not a:IsOwnerAlive() then
    reason = "owner-unavailable"
  elseif not a:IsAvailable(true) then
    reason = "block-active-or-unavailable"
  elseif Game.frozenUntil() then
    reason = "illusion-frozen"
  elseif not self:targetConfirmed(match) then
    reason = "target-unconfirmed"
  end
  D.lastPressGateReason = reason
  return reason == nil
end
function AP.dispatch(f, a, impactAt)
  if f.red ~= true or not running then return end
  local now, training = clock(), mode == "training"
  if training and f.spent then return end
  local b = budgets[mode]
  local at
  if training then
    at = max(now, b.last + CONFIG.trainGap, lockout, trainPending, AP:clickReadyAt(nil))
  else
    if f ~= match or AP.simpleLatched then
      D.status = "aguardando novo alvo confirmado"
      return
    end
    at = max(now, AP:clickReadyAt(a))
  end
  D.apClickGapMs, D.apClickWaitMs = (training and CONFIG.trainGap or CONFIG.serverClickGap) * 1000, max(0, at - now) * 1000
  if at > now then
    D.status = "aguardando intervalo do AP"
    Runtime.schedule(at)
    return
  end
  if not training and (not f.sample or not a) then return end
  local shot = training and reserve(f, now, Game.server()) or AP:reserve(now, Game.server())
  local ok, result, reason
  if training then
    ok, result, reason = pcall(Game.deflect, a)
    D.trainingTransport = "RP7 button"
    if ok and result then trainPending = now + T.MissCooldown end
  else
    ok, result, reason = pcall(Game.deflect, a)
  end
  if not ok then
    release(f, shot)
    S.transportErrors = S.transportErrors + 1
    Runtime.report(result)
    return
  end
  if result == false then
    if not training and reason == "button-input-unobserved" then
      f.blockedFlight, AP.targetLatched, AP.simpleLatched = shot.flightId, true, true
      D.status = "aguardando confirmação da entrada"
      return
    end
    release(f, shot)
    D.status = "defesa nao admitida: " .. tostring(reason)
    if
      not training
      and reason == "input-declined"
      and impactAt
      and f.sample
      and f.sample.flightId == shot.flightId
      and not shot.confirmed
      and not f.spent
      and f.blockedFlight ~= shot.flightId
      and not AP.attempt
      and impactAt <= clock() + ping + max(Game.frameBudget(), CONFIG.nativeClickGap) + Game.uncertainty(false)
      and AP:useFierce(f, a, Game.client.Abilities[19], "ap-declined")
    then
      f.blockedFlight = shot.flightId
      AP.pause("deflexo feroz apos entrada recusada")
      return
    end
    if reason == "ap-click-gap" or reason == "native-spacing" then Runtime.schedule(AP:clickReadyAt(training and nil or a)) end
    return
  end
  if training then
    Game.record(b, now, false)
  else
    f.blockedFlight, AP.targetLatched, AP.simpleLatched = shot.flightId, true, true
    lastManual, lastAbility, lastManualClick = a.LastDeflectCallAt, a, Game.lastClientClick(a)
  end
  S.calls, D.status = S.calls + 1, "defesa solicitada"
  Runtime.log("press", mode)
  Runtime.cancel()
end
function AP.pause(status, at)
  D.status = status
  Runtime.cancel()
  if at then Runtime.schedule(at) end
end
function AP.matchRadius(s, offset, distance, radius, window, net, frameTime, age, confirmedReturn)
  local closing = s.speed
  if s.previousPosition and distance > 0 then
    local delta = s.position - s.previousPosition
    local radial = -delta:Dot(offset) / (distance * s.sampleInterval)
    if not finite(radial) then return nil end
    closing = clamp(radial, 0, s.speed)
  end
  local step = min(frameTime, 0.05)
  local transit = clamp(s.receivedAtServer - s.serverTime, 0, net + step)
  local interval = min(s.sampleInterval or step, 0.05)
  local ceiling = window * CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100)
  -- Bound extrapolation between packets. Only a verified return earns an extra frame.
  local elapsed = clamp(age or 0, 0, min(interval + step, 0.05))
  local bonus = confirmedReturn and min(step, interval) or 0
  local lead = net + min(ceiling, transit + interval + step + elapsed + bonus)
  return radius + closing * lead, lead, closing
end
function AP.evaluate()
  local now = clock()
  AP.prepared = nil
  D.effectiveTarget = workspace:GetAttribute("GameBallTarget")
  if not AP.enabled then
    AP.clearWatch()
    AP.hint, match.hit = nil, nil
    D.status = "auto parry desativado"
    Runtime.cancel()
    return
  end
  local chosen, zone = Game.choose()
  D.mode = chosen or "idle"
  if chosen ~= mode or zone ~= area then
    AP.clearWatch()
    AP.hint, match.hit = nil, nil
    mode, area, active = chosen, zone, nil
    AP.bossArmed = chosen == "boss"
    AP.prediction, AP.predictionAttempt = nil, nil
    D.predictedTarget, D.effectiveTarget, D.predictionStatus = nil, nil, nil
    AP.targetLatched = false
    AP.attempt, AP.missReceipt = nil, nil
    Runtime.cancel()
    Runtime.log("mode", chosen or "idle")
  end
  if not mode then
    D.status = "idle"
    if Game.getData(player, "Lives", 0) > 0 and not D.matchReady then D.status = "match modules not ready" end
    return
  end
  local f, a, red
  if mode == "match" then
    red = Game.readMatch()
    if red then
      Game.resolveReturn(now)
      AP.clearWatch()
    end
    AP.resolveHint(match.sample, now)
    Game.observeParry()
    f, a = match, Game.blockAbility()
    if not a then
      AP.pause("native match ability unavailable")
      return
    end
    local frozenUntil = Game.frozenUntil()
    if frozenUntil then
      AP.prediction, D.predictedTarget = nil, nil
      D.effectiveTarget, D.predictionStatus = workspace:GetAttribute("GameBallTarget"), "illusion-frozen"
      AP.pause("congelado por ilusao", now + max(0, frozenUntil - Game.server()))
      return
    end
    if red and D.evaluatedTargetSignal ~= D.targetSignalId then
      D.evaluatedTargetSignal = D.targetSignalId
      D.signalToEvaluationMs = D.targetObservedAt and (clock() - D.targetObservedAt) * 1000 or nil
    end
    if a ~= lastAbility then
      lastAbility, lastManual, lastManualClick = a, a and a.LastDeflectCallAt, Game.lastClientClick(a)
    end
    if a and finite(a.LastDeflectCallAt) and a.LastDeflectCallAt ~= lastManual then
      local t, click = a.LastDeflectCallAt, Game.lastClientClick(a)
      local admitted = Game.clickQueue(a) == nil or (click ~= nil and click ~= lastManualClick)
      lastManual, lastManualClick = t, click
      if admitted and t >= budgets.match.last and now - t <= 1 then
        local fromSpam = Spam.state.ability == a and Spam.state.lastSpamCall == t
        if not fromSpam then S.manualCalls = S.manualCalls + 1 end
        Game.record(budgets.match, t, not fromSpam)
        local opened = AP.attempt and AP.attempt.ability == a and AP.attempt.call == t
        if opened and red and t >= (f.incomingAt or -INF) and not f.spent and f.sample and f.sample.targetId == uid then
          f.blockedFlight = AP:reserve(t, Game.server() - max(0, now - t)).flightId
        end
      end
    end
    if a then AP:observeWindow(a, now) end
    active = f
    if AP.simpleLatched then
      AP.pause("aguardando troca de alvo")
      return
    end
    if red ~= true then
      AP.watchOpponent(f.sample)
      AP.pause("aguardando alvo")
      return
    end
  else
    f = Game.trainingFeed(area)
    Game.expire(f, now, area)
    D.trainingStateSource, D.trainingColor = "BallState", f.red == nil and "unavailable" or f.red and "red" or "non-red"
  end
  active = f
  local s = f.sample
  if f.red ~= true or not s or (s.training and f.spent) then
    AP.pause("aguardando passagem")
    return
  end
  if not s.training and (AP.simpleLatched or not AP:targetConfirmed(f)) then
    AP.pause("aguardando novo alvo confirmado")
    return
  end
  local radius = s.training and T.DeflectDistance or Game.range(nil, nil, a)
  local window = not s.contact and Game.deflectWindow(s.speed, s.training) or nil
  if not finite(radius) or radius <= 0 or not finite(s.speed) or (not s.contact and (not finite(window) or window <= 0)) then
    AP.pause("raio ou janela indisponivel")
    return
  end
  local marginTime = 0
  local offset = s.position - root.Position
  local distance = offset.Magnitude
  local fullRadius, closing
  if s.contact then
    fullRadius, marginTime, closing = radius, 0, 0
  elseif s.training then
    marginTime = window * CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100) + max(0, ping)
    fullRadius, closing = radius + max(0, s.speed) * marginTime, s.speed
  else
    fullRadius, marginTime, closing = AP.matchRadius(s, offset, distance, radius, window, Game.apPing or ping, Game.frameBudget(), now - s.receivedAt, AP.prepared ~= nil)
    if not finite(fullRadius) then
      AP.pause("movimento invalido")
      return
    end
  end
  D.closingSpeed = closing
  D.apWindowFactor, D.windowMs, D.leadMs = CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100), window and window * 1000 or nil, marginTime * 1000
  D.apBaseRadius, D.apFullRadius, D.apDistance = radius, fullRadius, distance
  D.snapshotDistance, D.timeToImpactMs, D.predictionMs = distance, nil, nil
  S.evaluations = S.evaluations + 1
  if not finite(distance) or not finite(fullRadius) or distance > fullRadius then
    AP.pause("aguardando bola no raio")
    return
  end
  D.decisionReadyAt = clock()
  D.packetToDecisionMs = (D.decisionReadyAt - s.receivedAt) * 1000
  D.decisionSource = s.training and "training" or D.matchStateSource
  AP.dispatch(f, a)
end
