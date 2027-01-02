--!strict
-- [[ telemetry ]]

-- Manifest tracking for AP
function AP.roster()
  if Game.roster then
    local ok, list = pcall(Game.roster.CGetAlivePlayers, Game.roster)
    if ok and type(list) == "table" then return list end
  end
  local list = {}
  for _, who in ipairs(Players:GetPlayers()) do
    if Game.getData(who, "Lives", 0) > 0 and who:GetAttribute("Playing") ~= false then list[#list + 1] = who end
  end
  return list
end
function AP:inputTargetReady(origin)
  return origin == "illusion" or (origin == "release" and AP.releaseReady()) or (origin == "prediction" and AP.predictionReady()) or AP:targetConfirmed(match)
end
function AP.manifest(caster)
  if not running or mode ~= "match" then return end
  if Spam.opponentId then Spam.stopExchange("pull") end
  local id, best, nextBest = nil, INF, INF
  if typeof(caster) == "CFrame" then
    for _, who in ipairs(AP.roster()) do
      local part = child(who.Character, "HumanoidRootPart")
      if part then
        local d = (part.Position - caster.Position).Magnitude
        if d < best then
          nextBest, best, id = best, d, who.UserId
        elseif d < nextBest then
          nextBest = d
        end
      end
    end
  end
  if best > 6 or nextBest - best < 2 then id = nil end
  local now = clock()
  AP.pull = { id = id, sample = match.sample, untilAt = now + clamp(ping + 2 * jitter + 2 * Game.frameBudget(), 0.05, 0.18) }
  Game.queueEvaluation()
end
function AP.pendingPull(now)
  local p = AP.pull
  if not p then return false end
  local s = match.sample
  if
    now >= p.untilAt
    or (
      s
      and s ~= p.sample
      and s.targetId == workspace:GetAttribute("GameBallTarget")
      and (not p.id or s.targetId == p.id or s.flightId ~= (p.sample and p.sample.flightId))
    )
  then
    AP.pull = nil
    return false
  end
  return true
end

-- events
local gameEvents = {
  { "manifest", 9.318024238496386e76, AP.manifest },
  { "parry", 9.611859444202098e76, Game.parryConfirm },
  { "hit", 1.1338355046430509e76, Game.clashHit },
}
function Game.bindEvents()
  local folder = path(RS, "TS/GeneratedNetworkRemotes")
  for _, event in ipairs(gameEvents) do
    Game.bindRemote(event[1], child(folder, "RE_" .. tostring(event[2])), event[3])
  end
end
function Game.readFlight(seq, stamp, position, target, highlight, flight, possessor, locked, teleported, bounced)
  if not running or not (AP.enabled or Spam.dynamicEnabled or CONFIG.autoDash or CONFIG.autoFierce) then return end
  if typeof(seq) == "buffer" then
    if not running or not Game.rep or not Game.sim then return end
    if buffer.len(seq) < 96 then return Game.rejectBall("short-buffer") end
    if match.seq ~= nil then
      local delta = (buffer.readu16(seq, 1) - match.seq) % 65536
      if delta == 0 then
        S.duplicatePackets = S.duplicatePackets + 1
        return
      elseif delta > 32768 then
        S.rejectedPackets = S.rejectedPackets + 1
        D.lastPacketRejection = "order"
        return
      end
    end
    local ok, decoded = pcall(Game.rep.Decode, Game.rep, seq)
    if not ok or type(decoded) ~= "table" then return Game.rejectBall("decode") end
    local flightId = workspace:GetAttribute("GameBallFlight")
    if not finite(flightId) then return Game.rejectBall("flight") end
    decoded.flightId, decoded.nativeSeq, decoded.returnTime, decoded.returning = flightId, decoded.seq, 0, false
    if Game.acceptMatch(decoded, "decoded-buffer") then
      if Spam.opponentId then Spam.packetGate(decoded) end
      Runtime.ballChanged(decoded)
    end
    return
  end
  if not running then return end
  if
    not finite(seq)
    or seq < 0
    or seq % 1 ~= 0
    or (locked ~= nil and type(locked) ~= "boolean")
    or (teleported ~= nil and type(teleported) ~= "boolean")
    or not finite(stamp)
    or not vector(position)
    or not finite(target)
    or type(flight) ~= "table"
    or (flight.dir ~= nil and not vector(flight.dir))
    or not finite(flight.id)
    or not finite(flight.speed)
  then
    return Game.rejectBall("invalid-sync")
  end
  if flight.speed < 0 or (flight.speedRate ~= nil and not finite(flight.speedRate)) or (flight.speedLimit ~= nil and not finite(flight.speedLimit)) then
    return Game.rejectBall("invalid-speed")
  end
  if
    not flight.homing
    and (not vector(flight.p0) or not vector(flight.p1) or not vector(flight.p2) or (not flight.dribble and not vector(flight.p3)) or not finite(flight.timer))
  then
    return Game.rejectBall("invalid-sync")
  end
  local native = flight
  local direction = vector(native.dir) and native.dir or FORWARD
  local s = {
    seq = seq % 65536,
    nativeSeq = seq,
    serverTime = stamp,
    position = position,
    targetId = target,
    direction = direction,
    speed = native.speed,
    accel = native.speedRate or 0,
    maxSpeed = native.speedLimit or native.speed,
    flightId = native.id,
    curveTime = 0,
    curveTimeMax = 0,
    flightTime = INF,
    returnTime = 0,
    returning = false,
    locked = locked == true,
    teleported = teleported == true,
    possessed = (possessor or 0) ~= 0 or native.possessed == true,
    bouncesLeft = native.bouncesLeft or 0,
    bounced = bounced == true,
    missingDirection = native.dir == nil,
  }
  if Game.acceptMatch(s, "BallSyncData") then
    if Spam.opponentId then Spam.packetGate(s) end
    Runtime.ballChanged(s)
  end
end
Game.bindReaders = function()
  if not Game.rep then return end
  Game.bindEvents()
  local actual = path(RS, "Remotes/BallSyncData")
  Game.bindRemote("BallSyncData", remote(actual) and actual or Game.rep.remote, Game.readFlight)
  local snapshot = path(RS, "Remotes/BallSnapshot")
  Game.bindRemote("BallSnapshot", remote(snapshot) and snapshot or Game.rep.snapshotRemote, Game.readFlight)
end
function Game.observeParry()
  local sample = match.sample
  local stamp = workspace:GetAttribute("LastParryAt")
  local by, target = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
  if
    not sample
    or not finite(stamp)
    or stamp == AP.observedStamp
    or not finite(by)
    or not finite(target)
    or by == target
    or sample.serverTime < stamp
    or sample.targetId ~= target
    or workspace:GetAttribute("GameBallTarget") ~= target
  then
    return
  end
  AP.observedStamp = stamp
  match.previousParry, match.latestParry = match.latestParry, { by = by, target = target, stamp = stamp }
  if by == uid then
    if confirm(match, clock(), stamp) then S.confirmations = S.confirmations + 1 end
    match.departureFloor = max(match.departureFloor or -INF, stamp)
    AP.attempt, AP.missReceipt = nil, nil
  end
end
function Game.frameBudget() return min(CONFIG.maxFrameCompensation, max(frame, Game.lastFrame or frame)) end
function Game.uncertainty(training)
  local sampling = Game.frameBudget() * (training and 1 or 0.5)
  return min(sampling, training and 0.05 or 0.025) + min(jitter * 2, 0.05)
end
function Game.filterPing(value)
  local a, b = Game.ping1 or value, Game.ping2 or Game.ping1 or value
  Game.ping1, Game.ping2 = value, a
  return max(min(a, b), min(max(a, b), value))
end
function Game.maintenance()
  local now = clock()
  if now - lastPing >= 0.1 then
    lastPing = now
    local ok, value = pcall(player.GetNetworkPing, player)
    if ok and finite(value) and value >= 0 then
      if Game.pingReady then jitter = jitter * 0.8 + abs(value - ping) * 0.2 end
      Game.apPing = Game.filterPing(value)
      ping, Game.pingReady = value, true
    end
  end
  if now - lastMaintenance >= 0.2 then
    lastMaintenance = now
    Game.bindTraining()
    Game.resolveTransport()
    Game.requestModules()
    if D.matchReady then Game.bindReaders() end
  end
end
function Game.resetMatch()
  AP.frozenSample, AP.frozenBall = nil, nil
  if Spam.opponentId then Spam.stopExchange("match-reset") end
  Spam.resetClash()
  Spam.stoppedAt, Spam.aimExit = nil, nil
  AP.clearWatch()
  AP.hint, AP.prepared = nil, nil
  AP.pull = nil
  AP.manualFlight, AP.manualAbility = nil, nil
  AP.simpleLatched = false
  AP.prediction, AP.predictionAttempt = nil, nil
  AP.predictionConsumedFlight = nil
  D.predictedTarget, D.effectiveTarget, D.predictionStatus = nil, nil, nil
  table.clear(Game.illusionShots)
  AP.lastClickAt, AP.targetLatched = nil, false
  AP.attempt, AP.missReceipt = nil, nil
  D.missLockout = false
  AP.observedStamp = nil
  match, lastManual, lastAbility, lastTarget, lastManualClick = feed(), nil, nil, nil, nil
  Runtime.cancel()
end
function Game.queueEvaluation() Runtime.queue() end
function Game.watchCosmetics(who)
  if cosmeticWatches[who] then return end
  local prefix = "death:" .. tostring(who.UserId) .. ":"
  local state = { prefix = prefix }
  cosmeticWatches[who] = state
  local function darkChanged()
    Spam.darkPlayers[who] = who:GetAttribute("DarkSealed") and true or nil
    if Spam.opponentId then Spam.recheck() end
  end
  Runtime.bind(prefix .. "DarkSealed", who, who:GetAttributeChangedSignal("DarkSealed"), darkChanged)
  darkChanged()
  local function watchCharacter(char) Game.watchCosmeticVFX(char, prefix) end
  Runtime.bind(prefix .. "character", who, who.CharacterAdded, watchCharacter)
  watchCharacter(who.Character)
end
