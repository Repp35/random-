--!strict
-- [[ ap lab block ]]

-- loader
local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
local LOADER_MARKER = "AutoParryLabBlockLoader:v2"
local function httpGet(url)
  local ok, value = pcall(function() return game:HttpGet(url, true) end)
  if ok and type(value) == "string" and #value > 0 then return value end
  return game:HttpGet(url)
end
local function downloadLatest(currentRevision, currentSource, rejected)
  local http = game:GetService("HttpService")
  local feed = httpGet("https://github.com/Repp35/random-/commits/main.atom?_=" .. http:GenerateGUID(false))
  local sha = feed:match("Grit::Commit/(%x+)") or feed:match("/commit/(%x+)")
  assert(sha and #sha == 40, "Feed de commits indisponivel")
  if sha == currentRevision or (type(rejected) == "table" and rejected.revision == sha) then return nil, sha end
  local source = httpGet("https://raw.githubusercontent.com/Repp35/random-/" .. sha .. "/scripts/ap_lab_block.luau")
  assert(type(source) == "string" and #source > 0, "Versao vazia")
  if source == currentSource then return nil, sha end
  local chunk, err = loadstring(source)
  assert(type(chunk) == "function", err or "Falha ao compilar")
  return chunk, sha, feed:match("<updated>(.-)</updated>"), source
end
if loadedMarker ~= LOADER_MARKER then
  local ok, chunk, revision, date, source = pcall(downloadLatest)
  if ok and type(chunk) == "function" then return chunk(LOADER_MARKER, date, revision, source) end
  warn("[Auto Parry] Loader indisponivel; usando copia local: " .. tostring(chunk))
end

-- configuration
local CONFIG = {
  autoUpdateInterval = 10,
  defaultCps = 50,
  spamCps = 1000,
  serverClickGap = 0.03,
  nativeClickGap = 0.008,
  muteSwordSounds = false,
  reduceCosmeticVFX = true,
  trainGap = 0.03,
  serverWindowAllowance = 0,
  maxFrameCompensation = 0.1,
  matchAge = 0.5,
  trainAge = 0.6,
  step = 1 / 120,
  radius = 9,
  maxRadius = 16,
  rallyAge = 2,
  naturalLead = 0.035,
  apWindowFactorMax = 0.4,
  auxWindowFactor = 0.45,
  targetPredictionMaxAge = 0.10,
  targetPredictionAngleGap = 0.06,
  targetPredictionDistanceGap = 2,
}

-- helpers
local abs, min, max, clamp, floor, sqrt = math.abs, math.min, math.max, math.clamp, math.floor, math.sqrt
local clock, INF, ZERO, FORWARD = os.clock, math.huge, Vector3.zero, Vector3.new(0, 0, 1)
local function finite(n) return type(n) == "number" and n == n and abs(n) < INF end
local function vector(v) return typeof(v) == "Vector3" and finite(v.X) and finite(v.Y) and finite(v.Z) end
local function child(p, name) return p and p:FindFirstChild(name) end
local pathSegments = {}
local function path(p, names)
  local segments = pathSegments[names]
  if not segments then
    segments = {}
    for name in names:gmatch("[^/]+") do
      segments[#segments + 1] = name
    end
    pathSegments[names] = segments
  end
  for i = 1, #segments do
    p = child(p, segments[i])
    if not p then return end
  end
  return p
end
local function remote(r) return r and r.Parent and (r:IsA("RemoteEvent") or r:IsA("UnreliableRemoteEvent")) end

-- target-prediction-core: begin
-- Input is an observed roster, not an authoritative copy of server state.  A
-- decision is returned only when camera selection and Spatial Awareness's
-- nearest-target selection agree; otherwise the caller must use the server.
local function selectPredictedTarget(casterId, roster, teamGame, cameraPosition, cameraDirection)
  if not vector(cameraPosition) or not vector(cameraDirection) or cameraDirection.Magnitude < 0.5 then return nil, "camera" end
  local caster
  for _, entry in ipairs(roster) do
    if entry.id == casterId then caster = entry break end
  end
  if not caster or not vector(caster.position) or (teamGame and caster.team == nil) then return nil, "caster" end
  local aim, nearest, aimScore, nextAim, nearDistance, nextNear = nil, nil, -INF, -INF, INF, INF
  local aimSeal, nearSeal, aimSealCount, nearSealCount = nil, nil, 0, 0
  local direction = cameraDirection.Unit
  for _, entry in ipairs(roster) do
    if not finite(entry.id) or not vector(entry.position) or (teamGame and entry.team == nil) then return nil, "roster" end
    if entry.id ~= casterId and (not teamGame or entry.team ~= caster.team) then
      local distance = (entry.position - caster.position).Magnitude
      if not finite(distance) then return nil, "distance" end
      if distance < nearDistance then
        nearest, nearDistance, nextNear = entry, distance, nearDistance
      elseif distance < nextNear then
        nextNear = distance
      end
      if not teamGame and entry.sealed then
        nearSeal, nearSealCount = entry, nearSealCount + 1
      end
      if not entry.cloaked then
        local ray = entry.position - cameraPosition
        if ray.Magnitude < 0.001 then return nil, "camera-overlap" end
        local score = direction:Dot(ray.Unit)
        if not finite(score) then return nil, "camera" end
        if score > aimScore then
          aim, aimScore, nextAim = entry, score, aimScore
        elseif score > nextAim then
          nextAim = score
        end
        if entry.sealed then aimSeal, aimSealCount = entry, aimSealCount + 1 end
      end
    end
  end
  if aimSealCount > 1 or nearSealCount > 1 then return nil, "multiple-seals" end
  if aimSeal then
    aim = aimSeal
  elseif aim and nextAim > -INF and aimScore - nextAim < CONFIG.targetPredictionAngleGap then
    return nil, "camera-ambiguous"
  end
  if nearSeal then
    nearest = nearSeal
  elseif nearest and nextNear < INF and nextNear - nearDistance < CONFIG.targetPredictionDistanceGap then
    return nil, "distance-ambiguous"
  end
  -- The ordinary path falls back to nearest if no camera candidate exists.
  aim = aim or nearest
  if not aim or not nearest or aim.id ~= nearest.id then return nil, "selection-disagrees" end
  return aim.id, aimSeal and "dark-seal-and-nearest" or "camera-and-nearest"
end

-- A sent click remains reserved while the official target catches up.  Flight
-- attributes can arrive before target attributes, so a flight change alone
-- is not evidence that the prediction was wrong.
local function predictionTransition(attempt, now, officialTarget, sample)
  if not attempt then return "none" end
  if now > attempt.expires then return "expired" end
  if officialTarget ~= attempt.sourceTarget and officialTarget ~= attempt.target then return "contradicted" end
  if sample and officialTarget == attempt.target and sample.targetId == attempt.target and sample.serverTime >= attempt.sourceStamp then
    return "confirmed"
  end
  return "pending"
end
-- target-prediction-core: end

-- flights
local function feed() return { epoch = 0, floor = -INF, spent = false, shots = {} } end
local function reset(f, reason)
  if f.sample then f.floor = max(f.floor, f.sample.serverTime) end
  f.sample, f.seq, f.red, f.shot, f.spent, f.departureFloor, f.cache, f.forecast = nil, nil, nil, nil, false, nil, nil, nil
  table.clear(f.shots)
  f.incomingAt, f.blockedFlight, f.redirectFlight = nil, nil, nil
  f.fierceFlight, f.fierceUsedFlight = nil, nil
  f.epoch, f.rally, f.rallyAt, f.departed, f.reason = f.epoch + 1, nil, nil, nil, reason
end
local function color(f, red, now)
  if type(red) ~= "boolean" or f.red == red then return false end
  local old = f.red
  f.red = red
  if not red then
    if old and f.shot then f.departed = now end
    return false
  end
  local elapsed = f.departed and f.shot and now - f.shot.at
  f.rally = elapsed and elapsed > 0 and elapsed <= CONFIG.rallyAge and elapsed or nil
  f.rallyAt = f.rally and now or nil
  f.epoch, f.spent, f.shot, f.departed = f.epoch + 1, false, nil, nil
  f.incomingAt = now
  return true
end
local function accept(f, s, now, serverTime, maxAge)
  if
    type(s) ~= "table"
    or not finite(s.serverTime)
    or not vector(s.position)
    or not vector(s.direction)
    or not finite(s.speed)
    or s.speed < 0
    or not finite(s.targetId)
    or s.targetId % 1 ~= 0
  then
    return false, "invalid"
  end
  if s.training and not vector(s.velocity) then return false, "velocity" end
  local age, old = serverTime - s.serverTime, f.sample
  if age < -0.02 or age > maxAge or s.serverTime <= f.floor then return false, "age" end
  if old and s.serverTime < old.serverTime then return false, "order" end
  if s.seq ~= nil then
    if not finite(s.seq) or s.seq % 1 ~= 0 or s.seq < 0 or s.seq > 65535 then return false, "seq" end
    if f.seq ~= nil then
      local delta = (s.seq - f.seq) % 65536
      if delta == 0 or delta > 32768 then return false, "order" end
    end
  elseif old and s.serverTime == old.serverTime then
    return false, "order"
  end
  s.receivedAt, f.seq, f.sample = now, s.seq or f.seq, s
  return true
end
local function reserve(f, now, stamp)
  local shot, q = { at = now, stamp = stamp, epoch = f.epoch }, f.shots
  local expired = 0
  while q[expired + 1] and now - q[expired + 1].at > 2 do
    expired = expired + 1
  end
  if expired > 0 then
    local count = #q
    if expired == count then
      table.clear(q)
    else
      table.move(q, expired + 1, count, 1, q)
      for i = count - expired + 1, count do
        q[i] = nil
      end
    end
  end
  q[#q + 1], f.shot, f.spent = shot, shot, true
  return shot
end
local function release(f, shot)
  if f.shot == shot then
    f.shot, f.spent = nil, false
  end
  for i = #f.shots, 1, -1 do
    if f.shots[i] == shot then
      table.remove(f.shots, i)
      break
    end
  end
end
local function confirm(f, now, stamp)
  local selected
  for i = #f.shots, 1, -1 do
    local shot = f.shots[i]
    if not shot.confirmed and now - shot.at <= 2 and (stamp and shot.stamp <= stamp + 0.02 or not stamp) then
      selected = shot
      if stamp then break end
    end
  end
  if not selected or selected.confirmed then return false end
  selected.confirmed = true
  return true
end

-- cooldown
local function returnFlight(f, old, s, id)
  if old and (s.flightId ~= old.flightId or s.targetId ~= old.targetId) then return true end
  if
    not old
    or old.targetId ~= id
    or s.targetId ~= id
    or s.serverTime <= old.serverTime
    or not finite(old.flightTime)
    or not finite(s.flightTime)
    or s.flightTime >= old.flightTime - 0.0001
  then
    return false
  end
  return true
end

-- prediction
local function contact(a, b, radiusSq)
  local c = a:Dot(a) - radiusSq
  if c <= 0 then return 0 end
  local delta = b - a
  local aa, ab = delta:Dot(delta), a:Dot(delta)
  if aa < 1e-12 or ab >= 0 then return end
  local discriminant = ab * ab - aa * c
  if discriminant < 0 then return end
  local t = (-ab - sqrt(discriminant)) / aa
  if t >= 0 and t <= 1 then return t end
end
local function copyMotion(to, from)
  to.p = from.p
  to.native = table.clone(from.native)
end
local function step(q, dt, goal, h)
  local old, flight = q.p, q.native
  if flight.bufferSnapshot then
    flight.position = old
    h.sim.Step(flight, goal, dt, h.kill, false)
    q.p = flight.position
    return old, q.p
  end
  local speed = flight.speed
  local nextSpeed = min(flight.speedLimit or speed, speed + (flight.speedRate or 0) * dt)
  nextSpeed = max(0, nextSpeed)
  flight.speed = (speed + nextSpeed) * 0.5
  local p
  if flight.possessed then
    local direction = flight.dir
    p = vector(direction) and direction.Magnitude > 0.001 and old + direction.Unit * (flight.speed * dt) or old
    p = Vector3.new(p.X, max(p.Y, h.config.MinHeight), p.Z)
  else
    p = h.physics.step(dt, old, goal, flight)
    local delta = p - old
    if (flight.bouncesLeft or 0) > 0 and delta.Magnitude > 0.0001 then
      local position, direction = h.bounce(old, delta.Unit, delta.Magnitude, goal, h.kill)
      if direction then
        local nextFlight = h.physics.launch(position, goal, direction, nextSpeed, h.config.CurveScale, false)
        nextFlight.id, nextFlight.speedRate, nextFlight.speedLimit = flight.id, flight.speedRate, flight.speedLimit
        nextFlight.bouncesLeft = flight.bouncesLeft - 1
        q.native, flight, p = nextFlight, nextFlight, position
      end
    end
  end
  q.p, flight.speed = p, nextSpeed
  return old, p
end
local function predict(f, age, own, velocity, radius, horizon, h, apMotion, stationaryFuture, pathPlan)
  local s = f.sample
  age, horizon = clamp(age, 0, 1), clamp(horizon, 0, 1)
  local radiusSq = radius * radius
  if s.training then
    local elapsed = min(age, 0.25)
    local previous = s.position - (own - velocity * elapsed)
    local p = s.position + s.velocity * elapsed - own
    if s.targetId ~= 0 and contact(previous, p, radiusSq) ~= nil then return 0 end
    local hit = contact(p, p + (s.velocity - velocity) * horizon, radiusSq)
    return hit and hit * horizon
  end
  local cache = f.cache
  if not cache then
    cache = { state = {}, work = {} }
    f.cache = cache
  end
  local q, count, index = cache.work, floor(age / CONFIG.step), 0
  local movingHistory = (apMotion ~= nil or pathPlan ~= nil) and velocity.Magnitude > 0.01
  local reusable = not movingHistory and cache.sample == s and cache.root == own and cache.helpers == h and cache.count <= count
  local sameHistory = cache.historySample == s
    and cache.historyRoot == own
    and cache.historyHelpers == h
    and cache.historyAge == age
    and cache.historyVelocity == (movingHistory and velocity or ZERO)
  if sameHistory then
    copyMotion(q, cache.historyState)
  else
    if reusable then
      copyMotion(q, cache.state)
      index = cache.count
    else
      q.p, q.native = s.position, table.clone(s.nativeFlight)
    end
    while index < count do
      local goal = own
      if movingHistory then goal = own - velocity * max(0, age - (index + 1) * CONFIG.step) end
      step(q, CONFIG.step, goal, h)
      index = index + 1
    end
    if not movingHistory and (not reusable or cache.count ~= count) then
      copyMotion(cache.state, q)
      cache.sample, cache.root, cache.helpers, cache.count = s, own, h, count
    end
    local remainder = age - count * CONFIG.step
    if remainder > 0.0001 then step(q, remainder, own, h) end
    cache.historyState = cache.historyState or {}
    copyMotion(cache.historyState, q)
    cache.historySample, cache.historyRoot, cache.historyHelpers, cache.historyAge = s, own, h, age
    cache.historyVelocity = movingHistory and velocity or ZERO
  end
  local delta = q.p - own
  local earliest = pathPlan and pathPlan.earliest or 0
  local release = pathPlan and pathPlan.release or 0
  local buffered = earliest <= 0 and delta:Dot(delta) <= radiusSq
  if buffered and release <= 0 then
    if pathPlan then pathPlan.contact = q.p end
    return 0
  end
  local t, startRoot = 0, own
  while t < horizon - 0.000001 do
    local dt = min(CONFIG.step, horizon - t)
    local elapsed = t + dt
    local endRoot
    if pathPlan then
      endRoot = own + pathPlan.velocity * min(elapsed, pathPlan.duration)
    elseif stationaryFuture then
      endRoot = own
    elseif apMotion then
      endRoot = own + apMotion * elapsed + Vector3.new(0, velocity.Y * min(elapsed, 0.12), 0)
    else
      endRoot = own + velocity * min(elapsed, 0.12)
    end
    local a, b = step(q, dt, endRoot, h)
    if not buffered and elapsed >= earliest then
      local first = max(t, earliest)
      local rel, finish = a - startRoot, b - endRoot
      if first > t then rel = rel:Lerp(finish, (first - t) / dt) end
      local hit = contact(rel, finish, radiusSq)
      if hit then
        local at = first + (elapsed - first) * hit
        if at >= release then
          if pathPlan then pathPlan.contact = a:Lerp(b, clamp((at - t) / dt, 0, 1)) end
          return at
        end
        buffered = true
      end
    end
    if buffered and elapsed >= release then
      pathPlan.contact = a:Lerp(b, clamp((release - t) / dt, 0, 1))
      return release
    end
    t, startRoot = t + dt, endRoot
  end
end

return (function()

  -- services
  local Players, RS, Run, Tags =
    game:GetService("Players"), game:GetService("ReplicatedStorage"), game:GetService("RunService"), game:GetService("CollectionService")
  local player = Players.LocalPlayer
  while not player do
    Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
    player = Players.LocalPlayer
  end
  local uid, env = player.UserId, _G
  if type(getgenv) == "function" then
    local ok, value = pcall(getgenv)
    if ok and type(value) == "table" then env = value end
  end

  -- access
  local accessState = { mode = "open", binding = "none" }
  do
    local blockedUsers = {
      samuelffmif = true,
      michel_mlk1 = true,
      ltz_netin7777 = true,
    }
    if blockedUsers[player.Name:lower()] then return end
  end

  -- runtime
  do
    local playerGui = player:FindFirstChildOfClass("PlayerGui")
    local obsolete = playerGui and playerGui:FindFirstChild("AutoParryLabManualSpam")
    if obsolete then obsolete:Destroy() end
  end
  local running, busy, pending, queued = true, false, false, false
  local connections, bindings, hooks = {}, {}, {}
  local Runtime = {}
  local D = {
    spamMotorReady = true,
    version = "10.2.0-TargetPrediction",
    phase = "loading",
    modules = {},
    matchReady = false,
    trainingReady = false,
    access = accessState,
  }
  local S = {}
  for _, key in ipairs({
    "packets",
    "rejectedPackets",
    "duplicatePackets",
    "calls",
    "spamCalls",
    "spamAttempts",
    "nativeFakePresses",
    "serverParryEvents",
    "spamServerParryEvents",
    "spamStops",
    "manualCalls",
    "confirmations",
    "misses",
    "errors",
    "newFlights",
    "flightResets",
    "lockouts",
    "transportErrors",
    "evaluations",
  }) do
    S[key] = 0
  end
  local match, feeds, areas, Game = feed(), setmetatable({}, { __mode = "k" }), {}, {}
  local H, mode, area, active, root, humanoid, character, ball, block, tap
  local T = {
    Tag = "TrainingArea",
    DeflectDistance = 8.5,
    MissCooldown = 1.45,
    BaseSpeed = 16,
    MaxSpeed = 600,
    WindowSlow = 0.85,
    WindowFast = 0.2,
  }
  local ping, jitter, frame, lastPing, lastMaintenance, nextLoad = 0, 0, 1 / 60, -INF, -INF, 0
  local loading, lockout, trainPending, timer, timerAt = false, 0, 0, nil, INF
  local lastManual, lastAbility, lastManualClick, lastTarget
  local Spam, AP = { state = {} }, {}
  local spamEpoch = 0
  local cosmeticWatches = {}
  local savedSwordSounds, savedWeaponVFX, savedShowAuras
  local mutedVisuals = setmetatable({}, { __mode = "k" })
  local specs = {
    { "aim", "Utils", "Utils", "FindClosestPlayerToCameraFromArray" },
    { "roster", "Gameplay/BGameMatch", "BGameMatch", "CGetAlivePlayers" },
    { "rep", "BallReplicator/BallReplicator", "BallReplicator", "Decode" },
    { "sim", "BallReplicator/BallSim", false, "Step" },
    { "physics", "BallReplicator/ParryPhysics", false, "step", "launch", "speedAt" },
    { "parryConfig", "BallReplicator/ParryConfig" },
    { "client", "ClientAbilities" },
    { "keybinds", "KeybindObject", "KeybindObject", "Get" },
    { "input", "Input", "Input" },
    { "clientFeel", "BallReplicator/BallFeel", false, "TryPredictParry" },
    { "illusions", "Gameplay/IllusionBalls", false, "Step" },
    { "practice", "Gameplay/PracticeBot", false, "Find" },
    { "game", "Gameplay/GameBall", "GameBall", "GetKillDistance", "GetBaseSpeed", "GetMaxSpeed", "IsInClash", "GetClashMinWindow", "ApplyClashPressure" },
    { "data", "GameData", "GameData", "GetFallback" },
    { "deflectModule", "Abilities/DeflectAbility", false, "IsCloseRally" },
    { "bounds", "BallReplicator/BallBounds", false, "Clamp" },
    { "bounce", "BallReplicator/BallBounce", false, "Move" },
    { "enum", "Enums/MatchStatus", "MatchStatus" },
  }
  local function budget() return { last = -INF } end
  local budgets = { match = budget(), training = budget() }

  -- scheduler
  function Game.server() return workspace:GetServerTimeNow() end
  function Game.frozenUntil()
    local untilAt = player:GetAttribute("IllusionFrozenUntil")
    return finite(untilAt) and untilAt > Game.server() and untilAt or nil
  end
  function Game.windowAllowance() return workspace:GetAttribute("RankedServer") and 0 or CONFIG.serverWindowAllowance end
  function Game.oldFlight(id)
    local current = workspace:GetAttribute("GameBallFlight")
    if not finite(id) or not finite(current) then return false end
    local behind = (current - id) % 4294967296
    return behind > 0 and behind < 2147483648
  end
  function Runtime.log() end
  function Runtime.report(e)
    S.errors = S.errors + 1
    local detail = tostring(e)
    if D.lastError ~= detail then warn("[Auto Parry] " .. detail) end
    D.lastError = detail
  end
  function Runtime.track(c)
    connections[c] = true
    return c
  end
  function Runtime.bind(key, object, signal, callback)
    local old = bindings[key]
    if old and old.object == object then return end
    if old then
      connections[old.connection] = nil
      old.connection:Disconnect()
      bindings[key] = nil
    end
    if object and signal then bindings[key] = { object = object, connection = Runtime.track(signal:Connect(callback)) } end
  end
  function Runtime.flushWake()
    if queued and running then
      queued = false
      Runtime.wake()
    end
  end
  function Runtime.queue()
    if not running or queued then return end
    if busy then
      pending = true
      return
    end
    queued = true
    task.defer(Runtime.flushWake)
  end
  function Runtime.cancel()
    if timer then pcall(task.cancel, timer) end
    timer, timerAt = nil, INF
  end
  function Runtime.schedule(at)
    if not running or not finite(at) or (timer and timerAt <= at + 0.0005) then return end
    Runtime.cancel()
    timerAt = at
    local scheduledTimer
    scheduledTimer = task.delay(max(0, at - clock()), function()
      if timer ~= scheduledTimer then return end
      timer, timerAt = nil, INF
      if not running then return end
      Runtime.queue()
    end)
    timer = scheduledTimer
  end
  function Runtime.hook(object, method, before, after)
    local original, own = object[method], rawget(object, method)
    local function finish(self, ...)
      if running and after then after(self) end
      return ...
    end
    local wrapper = function(self, ...)
      if running and before then before(self) end
      return finish(self, original(self, ...))
    end
    local ok, reason = pcall(function() object[method] = wrapper end)
    if not ok then
      D.hookError = tostring(reason)
      return false
    end
    hooks[#hooks + 1] = { object = object, method = method, original = own, wrapper = wrapper }
    return true
  end
  Runtime.stop = function()
    if not running then return end
    running, queued, D.spamming = false, false, false
    if Runtime.updater and Runtime.updater ~= coroutine.running() then pcall(task.cancel, Runtime.updater) end
    Runtime.updater = nil
    Runtime.cancel()
    for i = #hooks, 1, -1 do
      local h = hooks[i]
      if h.object[h.method] == h.wrapper then pcall(function() h.object[h.method] = h.original end) end
    end
    for c in pairs(connections) do
      c:Disconnect()
    end
    table.clear(hooks)
    table.clear(connections)
    table.clear(bindings)
    if CONFIG.muteSwordSounds and player:GetAttribute("Setting_SwordSounds") == false then player:SetAttribute("Setting_SwordSounds", savedSwordSounds) end
    if Game.restoreCosmeticVFX then Game.restoreCosmeticVFX() end
    D.ready, D.phase = false, "stopped"
    if env.AutoParryLabStop == Runtime.stop then
      env.AutoParryLabStop, env.AutoParryLabStats, env.AutoParryLabDiagnostics = nil, nil, nil
    end
  end
  function Game.record(b, now, manual)
    if now >= b.last then b.last = now end
  end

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
      Game.parryConfig
      and (not finite(Game.parryConfig.ParryWindow) or not finite(Game.parryConfig.ParryRange) or not finite(Game.parryConfig.ClickDebounce))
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
  function Game.range(who, knownRadius)
    who = who or player
    local a = who == player and Game.blockAbility() or nil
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
    local predictedAttempt = AP.predictionAttempt and AP.attempt
      and AP.attempt.call == AP.predictionAttempt.call and AP.attempt or nil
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
  function Game.acceptMatch(s, source)
    if type(s) ~= "table" then return false end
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
      S.rejectedPackets = S.rejectedPackets + 1
      return false
    end
    local stamp = Game.server()
    local ok, why = accept(match, s, clock(), stamp, Game.ageLimit("match"))
    if not ok then
      S.rejectedPackets = S.rejectedPackets + 1
      D.lastPacketRejection = why
      return false
    end
    D.packetAgeMs, D.matchStateSource = (stamp - s.serverTime) * 1000, source
    D.flightId, D.returning, D.returnTimeMs = s.flightId, s.returning == true, s.returnTime * 1000
    if s.targetId == uid and (not old or old.targetId ~= uid) then D.targetPacketAt = clock() end
    S.packets = S.packets + 1
    local returned = returnFlight(match, old, match.sample, uid)
    if returned or (old and match.sample.teleported) then
      Game.restartFlight(match.sample, match.sample.teleported and "teleport" or "trajectory")
      Runtime.log("match-return", "snapshot flight reset")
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
    if not targeted then AP.targetLatched = false end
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
  function Game.readMatch()
    local b = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
    b = b and b:IsA("BasePart") and b or nil
    if b ~= ball then
      if ball and not finite(workspace:GetAttribute("GameBallTarget")) then match = feed() end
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
      if mode == "match" and self == Game.observedAbility and self:IsAvailable(true) then Runtime.queue() end
    end
    if type(a.OnCooldownStopped) == "function" then Runtime.hook(a, "OnCooldownStopped", nil, ready) end
    if type(a.SetCooldown) == "function" then Runtime.hook(a, "SetCooldown", nil, ready) end
    local original, own = a.SendPress, rawget(a, "SendPress")
    local function finish(self, value, ...)
      if running then
        if value == 1 then AP:observePress(self, clock()) end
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

  -- input
  local UIS = game:GetService("UserInputService")
  local virtualInput
  do
    local ok, service = pcall(game.GetService, game, "VirtualInputManager")
    if ok then virtualInput = service end
  end
  function Game.desktopInput()
    if Game.input and Game.input.InputMethod == 1 then return true end
    if Game.input and (Game.input.InputMethod == 2 or Game.input.InputMethod == 3) then return false end
    return UIS.KeyboardEnabled and (not UIS.TouchEnabled or UIS:GetLastInputType() == Enum.UserInputType.Keyboard)
  end
  local virtualKeys = {
    Zero = 0x30,
    One = 0x31,
    Two = 0x32,
    Three = 0x33,
    Four = 0x34,
    Five = 0x35,
    Six = 0x36,
    Seven = 0x37,
    Eight = 0x38,
    Nine = 0x39,
    Space = 0x20,
    Tab = 0x09,
    Return = 0x0D,
    Backspace = 0x08,
    LeftShift = 0xA0,
    RightShift = 0xA1,
    LeftControl = 0xA2,
    RightControl = 0xA3,
    LeftAlt = 0xA4,
    RightAlt = 0xA5,
    Insert = 0x2D,
    Delete = 0x2E,
    Home = 0x24,
    End = 0x23,
    PageUp = 0x21,
    PageDown = 0x22,
    Left = 0x25,
    Up = 0x26,
    Right = 0x27,
    Down = 0x28,
    Semicolon = 0xBA,
    Equals = 0xBB,
    Comma = 0xBC,
    Minus = 0xBD,
    Period = 0xBE,
    Slash = 0xBF,
    Backquote = 0xC0,
    LeftBracket = 0xDB,
    BackSlash = 0xDC,
    RightBracket = 0xDD,
    Quote = 0xDE,
  }
  local function virtualKey(key)
    local name = key.Name
    if name:match("^[A-Z]$") then return string.byte(name) end
    local f = tonumber(name:match("^F(%d+)$"))
    if f and f >= 1 and f <= 24 then return 0x6F + f end
    local n = tonumber(name:match("^Keypad(%d)$"))
    if n then return 0x60 + n end
    return virtualKeys[name]
  end
  function Game.desktopKey(a)
    local function valid(key)
      return typeof(key) == "EnumItem"
        and key.EnumType == Enum.KeyCode
        and key ~= Enum.KeyCode.Unknown
        and not key.Name:match("^Button")
        and not key.Name:match("^DPad")
    end
    local function choose(bind)
      if type(bind) ~= "table" then return nil end
      if valid(bind.Key) then return bind.Key end
      if valid(bind.AlternateKey) then return bind.AlternateKey end
    end
    if type(a.GetKeybindBySlotID) == "function" then
      local ok, value = pcall(a.GetKeybindBySlotID, a)
      if ok and choose(value) then return choose(value) end
    end
    if Game.keybinds then
      local ok, value = pcall(Game.keybinds.Get, Game.keybinds, "Blocking")
      if ok then return choose(value) end
    end
  end
  function Game.keyboardPress(a, previous)
    if UIS:GetFocusedTextBox() then return false, "keyboard-text-focused" end
    local key = Game.desktopKey(a)
    D.desktopKey = key and key.Name or nil
    if not key then return false, "keyboard-unbound" end
    if UIS:IsKeyDown(key) then return false, "keyboard-already-held" end
    local sent, failure
    if virtualInput then
      sent, failure = pcall(function() virtualInput:SendKeyEvent(true, key, false, game) end)
      if sent then
        D.keyboardBackend = "VirtualInputManager"
        task.wait()
        pcall(function() virtualInput:SendKeyEvent(false, key, false, game) end)
      end
    end
    if not sent then
      local press, release = env.keypress or keypress, env.keyrelease or keyrelease
      local vk = virtualKey(key)
      if type(press) == "function" and type(release) == "function" and vk then
        sent, failure = pcall(press, vk)
        if sent then
          D.keyboardBackend = "keypress/keyrelease"
          task.wait()
          pcall(release, vk)
        end
      end
    end
    if not sent then
      D.keyboardError = tostring(failure or "keyboard API unavailable")
      return false, "keyboard-api-unavailable"
    end
    local deadline = clock() + 0.07
    while running and Game.lastClientClick(a) == previous and clock() < deadline do
      task.wait()
    end
    D.keyboardError = nil
    return true
  end
  function Game.matchTouchTap(a, previous)
    local event = child(RS, "TouchTap")
    if not event or not event:IsA("BindableEvent") then return false, "touch-tap-unavailable" end
    if UIS:GetFocusedTextBox() then return false, "keyboard-text-focused" end
    local before = a.LastDeflectCallAt
    event:Fire()
    D.keyboardBackend = "native TouchTap"
    local deadline = clock() + 0.07
    while running and Game.lastClientClick(a) == previous and a.LastDeflectCallAt == before and clock() < deadline do
      task.wait()
    end
    if Game.lastClientClick(a) ~= previous then return true end
    if a.LastDeflectCallAt ~= before then return false, "native-input-declined" end
    return false, "native-input-unobserved"
  end
  function Game.rp7FireConnections(instance, signalName)
    if not instance or type(getconnections) ~= "function" then return false end
    local fired = false
    local ok = pcall(function()
      local signal = instance[signalName]
      if not signal then return end
      for _, connection in pairs(getconnections(signal)) do
        if type(connection.Fire) == "function" then
          if pcall(function() connection:Fire() end) then fired = true end
        end
      end
    end)
    return ok and fired
  end
  function Game.rp7BlockButtons()
    local pg = child(player, "PlayerGui")
    return path(pg, "HUD/MobileSmall/Block/Detection"), path(pg, "Interface/MobileUI/Buttons/Jump/BLOCK/Button")
  end
  function Game.rp7RemoteClick()
    local event = path(RS, "Remotes/RemoteEvent")
    if not event or not event:IsA("RemoteEvent") then return false end
    return pcall(function() event:FireServer(buffer.fromstring("\001")) end)
  end
  function Game.rp7Click(observed, allowRemote)
    local anime, phantom = Game.rp7BlockButtons()
    if anime then
      local down = Game.rp7FireConnections(anime, "MouseButton1Down")
      if down then
        task.wait(0.01)
        Game.rp7FireConnections(anime, "MouseButton1Up")
        return true
      end
    end
    if phantom then
      local fired = false
      for _, signal in ipairs({ "MouseButton1Down", "Activated", "MouseButton1Click" }) do
        if Game.rp7FireConnections(phantom, signal) then fired = true end
        if observed and observed() then return true end
      end
      if fired then return true end
    end
    if allowRemote then return Game.rp7RemoteClick() end
    return false
  end
  function Game.inputAttempt(name, callback, ...)
    D.inputRoute = name
    local ok, result, reason = pcall(callback, ...)
    if not ok then
      D.inputRouteError = name .. ": " .. tostring(result)
    elseif result == false then
      D.inputRouteError = name .. ": " .. tostring(reason)
    else
      D.inputRouteError = nil
    end
    return ok, result, reason
  end
  function Game.inputFallbacks(a, previous, origin)
    local chat = Game.chatInput
    if not chat or not chat.Parent then
      chat = game:GetService("TextChatService"):FindFirstChild("ChatInputBarConfiguration")
      Game.chatInput = chat
    end
    if UIS:GetFocusedTextBox() or (chat and chat.IsFocused) then return false, "keyboard-text-focused" end
    local flight = match.sample and match.sample.flightId
    local before, serial = a.LastDeflectCallAt, Game.pressSerial[a] or 0
    local ready = a:IsAvailable(true)
    local function changed() return (Game.pressSerial[a] or 0) ~= serial or a.LastDeflectCallAt ~= before or Game.lastClientClick(a) ~= previous end
    local function safe()
      return running
        and mode == "match"
        and Game.blockAbility() == a
        and a:IsOwnerAlive()
        and (origin == "spam" or a:IsAvailable(true))
        and not Game.frozenUntil()
        and not AP:missed(a)
        and not UIS:GetFocusedTextBox()
        and not (chat and chat.IsFocused)
        and match.sample
        and match.sample.flightId == flight
        and AP:inputTargetReady(origin)
        and not Game.nativePressGate(a, clock())
    end
    if type(a.Deflect) == "function" then
      local ok = Game.inputAttempt("Deflect", a.Deflect, a)
      if changed() then
        if
          not ok
          and ready
          and Game.pressObservers[a] == "hooked"
          and (Game.pressSerial[a] or 0) == serial
          and Game.lastClientClick(a) ~= previous
          and a.LastDeflectCallAt ~= before
          and type(a.SendPress) == "function"
          and running
          and mode == "match"
          and not Game.frozenUntil()
          and a:IsOwnerAlive()
          and match.sample
          and match.sample.flightId == flight
          and AP:inputTargetReady(origin)
          and not UIS:GetFocusedTextBox()
          and not (chat and chat.IsFocused)
        then
          local recovered = Game.inputAttempt("SendPress (native admitted-click recovery)", a.SendPress, a, 1)
          return recovered, recovered and nil or "native-send-error"
        end
        return ok, ok and nil or "native-call-error"
      end
      if not safe() then return false, "native-input-declined" end
    end
    if safe() then
      local ok, result = Game.inputAttempt("RP7 GUI", Game.rp7Click, changed, false)
      if changed() then return ok and result == true, ok and nil or "rp7-input-error" end
      if not safe() then return false, "native-input-declined" end
    end
    if Game.desktopInput() and type(a.OnKeyDown) == "function" and safe() then
      local key = Game.desktopKey(a)
      if key then
        local ok = Game.inputAttempt("OnKeyDown", a.OnKeyDown, a, { KeyCode = key, UserInputType = Enum.UserInputType.Keyboard }, false)
        if changed() then return ok, ok and nil or "native-call-error" end
      end
    end
    if safe() then
      local ok, result, reason = Game.inputAttempt("TouchTap", Game.matchTouchTap, a, previous)
      if changed() then return ok and result == true, reason end
      if ok and reason ~= "touch-tap-unavailable" then return false, reason or "native-input-unobserved" end
      if not ok then return false, "native-input-uncertain" end
    end
    if Game.desktopInput() and safe() then
      local ok, result, reason = Game.inputAttempt("configured keyboard", Game.keyboardPress, a, previous)
      return ok and result == true, reason or (not ok and "keyboard-api-error" or nil)
    end
    return false, "input-unavailable"
  end
  function Game.resolveTransport()
    local a = Game.blockAbility()
    D.transportReady = a ~= nil and type(a.Deflect) == "function" and type(a.SendPress) == "function" and Game.clickQueue(a) ~= nil
    if D.transportReady then Game.bindPressObserver(a) end
    D.matchTransport, D.requestedCps = "native input fallbacks", CONFIG.spamCps
    return D.transportReady
  end
  function Game.clickQueue(a)
    if not a then return nil end
    if type(a.ClickInstances) == "table" then return a.ClickInstances end
    if type(a.ClickTimestamps) == "table" then return a.ClickTimestamps end
    return nil
  end
  function Game.lastClientClick(a)
    local q = Game.clickQueue(a)
    return type(q) == "table" and q[#q] or nil
  end
  function Game.nativePressGate(a, now)
    local last = a.LastDeflectCallAt
    if finite(last) and now - last < CONFIG.serverClickGap then return "native-spacing" end
    local clicks = Game.clickQueue(a)
    if type(clicks) ~= "table" then return "native-queue-unavailable" end
    if #clicks >= Game.clickLimit() then return "native-capacity" end
  end
  function AP:clickReadyAt(a)
    if not a then return (self.lastClickAt or -INF) + CONFIG.trainGap end
    return finite(a.LastDeflectCallAt) and a.LastDeflectCallAt + CONFIG.serverClickGap or -INF
  end
  function Game.deflect(a, origin, fierce)
    if mode == "training" then
      if not tap or not tap.Parent or not tap:IsA("BindableEvent") then return false end
      local now = clock()
      if now < AP:clickReadyAt(nil) then return false, "ap-click-gap" end
      AP.lastClickAt = now
      tap:Fire()
      return true
    end
    if not running or not a or Game.blockAbility() ~= a then return false end
    if Game.frozenUntil() then return false, "illusion-frozen" end
    if origin == "fierce" then
      if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match) or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
      return AP:useFierce(match, a, fierce, "miss")
    end
    if AP:missed(a) then return false end
    if origin == "illusion" then
      if not a:IsOwnerAlive() or not a:IsAvailable(true) then return false end
    elseif origin ~= "spam" and not AP:pressReady(a, origin == "prediction") then
      return false
    end
    if Game.inputBusy then return false, "input-busy" end
    local gate = Game.nativePressGate(a, clock())
    if gate then
      D.lastPressGateReason = gate
      return false, gate
    end
    local previous = Game.lastClientClick(a)
    if origin == "spam" then
      S.spamAttempts = S.spamAttempts + 1
    else
      local now = clock()
      if now < AP:clickReadyAt(a) then
        D.lastPressGateReason = "ap-click-gap"
        return false, "ap-click-gap"
      end
    end
    local wasReady = a:IsAvailable(true)
    local beforeCalls = S.spamCalls
    Game.inputBusy = true
    local ok, result, failure = pcall(Game.inputFallbacks, a, previous, origin)
    Game.inputBusy = false
    if not ok or not result then
      AP.nativePress = nil
      local reason = ok and failure or "native-call-error"
      D.lastPressGateReason = reason
      if not ok then Runtime.report(result) end
      return false, reason
    end
    if origin ~= "spam" and D.decisionReadyAt then D.inputDelayMs = (clock() - D.decisionReadyAt) * 1000 end
    local current = Game.lastClientClick(a)
    local admitted = current ~= nil and current ~= previous
    if admitted and wasReady and (not AP.attempt or AP.attempt.call ~= a.LastDeflectCallAt) then
      AP.nativePress = { ability = a, ready = true, click = previous }
      AP:observePress(a, clock())
      AP.nativePress = nil
    end
    if admitted and origin == "spam" and S.spamCalls == beforeCalls then
      S.spamCalls, S.calls = S.spamCalls + 1, S.calls + 1
    end
    if admitted and origin ~= "spam" then AP.lastClickAt = a.LastDeflectCallAt or clock() end
    if not admitted then return false, "input-declined" end
    return true
  end
  function Game.parryConfirm()
    S.serverParryEvents = S.serverParryEvents + 1
    if Spam.state.ability then S.spamServerParryEvents = S.spamServerParryEvents + 1 end
    local a = Game.blockAbility()
    if a then
      if confirm(match, clock()) then S.confirmations = S.confirmations + 1 end
      AP.attempt, AP.missReceipt = nil, nil
      D.missLockout = false
    end
    Runtime.queue()
  end
  function Game.clashHit(position, by, speed, flightId)
    if not running then return end
    if Game.oldFlight(flightId) then return end
    Runtime.queue()
  end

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

  -- target-prediction-integration: begin
  -- Keep the speculative target separate from replicated game state.  The
  -- source snapshot remains authoritative for every other consumer.
  Game.predictionAnimations = { ids = {}, nextRefresh = 0 }
  function Game.predictionBlock(who, now, window)
    local char = who and who.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local animator = hum and hum:FindFirstChildOfClass("Animator")
    if not animator then return nil end
    local cache = Game.predictionAnimations
    if now >= cache.nextRefresh then
      cache.nextRefresh = now + 2
      table.clear(cache.ids)
      local folder = path(RS, "Animations/Deflect")
      if folder then
        for _, item in ipairs(folder:GetDescendants()) do
          if item:IsA("Animation") and item.AnimationId ~= "" and (item.Name == "BlockStart" or item.Name == "BlockLoop" or item.Name == "Parry") then
            cache.ids[item.AnimationId] = item.Name
          end
        end
      end
    end
    local ok, tracks = pcall(animator.GetPlayingAnimationTracks, animator)
    if not ok or type(tracks) ~= "table" then return nil end
    local result
    for _, track in ipairs(tracks) do
      local animation = track.Animation
      local kind = animation and (cache.ids[animation.AnimationId] or animation.Name)
      local speed, position = abs(track.Speed), track.TimePosition
      if finite(speed) and speed > 0.01 and finite(position) and position >= 0 then
        local age = position / speed
        if kind == "Parry" and age <= 0.15 then return "parry", age end
        if (kind == "BlockStart" or kind == "BlockLoop") and age <= min(window, 0.25) then
          result = { kind, age }
        end
      end
    end
    if result then return result[1], result[2] end
  end

  function AP.predictionRoster(caster, teamGame)
    if not Game.roster or type(Game.roster.CGetAlivePlayers) ~= "function" then return nil, "roster-unavailable" end
    local ok, list = pcall(Game.roster.CGetAlivePlayers, Game.roster)
    if not ok or type(list) ~= "table" then return nil, "roster-unavailable" end
    local entries, seen, objects = {}, {}, {}
    for _, who in ipairs(list) do
      local id, char = who.UserId, who.Character
      local part = char and child(char, "HumanoidRootPart")
      local team = who:GetAttribute("PlayerTeam")
      if not finite(id) or seen[id] or not part or not vector(part.Position) or (teamGame and team == nil) then
        return nil, "roster-incomplete"
      end
      seen[id], objects[id] = true, who
      entries[#entries + 1] = {
        id = id,
        position = part.Position,
        team = team,
        cloaked = who:GetAttribute("IsCloaked") == true,
        sealed = who:GetAttribute("DarkSealed") == true,
      }
    end
    if not caster or not seen[caster.UserId] or not seen[uid] then return nil, "roster-incomplete" end
    return entries, nil, objects
  end

  function AP.predictionBall(s, targetRoot, age)
    if not H or not s.nativeFlight or age < -0.02 or age > CONFIG.targetPredictionMaxAge then return nil end
    local state = { p = s.position, native = table.clone(s.nativeFlight) }
    local velocity = targetRoot.AssemblyLinearVelocity
    if not vector(velocity) then return nil end
    local elapsed = 0
    age = max(age, 0)
    while elapsed < age - 0.000001 do
      local dt = min(CONFIG.step, age - elapsed)
      elapsed = elapsed + dt
      local goal = targetRoot.Position - velocity * max(0, age - elapsed)
      step(state, dt, goal, H)
      if not vector(state.p) then return nil end
    end
    return state.p
  end

  function AP.computePrediction(now)
    local s = match.sample
    local official = workspace:GetAttribute("GameBallTarget")
    local currentFlight = workspace:GetAttribute("GameBallFlight")
    local data = child(workspace, "BallData")
    if mode ~= "match" or not s or not root or not data or data:GetAttribute("Frozen") == true or Game.frozenUntil() then return nil, "frozen-or-unavailable" end
    if workspace:GetAttribute("MatchStatus") ~= (Game.enum and Game.enum.InGame or 6) then return nil, "match-ended" end
    if not finite(official) or official == 0 or s.targetId ~= official or not finite(currentFlight) or s.flightId ~= currentFlight then return nil, "target-or-flight-conflict" end
    if s.locked or s.teleported or s.bounced or s.possessed or (s.bouncesLeft or 0) > 0 or s.speed <= 0 then return nil, "trajectory-invalid" end
    if workspace:GetAttribute("BallBounceMode") == true or AP.pendingPull(now) or next(Game.illusionShots) ~= nil then return nil, "redirect-uncertain" end
    local age = Game.server() - s.serverTime
    if not Game.fresh(s, now, Game.server()) or age < -0.02 or age > CONFIG.targetPredictionMaxAge then return nil, "snapshot-stale" end
    local lastParryAt = workspace:GetAttribute("LastParryAt")
    if finite(lastParryAt) and lastParryAt > s.serverTime then return nil, "snapshot-before-parry" end
    local rep = Game.rep
    local sync = rep and rep.hasState == true and finite(rep.lastSeq) and finite(s.nativeSeq)
      and (rep.lastSeq - s.nativeSeq) % 65536 <= 32768 and rep.syncData
    if sync and (sync.Locked or (finite(sync.TargetPlayerID) and sync.TargetPlayerID ~= official)) then return nil, "native-conflict" end
    local gameMode = workspace:GetAttribute("CurGamemode")
    if gameMode ~= -1 and gameMode ~= 0 and gameMode ~= 1 and gameMode ~= 2 and gameMode ~= 3
      and gameMode ~= 4 and gameMode ~= 6 and gameMode ~= 7 and gameMode ~= 8 then
      return nil, "unsupported-gamemode"
    end
    local teamGame = gameMode == 1 or gameMode == 2
    local incoming = official ~= uid
    local caster = incoming and Game.opponent(official) or player
    local casterRoot = caster and child(caster.Character, "HumanoidRootPart")
    if not casterRoot or not vector(casterRoot.Position) then return nil, "caster-unavailable" end
    if not incoming and (not AP.attempt or now >= AP.attempt.untilAt or AP.attempt.flightId ~= s.flightId) then return nil, "local-block-unavailable" end
    -- Reject distant incoming players before examining every candidate.
    if incoming then
      local localRadius, opponentRadius = Game.range(player), Game.range(caster)
      local localWindow = Game.deflectWindow(s.speed, false, nil, player)
      local opponentWindow = Game.deflectWindow(s.speed, false, nil, caster)
      if not finite(localRadius) or not finite(opponentRadius) or not finite(localWindow) or not finite(opponentWindow)
        or localRadius <= 0 or opponentRadius <= 0 or localWindow <= 0 or opponentWindow <= 0 then return nil, "range-unavailable" end
      local overlap = localRadius + s.speed * (localWindow * 0.4 + max(0, ping)) + opponentRadius + s.speed * opponentWindow
      if (root.Position - casterRoot.Position).Magnitude > overlap then return nil, "radii-separated" end
    end
    local entries, rosterError, objects = AP.predictionRoster(caster, teamGame)
    if not entries then return nil, rosterError end
    local camera
    if incoming then camera = caster:GetAttribute("CamCFrame") else camera = AP.attempt.camera end
    if typeof(camera) ~= "CFrame" or not vector(camera.Position) or not vector(camera.LookVector) then return nil, "camera-unavailable" end
    local cameraPosition = (camera.Position - casterRoot.Position).Magnitude <= 64 and camera.Position or casterRoot.Position
    local target, selection = selectPredictedTarget(caster.UserId, entries, teamGame, cameraPosition, camera.LookVector)
    if not target then return nil, selection end
    if (incoming and target ~= uid) or (not incoming and target == uid) then return nil, "other-target" end
    if not incoming then
      local liveCamera = workspace.CurrentCamera and workspace.CurrentCamera.CFrame
      if typeof(liveCamera) ~= "CFrame" or not vector(liveCamera.Position) or not vector(liveCamera.LookVector) then return nil, "camera-unavailable" end
      local livePosition = (liveCamera.Position - casterRoot.Position).Magnitude <= 64 and liveCamera.Position or casterRoot.Position
      local liveTarget = selectPredictedTarget(caster.UserId, entries, teamGame, livePosition, liveCamera.LookVector)
      if liveTarget ~= target then return nil, "camera-changed" end
    end
    local other = incoming and caster or objects[target]
    local otherRoot = other and child(other.Character, "HumanoidRootPart")
    if not otherRoot or not vector(otherRoot.Position) then return nil, "other-unavailable" end
    local ownRadius, otherRadius = Game.range(player), Game.range(other)
    local ownWindow = Game.deflectWindow(s.speed, false, nil, player)
    local otherWindow = Game.deflectWindow(s.speed, false, nil, other)
    if not finite(ownRadius) or not finite(otherRadius) or not finite(ownWindow) or not finite(otherWindow)
      or ownRadius <= 0 or otherRadius <= 0 or ownWindow <= 0 or otherWindow <= 0 then return nil, "range-unavailable" end
    local ownFull = ownRadius + s.speed * (ownWindow * 0.4 + max(0, ping))
    local otherFull = otherRadius + s.speed * otherWindow
    if (root.Position - otherRoot.Position).Magnitude > ownFull + otherFull then return nil, "radii-separated" end
    local ballPosition = AP.predictionBall(s, casterRoot, age)
    if not ballPosition then return nil, "ball-estimate-unavailable" end
    local casterRadius = incoming and otherRadius or ownRadius
    local casterDistance = (ballPosition - casterRoot.Position).Magnitude
    local ownDistance = (ballPosition - root.Position).Magnitude
    if casterDistance > casterRadius or (incoming and ownDistance > ownFull) then return nil, "ball-out-of-range" end
    local toward = casterRoot.Position - s.position
    if toward.Magnitude > 0.001 and (s.direction.Magnitude < 0.001 or s.direction.Unit:Dot(toward.Unit) <= 0.25) then
      return nil, "ball-not-approaching"
    end
    local animation, animationAge
    if incoming then
      animation, animationAge = Game.predictionBlock(caster, now, otherWindow)
      if not animation then return nil, "block-not-observed" end
    else
      local localAnimation, localAge = Game.predictionBlock(caster, now, ownWindow)
      animation, animationAge = localAnimation or "local-press", localAnimation and localAge or now - AP.attempt.call
    end
    return {
      direction = incoming and "incoming" or "outgoing",
      target = target,
      sourceTarget = official,
      sourceFlight = s.flightId,
      sourceStamp = s.serverTime,
      observedAt = now,
      animation = animation,
      animationAge = animationAge,
      selection = selection,
      ownDistance = ownDistance,
      casterDistance = casterDistance,
      ownFullRadius = ownFull,
      otherFullRadius = otherFull,
    }
  end

  function AP.refreshPrediction(now)
    local ok, candidate, reason = pcall(AP.computePrediction, now)
    if not ok then
      D.predictionError = tostring(candidate)
      candidate, reason = nil, "prediction-error"
    else
      D.predictionError = nil
    end
    AP.prediction = candidate
    D.predictionStatus = candidate and candidate.direction or reason
    D.predictedTarget = candidate and candidate.target or nil
    D.effectiveTarget = candidate and candidate.target or workspace:GetAttribute("GameBallTarget")
    D.predictionEvidence = candidate and candidate.animation or nil
    D.predictionSelection = candidate and candidate.selection or nil
    return candidate
  end
  function AP:predictionValid()
    local prior = self.prediction
    if not prior or prior.direction ~= "incoming" then return false end
    local current = AP.refreshPrediction(clock())
    return current ~= nil and current.direction == "incoming" and current.target == uid
      and current.sourceTarget == prior.sourceTarget and current.sourceFlight == prior.sourceFlight
  end
  function AP:inputTargetReady(origin)
    return origin == "illusion" or Game.targetConfirmed(match, uid) or (origin == "prediction" and self:predictionValid())
  end

  function AP.reconcilePrediction(now)
    local attempt = AP.predictionAttempt
    if not attempt or not attempt.sent then return end
    local transition = predictionTransition(attempt, now, workspace:GetAttribute("GameBallTarget"), match.sample)
    D.predictionResolution = transition
    if transition == "confirmed" then
      local s = match.sample
      local shot = reserve(match, attempt.at, attempt.serverAt)
      shot.flightId, shot.predicted = s.flightId, true
      match.blockedFlight, AP.targetLatched = s.flightId, true
      if AP.attempt and AP.attempt.call == attempt.call then AP.attempt.flightId = s.flightId end
      S.predictionConfirmations = (S.predictionConfirmations or 0) + 1
      AP.predictionAttempt = nil
    elseif transition ~= "pending" then
      S.predictionRejections = (S.predictionRejections or 0) + 1
      AP.predictionAttempt = nil
    end
  end
  -- target-prediction-integration: end
  function AP.manifest(caster)
    if not running or mode ~= "match" then return end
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
    if typeof(seq) == "buffer" then
      if not running or not Game.rep or not Game.sim then return end
      if buffer.len(seq) < 96 then return end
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
      if not ok or type(decoded) ~= "table" then return end
      local flightId = workspace:GetAttribute("GameBallFlight")
      if not finite(flightId) then return end
      local native = table.clone(decoded)
      native.bufferSnapshot = true
      decoded.flightId, decoded.nativeSeq, decoded.returnTime, decoded.returning = flightId, decoded.seq, 0, false
      decoded.nativeFlight = native
      if Game.acceptMatch(decoded, "decoded-buffer") then Runtime.queue() end
      return
    end
    if
      not running
      or not finite(seq)
      or not finite(stamp)
      or not vector(position)
      or not finite(target)
      or type(flight) ~= "table"
      or not finite(flight.id)
      or not finite(flight.speed)
    then
      return
    end
    if flight.speed < 0 or (flight.speedRate ~= nil and not finite(flight.speedRate)) or (flight.speedLimit ~= nil and not finite(flight.speedLimit)) then
      return
    end
    if
      not flight.homing
      and (
        not vector(flight.p0)
        or not vector(flight.p1)
        or not vector(flight.p2)
        or (not flight.dribble and not vector(flight.p3))
        or not finite(flight.timer)
      )
    then
      return
    end
    local native = table.clone(flight)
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
      nativeFlight = native,
    }
    if Game.acceptMatch(s, "BallSyncData") then Runtime.queue() end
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
  function Game.maintenance()
    local now = clock()
    if now - lastPing >= 0.1 then
      lastPing = now
      local ok, value = pcall(player.GetNetworkPing, player)
      if ok and finite(value) and value >= 0 then
        if Game.pingReady then jitter = jitter * 0.8 + abs(value - ping) * 0.2 end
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
    AP.pull = nil
    AP.prediction, AP.predictionAttempt = nil, nil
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
    local function watchCharacter(char) Game.watchCosmeticVFX(char, prefix) end
    Runtime.bind(prefix .. "character", who, who.CharacterAdded, watchCharacter)
    watchCharacter(who.Character)
  end

  -- auto parry
  function AP:observePress(a, now)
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
    if receipt then self:rearm(receipt.flightId, receipt.at) end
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
      if now >= window.untilAt then
        self.attempt = nil
        if window.flightId and match.sample and self:targetConfirmed(match) then self:rearm(window.flightId, now) end
      end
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
    local s, rep = f and f.sample, Game.rep
    if
      workspace:GetAttribute("MatchStatus") ~= (Game.enum and Game.enum.InGame or 6)
      or workspace:GetAttribute("GameBallTarget") ~= id
      or not s
      or s.targetId ~= id
      or s.locked
      or not Game.fresh(s, clock(), Game.server())
    then
      return false
    end
    local flightId = workspace:GetAttribute("GameBallFlight")
    if finite(flightId) and s.flightId ~= flightId then return false end
    if Game.frozenUntil() then return false end
    local lastParryAt = workspace:GetAttribute("LastParryAt")
    if (finite(lastParryAt) and s.serverTime < lastParryAt) or (id == uid and s.serverTime <= (f.departureFloor or -INF)) then return false end
    local sync = rep and rep.hasState == true and finite(rep.lastSeq) and finite(s.nativeSeq) and (rep.lastSeq - s.nativeSeq) % 65536 <= 32768 and rep.syncData
    if sync and (sync.Locked or (finite(sync.TargetPlayerID) and sync.TargetPlayerID ~= id)) then
      D.targetGate = "native-state-conflict"
      return false
    end
    D.targetGate = sync and "native-and-packet" or "packet-and-workspace"
    local ballData = child(workspace, "BallData")
    return not (ballData and ballData:GetAttribute("Frozen") == true)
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
    elseif self:missed(a) then
      reason = "miss"
    elseif not a:IsAvailable(true) then
      reason = "block-active-or-unavailable"
    elseif Game.frozenUntil() then
      reason = "illusion-frozen"
    elseif AP.pendingPull(clock()) and AP.pull.id ~= uid then
      reason = "manifest-redirect"
    elseif not self:targetConfirmed(match) and not (predicted and self:predictionValid()) then
      reason = "target-unconfirmed"
    end
    D.lastPressGateReason = reason
    return reason == nil
  end
  function AP.dispatchPredicted(candidate, a)
    if not candidate or candidate.direction ~= "incoming" or AP.predictionAttempt or not AP:pressReady(a, true) then return false end
    local now = clock()
    local readyAt = AP:clickReadyAt(a)
    if now < readyAt then
      Runtime.schedule(readyAt)
      return false
    end
    local attempt = {
      at = now,
      serverAt = Game.server(),
      expires = now + clamp(ping * 3 + jitter * 4 + Game.frameBudget() * 3, 0.25, 1),
      sourceTarget = candidate.sourceTarget,
      sourceFlight = candidate.sourceFlight,
      sourceStamp = candidate.sourceStamp,
      target = candidate.target,
      sent = false,
    }
    AP.predictionAttempt = attempt
    D.decisionReadyAt = now
    local ok, result, reason = pcall(Game.deflect, a, "prediction")
    if not ok or result ~= true then
      if AP.predictionAttempt == attempt then AP.predictionAttempt = nil end
      if not ok then Runtime.report(result) end
      D.predictionResolution = reason or "input-declined"
      return false
    end
    attempt.sent, attempt.call = true, a.LastDeflectCallAt
    lastManual, lastAbility, lastManualClick = a.LastDeflectCallAt, a, Game.lastClientClick(a)
    S.calls, S.predictionCalls = S.calls + 1, (S.predictionCalls or 0) + 1
    D.predictionResolution, D.status = "pending", "defesa antecipada solicitada"
    return true
  end
  function AP.dispatch(f, a, impactAt)
    if f.red ~= true or not running then return end
    local now, training = clock(), mode == "training"
    if f.spent or (not training and f.sample and f.blockedFlight == f.sample.flightId) then return end
    local b = budgets[mode]
    local at
    if training then
      if not tap or not tap.Parent or not tap:IsA("BindableEvent") then return end
      at = max(now, b.last + CONFIG.trainGap, lockout, trainPending, AP:clickReadyAt(nil))
    else
      if f ~= match or Game.observeMatch() ~= true or not a or (type(a.IsOwnerAlive) == "function" and not a:IsOwnerAlive()) then return end
      if AP.targetLatched or not AP:targetConfirmed(f) then
        D.status = "aguardando novo alvo confirmado"
        return
      end
      if not AP:pressReady(a) then
        D.status = "aguardando entrada nativa: " .. tostring(D.lastPressGateReason)
        return
      end
      at = max(now, AP:clickReadyAt(a))
    end
    D.apClickGapMs, D.apClickWaitMs = (training and CONFIG.trainGap or CONFIG.nativeClickGap) * 1000, max(0, at - now) * 1000
    if at > now then
      D.status = "aguardando intervalo do AP"
      Runtime.schedule(at)
      return
    end
    local shot = training and reserve(f, now, Game.server()) or AP:reserve(now, Game.server())
    local ok, result, reason
    if training then
      ok, result, reason = pcall(Game.deflect, a)
      D.trainingTransport = "TouchTap"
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
      f.blockedFlight, AP.targetLatched = shot.flightId, true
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
  function AP.evaluate()
    local now = clock()
    AP.prediction = nil
    D.predictedTarget, D.effectiveTarget = nil, workspace:GetAttribute("GameBallTarget")
    D.predictionEvidence, D.predictionSelection, D.predictionStatus = nil, nil, "not-evaluated"
    local chosen, zone = Game.choose()
    D.mode = chosen or "idle"
    if chosen ~= mode or zone ~= area then
      mode, area, active = chosen, zone, nil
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
      Game.observeParry()
      AP.reconcilePrediction(now)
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
      if a then
        AP:observeWindow(a, now)
        if AP:missed(a) then
          active, D.spamming = f, false
          AP.pause("aguardando recuperacao da defesa")
          return
        end
      end
      active = f
      local candidate = AP.refreshPrediction(now)
      if f.spent or (f.sample and f.blockedFlight == f.sample.flightId) then
        AP.pause("aguardando nova trajetoria")
        return
      end
      if AP.predictionAttempt then
        AP.pause("aguardando confirmacao do alvo previsto")
        return
      end
      if red ~= true then
        if candidate and candidate.direction == "incoming" and AP.dispatchPredicted(candidate, a) then return end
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
    if f.red ~= true or f.spent or not s or s.locked then
      AP.pause("aguardando passagem")
      return
    end
    if not s.training and ((s.speed <= 0 and not s.grace) or s.targetId ~= uid or s.serverTime <= (f.departureFloor or -INF)) then
      AP.pause("aguardando snapshot")
      return
    end
    local age, limit = Game.server() - s.serverTime, Game.ageLimit(mode)
    if age < -0.02 or age > limit or now - s.receivedAt > limit then
      AP.pause("estado antigo")
      return
    end
    if not s.training and (AP.targetLatched or not AP:targetConfirmed(f)) then
      AP.pause("aguardando novo alvo confirmado")
      return
    end
    local radius = s.training and T.DeflectDistance or Game.range()
    local window = Game.deflectWindow(s.speed, s.training)
    if not finite(radius) or not finite(window) or radius <= 0 or window <= 0 or not finite(s.speed) then
      AP.pause("raio ou janela indisponivel")
      return
    end
    local marginTime = window * 0.4 + max(0, ping)
    local fullRadius = radius + max(0, s.speed) * marginTime
    local distance = (s.position - root.Position).Magnitude
    D.apWindowFactor, D.windowMs, D.leadMs = 0.4, window * 1000, marginTime * 1000
    D.apBaseRadius, D.apFullRadius, D.apDistance = radius, fullRadius, distance
    D.snapshotDistance, D.timeToImpactMs, D.predictionMs = distance, nil, nil
    S.evaluations = S.evaluations + 1
    if distance > fullRadius then
      AP.pause("aguardando bola no raio")
      return
    end
    D.decisionReadyAt = clock()
    AP.dispatch(f, a)
  end
  function Spam.click(a) return Game.deflect(a, "spam") end
  function Spam.tick()
    local state, now = Spam.state, clock()
    local a, epoch = state.ability, spamEpoch
    if not running or not a or state.busy then return end
    local flight = match.sample and match.sample.flightId
    local opening = a:IsAvailable(true)
    if not opening and state.lastRequestFlight == flight and now + 1e-6 < state.clickAt then return end
    local interval = max(CONFIG.nativeClickGap, 1 / CONFIG.spamCps)
    if not opening then
      local limit = Game.clickLimit()
      local queue = Game.clickQueue(a)
      if not queue or #queue >= limit - 1 then
        state.lastBlocked = "queue-reserved"
        return
      end
      interval = max(interval, 1 / max(1, limit))
    end
    if
      epoch ~= spamEpoch
      or match.sample == nil
      or match.sample.flightId ~= flight
      or match.sample.targetId ~= uid
      or workspace:GetAttribute("GameBallTarget") ~= uid
    then
      return
    end
    if not Game.targetConfirmed(match, uid) or a:IsAvailable(true) ~= opening then return end
    state.busy = true
    local admitted, blocked = Spam.click(a)
    if spamEpoch ~= epoch then return end
    state.busy = false
    if admitted then
      state.clickAt = now + interval
      state.lastSpamCall, state.lastRequestFlight = a.LastDeflectCallAt, flight
      state.lastRequestKind = opening and "open" or "queue"
      state.lastBlocked = nil
      if opening then match.blockedFlight = flight end
    else
      state.lastBlocked = blocked or "input-declined"
      if blocked == "native-spacing" and finite(a.LastDeflectCallAt) then Runtime.schedule(a.LastDeflectCallAt + CONFIG.serverClickGap) end
    end
  end
  function Runtime.updateError(detail)
    detail = tostring(detail)
    if detail ~= D.lastUpdateError then warn("[Auto Parry] Atualizacao: " .. detail) end
    D.lastUpdateError, D.updateStatus = detail, "retry"
  end
  function Runtime.applyUpdate()
    local update = Runtime.pendingUpdate
    if not running or not update or Runtime.applying then return end
    Runtime.applying, Runtime.pendingUpdate, D.updateStatus = true, nil, "applying"
    local ok, result = pcall(update.chunk, LOADER_MARKER, update.date, update.revision, update.source)
    if ok and env.AutoParryLabStop ~= Runtime.stop and type(env.AutoParryLabStop) == "function" then
      env.AutoParryLabBlockFailedUpdate = nil
      return
    end
    Runtime.applying = false
    local detail = ok and "A nova versao nao iniciou" or tostring(result)
    env.AutoParryLabBlockFailedUpdate = { revision = update.revision, error = detail }
    Runtime.updateError(detail)
    if not running and type(loadedSource) == "string" then
      if type(env.AutoParryLabStop) == "function" then pcall(env.AutoParryLabStop) end
      local previous, compileError = loadstring(loadedSource)
      if not previous then
        Runtime.updateError(compileError)
        return
      end
      local restored, err = pcall(previous, LOADER_MARKER, loadedCommitDate, loadedRevision, loadedSource)
      if not restored then Runtime.updateError(err) end
    end
  end

  -- lifecycle / diagnostics
  Runtime.wake = function()
    queued = false
    if not running then return end
    if busy then
      pending = true
      return
    end
    busy = true
    S.runtimePasses = (S.runtimePasses or 0) + 1
    local started = clock()
    local ok, e = xpcall(AP.evaluate, debug.traceback)
    busy = false
    local elapsed = (clock() - started) * 1000
    D.lastEvaluationMs = elapsed
    D.maxEvaluationMs = max(D.maxEvaluationMs or 0, elapsed)
    if not ok then
      Runtime.cancel()
      Runtime.report(e)
    end
    if pending then
      pending = false
      Runtime.queue()
    end
  end
  if type(env.AutoParryLabBlockStop) == "function" then pcall(env.AutoParryLabBlockStop) end
  if type(env.AutoParryLabStop) == "function" then pcall(env.AutoParryLabStop) end
  savedSwordSounds = player:GetAttribute("Setting_SwordSounds")
  if not CONFIG.muteSwordSounds then player:SetAttribute("Setting_SwordSounds", true) end
  if CONFIG.reduceCosmeticVFX then
    savedWeaponVFX = player:GetAttribute("Setting_WeaponVFX")
    Runtime.track(player:GetAttributeChangedSignal("Setting_WeaponVFX"):Connect(Game.muteWeaponVFX))
    Game.muteWeaponVFX()
    savedShowAuras = workspace:GetAttribute("ShowAuras")
    Runtime.track(workspace:GetAttributeChangedSignal("ShowAuras"):Connect(Game.hideAuras))
    Game.hideAuras()
    task.defer(Game.muteResilienceVFX)
  end
  if CONFIG.muteSwordSounds then
    Runtime.track(player:GetAttributeChangedSignal("Setting_SwordSounds"):Connect(Game.muteSwordAudio))
    Game.muteSwordAudio()
    for _, node in ipairs(workspace:GetChildren()) do
      local sound = node:IsA("BasePart") and node:FindFirstChildOfClass("Sound")
      if sound and sound:GetAttribute("SFXKind") == "SwordSounds" then sound:Stop() end
    end
  end
  for _, a in ipairs(Tags:GetTagged(T.Tag)) do
    areas[a] = {}
  end
  Runtime.track(Tags:GetInstanceAddedSignal(T.Tag):Connect(function(a)
    areas[a] = {}
    Runtime.queue()
  end))
  Runtime.track(Tags:GetInstanceRemovedSignal(T.Tag):Connect(function(a)
    areas[a], feeds[a] = nil, nil
    Runtime.queue()
  end))
  Runtime.track(player.CharacterAdded:Connect(function()
    Game.resetMatch()
    local stamp = Game.server()
    match.floor, lockout, trainPending = stamp, 0, 0
    for a, f in pairs(feeds) do
      Game.trainReset(f, "character", a)
      f.floor = max(f.floor, stamp)
    end
    Runtime.queue()
  end))
  Runtime.track(workspace:GetAttributeChangedSignal("MatchStatus"):Connect(function()
    Game.resetMatch()
    Runtime.queue()
    task.defer(Runtime.applyUpdate)
  end))
  for _, key in ipairs({ "LastParryAt", "LastParryBy", "LastParryTarget", "GameBallFlight", "RankedServer" }) do
    Runtime.track(workspace:GetAttributeChangedSignal(key):Connect(Game.queueEvaluation))
  end
  Runtime.track(workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(function()
    if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then Game.observeMatch() end
    Game.queueEvaluation()
  end))
  Runtime.track(workspace:GetAttributeChangedSignal("ClashHits"):Connect(Game.queueEvaluation))
  Runtime.track(workspace:GetAttributeChangedSignal("ClashStartedAt"):Connect(Game.queueEvaluation))
  function Game.bindSpamExitSignals()
    local data = child(workspace, "BallData")
    Runtime.bind("spam-frozen", data, data and data:GetAttributeChangedSignal("Frozen"), Game.queueEvaluation)
  end
  Game.bindSpamExitSignals()
  Runtime.track(workspace.ChildAdded:Connect(function(object)
    if object.Name == "BallData" then
      Game.bindSpamExitSignals()
      Game.queueEvaluation()
    elseif object.Name == "GameBall" then
      Game.queueEvaluation()
    end
  end))
  Runtime.track(workspace.ChildRemoved:Connect(function(object)
    if object.Name == "BallData" then
      Game.bindSpamExitSignals()
      Game.queueEvaluation()
    elseif object.Name == "GameBall" then
      Game.queueEvaluation()
    end
  end))
  for _, key in ipairs({ "Lives", "DeflectRange", "AutoParry", "IllusionFrozenUntil" }) do
    Runtime.track(player:GetAttributeChangedSignal(key):Connect(Game.queueEvaluation))
  end
  Runtime.track(Run.Heartbeat:Connect(function(dt)
    D.maxFrameMs = max(D.maxFrameMs or 0, dt * 1000)
    if dt >= 0.05 then S.frameStalls = (S.frameStalls or 0) + 1 end
    Game.lastFrame = clamp(dt, 0.001, 0.25)
    frame = frame * 0.8 + Game.lastFrame * 0.2
    if clock() - lastPing >= 0.1 then
      local ok, e = pcall(Game.maintenance)
      if not ok then Runtime.report(e) end
    end
    Runtime.queue()
  end))
  Runtime.track(Players.PlayerAdded:Connect(Game.watchCosmetics))
  Runtime.track(Players.PlayerRemoving:Connect(function(who)
    local state = cosmeticWatches[who]
    if not state then return end
    for _, suffix in ipairs({ "character", "cosmetic-vfx", "sword-vfx" }) do
      Runtime.bind(state.prefix .. suffix, nil)
    end
    cosmeticWatches[who] = nil
  end))
  for _, who in ipairs(Players:GetPlayers()) do
    Game.watchCosmetics(who)
  end

  -- startup
  env.AutoParryLabDiagnostics = function()
    return {
      version = D.version,
      phase = D.phase,
      matchPhase = D.matchPhase,
      matchReady = D.matchReady,
      modules = table.clone(D.modules),
      missing = D.missing and table.clone(D.missing) or {},
      abilityStatus = D.abilityStatus,
      transportReady = D.transportReady,
      transport = D.matchTransport,
      pressObservation = D.pressObservation,
      hookError = D.hookError,
      lastError = D.lastError,
      desktopKey = D.desktopKey,
      keyboardBackend = D.keyboardBackend,
      keyboardError = D.keyboardError,
      inputRoute = D.inputRoute,
      inputRouteError = D.inputRouteError,
      mode = D.mode,
      abilitySource = D.abilitySource,
      abilityQueryStatus = D.abilityQueryStatus,
      targetGate = D.targetGate,
      officialTarget = workspace:GetAttribute("GameBallTarget"),
      effectiveTarget = D.effectiveTarget,
      predictedTarget = D.predictedTarget,
      predictionStatus = D.predictionStatus,
      predictionEvidence = D.predictionEvidence,
      predictionSelection = D.predictionSelection,
      predictionResolution = D.predictionResolution,
      predictionError = D.predictionError,
      predictionCalls = S.predictionCalls or 0,
      predictionConfirmations = S.predictionConfirmations or 0,
      predictionRejections = S.predictionRejections or 0,
      matchStatus = workspace:GetAttribute("MatchStatus"),
      lives = player:GetAttribute("Lives"),
      nativeRepState = Game.rep and Game.rep.hasState,
      status = D.status,
      lastPressGateReason = D.lastPressGateReason,
      packetRejection = D.lastPacketRejection,
      apBaseRadius = D.apBaseRadius,
      apFullRadius = D.apFullRadius,
      apDistance = D.apDistance,
      windowMs = D.windowMs,
      pingMs = ping * 1000,
      targetLatched = AP.targetLatched,
      flightResetReason = D.flightResetReason,
      flightResetAt = D.flightResetAt,
      packets = S.packets,
      calls = S.calls,
      evaluationPasses = S.runtimePasses or 0,
      lastEvaluationMs = D.lastEvaluationMs,
      maxEvaluationMs = D.maxEvaluationMs,
      frameStalls = S.frameStalls or 0,
      updateStatus = D.updateStatus,
    }
  end
  env.AutoParryLabStats = function()
    return {
      active = false,
      spamming = false,
      matchReady = D.matchReady,
      abilityStatus = D.abilityStatus,
      transportReady = D.transportReady,
      hookError = D.hookError,
      nativeCpsLimit = Game.clickLimit(),
      requests = S.spamCalls,
      lastError = D.lastError,
      rearmedFlight = D.rearmedFlight,
      lastFierceReason = D.lastFierceReason,
      lastFierceFlight = D.lastFierceFlight,
      fierceWindowMs = D.fierceWindowMs,
    }
  end
  env.AutoParryLabStop = Runtime.stop
  D.ready, D.phase = true, "running"
  Game.bindTraining()
  Game.resolveTransport()
  Game.requestModules()
  do
    local stamp = "horario indisponivel"
    if loadedMarker == "AutoParryLabBlockLoader:v2" and type(loadedCommitDate) == "string" then
      local ok, formatted = pcall(function()
        local date = DateTime.fromIsoDate(loadedCommitDate)
        return os.date("!%H:%M:%S", date.UnixTimestamp - 3 * 3600) .. " (UTC-3)"
      end)
      if ok then stamp = formatted end
    end
    print("[Auto Parry] " .. D.version .. " iniciado. | " .. stamp)
  end
  pcall(
    function()
      game:GetService("StarterGui"):SetCore("SendNotification", {
        Title = "Auto Parry",
        Text = D.version .. " iniciado",
        Duration = 3,
      })
    end
  )
  D.currentRevision, D.autoUpdateInterval = loadedRevision, CONFIG.autoUpdateInterval
  D.updateStatus = "waiting"
  Runtime.updater = task.spawn(function()
    while running do
      task.wait(CONFIG.autoUpdateInterval)
      if not running or env.AutoParryLabStop ~= Runtime.stop then return end
      D.lastUpdateCheck = clock()
      local staged = Runtime.pendingUpdate
      local knownRevision = staged and staged.revision or D.currentRevision
      local knownSource = staged and staged.source or loadedSource
      local ok, chunk, revision, date, source = pcall(downloadLatest, knownRevision, knownSource, env.AutoParryLabBlockFailedUpdate)
      if not running then return end
      if not ok then
        Runtime.updateError(chunk)
      elseif chunk then
        Runtime.pendingUpdate = { chunk = chunk, revision = revision, date = date, source = source }
        D.updateStatus = "staged"
        Runtime.applyUpdate()
      elseif Runtime.pendingUpdate then
        Runtime.applyUpdate()
      else
        local rejected = env.AutoParryLabBlockFailedUpdate
        D.currentRevision = revision
        D.updateStatus = type(rejected) == "table" and rejected.revision == revision and "rejected" or "current"
        D.lastUpdateError = nil
      end
    end
  end)
  return Runtime.stop
end)()

