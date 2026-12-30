--!strict
-- [[ gameinfo ]]

-- game / remotes
function Game.muteSwordAudio()
  if running and CONFIG.muteSwordSounds and player:GetAttribute("Setting_SwordSounds") ~= false then player:SetAttribute("Setting_SwordSounds", false) end
end
function Game.muteWeaponVFX()
  if running and CONFIG.reduceCosmeticVFX and player:GetAttribute("Setting_WeaponVFX") ~= false then player:SetAttribute("Setting_WeaponVFX", false) end
end
function Game.hideAuras()
  if running and CONFIG.reduceCosmeticVFX and workspace:GetAttribute("ShowAuras") ~= false then workspace:SetAttribute("ShowAuras", false) end
end
function Game.muteResilienceVFX()
  local module = path(RS, "TS/VFX")
  if not module or not module:IsA("ModuleScript") then return end
  local ok, exports = pcall(require, module)
  if not ok or type(exports) ~= "table" or type(exports.VFX) ~= "table" or not running then return end
  local vfx = exports.VFX
  for _, method in ipairs({ "Spawn", "SpawnAtCFrame" }) do
    local original = vfx[method]
    if type(original) == "function" then
      local wrapper = function(self, name, ...)
        if running and name == "HitboxGrow" then return end
        return original(self, name, ...)
      end
      hooks[#hooks + 1] = { object = vfx, method = method, original = rawget(vfx, method), wrapper = wrapper }
      vfx[method] = wrapper
    end
  end
end
function Game.muteSwordVisual(node)
  if not (node:IsA("ParticleEmitter") or node:IsA("Trail") or node:IsA("Beam") or node:IsA("Light")) then return end
  if mutedVisuals[node] == nil then mutedVisuals[node] = node.Enabled end
  node.Enabled = false
  if node:IsA("ParticleEmitter") or node:IsA("Trail") then node:Clear() end
end
function Game.watchCosmeticVFX(char, prefix)
  local key = prefix .. "cosmetic-vfx"
  if not CONFIG.reduceCosmeticVFX or not char then
    Runtime.bind(key, nil)
    Runtime.bind(prefix .. "sword-vfx", nil)
    return
  end
  local function watchSword(sword)
    if not running or sword.Name ~= "Sword" then return end
    Runtime.bind(prefix .. "sword-vfx", sword, sword.DescendantAdded, Game.muteSwordVisual)
    for _, effect in ipairs(sword:GetDescendants()) do
      Game.muteSwordVisual(effect)
    end
  end
  Runtime.bind(prefix .. "sword-vfx", nil)
  Runtime.bind(key, char, char.ChildAdded, watchSword)
  local sword = char:FindFirstChild("Sword")
  if sword then watchSword(sword) end
end
function Game.restoreCosmeticVFX()
  if not CONFIG.reduceCosmeticVFX then return end
  if player:GetAttribute("Setting_WeaponVFX") == false then player:SetAttribute("Setting_WeaponVFX", savedWeaponVFX) end
  for node, enabled in pairs(mutedVisuals) do
    if node.Parent then node.Enabled = enabled end
  end
  if workspace:GetAttribute("ShowAuras") == false then workspace:SetAttribute("ShowAuras", savedShowAuras) end
  table.clear(mutedVisuals)
end
function Game.ageLimit(m) return min(1, max(m == "training" and CONFIG.trainAge or CONFIG.matchAge, ping + jitter * 2 + 0.25)) end
function Game.trainingFeed(a)
  if not feeds[a] then feeds[a] = feed() end
  return feeds[a]
end
function Game.trainReset(f, reason, a)
  reset(f, reason)
  f.awaitSpawn = true
  S.flightResets = S.flightResets + 1
  if a == area then
    trainPending = 0
    Runtime.cancel()
  end
end
function Game.expire(f, now, a)
  if f.sample and now - f.sample.receivedAt > Game.ageLimit("training") then Game.trainReset(f, "timeout", a) end
end
function Game.loadModule(instance, spec)
  if not instance or not instance:IsA("ModuleScript") then return nil, "missing" end
  local ok, value = pcall(require, instance)
  if not ok or type(value) ~= "table" then return nil, tostring(value) end
  if spec[3] and type(value[spec[3]]) == "table" then value = value[spec[3]] end
  for i = 4, #spec do
    if type(value[spec[i]]) ~= "function" then return nil, "missing " .. spec[i] end
  end
  return value
end
function Game.loadModules()
  local training, reason = Game.loadModule(path(RS, "Training/TrainingShared"), { "training", "", false, "InBox", "GetBlockWindow" })
  if training then
    for key, value in pairs(training) do
      T[key] = value
    end
  end
  D.modules.training = training and "ready" or reason
  local ts, shared = child(RS, "TS"), child(RS, "Shared")
  for _, spec in ipairs(specs) do
    if not running then return end
    if not Game[spec[1]] then
      local value, why = Game.loadModule(path(ts, spec[2]), spec)
      if not value then
        value, why = Game.loadModule(path(shared, spec[2]), spec)
      end
      Game[spec[1]], D.modules[spec[1]] = value, value and "ready" or why
    end
  end
  local missing = {}
  for _, key in ipairs({ "rep", "client", "game", "physics", "parryConfig", "bounce", "sim" }) do
    if not Game[key] then missing[#missing + 1] = key end
  end
  if not remote(path(RS, "Remotes/BallSyncData")) and (not Game.rep or not remote(Game.rep.remote)) then missing[#missing + 1] = "BallSyncData" end
  if
    Game.parryConfig and (not finite(Game.parryConfig.ParryWindow) or not finite(Game.parryConfig.ParryRange) or not finite(Game.parryConfig.ClickDebounce))
  then
    missing[#missing + 1] = "ParryConfig"
  end
  if Game.client and type(Game.client.Abilities) ~= "table" then missing[#missing + 1] = "Abilities" end
  D.missing = missing
  if #missing > 0 then
    D.matchPhase = "load-failed"
    return
  end
  Game.baseSpeed, Game.maxSpeed = Game.game:GetBaseSpeed(), Game.game:GetMaxSpeed()
  CONFIG.radius = Game.parryConfig.ParryRange
  CONFIG.serverClickGap = Game.parryConfig.ClickDebounce
  local kill = Game.game:GetKillDistance()
  H = {
    kill = kill,
    physics = Game.physics,
    sim = Game.sim,
    bounce = Game.bounce.Move,
    config = Game.parryConfig,
  }
  D.matchReady, D.matchPhase = true, "running"
end
function Game.requestModules()
  if not running or loading or D.matchReady or clock() < nextLoad then return end
  loading = true
  task.spawn(function()
    local ok, e = xpcall(Game.loadModules, debug.traceback)
    loading, nextLoad = false, clock() + 2
    if not running then return end
    if not ok then Runtime.report(e) end
    if D.matchReady then Game.bindReaders() end
    Runtime.queue()
  end)
end
function Game.getData(object, key, default)
  if Game.data then return Game.data:GetFallback(object, key, default) end
  local value = object:GetAttribute(key)
  if value == nil then return default end
  return value
end
function Game.validBlockAbility(value)
  return type(value) == "table" and type(value.Deflect) == "function" and value.Owner == player and type(value.IsAvailable) == "function"
end
function Game.blockAbility()
  local client = Game.client
  local a = client and client.Abilities and client.Abilities[1]
  if not Game.validBlockAbility(a) and client and type(client.Get) == "function" then
    local ok, value = pcall(client.Get, 1)
    if ok and value then a = value end
  end
  local source = "ClientAbilities"
  if not Game.validBlockAbility(a) then
    source = "AbilityManager"
    local manager = path(RS, "TS/BindableManager")
    local getter = child(manager, "BF/AbilityManager::GetAbility")
    if getter and getter:IsA("BindableFunction") and player:GetAttribute("AbilityManagerLoaded") == true then
      if not Game.abilityQuery and clock() >= (Game.nextAbilityQuery or 0) then
        Game.abilityQuery = true
        Game.nextAbilityQuery = clock() + 0.5
        task.spawn(function()
          local ok, value = pcall(function() return getter:Invoke(1) end)
          if ok and Game.validBlockAbility(value) then
            Game.managerAbility = value
            D.abilityQueryStatus = "ready"
          else
            Game.managerAbility = nil
            D.abilityQueryStatus = ok and "no live ability returned" or tostring(value)
          end
          Game.abilityQuery = false
        end)
      end
      a = Game.managerAbility
    end
  else
    Game.managerAbility = nil
  end
  if Game.validBlockAbility(a) then
    D.abilitySource = source
    if Game.observedAbility ~= a then
      Game.observedAbility = a
      local ok, reason = pcall(Game.bindPressObserver, a)
      if not ok then D.hookError = tostring(reason) end
    end
    D.abilityStatus = "ready"
    return a
  end
  D.abilityStatus = client and "native ability not ready" or "ClientAbilities not loaded"
  D.abilitySource = nil
end
function Game.rawRange(who)
  local radius = (who or player):GetAttribute("DeflectRange")
  return finite(radius) and radius > 0 and min(radius, CONFIG.maxRadius) or T.DeflectDistance
end
function Game.range(who, knownRadius, ability)
  who = who or player
  local a = who == player and (ability or Game.blockAbility()) or nil
  local base = a and finite(a.BaseDistance) and a.BaseDistance or T.DeflectDistance
  local radius = knownRadius or Game.rawRange(who)
  return radius > base and Game.deflectModule and Game.deflectModule.IsCloseRally(who, radius) and base or radius
end
function Game.deflectWindow(speed, training, _, who)
  if training then
    if type(T.GetBlockWindow) == "function" then return T.GetBlockWindow(speed) end
    return T.WindowSlow + (T.WindowFast - T.WindowSlow) * clamp((speed - T.BaseSpeed) / max(1, T.MaxSpeed - T.BaseSpeed), 0, 1)
  end
  local gameBall = Game.game
  local base, cap = Game.baseSpeed or T.BaseSpeed, Game.maxSpeed or T.MaxSpeed
  local ratio = clamp((speed - base) / max(1, cap - base), 0, 1)
  local window = 0.85 + (0.2 - 0.85) * ratio
  who = who or player
  if gameBall and gameBall:IsInClash(who) then window = gameBall:ApplyClashPressure(max(window, gameBall:GetClashMinWindow(speed)), who) end
  return max(0, window)
end
function Game.restartFlight(s, reason)
  local predictedAttempt = AP.predictionAttempt and AP.attempt and AP.attempt.call == AP.predictionAttempt.call and AP.attempt or nil
  match.epoch, match.spent, match.shot = match.epoch + 1, false, nil
  match.blockedFlight, match.redirectFlight = nil, nil
  match.fierceFlight, match.fierceUsedFlight = nil, nil
  match.departureFloor, match.cache, match.forecast = nil, nil, nil
  match.incomingAt = s.targetId == uid and clock() or nil
  AP.targetLatched, AP.attempt, AP.missReceipt = false, predictedAttempt, nil
  D.missLockout, D.missSource = false, nil
  Spam.state.lastRequestFlight = nil
  S.newFlights = S.newFlights + 1
  D.flightResetReason, D.flightResetAt = reason, clock()
end
function Game.invalidateBall(reason, rearm)
  local seq = match.seq
  reset(match, reason)
  match.hit, AP.hint = nil, nil
  match.seq = seq
  if rearm then
    AP.simpleLatched, AP.targetLatched = false, false
    AP.attempt, AP.missReceipt, AP.pull = nil, nil, nil
  end
  if mode == "match" then Runtime.cancel() end
end
function Game.rejectBall(reason, rearm)
  S.rejectedPackets = S.rejectedPackets + 1
  D.lastPacketRejection = reason
  if reason ~= "order" and reason ~= "age" then Game.invalidateBall(reason, rearm) end
  return false
end
function Game.acceptMatch(s, source)
  if type(s) ~= "table" or not finite(s.seq) then return Game.rejectBall("invalid") end
  local old = match.sample
  if old and old.serverTime == s.serverTime and old.seq == s.seq then
    S.duplicatePackets = S.duplicatePackets + 1
    return false
  end
  if
    not finite(s.accel)
    or not finite(s.maxSpeed)
    or s.maxSpeed < 0
    or not finite(s.curveTime)
    or s.curveTime < 0
    or not finite(s.curveTimeMax)
    or s.curveTimeMax < 0
    or (s.curveAxis ~= nil and not vector(s.curveAxis))
    or (s.bouncesLeft ~= nil and (not finite(s.bouncesLeft) or s.bouncesLeft < 0 or s.bouncesLeft % 1 ~= 0))
    or (s.flightTime ~= nil and s.flightTime ~= INF and (not finite(s.flightTime) or s.flightTime < 0))
    or not finite(s.flightId)
    or s.flightId % 1 ~= 0
    or s.flightId < 0
    or s.flightId > 4294967295
    or not finite(s.returnTime)
    or s.returnTime < 0
  then
    return Game.rejectBall("invalid")
  end
  local stamp = Game.server()
  local ok, why = accept(match, s, clock(), stamp, Game.ageLimit("match"))
  if not ok then return Game.rejectBall(why) end
  if s.locked or s.teleported or s.targetId == -99999 or s.targetId == -1 or s.targetId == 0 then return Game.rejectBall("reset", true) end
  if s.speed <= 0 or s.possessed or (s.possessorId or 0) ~= 0 or Game.oldFlight(s.flightId) then return Game.rejectBall("inactive") end
  s.receivedAtServer = stamp
  D.packetAgeMs, D.matchStateSource = (stamp - s.serverTime) * 1000, source
  D.flightId, D.returning, D.returnTimeMs = s.flightId, s.returning == true, s.returnTime * 1000
  if s.targetId == uid and (not old or old.targetId ~= uid) then D.targetPacketAt = clock() end
  S.packets = S.packets + 1
  if source == "decoded-buffer" and old and s.targetId == uid and s.flightId == old.flightId then
    if old.targetId ~= uid and not old.unaligned then
      s.pendingFrom, s.pendingAfter = old.targetId, old.serverTime
    elseif old.pendingFrom then
      s.pendingFrom, s.pendingAfter = old.pendingFrom, old.pendingAfter
    end
  end
  if source == "decoded-buffer" and s.targetId ~= uid then
    s.unaligned = s.targetId ~= workspace:GetAttribute("GameBallTarget") or (old and old.targetId == s.targetId and old.flightId ~= s.flightId)
  end
  if s.targetId == uid or (match.hit and match.hit.by ~= s.targetId) then match.hit = nil end
  local returned = returnFlight(match, old, match.sample, uid)
  if returned then
    Game.restartFlight(match.sample, "trajectory")
    if s.flightId ~= old.flightId then AP.simpleLatched = false end
  elseif old and not old.contact and old.flightId == s.flightId and old.targetId == s.targetId and not s.bounced then
    local dt = s.serverTime - old.serverTime
    if dt > 0 and dt <= 0.12 then
      s.previousPosition, s.sampleInterval = old.position, dt
    end
  end
  return true
end
function Game.trainingState(a, position, velocity, stamp, target, _, speed)
  if typeof(a) ~= "Instance" or not areas[a] or not vector(position) or not vector(velocity) then return end
  local f, now, magnitude = Game.trainingFeed(a), clock(), velocity.Magnitude
  Game.expire(f, now, a)
  S.trainingPacketsSeen = (S.trainingPacketsSeen or 0) + 1
  local ok, why = accept(f, {
    training = true,
    position = position,
    velocity = velocity,
    direction = magnitude > 0.001 and velocity / magnitude or ZERO,
    serverTime = stamp,
    targetId = target or 0,
    speed = finite(speed) and speed or magnitude,
  }, now, Game.server(), Game.ageLimit("training"))
  if ok then
    S.packets = S.packets + 1
    if color(f, target == uid, now) then
      S.newFlights = S.newFlights + 1
      if a == area then trainPending = 0 end
    end
    if a == area then Runtime.queue() end
  else
    S.rejectedPackets = S.rejectedPackets + 1
    D.lastPacketRejection = why
  end
end
function Game.trainingEvent(kind, a, owner)
  if kind == "Lockout" then
    lockout = clock() + (finite(a) and max(0, a) or T.MissCooldown)
    S.lockouts = S.lockouts + 1
  elseif kind == "Teleport" then
    Runtime.cancel()
  elseif typeof(a) == "Instance" and areas[a] then
    local f = Game.trainingFeed(a)
    if kind == "Parry" and owner == uid then
      if confirm(f, clock()) then S.confirmations = S.confirmations + 1 end
      if a == area then
        lockout, trainPending = 0, 0
      end
    elseif kind == "Kill" or kind == "BallDespawn" then
      if kind == "Kill" and owner == uid then
        S.misses = S.misses + 1
        if a == area then
          lockout, trainPending = 0, 0
        end
      end
      Game.trainReset(f, kind, a)
      Runtime.log("training-reset", kind)
    elseif kind == "BallSpawn" then
      if not f.awaitSpawn then Game.trainReset(f, kind, a) end
      f.awaitSpawn = false
      if a == area then
        trainPending = 0
        Runtime.cancel()
      end
      Runtime.log("training-spawn", f.epoch)
    end
  end
  Runtime.queue()
end
function Game.matchMiss(nonfatal, lastDeflector, flightId)
  if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
    if Game.oldFlight(flightId) then return end
    if Spam.opponentId then
      local stamp = workspace:GetAttribute("LastParryAt")
      if finite(stamp) and stamp > Spam.activeStamp then Spam.activeStamp = stamp end
      Spam.stopExchange("confirmed-miss")
    end
    local a = Game.blockAbility()
    AP.missReceipt = {
      ability = a,
      character = player.Character,
      at = clock(),
      flightStamp = match.sample and match.sample.serverTime or -INF,
      parryStamp = workspace:GetAttribute("LastParryAt"),
      source = "BallMiss",
      attempted = false,
      nonfatal = nonfatal == true,
      flightId = finite(flightId) and flightId or (match.sample and match.sample.flightId),
    }
    D.missSource, D.missReceivedAt = "BallMiss", AP.missReceipt.at
    D.missNonfatal, D.missLastDeflector = nonfatal == true, lastDeflector
    S.misses = S.misses + 1
    match.spent = true
    AP.attempt = nil
    match.departureFloor = max(match.departureFloor or -INF, match.sample and match.sample.serverTime or -INF)
    D.missLockout = true
    Runtime.queue()
  end
end
function Game.bindRemote(key, object, callback)
  object = remote(object) and object or nil
  local existing = bindings[key]
  if existing and existing.object == object then return end
  Runtime.bind(key, object, object and object.OnClientEvent, callback)
end
Game.illusionShots = {}
function Game.illusionEvent(kind, value)
  if kind == "clear" then
    table.clear(Game.illusionShots)
  elseif kind == "end" then
    Game.illusionShots[value] = nil
  elseif kind == "spawn" and type(value) == "table" then
    local ownRoot = child(player.Character, "HumanoidRootPart")
    for _, shot in pairs(value) do
      if
        type(shot) == "table"
        and finite(shot.Id)
        and shot.Part == ownRoot
        and ownRoot
        and vector(shot.Origin)
        and vector(shot.Dir)
        and finite(shot.Speed)
        and shot.Speed > 0
      then
        Game.illusionShots[shot.Id] = {
          Pos = shot.Origin,
          Dir = shot.Dir,
          Speed = shot.Speed,
          Age = 0,
          Part = ownRoot,
          at = clock() - min(ping, 1),
        }
      end
    end
  end
  Runtime.queue()
end
function Game.bindTraining()
  local folder = path(RS, "Training/Remotes")
  local state, event = child(folder, "BallState"), child(folder, "Event")
  state, event = remote(state) and state or nil, remote(event) and event or nil
  block, tap = child(folder, "Block"), child(RS, "TouchTap")
  if bindings.trainState and bindings.trainState.object ~= state then
    feeds, trainPending, active = setmetatable({}, { __mode = "k" }), 0, nil
    Runtime.cancel()
  end
  Game.bindRemote("trainState", state, Game.trainingState)
  Game.bindRemote("trainEvent", event, Game.trainingEvent)
  Game.bindRemote("miss", path(RS, "Remotes/BallMiss"), Game.matchMiss)
  Game.bindRemote("illusions", path(RS, "Remotes/IllusionShot"), Game.illusionEvent)
  D.trainingReady = not not (state and event and remote(block))
end
function Game.choose()
  local char = player.Character
  if char ~= character or not root or root.Parent ~= char or not humanoid or humanoid.Parent ~= char then
    character, root, humanoid = char, child(char, "HumanoidRootPart"), char and char:FindFirstChildOfClass("Humanoid")
  end
  if not root or not humanoid or humanoid.Health <= 0 then return end
  local lives = Game.getData(player, "Lives", 0)
  if finite(lives) and lives > 0 then
    if D.matchReady and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then return "match" end
    return
  end
  if not remote(block) then return end
  for a, cached in pairs(areas) do
    local zone = cached.zone
    if not zone or not zone.Parent then
      zone = path(a, "Areas/Zone")
      cached.zone = zone
    end
    if zone and zone:IsA("BasePart") then
      local p, half = zone.CFrame:PointToObjectSpace(root.Position), zone.Size * 0.5
      if abs(p.X) <= half.X and abs(p.Y) <= half.Y and abs(p.Z) <= half.Z then return "training", a end
    end
  end
end
function Game.observeMatch()
  local target, now, sample = workspace:GetAttribute("GameBallTarget"), clock(), match.sample
  local targeted = target == uid
  if not targeted then
    AP.targetLatched, AP.simpleLatched = false, false
    if lastTarget == uid and sample and sample.targetId == uid then Game.invalidateBall("target-left", true) end
  end
  if target ~= lastTarget then
    lastTarget = target
    if target == uid then
      D.targetObservedAt = now
      D.targetSignalId = (D.targetSignalId or 0) + 1
    end
    Runtime.cancel()
  end
  if not targeted and match.red == true then
    local stamp = workspace:GetAttribute("LastParryAt")
    if not finite(stamp) or workspace:GetAttribute("LastParryBy") ~= uid then stamp = sample and sample.targetId == uid and sample.serverTime or -INF end
    match.departureFloor = max(match.departureFloor or -INF, stamp)
  end
  if color(match, targeted, now) then
    match.blockedFlight, match.fierceFlight = nil, nil
    S.newFlights = S.newFlights + 1
    D.targetStateDelayMs = D.targetObservedAt and (clock() - D.targetObservedAt) * 1000 or nil
  end
  return targeted
end
function Game.currentBall()
  local b = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
  return b and b:IsA("BasePart") and b or nil
end
function Game.readMatch()
  local b = Game.currentBall()
  if b ~= ball then
    if ball then Game.invalidateBall("replaced", true) end
    ball = b
  end
  return Game.observeMatch()
end
function Game.opponent(id) return Players:GetPlayerByUserId(id) or (Game.practice and Game.practice.Find(id)) end
function Game.liveOpponent(id, who)
  who = who or (finite(id) and Game.opponent(id))
  if not who or (typeof(who) == "Instance" and who:IsA("Player") and who.Parent ~= Players) then return nil, nil, "player-left" end
  local char = who.Character
  local cached = Game.opponentInfo
  local other, hum
  if cached and cached.who == who and cached.character == char then
    other, hum = cached.root, cached.humanoid
  end
  if not other or other.Parent ~= char then other = child(char, "HumanoidRootPart") end
  if not hum or hum.Parent ~= char then hum = char and char:FindFirstChildOfClass("Humanoid") end
  if not cached or cached.who ~= who or cached.character ~= char or cached.root ~= other or cached.humanoid ~= hum then
    Game.opponentInfo = { who = who, character = char, root = other, humanoid = hum }
  end
  local lives = Game.getData(who, "Lives", nil)
  if (finite(lives) and lives <= 0) or (hum and hum.Health <= 0) then return nil, nil, "player-death" end
  if not other or not other.Parent or not hum then return nil, nil, "player-unavailable" end
  return who, other
end
function Game.fresh(s, now, stamp)
  return s
    and stamp - s.serverTime >= -0.02
    and stamp - s.serverTime <= Game.ageLimit("match")
    and now - s.receivedAt <= max(0.12, min(Game.frameBudget() * 3, 0.3))
end
function Game.rootVelocity()
  local v = root.AssemblyLinearVelocity
  return vector(v) and v or ZERO
end
Game.pressObservers = setmetatable({}, { __mode = "k" })
Game.pressSerial = setmetatable({}, { __mode = "k" })
function Spam.observeDefense(a)
  if not Spam.opponentId or a ~= Game.observedAbility then return end
  local deadline = a.PendingPredictUntil or a.PredictedResetUntil
  if not finite(deadline) or deadline <= clock() then return end
  local pending = Spam.defense
  if pending and pending.deadline == deadline and pending.ability == a and pending.opponent == Spam.opponentId then return end
  Spam.defense = { ability = a, deadline = deadline, character = player.Character, opponent = Spam.opponentId, stamp = Spam.activeStamp }
end
function Spam.checkLockout()
  local pending = Spam.defense
  if not pending then return end
  local a = pending.ability
  if not Spam.opponentId or pending.opponent ~= Spam.opponentId or a ~= Game.observedAbility or pending.character ~= player.Character or mode ~= "match" then
    Spam.defense = nil
    return
  end
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and stamp > pending.stamp and workspace:GetAttribute("LastParryBy") == uid then
    Spam.defense = nil
    return
  end
  local now = clock()
  if finite(a.PredictedResetUntil) and now < a.PredictedResetUntil then return end
  if a:IsAvailable(true) then
    Spam.defense = nil
    return
  end
  if now < pending.deadline or finite(a.PendingPredictUntil) then return end
  if not finite(a.Cooldown) or a.Cooldown <= Game.frameBudget() then return end
  Spam.defense = nil
  if finite(stamp) then Spam.activeStamp = max(stamp, Spam.activeStamp) end
  Spam.stopExchange("miss-lockout")
end
Runtime.track(Run.PostSimulation:Connect(Spam.checkLockout))
function Game.bindPressObserver(a)
  if Game.pressObservers[a] or type(a.SendPress) ~= "function" then return end
  Runtime.hook(
    a,
    "Deflect",
    function(self) AP.nativePress = self:IsAvailable(true) and { ability = self, ready = true, click = Game.lastClientClick(self) } or nil end,
    function(self)
      if AP.nativePress and AP.nativePress.ability == self then AP.nativePress = nil end
    end
  )
  local function ready(self)
    if mode == "match" and self == Game.observedAbility and self:IsAvailable(true) and not Game.inputBusy then Runtime.ballChanged(match.sample) end
  end
  if type(a.OnCooldownStopped) == "function" then Runtime.hook(a, "OnCooldownStopped", nil, ready) end
  if type(a.SetCooldown) == "function" then Runtime.hook(a, "SetCooldown", nil, ready) end
  local original, own = a.SendPress, rawget(a, "SendPress")
  local function finish(self, value, ...)
    if running then
      if value == 1 then
        Spam.observeDefense(self)
        AP:observePress(self, clock())
      end
      if value == 1 and Spam.state.ability == self and Spam.state.busy then
        S.spamCalls, S.calls = S.spamCalls + 1, S.calls + 1
        local now, state = clock(), Spam.state
        D.spamLastNativeGapMs = state.lastNativeAt and (now - state.lastNativeAt) * 1000 or nil
        D.spamMaxNativeGapMs = max(D.spamMaxNativeGapMs or 0, D.spamLastNativeGapMs or 0)
        state.lastNativeAt, D.lastSpamLocalRequestAt = now, now
      elseif value == 0 then
        S.nativeFakePresses = S.nativeFakePresses + 1
        D.lastNativeFakeAt = clock()
      end
    end
    return ...
  end
  local wrapper = function(self, value, ...)
    Game.pressSerial[self] = (Game.pressSerial[self] or 0) + 1
    local camera = value == 1 and workspace.CurrentCamera and workspace.CurrentCamera.CFrame or nil
    local results = table.pack(original(self, value, ...))
    finish(self, value)
    if value == 1 and AP.attempt and AP.attempt.call == self.LastDeflectCallAt then AP.attempt.camera = camera end
    return table.unpack(results, 1, results.n)
  end
  local ok, reason = pcall(function() a.SendPress = wrapper end)
  if ok then
    hooks[#hooks + 1] = { object = a, method = "SendPress", original = own, wrapper = wrapper }
  else
    D.hookError = tostring(reason)
  end
  Game.pressObservers[a] = ok and "hooked" or "native-call-observation"
  D.pressObservation = Game.pressObservers[a]
end
function Game.clickLimit()
  local limit = workspace:GetAttribute("CPS_LIMIT")
  return finite(limit) and max(0, floor(limit)) or CONFIG.defaultCps
end
