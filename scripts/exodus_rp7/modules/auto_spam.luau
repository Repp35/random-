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
function Spam.stopExchange(reason)
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and (not Spam.activeStamp or stamp > Spam.activeStamp) then Spam.activeStamp = stamp end
  D.lastSpamExit, D.spamGateReason, D.spamming = reason, reason, false
  Spam.stoppedAt, Spam.activeStamp, Spam.opponentId = Spam.activeStamp, nil, nil
  Spam.exchangeBall = nil
  Spam.state.pendingButton = nil
  Spam.state.allowed = false
  return false, reason
end
function Spam.locked(a)
  if not a or not finite(a.Cooldown) or a.Cooldown <= 0 then return false end
  local now = clock()
  if finite(a.PendingPredictUntil) and now < a.PendingPredictUntil then return false end
  if finite(a.PredictedResetUntil) and now < a.PredictedResetUntil then return false end
  return true
end
function Spam.authorize(a)
  local id = Spam.opponentId
  if not id then
    if Spam.locked(a) then return false, "cooldown" end
    local stamp = workspace:GetAttribute("LastParryAt")
    if finite(stamp) and Spam.stoppedAt and stamp <= Spam.stoppedAt then return false, "await-parry" end
    local allowed, reason = Spam.checkExchange(a, stamp)
    if allowed then
      Spam.activeStamp, Spam.exchangeBall = stamp, Game.currentBall()
      Spam.opponentId = match.sample.targetId == uid and workspace:GetAttribute("LastParryBy") or match.sample.targetId
    end
    return allowed, reason
  end
  if not Spam.enabled or Spam.manualEnabled or not AP.enabled or mode ~= "match" then return Spam.stopExchange("disabled") end
  if not root or not a or not a:IsOwnerAlive() then return Spam.stopExchange("inactive") end
  if not Spam.exchangeBall or Game.currentBall() ~= Spam.exchangeBall then return Spam.stopExchange("ball-removed") end
  local target = workspace:GetAttribute("GameBallTarget")
  if target == 0 or target == -1 or target == -99999 then return Spam.stopExchange("reset") end
  if finite(target) and target ~= uid and target ~= id then return Spam.stopExchange("third-target") end
  local _, other = Game.liveOpponent(id)
  if not other then return Spam.stopExchange("opponent") end
  return true, "exchange"
end
