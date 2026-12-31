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
  if Spam.frozen() then return false, "ball-frozen" end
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
  elseif vector(s.direction) and s.direction.Magnitude > 0 and not s.missingDirection then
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
  if hint and Spam.windowRisk(a, who, other, s.targetId) then return false, "return-window" end
  if hint and Spam.dashRisk(a, who, other, s.targetId, true) then return false, "dash-return" end
  return true, incoming and "incoming" or "return"
end
function Spam.activeAim(who, part, view, roster)
  local selected = Spam.aimedAt(who, part, view, roster)
  if not selected or selected:GetAttribute("DarkSealed") == true then return selected end
  local origin = (view.Position - part.Position).Magnitude > 64 and part.Position or view.Position
  local char = selected and selected.Character
  local target = char and child(char, "HumanoidRootPart")
  if target and (target.Position - origin):Dot(view.LookVector) < 0 then return nil end
  return selected
end
function Spam.frozen()
  local data = child(workspace, "BallData")
  return data and data:GetAttribute("Frozen") == true
end

function Spam.dashVelocity(who, part)
  if who == player and Game.client and Game.client.Abilities then
    for _, ability in pairs(Game.client.Abilities) do
      if type(ability) == "table" and ability.DashRoot == part and vector(ability.MoveDir) then
        return ability.MoveDir * 120
      end
    end
  end
  local v = part.AssemblyLinearVelocity
  if not vector(v) then return nil end
  local speed = v.Magnitude
  if speed > 0 and speed <= 121 and (Game.getData(who, "IsDashing", false) == true or math.abs(speed - 120) <= 1) then
    return v
  end
end

-- Travel to a radius with constant acceleration up to the replicated speed cap.
function Spam.travel(distance, speed, accel, cap)
  if distance <= 0 then return 0 end
  if accel <= 0 or speed >= cap then return distance / speed end
  local ramp = (cap - speed) / accel
  local covered = (speed + cap) * 0.5 * ramp
  if distance > covered then return ramp + (distance - covered) / cap end
  return 2 * distance / (speed + sqrt(speed * speed + 2 * accel * distance))
end

function Spam.windowRisk(a, who, part, target)
  local s = match.sample
  if not s or s.targetId ~= target or s.pendingFrom or s.unaligned or s.bounced or s.contact
    or not finite(s.speed) or s.speed <= 0 or not Game.targetConfirmed(match, target) then return false end
  local speed, accel = s.speed, max(0, s.accel or 0)
  local cap = max(speed, s.maxSpeed or Game.maxSpeed or speed)
  local net = max(0, Game.apPing or ping)
  local own = Game.range(player, nil, a)
  local turn, outbound = s.position, 0
  local full
  if target ~= uid then
    -- Same remote reach as BlockStart. DeflectRange already includes resilience.
    full = Game.range(who) + speed * (Game.deflectWindow(speed, false, nil, who) * 0.8 + net)
    local path = part.Position - s.position
    local length = path.Magnitude
    if length > full then
      local distance = length - full
      turn = s.position + path * (distance / length)
      outbound = Spam.travel(distance, speed, accel, cap)
    end
    local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect() or 0
    speed = min(max(cap, Game.maxSpeed or cap), speed + accel * outbound + max(0, bonus))
    cap = max(speed, cap)
  end
  local back = Spam.travel((turn - root.Position).Magnitude - own, speed, accel, cap)
  local age = max(0, Game.server() - s.serverTime)
  local remaining = max(0, outbound + back - age - net)
  local pressSpeed = min(cap, speed + accel * max(0, age + net - outbound))
  local limit = Game.deflectWindow(pressSpeed) * 0.65
  if not finite(remaining) or not finite(limit) or limit <= 0 then return false end
  D.spamOpponentRadius, D.spamOutboundMs, D.spamReturnMs = full, outbound * 1000, back * 1000
  D.spamRemainingMs, D.spamLimitMs = remaining * 1000, limit * 1000
  return remaining + 1e-7 >= limit
end

function Spam.packetGate(s)
  local id = Spam.opponentId
  if not id or match.sample ~= s or not root or (s.targetId ~= id and s.targetId ~= uid) then return end
  local who, part = Game.liveOpponent(id)
  local a = Game.blockAbility()
  if part and a and Spam.windowRisk(a, who, part, s.targetId) then Spam.stopExchange("return-window") end
end

function Spam.dashRisk(a, who, part, target, preview)
  local mine, theirs = Spam.dashVelocity(player, root), Spam.dashVelocity(who, part)
  local now = clock()
  if not preview then
    Spam.myDash = mine and (Spam.myDash or now) or nil
    Spam.theirDash = theirs and (Spam.theirDash or now) or nil
  end
  if not mine and not theirs then return false end
  local s = match.sample
  if not s or s.targetId ~= target or s.pendingFrom or s.unaligned or s.bounced or s.speed <= 0
    or not Game.targetConfirmed(match, target) then return false end
  local t1 = mine and max(0, 0.2 - (now - (Spam.myDash or now))) or 0
  local t2 = theirs and max(0, 0.2 - (now - (Spam.theirDash or now))) or 0
  if max(t1, t2) <= 0 then return false end
  local finish = mine and root.Position + mine * t1 or root.Position
  local enemy = theirs and part.Position + theirs * t2 or part.Position
  local span = (finish - enemy).Magnitude
  if span <= (root.Position - part.Position).Magnitude then return false end
  local own, other = Game.range(player, nil, a), Game.range(who)
  local gap = span - own - other
  if gap <= 0 then return false end
  local net = Game.apPing or ping
  local age = max(0, Game.server() - s.serverTime)
  local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect() or 0
  local cap = max(s.speed, s.maxSpeed or Game.maxSpeed or math.huge)
  local acceleration = max(0, s.accel or 0)
  local speed = min(cap, s.speed + max(0, bonus) + acceleration * (max(t1, t2) + age + net))
  local window = min(Game.deflectWindow(speed), Game.deflectWindow(speed, false, nil, who))
  local budget = min(window, net + jitter + Game.frameBudget() + window * CONFIG.apWindowFactorMax * CONFIG.apPrecision / 100)
  -- Estimate the moving contact point, then the next return after separation.
  local incoming = target == uid
  local receiver = incoming and root.Position or part.Position
  local motion = incoming and mine or (not incoming and theirs)
  local duration = incoming and t1 or t2
  local radius = incoming and own or other
  local arrival = 0
  for _ = 1, 3 do
    local at = motion and receiver + motion * min(duration, arrival) or receiver
    local distance = max(0, (at - s.position).Magnitude - radius)
    local rate = min(cap, s.speed + 0.5 * acceleration * (arrival + age))
    arrival = max(0, distance / rate - age)
  end
  local eta = arrival + (incoming and 0 or gap / speed)
  D.dashReturnMs, D.dashBudgetMs = eta * 1000, budget * 1000
  return gap / speed > budget or eta > budget
end

function Spam.checkActive(a)
  local id = Spam.opponentId
  if not id then return false end
  if Spam.frozen() then return Spam.stopExchange("ball-frozen") end
  local target = workspace:GetAttribute("GameBallTarget")
  if target == 0 or target == -1 or target == -99999 then return Spam.stopExchange("reset") end
  local redirect = finite(target) and target ~= uid and target ~= id
  if redirect then id = target end
  local who, other = Game.liveOpponent(id)
  if not other then return Spam.stopExchange("opponent") end
  local redirected = redirect or Spam.redirectId == id
  if redirected and (other.Position - root.Position).Magnitude > Game.range(player, nil, a) then
    return Spam.stopExchange("third-range")
  end
  local roster, camera = AP.roster(), workspace.CurrentCamera
  local remote = Game.getData(who, "CamCFrame", nil)
  local back = Spam.aimedAt(who, other, remote, roster)
  if (back and back ~= player) or (redirected and back ~= player) then return Spam.stopExchange("remote-aim") end
  if redirect then
    Spam.opponentId, Spam.redirectId, Spam.theirDash = id, id, nil
  end
  if not redirected or target == uid then
    local selected = Spam.aimedAt(player, root, camera and camera.CFrame, roster)
    if selected and selected ~= who then return Spam.stopExchange("local-aim") end
    Spam.redirectId = nil
  end
  if Spam.windowRisk(a, who, other, target) then return Spam.stopExchange("return-window") end
  if Spam.dashRisk(a, who, other, target) then return Spam.stopExchange("dash-return") end
  Spam.checkedTarget, Spam.checked = target, true
  Spam.dashWho, Spam.dashPart = who, other
  if Spam.bindViews then Spam.bindViews(who, camera) end
  return true, "exchange"
end

function Spam.localViewChanged()
  if not running or not Spam.opponentId or not root or Spam.redirectId then return end
  local camera = workspace.CurrentCamera
  if camera ~= Spam.boundCamera then return Spam.recheck() end
  local selected = Spam.aimedAt(player, root, camera and camera.CFrame, AP.roster())
  if selected and selected ~= Spam.boundWho then Spam.stopExchange("local-aim") end
end

function Spam.remoteViewChanged()
  if not running or not Spam.opponentId or not Spam.dashPart or not Spam.boundWho then return end
  local who = Spam.boundWho
  local back = Spam.aimedAt(who, Spam.dashPart, Game.getData(who, "CamCFrame", nil), AP.roster())
  if (back and back ~= player) or (Spam.redirectId and back ~= player) then Spam.stopExchange("remote-aim") end
end

function Spam.recheck()
  if not running or not Spam.opponentId or not root then return end
  local a = Game.blockAbility()
  if a then Spam.checkActive(a) end
end

function Spam.stopExchange(reason)
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and (not Spam.activeStamp or stamp > Spam.activeStamp) then Spam.activeStamp = stamp end
  D.lastSpamExit, D.spamGateReason, D.spamming = reason, reason, false
  Spam.stoppedAt, Spam.activeStamp, Spam.opponentId = Spam.activeStamp, nil, nil
  Spam.dashWho, Spam.dashPart = nil, nil
  Spam.checked = false
  Spam.exchangeBall, Spam.redirectId, Spam.myDash, Spam.theirDash = nil, nil, nil, nil
  if Spam.bindViews then Spam.bindViews(nil, nil) end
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
    if allowed then return Spam.checkActive(a) end
    return allowed, reason
  end
  if not Spam.enabled or Spam.manualEnabled or not AP.enabled or mode ~= "match" then return Spam.stopExchange("disabled") end
  if not root or not a or not a:IsOwnerAlive() then return Spam.stopExchange("inactive") end
  if not Spam.exchangeBall or Game.currentBall() ~= Spam.exchangeBall then return Spam.stopExchange("ball-removed") end
  if Spam.frozen() then return Spam.stopExchange("ball-frozen") end
  local target = workspace:GetAttribute("GameBallTarget")
  if target ~= Spam.checkedTarget or not Spam.checked then return Spam.checkActive(a) end
  local _, other = Game.liveOpponent(id, Spam.dashWho)
  if not other then return Spam.stopExchange("opponent") end
  return true, "exchange"
end
