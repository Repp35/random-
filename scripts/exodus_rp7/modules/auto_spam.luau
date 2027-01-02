--!strict
-- [[ auto spam ]]

Spam.enabled = true
Spam.darkPlayers = {}
function Spam.resetClash()
  local stamp = workspace:GetAttribute("LastParryAt")
  local previous = Spam.clash and Spam.clash.stamp
  Spam.clashFloor = max(Spam.clashFloor or -math.huge, finite(stamp) and stamp or -math.huge, previous or -math.huge)
  Spam.clash = nil
end
function Spam.observeClash()
  if not Spam.opponentId then return end
  local stamp = workspace:GetAttribute("LastParryAt")
  local by, target = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
  if
    not finite(stamp)
    or stamp <= (Spam.clashFloor or -math.huge)
    or not finite(by)
    or not finite(target)
    or by == target
    or stamp > Game.server()
    or not ((by == uid and target == Spam.opponentId) or (by == Spam.opponentId and target == uid))
    or workspace:GetAttribute("GameBallTarget") ~= target
  then
    return
  end
  if not Spam.clash or stamp > Spam.clash.stamp then Spam.clash = { stamp = stamp, by = by, target = target } end
end
function Spam.isInClash()
  local state = Spam.clash
  if not state or not root then return false end
  local age = Game.server() - state.stamp
  local target = workspace:GetAttribute("GameBallTarget")
  if age > 1 and (age > 2.5 or (finite(target) and target ~= state.target)) then
    local s = match.sample
    if (target ~= uid and target ~= Spam.opponentId) or not s or not Spam.validMotion(s, target) or not Game.fresh(s, clock(), Game.server()) then
      return false
    end
  end
  local id
  if state.by == uid then
    id = state.target
  elseif state.target == uid then
    id = state.by
  else
    return false
  end
  local who, part = Game.liveOpponent(id)
  return who ~= nil and who ~= player and part ~= nil and (root.Position - part.Position).Magnitude <= 35
end
function Spam.aimedAt(who, part, view, roster, strict)
  if not Game.aim or typeof(view) ~= "CFrame" or not vector(view.Position) or not vector(view.LookVector) then return nil end
  if view.LookVector.Magnitude < 0.5 then return nil end
  local origin = (view.Position - part.Position).Magnitude > 64 and part.Position or view.Position
  local teams = who:GetAttribute("PlayerTeam") ~= nil
  local spatial = who == player and Game.client and Game.client.Abilities and Game.client.Abilities[28]
  if
    spatial
    and workspace:GetAttribute("CurGamemode") ~= 3
    and finite(spatial.HitCounter)
    and finite(spatial.HitsRequired)
    and spatial.HitCounter >= spatial.HitsRequired - 1
    and Game.aim.FindClosestPlayerFromArray
  then
    local nearest = Game.aim:FindClosestPlayerFromArray(who, part.Position, roster, teams)
    if nearest then return nearest end
  end
  local selected = Game.aim:FindClosestPlayerToCameraFromArray(who, origin, view.LookVector, roster, teams)
  if selected then return selected end
  if strict and Game.aim.GetPositionOfPlayer then
    local valid = Game.aim:GetPositionOfPlayer(who)
    local team = teams and who:GetAttribute("PlayerTeam")
    if not valid[1] then return nil end
    local nearest, distance = nil, math.huge
    for _, candidate in ipairs(roster) do
      if candidate ~= who and (not teams or candidate:GetAttribute("PlayerTeam") ~= team) then
        local position = Game.aim:GetPositionOfPlayer(candidate)
        if position[1] then
          if not teams and candidate:GetAttribute("DarkSealed") then return candidate end
          local gap = (valid[2] - position[2]).Magnitude
          if gap < distance then
            nearest, distance = candidate, gap
          end
        end
      end
    end
    return nearest
  end
  if not Game.aim.FindClosestPlayerFromArray then return nil end
  return Game.aim:FindClosestPlayerFromArray(who, part.Position, roster, teams)
end
function Spam.darkReturn(candidate, roster)
  local live, other = Game.liveOpponent(candidate.UserId)
  if live ~= candidate or not other then return nil, "await-dark" end
  local ability = Game.blockAbility()
  if not ability then return nil, "await-dark" end
  if (other.Position - root.Position).Magnitude > Game.range(player, nil, ability) then return false, "third-range" end
  local aim = Spam.aimedAt(candidate, other, Game.getData(candidate, "CamCFrame", nil), roster, true)
  if not aim then return nil, "await-dark" end
  if aim ~= player then return false, "remote-aim" end
  return true
end
function Spam.mutualAim(who, part, active, strict)
  if strict and who:GetAttribute("IsGrinchBoss") == true then
    local target = workspace:GetAttribute("GameBallTarget")
    local by = workspace:GetAttribute("LastParryBy")
    local destination = workspace:GetAttribute("LastParryTarget")
    if active and (not finite(target) or not finite(destination) or not finite(by) or target ~= destination) then return true end
    if target ~= destination or not ((by == uid and target == who.UserId) or (by == who.UserId and target == uid)) then return false, "target-changed" end
    return true
  end
  local roster, camera = AP.roster(), workspace.CurrentCamera
  if strict and next(Spam.darkPlayers) then
    local team = player:GetAttribute("PlayerTeam")
    for _, candidate in ipairs(roster) do
      if
        Spam.darkPlayers[candidate]
        and candidate ~= player
        and candidate ~= who
        and candidate:GetAttribute("IsCloaked") ~= true
        and (team == nil or candidate:GetAttribute("PlayerTeam") ~= team)
      then
        local valid, reason = Spam.darkReturn(candidate, roster)
        if valid == false then return false, reason end
      end
    end
  end
  if AP.duel(who, roster) then return true end
  local mine = Spam.aimedAt(player, root, camera and camera.CFrame, roster, strict)
  if strict and mine and mine ~= who and mine:GetAttribute("DarkSealed") then
    if not active then return false, "dark" end
    return Spam.darkReturn(mine, roster)
  end
  if not mine and not active then return nil, "await-local-aim" end
  if mine ~= who and (mine or not active) then return false, "local-aim" end
  local remote = Game.getData(who, "CamCFrame", nil)
  local theirs = Spam.aimedAt(who, part, remote, roster, strict)
  if not theirs and not active then return nil, "await-remote-aim" end
  if theirs ~= player and (theirs or not active) then return false, "remote-aim" end
  return true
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
    or s.pendingFrom ~= nil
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
  if Spam.clashFloor and stamp <= Spam.clashFloor then return false, "await-clash" end
  local cancelled = Spam.aimExit
  if cancelled and cancelled.ball == Game.currentBall() then
    if s.flightId == cancelled.flight then return false, "cancelled-flight" end
    if not incoming then
      local last = match.latestParry
      if last and last.stamp == stamp then last = match.previousParry end
      if not last or last.by ~= s.targetId or last.target ~= uid or last.stamp <= cancelled.stamp or last.stamp >= stamp then
        return false, "await-new-return"
      end
    end
  end
  if hint then
    local age = clock() - hint.at
    if
      incoming
      or hint.spamCancelled
      or hint ~= AP.hint
      or hint.evidence ~= "BlockStart"
      or hint.resolved
      or hint.by ~= s.targetId
      or hint.target ~= uid
      or hint.flight ~= s.flightId
      or not hint.track
      or not hint.track.IsPlaying
      or age < 0
      or age > CONFIG.targetPredictionMaxAge
    then
      return false, "stale-block"
    end
  end
  local id = incoming and by or s.targetId
  local who, other = Game.liveOpponent(id)
  if not other then return false, "opponent" end
  local own, theirs = Game.range(player, nil, a), Game.range(who)
  local window = Game.ballWindow(s.speed)
  local net = (Game.apPing or ping) + jitter + Game.frameBudget()
  local shared = (s.position - root.Position).Magnitude <= own and (s.position - other.Position).Magnitude <= theirs
  local delta = other.Position - root.Position
  local drift = other.AssemblyLinearVelocity - root.AssemblyLinearVelocity
  local budget = window * CONFIG.spamWindowFactor * (shared and 1 or CONFIG.apPrecision / 100)
  local age = Game.server() - stamp
  local elapsed = s.serverTime - stamp + max(0, clock() - s.receivedAt)
  local immediate = incoming and shared
  if age < 0 or age >= window or (not immediate and elapsed >= budget) then return false, "late" end
  local span = max(delta.Magnitude, (delta + drift * net).Magnitude)
  local approach = not immediate and Spam.dashApproach and Spam.dashApproach(a, who, other, s, min(budget - elapsed, window - age))
  if approach then span = approach end
  local leg = max(0, span - own - theirs) / s.speed
  local margin = immediate and 0 or jitter + Game.frameBudget()
  if not finite(span) or span > 35 or not finite(budget) or 2 * leg + margin >= budget then return false, "separation" end
  if Spam.frozen() then return false, "ball-frozen" end
  if hint and delta:Dot(drift) > 0 and not shared then return false, "opening" end
  local prepared = AP.prepared
  local verified = incoming
    and prepared
    and prepared.resolved
    and prepared.target == uid
    and prepared.by == by
    and (prepared.flight + 1) % 4294967296 == s.flightId
  if not hint and leg > 0 and (not incoming or delta:Dot(drift) > 0) then return false, "opening" end
  if not hint and not verified and (not immediate or leg > 0) then
    local last = match.latestParry
    if last and last.stamp == stamp then last = match.previousParry end
    local previousBy, previousTarget = incoming and uid or id, incoming and id or uid
    if not last or last.by ~= previousBy or last.target ~= previousTarget or last.stamp >= stamp or stamp - last.stamp > (incoming and budget or window) then
      return false, "unconfirmed-return"
    end
  end
  if not incoming and not shared and not hint and not approach then return false, "outbound" end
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
  local horizon = immediate and (window - age) or min(budget - elapsed, window - age)
  local hit = contact(offset, offset + relative * horizon, radius * radius)
  if not hit or hit * horizon + leg + margin >= horizon then return false, "miss-risk" end
  if hint then
    local eta = hit * horizon
    local turn = s.position + velocity * eta
    local back = max(0, (turn - root.Position - root.AssemblyLinearVelocity * eta).Magnitude - own)
    local remaining = eta + back / s.speed - max(0, Game.server() - s.serverTime)
    if remaining > min(net, horizon - margin) or eta > net then return false, "early-block" end
  end
  local aligned, reason = Spam.mutualAim(who, other, hint ~= nil and hint == Spam.openingBlock, true)
  if not aligned then return false, reason end
  if hint and Spam.windowRisk(a, who, other, s.targetId) then return false, "return-window" end
  if hint and Spam.dashRisk(a, who, other, s.targetId, true) then return false, "dash-return" end
  return true, incoming and "incoming" or "return", id
end
function Spam.startBlock(hint)
  if Spam.opponentId or hint ~= AP.hint then return end
  local a, stamp = Game.blockAbility(), workspace:GetAttribute("LastParryAt")
  local allowed, _, opponent = Spam.checkExchange(a, stamp, hint)
  if not allowed then return end
  Spam.activeStamp, Spam.exchangeBall = stamp, Game.currentBall()
  Spam.opponentId, Spam.openingBlock = opponent, hint
  if Spam.checkActive(a) then
    if Spam.sharedContact(a) then Spam.openingBlock = nil end
    Spam.aimExit = nil
    D.spamGateReason = "block-start"
    if Runtime and Runtime.mark then Runtime.mark("enter", "block-start") end
  end
end
function Spam.frozen()
  local data = child(workspace, "BallData")
  return data and data:GetAttribute("Frozen") == true
end
function Spam.dashVelocity(who, part)
  if who == player and Game.client and Game.client.Abilities then
    for _, ability in pairs(Game.client.Abilities) do
      if type(ability) == "table" and ability.DashRoot == part and vector(ability.MoveDir) then return ability.MoveDir * 120 end
    end
  end
  local v = part.AssemblyLinearVelocity
  if not vector(v) then return nil end
  local speed = v.Magnitude
  if speed > 0 and speed <= 150 and (Game.getData(who, "IsDashing", false) == true or speed >= 80) then return v end
end
function Spam.travel(distance, speed, accel, cap)
  if distance <= 0 then return 0 end
  if accel <= 0 or speed >= cap then return distance / speed end
  local ramp = (cap - speed) / accel
  local covered = (speed + cap) * 0.5 * ramp
  if distance > covered then return ramp + (distance - covered) / cap end
  return 2 * distance / (speed + sqrt(speed * speed + 2 * accel * distance))
end
function Spam.validMotion(s, target)
  return s
    and finite(target)
    and s.targetId == target
    and not s.pendingFrom
    and not s.unaligned
    and not s.bounced
    and not s.contact
    and finite(s.speed)
    and s.speed > 0
    and Game.targetConfirmed(match, target)
end
function Spam.arrival(offset, velocity, radius, speed, accel, cap, start, horizon)
  local distance = offset.Magnitude - radius
  local eta = Spam.travel(distance, speed, accel, cap)
  if not vector(velocity) or velocity.Magnitude == 0 or (eta == 0 and start <= 0) then return eta, offset end
  local projected = offset
  for _ = 1, 2 do
    projected = offset + velocity * clamp(start + eta, 0, horizon)
    eta = Spam.travel(projected.Magnitude - radius, speed, accel, cap)
  end
  return eta, projected
end
function Spam.windowRisk(a, who, part, target)
  local s = match.sample
  if not Spam.validMotion(s, target) then return false end
  local speed, accel = s.speed, max(0, s.accel or 0)
  local cap = max(speed, s.maxSpeed or Game.maxSpeed or speed)
  local net = max(0, Game.apPing or ping)
  local own = Game.range(player, nil, a)
  local turn, outbound = s.position, 0
  local opponentRadius
  local age = max(0, Game.server() - s.serverTime)
  local elapsed = age + net
  local pressSpeed = min(cap, speed + accel * elapsed)
  local horizon = Game.ballWindow(pressSpeed)
  if target ~= uid then
    opponentRadius = Game.range(who)
    local path
    outbound, path = Spam.arrival(part.Position - s.position, part.AssemblyLinearVelocity, opponentRadius, speed, accel, cap, -age, horizon)
    if outbound > 0 then turn = s.position + path * (1 - opponentRadius / path.Magnitude) end
    local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect() or 0
    local atTurn = min(cap, speed + accel * outbound)
    cap = max(cap, Game.maxSpeed or cap)
    speed = min(cap, atTurn + max(0, bonus))
    if elapsed >= outbound then pressSpeed = min(cap, speed + accel * (elapsed - outbound)) end
  end
  local back = Spam.arrival(root.Position - turn, root.AssemblyLinearVelocity, own, speed, accel, cap, outbound - age, horizon)
  local remaining = max(0, outbound + back - elapsed)
  local window = Game.ballWindow(pressSpeed)
  local limit = window * CONFIG.spamWindowFactor
  if not finite(remaining) or not finite(limit) or limit <= 0 then return false end
  D.spamOpponentRadius, D.spamOutboundMs, D.spamReturnMs = opponentRadius, outbound * 1000, back * 1000
  D.spamRemainingMs, D.spamLimitMs = remaining * 1000, limit * 1000
  D.spamMarginMs = (limit - remaining) * 1000
  return D.spamMarginMs <= 0.0001
end
function Spam.packetGate(s)
  local id = Spam.opponentId
  if not id or match.sample ~= s or not root then return end
  if not finite(s.targetId) or s.pendingFrom or s.unaligned then return end
  if s.targetId ~= id and s.targetId ~= uid then
    if s.targetId ~= workspace:GetAttribute("GameBallTarget") then return Spam.stopExchange("target-changed") end
    return Spam.recheck()
  end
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
  local s = match.sample or Spam.lastMotion
  if not s or not finite(s.speed) or s.speed <= 0 then return false end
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
  if not Spam.validMotion(s, target) then return false end
  local net = Game.apPing or ping
  local age = max(0, Game.server() - s.serverTime)
  local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect() or 0
  local cap = max(s.speed, s.maxSpeed or Game.maxSpeed or math.huge)
  local acceleration = max(0, s.accel or 0)
  local speed = min(cap, s.speed + max(0, bonus) + acceleration * (max(t1, t2) + age + net))
  local window = Game.ballWindow(speed)
  local budget = min(window, net + jitter + Game.frameBudget() + window * CONFIG.spamWindowFactor * CONFIG.apPrecision / 100)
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
function Spam.separated(a, who, other)
  local s = match.sample or Spam.lastMotion
  if not s or not finite(s.speed) or s.speed <= 0 then return false end
  local span = (root.Position - other.Position).Magnitude
  if span > 35 then return true end
  if match.sample then
    if not Spam.validMotion(s, workspace:GetAttribute("GameBallTarget")) then return false end
  elseif
    s.flightId ~= workspace:GetAttribute("GameBallFlight")
    or s.targetId ~= workspace:GetAttribute("GameBallTarget")
    or not Game.fresh(s, clock(), Game.server())
  then
    return false
  end
  local gap = span - Game.range(player, nil, a) - Game.range(who)
  if gap <= 0 then return false end
  local window = Game.ballWindow(s.speed)
  if not finite(window) or window <= 0 then return false end
  local budget = window * CONFIG.spamWindowFactor
  local leg = Spam.travel(gap, s.speed, max(0, s.accel or 0), max(s.speed, s.maxSpeed or Game.maxSpeed or s.speed))
  return 2 * leg >= budget
end
function Spam.redirectAllowed(target)
  if not finite(target) or target == 0 then return false end
  if target < 0 then
    local bot = Game.liveOpponent(target)
    if not bot or bot:GetAttribute("IsGrinchBoss") ~= true then return false end
  end
  local by, destination = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
  if by ~= uid or destination ~= target then return false end
  local stamp = workspace:GetAttribute("LastParryAt")
  return finite(stamp) and stamp > (Spam.activeStamp or -math.huge) and stamp <= Game.server()
end
function Spam.opponentMissing(status)
  if status == "player-death" or status == "player-left" then return Spam.stopExchange("opponent") end
  return Spam.stopExchange("await-opponent")
end
function Spam.pendingRedirect(target)
  local who, part = Game.liveOpponent(target)
  if who and part and who:GetAttribute("DarkSealed") then
    local a = Game.blockAbility()
    if a and (part.Position - root.Position).Magnitude > Game.range(player, nil, a) then return Spam.stopExchange("third-range") end
    local by = workspace:GetAttribute("LastParryBy")
    if workspace:GetAttribute("LastParryTarget") ~= target or not finite(by) or by == uid then
      local aligned, reason = Spam.mutualAim(who, part, false, true)
      if not aligned and reason == "remote-aim" then return Spam.stopExchange(reason) end
      return Spam.stopExchange("await-target")
    end
  end
  return Spam.stopExchange("target-changed")
end
function Spam.sharedContact(a)
  local s, id = match.sample, Spam.opponentId
  if not id or not root or not a or not s or (s.targetId ~= uid and s.targetId ~= id) then return false end
  if s.flightId ~= workspace:GetAttribute("GameBallFlight") or not Spam.validMotion(s, s.targetId) or not Game.fresh(s, clock(), Game.server()) then
    return false
  end
  local who, other = Game.liveOpponent(id)
  return other ~= nil and (s.position - root.Position).Magnitude <= Game.range(player, nil, a) and (s.position - other.Position).Magnitude <= Game.range(who)
end
function Spam.checkActive(a)
  local id = Spam.opponentId
  if not id then return false end
  if Spam.frozen() then return Spam.stopExchange("ball-frozen") end
  local target = workspace:GetAttribute("GameBallTarget")
  if target == 0 or target == -1 or target == -99999 then return Spam.stopExchange("reset") end
  local redirect = finite(target) and target ~= uid and target ~= id
  if redirect then
    if not Spam.redirectAllowed(target) then return Spam.pendingRedirect(target) end
    id = target
  end
  local who, other, status = Game.liveOpponent(id)
  if not other then return Spam.opponentMissing(status) end
  local camera = workspace.CurrentCamera
  local remote = Game.getData(who, "CamCFrame", nil)
  local aligned, exitReason = Spam.viewGate()
  if not aligned then return false, exitReason or D.lastSpamExit end
  if redirect then
    if (other.Position - root.Position).Magnitude > Game.range(player, nil, a) then return Spam.stopExchange("third-range") end
    Spam.opponentId, Spam.activeStamp, Spam.theirDash = id, workspace:GetAttribute("LastParryAt"), nil
    Spam.observeClash()
  end
  if match.sample and not match.sample.pendingFrom and not match.sample.unaligned then Spam.lastMotion = match.sample end
  if Spam.separated(a, who, other) then return Spam.stopExchange("separation") end
  if Spam.windowRisk(a, who, other, target) then return Spam.stopExchange("return-window") end
  if Spam.dashRisk(a, who, other, target) then return Spam.stopExchange("dash-return") end
  Spam.checkedOwn, Spam.checkedOther = root.Position, other.Position
  Spam.checkedVelocity, Spam.checkedRemoteVelocity = root.AssemblyLinearVelocity, other.AssemblyLinearVelocity
  Spam.checkedView, Spam.checkedRemote = camera and camera.CFrame, remote
  Spam.checkedTarget, Spam.checked = target, true
  Spam.dashWho, Spam.dashPart = who, other
  if Spam.bindViews then Spam.bindViews(who, camera) end
  return true, "exchange"
end
function Spam.viewGate()
  if not running or not Spam.opponentId then return false end
  if not root then return Spam.stopExchange("await-root") end
  local target, id = workspace:GetAttribute("GameBallTarget"), Spam.opponentId
  if target == 0 or target == -1 or target == -99999 then return Spam.stopExchange("reset") end
  local redirect = finite(target) and target ~= uid and target ~= id
  if redirect then
    if not Spam.redirectAllowed(target) then return Spam.pendingRedirect(target) end
    id = target
  end
  local by, destination = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
  local stamp = workspace:GetAttribute("LastParryAt")
  local fresh = finite(stamp) and stamp > (Spam.clash and Spam.clash.stamp or Spam.activeStamp or -math.huge) and stamp <= Game.server()
  if finite(by) and by ~= uid and by ~= id and fresh and destination == target and finite(target) then return Spam.stopExchange("target-changed") end
  if finite(destination) and destination ~= uid and destination ~= id then
    if finite(by) and by ~= uid and fresh then return Spam.stopExchange("target-changed") end
    return Spam.stopExchange("await-target")
  end
  if AP.pull and AP.pendingPull(clock()) then return Spam.stopExchange("pull") end
  Spam.observeClash()
  local who, part, status = Game.liveOpponent(id)
  if not who or not part then return Spam.opponentMissing(status) end
  if not redirect and not Spam.isInClash() then return Spam.stopExchange("clash-ended") end
  local aligned, reason = Spam.mutualAim(who, part, not redirect, true)
  if aligned == nil then return Spam.stopExchange(reason) end
  if not aligned then return Spam.stopExchange(reason) end
  return true
end
function Spam.localViewChanged()
  local allowed, reason = Spam.viewGate()
  if allowed and workspace.CurrentCamera ~= Spam.boundCamera then return Spam.recheck() end
  return allowed, reason
end
function Spam.remoteViewChanged() return Spam.viewGate() end
function Spam.recheck()
  if not running or not Spam.opponentId or not root then return end
  local a = Game.blockAbility()
  if a then
    Spam.checkActive(a)
  else
    Spam.stopExchange("await-owner")
  end
end
function Spam.trackDefense(a, now)
  if not Spam.opponentId then return end
  local deadline = a.PendingPredictUntil or a.PredictedResetUntil
  if not finite(deadline) or deadline <= now then return end
  Spam.defense = { ability = a, character = player.Character, deadline = deadline, stamp = workspace:GetAttribute("LastParryAt") }
end
function Spam.expired(a)
  local pending = Spam.defense
  if not pending then return false end
  local stamp = workspace:GetAttribute("LastParryAt")
  if
    pending.ability ~= a
    or pending.character ~= player.Character
    or (finite(stamp) and finite(pending.stamp) and stamp > pending.stamp and workspace:GetAttribute("LastParryBy") == uid)
  then
    Spam.defense = nil
    return false
  end
  local now = clock()
  if finite(a.PredictedResetUntil) and now < a.PredictedResetUntil then return false end
  if now < pending.deadline or a.PendingPredictUntil ~= nil or a.HeldServerCooldown ~= nil then return false end
  Spam.defense = nil
  return finite(a.Cooldown) and a.Cooldown > 0 and not a:IsAvailable(true) and not Spam.sharedContact(a)
end
function Spam.stopExchange(reason)
  local wasActive = Spam.opponentId ~= nil
  Spam.generation = (Spam.generation or 0) + 1
  if Spam.cancelAutomatic and (not Spam.manualEnabled or Spam.dynamicWatching) then Spam.cancelAutomatic() end
  if Spam.dynamicWatching then
    Spam.dynamicWatching, Spam.dynamicActive, Spam.manualEnabled = false, false, false
    if Spam.refreshDynamicUI then Spam.refreshDynamicUI() end
  end
  if Spam.opponentId and Runtime and Runtime.mark then Runtime.mark("exit", reason) end
  if wasActive and Spam.resetCadence and not Spam.manualEnabled then Spam.resetCadence() end
  Spam.resetClash()
  Spam.openingBlock = nil
  Spam.defense = nil
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and (not Spam.activeStamp or stamp > Spam.activeStamp) then Spam.activeStamp = stamp end
  if
    reason == "target-changed"
    or reason == "third-range"
    or reason == "pull"
    or reason == "dark"
    or reason == "ball-frozen"
    or reason == "local-aim"
    or reason == "remote-aim"
    or reason == "dash-return"
    or reason == "separation"
    or reason == "return-window"
  then
    Spam.aimExit = {
      ball = Spam.exchangeBall,
      flight = match.sample and match.sample.flightId or workspace:GetAttribute("GameBallFlight"),
      stamp = Spam.activeStamp,
    }
    if AP.hint then AP.hint.spamCancelled = true end
  end
  D.lastSpamExit, D.spamGateReason, D.spamming = reason, reason, false
  Spam.stoppedAt, Spam.activeStamp, Spam.opponentId = Spam.activeStamp, nil, nil
  Spam.dashWho, Spam.dashPart = nil, nil
  Spam.lastMotion, Spam.checkedView, Spam.checkedRemote = nil, nil, nil
  Spam.checked = false
  Spam.exchangeBall, Spam.myDash, Spam.theirDash = nil, nil, nil
  if Spam.bindViews then Spam.bindViews(nil, nil) end
  Spam.state.pendingButton, Spam.state.sample, Spam.state.ability = nil, nil, nil
  Spam.state.allowed = false
  if wasActive and running and mode == "match" and AP.enabled and not Spam.manualEnabled and Runtime and Runtime.queue then Runtime.queue() end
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
    local allowed, reason, opponent = Spam.checkExchange(a, stamp)
    if allowed then
      Spam.activeStamp, Spam.exchangeBall = stamp, Game.currentBall()
      Spam.opponentId = opponent
    end
    if allowed then
      local active, why = Spam.checkActive(a)
      if active then Spam.aimExit = nil end
      if active and Runtime and Runtime.mark then Runtime.mark("enter", reason) end
      return active, why
    end
    return allowed, reason
  end
  if not Spam.enabled or Spam.manualEnabled or not AP.enabled or mode ~= "match" then return Spam.stopExchange("disabled") end
  if not root or not a then return Spam.stopExchange("await-owner") end
  if not a:IsOwnerAlive() then return Spam.stopExchange("inactive") end
  local aligned, exitReason = Spam.viewGate()
  if not aligned then return false, exitReason or D.lastSpamExit end
  if Spam.defense and Spam.expired(a) then return Spam.stopExchange("window-expired") end
  local ball = Game.currentBall()
  if not ball then return Spam.stopExchange("await-ball") end
  if not Spam.exchangeBall or ball ~= Spam.exchangeBall then return Spam.stopExchange("ball-removed") end
  local opening = Spam.openingBlock
  if opening then
    local s = match.sample
    if Spam.sharedContact(a) or (s and s.flightId == (opening.flight + 1) % 4294967296 and s.targetId == uid and Game.targetConfirmed(match, uid)) then
      Spam.openingBlock = nil
    else
      local allowed, reason = Spam.checkExchange(a, workspace:GetAttribute("LastParryAt"), opening)
      if not allowed then return Spam.stopExchange(reason) end
    end
  end
  if Spam.frozen() then return Spam.stopExchange("ball-frozen") end
  local target = workspace:GetAttribute("GameBallTarget")
  local camera = workspace.CurrentCamera
  if not Spam.checked or target ~= Spam.checkedTarget or not camera or camera.CFrame ~= Spam.checkedView then return Spam.checkActive(a) end
  if Game.getData(Spam.dashWho, "CamCFrame", nil) ~= Spam.checkedRemote then return Spam.checkActive(a) end
  if
    root.Position ~= Spam.checkedOwn
    or Spam.dashPart.Position ~= Spam.checkedOther
    or root.AssemblyLinearVelocity ~= Spam.checkedVelocity
    or Spam.dashPart.AssemblyLinearVelocity ~= Spam.checkedRemoteVelocity
  then
    return Spam.checkActive(a)
  end
  local _, other, status = Game.liveOpponent(id, Spam.dashWho)
  if not other then return Spam.opponentMissing(status) end
  return true, "exchange"
end
