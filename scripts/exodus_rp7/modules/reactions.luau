--!strict
-- [[ reactions ]]

function Game.cameraReceived(who)
  if not running then return end
  if Spam.opponentId == who.UserId then Spam.remoteViewChanged() end
  local watch = AP.watch
  if watch and watch.who == who and watch.track then AP.blockHint(watch.track) end
end
function AP.releaseReady()
  local hint, s = AP.hint, match.sample
  if not running or not AP.enabled or mode ~= "match" or not root or not s or not hint then return false end
  local data = child(workspace, "BallData")
  local age = clock() - hint.at
  if
    not data
    or data:GetAttribute("Frozen") ~= true
    or s.pendingFrom
    or s.unaligned
    or s.teleported
    or s.possessed
    or hint.apSent
    or hint.evidence ~= "BlockStart"
    or hint.target ~= uid
    or hint.by ~= s.targetId
    or hint.flight ~= s.flightId
    or hint.resolved
    or not hint.track
    or not hint.track.IsPlaying
    or age < 0
    or age > CONFIG.targetPredictionMaxAge
    or not Game.fresh(s, clock(), Game.server())
    or s.flightId ~= workspace:GetAttribute("GameBallFlight")
    or s.targetId ~= workspace:GetAttribute("GameBallTarget")
  then
    return false
  end
  local who, part = Game.liveOpponent(hint.by)
  if not part then return false end
  local roster = AP.roster()
  if not AP.duel(who, roster) and Spam.aimedAt(who, part, Game.getData(who, "CamCFrame", nil), roster) ~= player then return false end
  local a = Game.blockAbility()
  local radius = a and Game.range(player, nil, a)
  return finite(radius) and (s.position - root.Position).Magnitude <= radius
end
function AP.tryRelease()
  if Spam.opponentId or Spam.manualEnabled then return false end
  if not AP.releaseReady() then return false end
  local a = Game.blockAbility()
  local ok, fired = pcall(Game.deflect, a, "release")
  if not ok then
    Runtime.report(fired)
    return false
  end
  if fired then
    AP.hint.apSent = true
    D.decisionSource = "frozen-block-start"
    S.calls = S.calls + 1
  end
  return fired == true
end
function Game.motionSignal(who)
  if not running then return end
  if who and who ~= player then
    local s = match.sample
    local id = s and (s.targetId == uid and workspace:GetAttribute("LastParryBy") or s.targetId)
    if not s or who.UserId ~= id then return end
  end
  Spam.startSample = nil
  Spam.recheck()
  Runtime.wake()
end
function Spam.approachSpan(delta, drift, horizon)
  if not vector(delta) or not vector(drift) or not finite(horizon) or horizon <= 0 then return nil end
  local vv = drift:Dot(drift)
  if vv <= 0 or delta:Dot(drift) >= 0 then return nil end
  local t = clamp(-delta:Dot(drift) / vv, 0, min(horizon, CONFIG.dashDuration))
  return (delta + drift * t).Magnitude, t
end
function Spam.dashApproach(a, who, other, s, horizon)
  local mine, theirs = Spam.dashVelocity(player, root), Spam.dashVelocity(who, other)
  if not mine and not theirs then return nil end
  local delta = other.Position - root.Position
  local drift = (theirs or other.AssemblyLinearVelocity) - (mine or root.AssemblyLinearVelocity)
  local span, eta = Spam.approachSpan(delta, drift, horizon)
  if not span or eta <= 0 or span > 35 then return nil end
  local speed, cap = s.speed, max(s.speed, s.maxSpeed or s.speed)
  local accel = max(0, s.accel or 0)
  local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect()
  if not finite(bonus) or bonus < 0 then return nil end
  local own, theirsRadius = Game.range(player, nil, a), Game.range(who)
  local gap = max(0, span - own - theirsRadius)
  local first = Spam.travel(gap, speed, accel, cap)
  local returned = min(cap, speed + accel * first + bonus)
  local second = Spam.travel(gap, returned, accel, cap)
  if not finite(first) or not finite(second) or eta + first + second >= horizon then return nil end
  D.dashApproachMs, D.dashApproachSpan = eta * 1000, span
  return span
end
function Game.motionTick()
  if not running or mode ~= "match" or not AP.enabled or not Spam.enabled or Spam.opponentId or not root then return end
  local s = match.sample
  if not s or not Game.fresh(s, clock(), Game.server()) then return end
  local id = s.targetId == uid and workspace:GetAttribute("LastParryBy") or s.targetId
  if not finite(id) or id == uid then return end
  local who, part = Game.liveOpponent(id)
  if part and (Spam.dashVelocity(player, root) or Spam.dashVelocity(who, part)) then Game.motionSignal() end
end
function AP.observeFrozen()
  local data, s = child(workspace, "BallData"), match.sample
  if not data then
    AP.frozenSample = nil
    return
  end
  if data:GetAttribute("Frozen") == true then
    if s and s.locked and s.flightId == workspace:GetAttribute("GameBallFlight") and Game.fresh(s, clock(), Game.server()) then
      AP.frozenSample, AP.frozenBall = s, Game.currentBall()
    end
    return
  end
  local old = AP.frozenSample
  if not old then return end
  local now, server = clock(), Game.server()
  if not Game.fresh(old, now, server) or Game.currentBall() ~= AP.frozenBall then
    AP.frozenSample = nil
    return
  end
  local flight, stamp = workspace:GetAttribute("GameBallFlight"), workspace:GetAttribute("LastParryAt")
  if
    not root
    or not finite(stamp)
    or stamp < old.serverTime
    or stamp > server + 0.02
    or server - stamp > 0.075
    or flight ~= (old.flightId + 1) % 4294967296
    or workspace:GetAttribute("GameBallTarget") ~= uid
    or workspace:GetAttribute("LastParryTarget") ~= uid
    or workspace:GetAttribute("LastParryBy") ~= old.targetId
    or old.targetId == uid
    or not finite(old.speed)
    or old.speed <= 0
    or (old.position - root.Position).Magnitude > Game.range(player)
  then
    return
  end
  if s and s.flightId == flight and not s.pendingFrom then
    AP.frozenSample = nil
    return
  end
  local contact = {
    contact = true,
    position = old.position,
    speed = old.speed,
    targetId = uid,
    flightId = flight,
    serverTime = stamp,
    receivedAtServer = server,
    receivedAt = now,
  }
  AP.frozenSample, match.sample = nil, contact
  Game.restartFlight(contact, "freeze-release")
  AP.simpleLatched = false
  D.matchStateSource = "freeze-release"
end
