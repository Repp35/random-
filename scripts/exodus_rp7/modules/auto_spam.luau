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
function Spam.checkExchange(a, stamp)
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
  local continuing = shared and Spam.activeStamp == stamp
  local elapsed = s.serverTime - stamp + max(0, clock() - s.receivedAt)
  if continuing then budget = min(window, budget + Game.frameBudget()) end
  if age < 0 or age >= window or elapsed >= budget then return false, "late" end
  local delta = other.Position - root.Position
  local drift = other.AssemblyLinearVelocity - root.AssemblyLinearVelocity
  local span = max(delta.Magnitude, (delta + drift * net).Magnitude)
  local leg = max(0, span - own - theirs) / s.speed
  local margin = jitter + Game.frameBudget()
  if not finite(span) or not finite(budget) or 2 * leg + margin >= budget then return false, "separation" end
  if leg > 0 then
    if not incoming or delta:Dot(drift) > 0 then return false, "opening" end
    local last = match.latestParry
    if last and last.stamp == stamp then last = match.previousParry end
    if not last or last.by ~= uid or last.target ~= by or last.stamp >= stamp or stamp - last.stamp > budget then return false, "unconfirmed-return" end
  end
  if not incoming and not shared then return false, "outbound" end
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
  if not vector(relative) then return false, "no-direction" end
  if offset:Dot(relative) > 0 then
    local nextOffset = offset + relative * Game.frameBudget()
    if not continuing or nextOffset.Magnitude > radius then return false, "departing" end
  end
  local horizon = min(budget - elapsed, window - age)
  local hit = contact(offset, offset + relative * horizon, radius * radius)
  if not hit or (not continuing and hit * horizon + leg + margin >= horizon) then return false, "miss-risk" end
  local roster, camera = AP.roster(), workspace.CurrentCamera
  local localTarget = Spam.aimedAt(player, root, camera and camera.CFrame, roster)
  local remoteTarget = Spam.aimedAt(who, other, Game.getData(who, "CamCFrame", nil), roster)
  if localTarget and localTarget ~= who then return false, "local-aim" end
  if remoteTarget and remoteTarget ~= player then return false, "remote-aim" end
  if not localTarget or not remoteTarget then return false, "await-camera" end
  return true, incoming and "incoming" or "return"
end
function Spam.authorize(a)
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and Spam.stoppedAt and stamp <= Spam.stoppedAt then return false, "await-parry" end
  local allowed, reason = Spam.checkExchange(a, stamp)
  if allowed then
    Spam.activeStamp = stamp
  elseif Spam.activeStamp and (reason == "separation" or reason == "opening" or reason == "outbound"
    or reason == "departing" or reason == "late" or reason == "local-aim" or reason == "remote-aim") then
    Spam.stoppedAt, Spam.activeStamp = Spam.activeStamp, nil
  end
  return allowed, reason
end
