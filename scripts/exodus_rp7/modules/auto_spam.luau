--!strict
-- [[ auto spam ]]

Spam.enabled = false
function Spam.aimedAt(who, part, view, roster)
  if not Game.aim or typeof(view) ~= "CFrame" or not vector(view.Position) or not vector(view.LookVector) then return nil end
  local origin = (view.Position - part.Position).Magnitude > 64 and part.Position or view.Position
  local teams = who:GetAttribute("PlayerTeam") ~= nil
  local spatial = who == player and Game.client and Game.client.Abilities and Game.client.Abilities[28]
  if
    spatial
    and workspace:GetAttribute("CurGamemode") ~= 3
    and finite(spatial.HitCounter)
    and finite(spatial.HitsRequired)
    and spatial.HitCounter >= spatial.HitsRequired - 1
  then
    return Game.aim:FindClosestPlayerFromArray(who, part.Position, roster, teams)
  end
  return Game.aim:FindClosestPlayerToCameraFromArray(who, origin, view.LookVector, roster, teams)
end
function Spam.checkExchange(a, stamp, hint)
  if Game.inputBusy then return false, "input-busy" end
  local s = match.sample
  if
    not AP.enabled
    or mode ~= "match"
    or not root
    or not s
    or not a
    or not a:IsOwnerAlive()
    or Game.frozenUntil()
    or AP:missed(a)
    or AP.pendingPull(clock())
    or s.bounced
    or s.unaligned
    or s.speed <= 0
    or not Game.targetConfirmed(match, s.targetId)
  then
    return false, "inactive"
  end
  local by = workspace:GetAttribute("LastParryBy")
  local incoming = s.targetId == uid
  if
    not finite(stamp)
    or stamp > s.serverTime
    or workspace:GetAttribute("LastParryTarget") ~= s.targetId
    or not finite(by)
    or by == s.targetId
    or (not incoming and by ~= uid)
  then
    return false, "pair"
  end
  if hint then
    local age = clock() - hint.at
    if incoming or hint ~= AP.hint or hint.resolved or hint.by ~= s.targetId or hint.target ~= uid
      or hint.flight ~= s.flightId or not hint.track or not hint.track.IsPlaying
      or age < 0 or age > CONFIG.targetPredictionMaxAge then return false, "stale-block" end
  end
  if incoming and (match.blockedFlight ~= s.flightId or not AP.simpleLatched) then return false, "ap-first" end
  local id = incoming and by or s.targetId
  local who, other = Game.liveOpponent(id)
  if not other then return false, "opponent" end
  local own, theirs = Game.range(player, nil, a), Game.range(who)
  local mine = Game.deflectWindow(s.speed)
  local window = min(mine, Game.deflectWindow(s.speed, false, nil, who))
  local net = (Game.apPing or ping) + jitter + Game.frameBudget()
  local shared = (s.position - root.Position).Magnitude <= own and (s.position - other.Position).Magnitude <= theirs
  local budget = window * CONFIG.apWindowFactorMax * (shared and 1 or CONFIG.apPrecision / 100)
  local age = Game.server() - stamp
  local elapsed = s.serverTime - stamp + max(0, clock() - s.receivedAt)
  if age < 0 or age >= window or elapsed >= budget then return false, "late" end
  local delta = other.Position - root.Position
  local drift = other.AssemblyLinearVelocity - root.AssemblyLinearVelocity
  local span = max(delta.Magnitude, (delta + drift * net).Magnitude)
  local leg = max(0, span - own - theirs) / s.speed
  local margin = jitter + Game.frameBudget()
  if not finite(span) or not finite(budget) or 2 * leg + margin >= budget then return false, "separation" end
  if player:GetAttribute("DarkSealed") or who:GetAttribute("DarkSealed") then return false, "dark-seal" end
  if hint and delta:Dot(drift) > 0 and not shared then return false, "opening" end
  if leg > 0 and not hint then
    if not incoming or delta:Dot(drift) > 0 then return false, "opening" end
    local last = match.latestParry
    if last and last.stamp == stamp then last = match.previousParry end
    if not last or last.by ~= uid or last.target ~= by or last.stamp >= stamp or stamp - last.stamp > budget then return false, "unconfirmed-return" end
  end
  if not incoming and not shared and not hint then return false, "outbound" end
  local part, radius = incoming and root or other, incoming and own or theirs
  local offset = s.position - part.Position
  local velocity
  if s.previousPosition and s.sampleInterval and s.sampleInterval > 0 then
    velocity = (s.position - s.previousPosition) * (1 / s.sampleInterval)
  elseif s.contact and offset.Magnitude <= radius then
    velocity = part.AssemblyLinearVelocity
  elseif vector(s.direction) and s.direction.Magnitude > 0 and (not s.nativeFlight or s.nativeFlight.bufferSnapshot or s.nativeFlight.dir) then
    velocity = s.direction.Unit * s.speed
  else
    return false, "no-direction"
  end
  local relative = velocity - part.AssemblyLinearVelocity
  if not vector(relative) or offset:Dot(relative) > 0 then return false, "departing" end
  local horizon = min(budget - elapsed, window - age)
  local hit = contact(offset, offset + relative * horizon, radius * radius)
  if not hit or hit * horizon + leg + margin >= horizon then return false, "miss-risk" end
  if hint then
    local eta = hit * horizon
    local turn = s.position + velocity * eta
    local back = max(0, (turn - root.Position - root.AssemblyLinearVelocity * eta).Magnitude - own)
    local remaining = eta + back / s.speed - max(0, Game.server() - s.serverTime)
    if remaining > min(net, horizon - margin) or eta > net then return false, "early-block" end
  end
  local roster, camera = AP.roster(), workspace.CurrentCamera
  if Spam.activeAim(player, root, camera and camera.CFrame, roster) ~= who then return false, "local-aim" end
  if Spam.activeAim(who, other, Game.getData(who, "CamCFrame", nil), roster) ~= player then return false, "remote-aim" end
  return true, incoming and "incoming" or "return"
end
function Spam.activeAim(who, part, view, roster)
  local selected = Spam.aimedAt(who, part, view, roster)
  if not selected then return nil end
  local origin = (view.Position - part.Position).Magnitude > 64 and part.Position or view.Position
  local char = selected and selected.Character
  local target = char and child(char, "HumanoidRootPart")
  if target and (target.Position - origin):Dot(view.LookVector) < 0 then return nil end
  return selected
end
function Spam.travelTime(distance, speed, accel, cap, closing)
  if distance <= 0 then return 0 end
  local rate = speed + closing
  if accel <= 0 or speed >= cap then return distance / rate end
  local ramp = (cap - speed) / accel
  local covered = (rate + 0.5 * accel * ramp) * ramp
  if distance > covered then return ramp + (distance - covered) / (cap + closing) end
  return 2 * distance / (rate + sqrt(rate * rate + 2 * accel * distance))
end
function Spam.canHandOff(a, who, other, target, stamp)
  local s = match.sample
  if
    not s
    or s.targetId ~= target
    or s.pendingFrom
    or s.unaligned
    or s.bounced
    or not finite(stamp)
    or stamp ~= Spam.activeStamp
    or s.serverTime < stamp
    or not finite(s.speed)
    or s.speed <= 0
    or not Game.targetConfirmed(match, target)
  then
    return nil
  end
  local delta = other.Position - root.Position
  local span = delta.Magnitude
  local own, theirs = Game.range(player, nil, a), Game.range(who)
  local gap = span - own - theirs
  if not finite(gap) then return nil end
  if Game.deflectWindow(s.speed) <= 0 then return true end
  if span <= 0 or ((s.position - root.Position).Magnitude <= own and (s.position - other.Position).Magnitude <= theirs) then return false end
  local axis = delta.Unit
  local offset = s.position - root.Position
  local along = offset:Dot(axis)
  if along < -own or along > span + theirs or (offset - axis * along).Magnitude > max(own, theirs) then return nil end
  local net, step = Game.apPing or ping, Game.frameBudget()
  local age = max(0, Game.server() - s.serverTime)
  local accel = max(0, s.accel or 0)
  local cap = max(s.speed, s.maxSpeed or Game.maxSpeed or s.speed)
  if s.previousPosition and s.sampleInterval and s.sampleInterval > 0 then
    local movement = (s.position - s.previousPosition):Dot(axis)
    if (target == uid and movement > 0) or (target ~= uid and movement < 0) then return nil end
  end
  local pressSpeed = min(cap, s.speed + accel * (age + net))
  local toward = max(0, root.AssemblyLinearVelocity:Dot(axis))
  local outbound, backDistance, speed = 0, max(0, along - own), s.speed
  if target ~= uid then
    local approach = max(0, -other.AssemblyLinearVelocity:Dot(axis))
    outbound = Spam.travelTime(span - theirs - along, speed, accel, cap, approach)
    local turn = max(along, span - theirs - approach * outbound)
    backDistance = max(0, min(span, turn) - own - toward * outbound)
    local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect() or 0
    local atTurn = min(cap, speed + accel * outbound)
    cap = max(atTurn, Game.maxSpeed or s.maxSpeed or atTurn + bonus)
    speed = min(cap, atTurn + max(0, bonus))
  end
  if outbound <= age + net then pressSpeed = min(cap, speed + accel * (age + net - outbound)) end
  local back = Spam.travelTime(backDistance, speed, accel, cap, toward)
  local early = outbound + back - age - net
  if not finite(early) then return nil end
  if early <= 0 then return false end
  local transit = max(0, (s.receivedAtServer or s.serverTime) - s.serverTime)
  local window = Game.deflectWindow(pressSpeed)
  local limit = min(window, window * CONFIG.apWindowFactorMax)
  if not finite(limit) or limit <= 0 then return nil end
  if early <= limit then return false end
  local projected = {
    speed = speed,
    serverTime = s.serverTime,
    receivedAtServer = s.serverTime + transit,
    sampleInterval = s.sampleInterval,
  }
  local full = AP.matchRadius(projected, axis * (own + backDistance), own + backDistance, own, Game.deflectWindow(speed), net, step)
  if not finite(full) then return nil end
  local toFull = Spam.travelTime(backDistance - (full - own), speed, accel, cap, toward)
  local untilAP = outbound + toFull - age + transit
  if early < window and untilAP <= jitter + step then return false end
  D.spamFullRadius, D.spamUntilAP = full, untilAP * 1000
  local available = max(0, age + net + limit - outbound)
  local ramp = accel > 0 and min(available, (cap - speed) / accel) or 0
  D.spamHandoffGap = backDistance
  D.spamHandoffReach = (speed + toward) * available + accel * ramp * (available - ramp * 0.5)
  D.spamOutboundMs, D.spamReturnMs = outbound * 1000, back * 1000
  D.spamEarlyMs, D.spamLimitMs = early * 1000, limit * 1000
  return true
end
function Spam.stopExchange(reason)
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and (not Spam.activeStamp or stamp > Spam.activeStamp) then Spam.activeStamp = stamp end
  D.lastSpamExit, D.spamGateReason, D.spamming = reason, reason, false
  if Spam.watched then
    Runtime.bind("as-view", nil)
    Runtime.bind("as-opponent-view", nil)
    Spam.watched, Spam.watchedCamera = nil, nil
  end
  Spam.stoppedAt, Spam.activeStamp, Spam.opponentId = Spam.activeStamp, nil, nil
  Spam.defense = nil
  Spam.state.pendingButton = nil
  Spam.state.allowed = false
  return false, reason
end
function Spam.watchAim(who, other, camera)
  if Spam.watched == who and Spam.watchedCamera == camera then return end
  if not camera or not camera.GetPropertyChangedSignal then return end
  Spam.watched, Spam.watchedCamera = who, camera
  Runtime.bind("as-view", camera, camera:GetPropertyChangedSignal("CFrame"), function()
    if not running or Spam.watchedCamera ~= camera or workspace.CurrentCamera ~= camera or not root then return end
    local selected = Spam.activeAim(player, root, camera.CFrame, AP.roster())
    if selected ~= Spam.watched and Spam.opponentId then Spam.stopExchange("local-aim") end
  end)
  if who.GetAttributeChangedSignal then
    Runtime.bind("as-opponent-view", who, who:GetAttributeChangedSignal("CamCFrame"), function()
      if not running or Spam.watched ~= who or not Spam.opponentId then return end
      local view = Game.getData(who, "CamCFrame", nil)
      if view and Spam.activeAim(who, other, view, AP.roster()) ~= player then Spam.stopExchange("remote-aim") end
    end)
  end
end
function Spam.locked(a)
  if not a or not finite(a.Cooldown) or a.Cooldown <= 0 then return false end
  local now = clock()
  if finite(a.PendingPredictUntil) and now < a.PendingPredictUntil then return false end
  if finite(a.PredictedResetUntil) and now < a.PredictedResetUntil then return false end
  return true
end
function Spam.authorize(a)
  local stamp = workspace:GetAttribute("LastParryAt")
  local id = Spam.opponentId
  if Spam.locked(a) then
    if id and a.Cooldown > Game.frameBudget() then return Spam.stopExchange("miss-lockout") end
    return false, "cooldown"
  end
  if not id then
    if finite(stamp) and Spam.stoppedAt and stamp <= Spam.stoppedAt then return false, "await-parry" end
    local allowed, reason = Spam.checkExchange(a, stamp)
    if allowed then
      Spam.activeStamp = stamp
      Spam.opponentId = match.sample.targetId == uid and workspace:GetAttribute("LastParryBy") or match.sample.targetId
      local who, other = Game.liveOpponent(Spam.opponentId)
      Spam.watchAim(who, other, workspace.CurrentCamera)
    end
    return allowed, reason
  end
  local target = workspace:GetAttribute("GameBallTarget")
  local by = workspace:GetAttribute("LastParryBy")
  local to = workspace:GetAttribute("LastParryTarget")
  if not AP.enabled or mode ~= "match" or not root or not a or not a:IsOwnerAlive() or AP:missed(a) then return Spam.stopExchange("inactive") end
  if target == 0 then return Spam.stopExchange("reset") end
  if finite(target) and target ~= uid and target ~= id then return Spam.stopExchange("third-target") end
  if finite(stamp) and stamp > Spam.activeStamp then
    if not ((by == uid and to == id) or (by == id and to == uid)) then return Spam.stopExchange("pair-changed") end
    Spam.activeStamp = stamp
  end
  local who, other = Game.liveOpponent(id)
  if not other then return Spam.stopExchange("opponent") end
  if player:GetAttribute("DarkSealed") == true or who:GetAttribute("DarkSealed") == true then return Spam.stopExchange("dark-seal") end
  if Game.frozenUntil() then return Spam.stopExchange("illusion-frozen") end
  local roster, camera = AP.roster(), workspace.CurrentCamera
  Spam.watchAim(who, other, camera)
  local view = camera and camera.CFrame
  local remote = Game.getData(who, "CamCFrame", nil)
  if not view or not remote then return false, "camera-unavailable" end
  if Spam.activeAim(player, root, view, roster) ~= who then return Spam.stopExchange("local-aim") end
  if Spam.activeAim(who, other, remote, roster) ~= player then return Spam.stopExchange("remote-aim") end
  if to ~= target or not ((by == uid and to == id) or (by == id and to == uid)) then return false, "pair-unconfirmed" end
  if Game.inputBusy or AP.pendingPull(clock()) then return false, "input-pending" end
  local handoff = Spam.canHandOff(a, who, other, target, stamp)
  if handoff == nil then return false, "flight-unconfirmed" end
  if handoff then return Spam.stopExchange("ap-handoff") end
  return true, "exchange"
end
