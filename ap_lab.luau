-- Auto Parry Lab | readable, centralized runtime; native game behavior preserved.

-- auto loader: resolve main to an immutable commit before running the script
local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
do
  local marker = "AutoParryLabLoader:v2"
  if loadedMarker ~= marker and loadedMarker ~= "__AP_TEST__" then
    local ok, chunk, commitDate, revision, source = pcall(function()
      local http = game:GetService("HttpService")
      local api = "https://api.github.com/repos/Repp35/random-/commits/main"
      local response = game:HttpGet(api .. "?_=" .. http:GenerateGUID(false), true)
      local commit = http:JSONDecode(response)
      local revision = commit.sha
      assert(type(revision) == "string" and #revision == 40 and revision:match("^%x+$"), "SHA invalido")
      local url = "https://raw.githubusercontent.com/Repp35/random-/" .. revision .. "/ap_lab.luau"
      local source = game:HttpGet(url, true)
      assert(type(loadstring) == "function", "loadstring indisponivel neste ambiente")
      local compiled, err = loadstring(source)
      assert(type(compiled) == "function", err or "Falha ao compilar")
      local date = commit.commit and commit.commit.committer and commit.commit.committer.date
      return compiled, type(date) == "string" and date or nil, revision, source
    end)
    if ok then
      return chunk(marker, commitDate, revision, source)
    end
    warn("[Auto Parry] Loader indisponivel; usando versao local: " .. tostring(chunk))
  end
end

-- configuration
local CONFIG = {
  autoUpdateInterval = 15,
  clickCps = 125,
  spamCps = 80,
  closeTargetSpamDistance = 5,
  spamExitGrace = 0.15, -- Initial clash protection; no exit-condition debounce.
  muteSwordSounds = true,
  spamCadenceFactor = 0.8,
  matchGap = 1 / 125,
  trainGap = 0.03,
  trainInstantRedFraction = 0.8, -- 480 at native max speed 600.
  matchAge = 0.5,
  trainAge = 0.6,
  step = 1 / 128,
  radius = 8.5,
  maxRadius = 16,
  rallyAge = 2,
  apWindowFactor = 0.4,
  apWindowFactorMax = 0.85, -- Match AP only; bounded by native window minus uncertainty.
  apWindowVariationMax = 0.1, -- At most 100 ms above the 0.4x window baseline.
  apSpeedDivisor = 9.5,
  clashRecent = 0.7,
  clashTargetAge = 1.75,
  clashActivationMaxDistance = 40,
  clashPlayerDistance = 35,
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
    for name in names:gmatch("[^/]+") do segments[#segments + 1] = name end
    pathSegments[names] = segments
  end
  for i = 1, #segments do
    p = child(p, segments[i])
    if not p then
      return
    end
  end
  return p
end
local function remote(r) return r and r.Parent and (r:IsA("RemoteEvent") or r:IsA("UnreliableRemoteEvent")) end

-- flights
local function feed() return { epoch = 0, floor = -INF, spent = false, shots = {} } end
local function reset(f, reason)
  if f.sample then
    f.floor = max(f.floor, f.sample.serverTime)
  end
  f.sample, f.seq, f.red, f.shot, f.spent, f.departureFloor, f.cache = nil, nil, nil, nil, false, nil, nil
  table.clear(f.shots)
  f.epoch, f.rally, f.rallyAt, f.departed, f.reason = f.epoch + 1, nil, nil, nil, reason
end
local function color(f, red, now)
  if type(red) ~= "boolean" or f.red == red then
    return false
  end
  local old = f.red
  f.red = red
  if not red then
    if old and f.shot then
      f.departed = now
    end
    return false
  end
  local elapsed = f.departed and f.shot and now - f.shot.at
  f.rally = elapsed and elapsed > 0 and elapsed <= CONFIG.rallyAge and elapsed or nil
  f.rallyAt = f.rally and now or nil
  f.epoch, f.spent, f.shot, f.departed = f.epoch + 1, false, nil, nil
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
  if s.training and not vector(s.velocity) then
    return false, "velocity"
  end
  local age, old = serverTime - s.serverTime, f.sample
  if age < -0.02 or age > maxAge or s.serverTime <= f.floor then
    return false, "age"
  end
  if old and s.serverTime < old.serverTime then
    return false, "order"
  end
  if s.seq ~= nil then
    if not finite(s.seq) or s.seq % 1 ~= 0 or s.seq < 0 or s.seq > 65535 then
      return false, "seq"
    end
    if f.seq ~= nil then
      local delta = (s.seq - f.seq) % 65536
      if delta == 0 or delta > 32768 then
        return false, "order"
      end
    end
  elseif old and s.serverTime == old.serverTime then
    return false, "order"
  end
  s = table.clone(s)
  if not s.training then
    s.predictDirection = s.direction.Magnitude > 0.01 and s.direction.Unit or FORWARD
  end
  s.receivedAt, f.seq, f.sample = now, s.seq or f.seq, s
  -- O cache e reutilizado; a identidade da amostra invalida seu conteudo.
  return true
end
local function reserve(f, now, stamp)
  local shot, q = { at = now, stamp = stamp, epoch = f.epoch }, f.shots
  local expired = 0
  while q[expired + 1] and now - q[expired + 1].at > 2 do expired = expired + 1 end
  if expired > 0 then
    local count = #q
    if expired == count then
      table.clear(q)
    else
      table.move(q, expired + 1, count, 1, q)
      for i = count - expired + 1, count do q[i] = nil end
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
    if now - shot.at <= 2 and (stamp and shot.stamp <= stamp + 0.02 or not stamp and not shot.confirmed) then
      selected = shot
      if stamp then
        break
      end
    end
  end
  if not selected or selected.confirmed then
    return false
  end
  selected.confirmed = true
  return true
end

-- cooldown
local function localCooldown(a, now)
  local remaining = finite(a.Cooldown) and max(0, a.Cooldown) or 0
  if finite(a.HeldServerCooldown) and finite(a.HeldServerCooldownAt) then
    remaining = max(remaining, a.HeldServerCooldown - max(0, now - a.HeldServerCooldownAt))
  end
  return remaining
end
local function returnFlight(f, old, s, id)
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
  f.epoch, f.spent, f.shot = f.epoch + 1, false, nil
  return true
end
local function clickGap(a, now)
  local at = a.LastDeflectCallAt
  if not finite(at) or at > now then
    return
  end
  local q, gap = a.ClickInstances, 0
  if type(q) == "table" and #q > 1 then
    local previous, latest = q[#q - 1].Time, q[#q].Time
    if finite(previous) and finite(latest) then
      gap = max(0, latest - previous)
    end
  end
  return max(now - at, gap)
end
local function recover(f, g, a, now, window, padding)
  if g.ability ~= a then
    table.clear(g)
    g.ability = a
  end
  local cd = localCooldown(a, now)
  local pending = finite(a.PendingPredictUntil) and a.PendingPredictUntil or -INF
  local predicted = finite(a.PredictedResetUntil) and a.PredictedResetUntil or -INF
  if cd > 0 then
    local press = finite(a.PendingPressAt) and a.PendingPressAt or -INF
    if not g.started or (press > g.started and press <= now) then
      g.started = press > -INF and press <= now and max(press, now - 2) or (f.shot and f.shot.at or now)
      g.deadline = g.started + window + 0.15 + padding
    end
    g.deadline = max(g.deadline, pending + padding, predicted)
  end
  -- A local timeout controls recovery only; it is never a confirmed miss.
  local missed = cd > 0 and now >= (g.deadline or INF) and not g.timedOut
  if missed then g.timedOut = true end
  local blocked, rearmed, nextAt = (g.timedOut == true or g.confirmedMiss == true)
    and (cd > 0 or max(pending, predicted) > now), false, nil
  local shot = f.shot
  if f.spent and shot and not shot.confirmed then
    local expires = max(shot.expires or (shot.at + window + 0.15 + padding), pending + padding, predicted)
    if now >= expires and cd <= 0 then
      release(f, shot)
      f.epoch, rearmed = f.epoch + 1, true
    else
      nextAt = expires > now and expires or now + cd
    end
  end
  if cd <= 0 and not blocked then
    g.started, g.deadline, g.timedOut, g.miss, g.confirmedMiss = nil, nil, nil, nil, nil
  elseif g.deadline and g.deadline > now then
    nextAt = min(nextAt or INF, g.deadline)
  end
  if blocked then
    nextAt = max(now + cd, pending + padding, predicted)
  end
  return blocked, nextAt, missed, rearmed
end

-- prediction
local function contact(a, b, radiusSq)
  local c = a:Dot(a) - radiusSq
  if c <= 0 then
    return 0
  end
  local delta = b - a
  local aa, ab = delta:Dot(delta), a:Dot(delta)
  if aa < 1e-12 or ab >= 0 then
    return
  end
  local discriminant = ab * ab - aa * c
  if discriminant < 0 then
    return
  end
  local t = (-ab - sqrt(discriminant)) / aa
  if t >= 0 and t <= 1 then
    return t
  end
end
local function copyMotion(to, from)
  to.p, to.d, to.speed, to.accel, to.cap = from.p, from.d, from.speed, from.accel, from.cap
  to.curve, to.curveMax, to.axis, to.flight = from.curve, from.curveMax, from.axis, from.flight
  to.bounces, to.grace, to.oldGrace, to.possessed, to.feel = from.bounces, from.grace, from.oldGrace, from.possessed, from.feel
end
local function step(q, dt, goal, h)
  local old = q.p
  local free = q.possessed and not q.grace
  local distance, toward
  if not free then
    local offset = goal - old
    distance = offset.Magnitude
    toward = distance > 0.01 and offset / distance or q.d
  end
  local travel = q.speed * h.feel(distance, h.kill, q.flight, q.speed, q.feel) * dt
  local p
  if free then
    p = old + q.d * travel
  elseif q.grace then
    p = q.oldGrace and old:Lerp(goal, min(dt * 6, 1)) or (distance <= travel and goal or old + toward * travel)
  else
    local direction, axis = h.steer(q.d, toward, q.curveMax > 0 and clamp(q.curve / q.curveMax, 0, 1) or 1, q.axis)
    q.axis, direction = axis, h.descent(direction, toward)
    if q.bounces > 0 then
      local bounced
      p, bounced = h.bounce(old, direction, travel, goal, h.kill)
      if bounced then
        q.bounces, q.d, q.axis, q.curve = q.bounces - 1, bounced, nil, 0
        q.curveMax = h.curve(p, goal, q.speed)
      end
    else
      p = old + direction * travel
    end
  end
  if p.Y < 0 then
    p = Vector3.new(p.X, 0, p.Z)
  end
  p = h.bounds(p, goal)
  if not q.grace then
    local delta = p - old
    local norm = delta:Dot(delta)
    local nearest = norm > 1e-8 and old + delta * clamp((goal - old):Dot(delta) / norm, 0, 1) or old
    local separation = nearest - goal
    if separation:Dot(separation) <= h.kill2 then
      p = nearest
    end
  end
  q.p, q.speed, q.curve, q.flight = p, clamp(q.speed + q.accel * dt, 0, q.cap), min(q.curve + dt, q.curveMax), q.flight + dt
  return old, p
end
local function predict(f, age, own, velocity, radius, horizon, h, apMotion, stationaryFuture)
  local s = f.sample
  age, horizon = clamp(age, 0, 1), clamp(horizon, 0, 1)
  local radiusSq = radius * radius
  if s.training then
    -- The training renderer clamps extrapolation to the target on contact.
    -- Check the elapsed segment too, rather than losing a fast crossing.
    local elapsed = min(age, 0.25)
    local previous = s.position - (own - velocity * elapsed)
    local p = s.position + s.velocity * elapsed - own
    if s.targetId ~= 0 and contact(previous, p, radiusSq) ~= nil then
      return 0
    end
    local hit = contact(p, p + (s.velocity - velocity) * horizon, radiusSq)
    return hit and hit * horizon
  end
  local cache = f.cache
  if not cache then
    cache = { state = {}, work = {} }
    f.cache = cache
  end
  local q, count, index = cache.work, floor(age / CONFIG.step), 0
  local movingHistory = apMotion ~= nil and velocity.Magnitude > 0.01
  local reusable = not movingHistory and cache.sample == s and cache.root == own and cache.helpers == h and cache.count <= count
  local sameHistory = cache.historySample == s and cache.historyRoot == own
    and cache.historyHelpers == h and cache.historyAge == age
    and cache.historyVelocity == (movingHistory and velocity or ZERO)
  if sameHistory then
    copyMotion(q, cache.historyState)
  else
    if reusable then
      copyMotion(q, cache.state)
      index = cache.count
    else
      q.p, q.d, q.speed, q.accel, q.cap =
        s.position, s.predictDirection or (s.direction.Magnitude > 0.01 and s.direction.Unit or FORWARD), s.speed, s.accel, max(s.maxSpeed, s.speed)
      q.curve, q.curveMax, q.axis, q.flight = s.curveTime, s.curveTimeMax, s.curveAxis, s.flightTime or INF
      q.bounces, q.grace, q.oldGrace, q.possessed, q.feel = s.grace and 0 or s.bouncesLeft or 0, s.grace, s.oldGrace, s.possessed, not s.noSpeedFeel
    end
    while index < count do
      local goal = own
      if movingHistory then
        goal = own - velocity * max(0, age - (index + 1) * CONFIG.step)
      end
      step(q, CONFIG.step, goal, h)
      index = index + 1
    end
    -- Motion-dependent reconstruction cannot share the stationary history cache.
    if not movingHistory and (not reusable or cache.count ~= count) then
      copyMotion(cache.state, q)
      cache.sample, cache.root, cache.helpers, cache.count = s, own, h, count
    end
    local remainder = age - count * CONFIG.step
    if remainder > 0.0001 then
      step(q, remainder, own, h)
    end
    cache.historyState = cache.historyState or {}
    copyMotion(cache.historyState, q)
    cache.historySample, cache.historyRoot, cache.historyHelpers, cache.historyAge = s, own, h, age
    cache.historyVelocity = movingHistory and velocity or ZERO
  end
  local delta = q.p - own
  if delta:Dot(delta) <= radiusSq then
    return 0
  end
  local t, startRoot = 0, own
  while t < horizon - 0.000001 do
    local dt = min(CONFIG.step, horizon - t)
    local elapsed = t + dt
    local endRoot
    if stationaryFuture then
      -- AP's stationary baseline must never rely on future player movement.
      endRoot = own
    elseif apMotion then
      -- Sustained horizontal movement throughout the prediction horizon;
      -- bound vertical extrapolation because jumps/falls are not linear.
      endRoot = own + apMotion * elapsed + Vector3.new(0, velocity.Y * min(elapsed, 0.12), 0)
    else
      endRoot = own + velocity * min(elapsed, 0.12)
    end
    local a, b = step(q, dt, endRoot, h)
    local hit = contact(a - startRoot, b - endRoot, radiusSq)
    if hit then
      return t + dt * hit
    end
    t, startRoot = t + dt, endRoot
  end
end

if ... == "__AP_TEST__" then
  return {
    feed = feed,
    reset = reset,
    color = color,
    accept = accept,
    contact = contact,
    predict = predict,
    step = step,
    reserve = reserve,
    confirm = confirm,
    recover = recover,
    localCooldown = localCooldown,
    returnFlight = returnFlight,
    clickGap = clickGap,
  }
end

return (function()

-- services
local Players, RS, Run, Tags =
  game:GetService("Players"),
  game:GetService("ReplicatedStorage"),
  game:GetService("RunService"),
  game:GetService("CollectionService")
local player = assert(Players.LocalPlayer, "Execute no cliente")
local UserInputService = game:GetService("UserInputService")
local TextChatService = game:GetService("TextChatService")
local uid, env = player.UserId, _G
if type(getgenv) == "function" then
  local ok, value = pcall(getgenv)
  if ok and type(value) == "table" then
    env = value
  end
end

-- access
local accessState = { mode = "open", binding = "none" }
do
  local blockedUsers = {
    samuelffmif = true,
    michel_mlk1 = true,
    ltz_netin7777 = true,
  }
  if blockedUsers[player.Name:lower()] then
    return
  end
end

-- runtime

-- Clean up the obsolete UI from earlier versions.
do
  local playerGui = player:FindFirstChildOfClass("PlayerGui")
  local obsolete = playerGui and playerGui:FindFirstChild("AutoParryLabManualSpam")
  if obsolete then obsolete:Destroy() end
end
local running, busy, pending, queued = true, false, false, false
local connections, bindings, hooks, sources, accepted = {}, {}, {}, {}, {}
local Runtime = {}
local D = { spamMotorReady = true, version = "9.0.0-PreservedLogic", phase = "loading", modules = {}, matchReady = false, trainingReady = false, access = accessState }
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
local lastHistory, lastManual, lastAbility, lastParry, lastManualClick, lastSample, lastEpoch, lastTarget
local lastEval = -INF
local Spam, AS, AP = { state = {} }, { dirty = true, parryClock = -INF }, { recovery = {}, active = {} }
local spamEpoch = 0

local trace, traceIndex, lastErrorAt = table.create(160), 0, -INF
local cooldownHooks, abilityHooks = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local deathWatches = {}
local savedSwordSounds

local specs = {
  { "rep", "BallReplicator/BallReplicator", "BallReplicator", "Decode" },
  { "client", "ClientAbilities" },
  { "practice", "Gameplay/PracticeBot", false, "Find" },
  { "game", "Gameplay/GameBall", "GameBall", "GetKillDistance", "GetBaseSpeed", "GetMaxSpeed", "IsInClash", "GetClashMinWindow", "ApplyClashPressure" },
  { "data", "GameData", "GameData", "GetFallback" },
  { "deflectModule", "Abilities/DeflectAbility", false, "IsCloseRally" },
  { "vectors", "Vector3Utils", "Vector3Utils", "SteerDirection", "LimitDescent" },
  { "feel", "BallReplicator/BallSpeedFeel", false, "Multiplier" },
  { "bounds", "BallReplicator/BallBounds", false, "Clamp" },
  { "bounce", "BallReplicator/BallBounce", false, "Move", "CurveTime" },
  { "enum", "Enums/MatchStatus", "MatchStatus" },
}

local function budget() return { last = -INF } end
local budgets = { match = budget(), training = budget() }

-- RUNTIME: one scheduler, one reentrant evaluator and one cleanup owner.

function Game.server() return workspace:GetServerTimeNow() end

function Runtime.log(kind, detail)
  traceIndex = traceIndex + 1
  local index = (traceIndex - 1) % 160 + 1
  local entry = trace[index] or {}
  trace[index] = entry
  entry.at, entry.kind, entry.detail = clock(), kind, detail
end

function Runtime.report(e)
  S.errors = S.errors + 1
  local detail, now = tostring(e), clock()
  if detail ~= D.lastError or now - lastErrorAt >= 1 then
    Runtime.log("error", detail)
    lastErrorAt = now
  end
  D.lastError = detail
end

function Runtime.track(c)
  connections[c] = true
  return c
end

function Runtime.bind(key, object, signal, callback)
  local old = bindings[key]
  if old and old.object == object then
    return
  end
  if old then
    connections[old.connection] = nil
    old.connection:Disconnect()
    bindings[key] = nil
  end
  if object and signal then
    bindings[key] = { object = object, connection = Runtime.track(signal:Connect(callback)) }
  end
end

function Runtime.flushWake()
  if queued and running then
    queued = false
    Runtime.wake()
  end
end

function Runtime.queue()
  if not running or queued then return end
  queued = true
  task.defer(Runtime.flushWake)
end

function Runtime.cancel()
  if timer then
    pcall(task.cancel, timer)
  end
  timer, timerAt = nil, INF
end

function Runtime.schedule(at)
  if not running or not finite(at) or (timer and timerAt <= at + 0.0005) then
    return
  end
  Runtime.cancel()
  timerAt = at
  local scheduledEpoch = spamEpoch
  local scheduledTimer
  scheduledTimer = task.delay(max(0, at - clock()), function()
    if timer ~= scheduledTimer then return end
    timer, timerAt = nil, INF
    if not running or scheduledEpoch ~= spamEpoch then return end
    lastEval = -INF
    Runtime.wake()
  end)
  timer = scheduledTimer
end

function Runtime.hook(object, method, before, after)
  local original, own = object[method], rawget(object, method)
  local function finish(self, ...)
    if running and after then
      after(self)
    end
    return ...
  end
  local wrapper = function(self, ...)
    if running and before then
      before(self)
    end
    return finish(self, original(self, ...))
  end
  hooks[#hooks + 1] = { object = object, method = method, original = own, wrapper = wrapper }
  object[method] = wrapper
end

Runtime.stop = function()
  if not running then
    return
  end
  running, queued, D.spamming = false, false, false
  if Runtime.updater and Runtime.updater ~= coroutine.running() then
    pcall(task.cancel, Runtime.updater)
  end
  Runtime.updater = nil
  if Spam.stopMotor then Spam.stopMotor() end
  Runtime.cancel()
  for i = #hooks, 1, -1 do
    local h = hooks[i]
    if h.object[h.method] == h.wrapper then
      h.object[h.method] = h.original
    end
  end
  for c in pairs(connections) do
    c:Disconnect()
  end
  table.clear(hooks)
  table.clear(connections)
  table.clear(bindings)
  if CONFIG.muteSwordSounds and player:GetAttribute("Setting_SwordSounds") == false then
    player:SetAttribute("Setting_SwordSounds", savedSwordSounds)
  end
  D.ready, D.phase = false, "stopped"
  if env.AutoParryLabStop == Runtime.stop then
    env.AutoParryLabStop = nil
  end
  if env.AutoParryLabStats == Runtime.stats then
    env.AutoParryLabStats = nil
  end
end

function Game.record(b, now, manual)
  if now >= b.last then b.last = now end
end

-- GAME / REMOTES: modules, transport, replication, targets and native ability events.

function Game.muteSwordAudio()
  if running and CONFIG.muteSwordSounds and player:GetAttribute("Setting_SwordSounds") ~= false then
    player:SetAttribute("Setting_SwordSounds", false)
  end
end

function Game.ageLimit(m) return min(1, max(m == "training" and CONFIG.trainAge or CONFIG.matchAge, ping + jitter * 2 + 0.25)) end

function Game.trainingFeed(a)
  if not feeds[a] then
    feeds[a] = feed()
  end
  return feeds[a]
end

function Game.trainReset(f, reason, a)
  reset(f, reason)
  f.awaitSpawn = true
  S.flightResets = S.flightResets + 1
  if a == area then
    trainPending, lastEval = 0, -INF
    Runtime.cancel()
  end
end

function Game.expire(f, now, a)
  if f.sample and now - f.sample.receivedAt > Game.ageLimit("training") then
    Game.trainReset(f, "timeout", a)
  end
end

function Game.loadModule(instance, spec)
  if not instance or not instance:IsA("ModuleScript") then
    return nil, "missing"
  end
  local ok, value = pcall(require, instance)
  if not ok or type(value) ~= "table" then
    return nil, tostring(value)
  end
  if spec[3] and type(value[spec[3]]) == "table" then
    value = value[spec[3]]
  end
  for i = 4, #spec do
    if type(value[spec[i]]) ~= "function" then
      return nil, "missing " .. spec[i]
    end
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
    if not running then
      return
    end
    if not Game[spec[1]] then
      local value, why = Game.loadModule(path(ts, spec[2]), spec)
      if not value then
        value, why = Game.loadModule(path(shared, spec[2]), spec)
      end
      Game[spec[1]], D.modules[spec[1]] = value, value and "ready" or why
    end
  end
  local missing = {}
  for _, key in ipairs({ "rep", "client", "game", "vectors", "feel", "bounds", "bounce", "deflectModule" }) do
    if not Game[key] then
      missing[#missing + 1] = key
    end
  end
  if Game.rep and type(Game.rep.history) ~= "table" then
    missing[#missing + 1] = "history"
  end
  if Game.client and type(Game.client.Abilities) ~= "table" then
    missing[#missing + 1] = "Abilities"
  end
  D.missing = missing
  if #missing > 0 then
    D.matchPhase = "load-failed"
    return
  end
  Game.baseSpeed, Game.maxSpeed = Game.game:GetBaseSpeed(), Game.game:GetMaxSpeed()
  local kill = Game.game:GetKillDistance()
  H = {
    kill = kill,
    kill2 = kill * kill,
    feel = Game.feel.Multiplier,
    bounds = Game.bounds.Clamp,
    bounce = Game.bounce.Move,
    curve = Game.bounce.CurveTime,
    steer = function(...) return Game.vectors:SteerDirection(...) end,
    descent = function(...) return Game.vectors:LimitDescent(...) end,
  }
  D.matchReady, D.matchPhase = true, "running"
end

function Game.requestModules()
  if not running or loading or D.matchReady or clock() < nextLoad then
    return
  end
  loading = true
  task.spawn(function()
    local ok, e = xpcall(Game.loadModules, debug.traceback)
    loading, nextLoad = false, clock() + 2
    if not running then
      return
    end
    if not ok then
      Runtime.report(e)
    end
    if D.matchReady then
      Game.bindReaders()
    end
    Runtime.wake()
  end)
end

function Game.getData(object, key, default)
  if Game.data then
    return Game.data:GetFallback(object, key, default)
  end
  local value = object:GetAttribute(key)
  if value == nil then
    return default
  end
  return value
end

function Game.blockAbility()
  local a = Game.client and Game.client.Abilities and Game.client.Abilities[1]
  if type(a) == "table" and type(a.Deflect) == "function" then
    return a
  end
end

function Game.rawRange(who)
  local radius = (who or player):GetAttribute("DeflectRange")
  return finite(radius) and clamp(radius, CONFIG.radius, CONFIG.maxRadius) or CONFIG.radius
end

function Game.range(who, knownRadius)
  who = who or player
  local radius = knownRadius or Game.rawRange(who)
  return radius > CONFIG.radius and Game.deflectModule and Game.deflectModule.IsCloseRally(who, radius) and CONFIG.radius or radius
end

function Game.deflectWindow(speed, training)
  if training then
    if type(T.GetBlockWindow) == "function" then
      return T.GetBlockWindow(speed)
    end
    return T.WindowSlow + (T.WindowFast - T.WindowSlow) * clamp((speed - T.BaseSpeed) / max(1, T.MaxSpeed - T.BaseSpeed), 0, 1)
  end
  local g = Game.game
  local base, cap = Game.baseSpeed or g:GetBaseSpeed(), Game.maxSpeed or g:GetMaxSpeed()
  local w = 0.85 - 0.65 * clamp((speed - base) / max(cap - base, 1), 0, 1)
  if g:IsInClash(player) then
    w = g:ApplyClashPressure(max(w, g:GetClashMinWindow(speed)), player)
  end
  return max(0, w)
end

function Game.acceptMatch(s, source)
  if type(s) ~= "table" then
    return false
  end
  sources[source] = (sources[source] or 0) + 1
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
  S.packets, accepted[source] = S.packets + 1, (accepted[source] or 0) + 1
  if returnFlight(match, old, match.sample, uid) then
    S.newFlights, lastEval = S.newFlights + 1, -INF
    Runtime.log("match-return", "snapshot flight reset")
  end
  return true
end

function Game.trainingState(a, position, velocity, stamp, target, _, speed)
  if typeof(a) ~= "Instance" or not areas[a] or not vector(position) or not vector(velocity) then
    return
  end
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
      if a == area then
        trainPending, lastEval = 0, -INF
      end
    end
    if a == area then
      Runtime.wake()
    end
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
    lastEval = -INF
    Runtime.cancel()
  elseif typeof(a) == "Instance" and areas[a] then
    local f = Game.trainingFeed(a)
    if kind == "Parry" and owner == uid then
      if confirm(f, clock()) then
        S.confirmations = S.confirmations + 1
      end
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
      if not f.awaitSpawn then
        Game.trainReset(f, kind, a)
      end
      f.awaitSpawn = false
      if a == area then
        trainPending, lastEval = 0, -INF
        Runtime.cancel()
      end
      Runtime.log("training-spawn", f.epoch)
    end
  end
  Runtime.wake()
end

function Game.matchMiss(nonfatal, lastDeflector)
  if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
    local a = Game.blockAbility()
    AP.missReceipt = {
      ability = a, character = player.Character, at = clock(),
      flightStamp = match.sample and match.sample.serverTime or -INF,
      parryStamp = workspace:GetAttribute("LastParryAt"),
      source = "BallMiss", attempted = false, nonfatal = nonfatal == true,
    }
    D.missSource, D.missReceivedAt = "BallMiss", AP.missReceipt.at
    D.missNonfatal, D.missLastDeflector = nonfatal == true, lastDeflector
    S.misses = S.misses + 1
    match.spent = true
    AP.recovery.ability, AP.recovery.miss, AP.recovery.confirmedMiss = a, true, true
    D.missLockout = true
    Game.closeTargetReceipt = nil
    if Spam.state.ability then Spam.stop("confirmed-miss") end
    Spam.state.stopStamp = max(Spam.state.stopStamp or -INF, Game.server())
    lastEval = -INF
    Runtime.queue()
  end
end

function Game.bindRemote(key, object, callback)
  object = remote(object) and object or nil
  local existing = bindings[key]
  if existing and existing.object == object then return end
  Runtime.bind(key, object, object and object.OnClientEvent, callback)
end

function Game.bindTraining()
  local folder = path(RS, "Training/Remotes")
  local state, event = child(folder, "BallState"), child(folder, "Event")
  state, event = remote(state) and state or nil, remote(event) and event or nil
  block, tap = child(folder, "Block"), child(RS, "TouchTap")
  if bindings.trainState and bindings.trainState.object ~= state then
    feeds, trainPending, active, lastEval = setmetatable({}, { __mode = "k" }), 0, nil, -INF
    Runtime.cancel()
  end
  Game.bindRemote("trainState", state, Game.trainingState)
  Game.bindRemote("trainEvent", event, Game.trainingEvent)
  Game.bindRemote("miss", path(RS, "Remotes/BallMiss"), Game.matchMiss)
  D.trainingReady = not not (state and event and remote(block))
end

function Game.choose()
  local char = player.Character
  if char ~= character or not root or root.Parent ~= char or not humanoid or humanoid.Parent ~= char then
    character, root, humanoid = char, child(char, "HumanoidRootPart"), char and char:FindFirstChildOfClass("Humanoid")
  end
  if not root or not humanoid or humanoid.Health <= 0 then
    return
  end
  local lives = Game.getData(player, "Lives", 0)
  if finite(lives) and lives > 0 then
    if D.matchReady and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
      return "match"
    end
    return
  end
  if not remote(block) then
    return
  end
  for a, cached in pairs(areas) do
    local zone = cached.zone
    if not zone or not zone.Parent then
      zone = path(a, "Areas/Zone")
      cached.zone = zone
    end
    if zone and zone:IsA("BasePart") then
      local p, half = zone.CFrame:PointToObjectSpace(root.Position), zone.Size * 0.5
      if abs(p.X) <= half.X and abs(p.Y) <= half.Y and abs(p.Z) <= half.Z then
        return "training", a
      end
    end
  end
end

function Game.observeMatch()
  local target, now, s = workspace:GetAttribute("GameBallTarget"), clock(), match.sample
  if target ~= lastTarget then
    lastTarget, lastEval = target, -INF
    if target ~= uid then
    end
    Runtime.cancel()
  end
  local red, visible
  if ball and ball.Parent and ball.Transparency < 1 then
    local c = ball.Color
    visible = abs(c.R - 202 / 255) <= 1 / 255 and abs(c.G - 56 / 255) <= 1 / 255 and abs(c.B - 30 / 255) <= 1 / 255
  end
  D.matchColor = visible == nil and "unavailable" or visible and "red" or "non-red"
  if finite(target) then
    red, D.matchTargetSource = target == uid, "GameBallTarget"
  elseif visible ~= nil then
    red, D.matchTargetSource = visible, "GameBall.Color"
  elseif s and now - s.receivedAt <= Game.ageLimit("match") then
    red, D.matchTargetSource = s.targetId == uid, "snapshot"
  end
  if red == false and match.red == true then
    local stamp = workspace:GetAttribute("LastParryAt")
    if not finite(stamp) or workspace:GetAttribute("LastParryBy") ~= uid then
      stamp = s and s.targetId == uid and s.serverTime or -INF
    end
    match.departureFloor = max(match.departureFloor or -INF, stamp)
  end
  if color(match, red, now) then
    S.newFlights, lastEval = S.newFlights + 1, -INF
  end
  return red
end

function Game.ballChanged()
  if running then
    Game.observeMatch()
    Runtime.queue()
  end
end

function Game.readMatch()
  local b = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
  b = b and b:IsA("BasePart") and b or nil
  if b ~= ball then
    if ball and not finite(workspace:GetAttribute("GameBallTarget")) then
      match, lastHistory = feed(), nil
    end
    ball = b
    Runtime.bind("ballColor", b, b and b:GetPropertyChangedSignal("Color"), Game.ballChanged)
    Runtime.bind("ballTransparency", b, b and b:GetPropertyChangedSignal("Transparency"), Game.ballChanged)
  end
  return Game.observeMatch()
end

function Game.opponent(id) return Players:GetPlayerByUserId(id) or (Game.practice and Game.practice.Find(id)) end

function Game.liveOpponent(id, who)
  who = who or (finite(id) and Game.opponent(id))
  if not who or (typeof(who) == "Instance" and who:IsA("Player") and who.Parent ~= Players) then
    return nil, nil, "player-left"
  end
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
  if (finite(lives) and lives <= 0) or (hum and hum.Health <= 0) then
    return nil, nil, "player-death"
  end
  if not other or not other.Parent or not hum then
    return nil, nil, "player-unavailable"
  end
  return who, other
end

function Game.fresh(s, now, stamp)
  return s and stamp - s.serverTime >= -0.02 and stamp - s.serverTime <= Game.ageLimit("match") and now - s.receivedAt <= max(0.12, min(frame * 3, 0.3))
end

function Game.rootVelocity()
  local v = root.AssemblyLinearVelocity
  return vector(v) and v or ZERO
end

Game.pressObservers = setmetatable({}, { __mode = "k" })

function Game.bindPressObserver(a)
  if Game.pressObservers[a] or type(a.SendPress) ~= "function" then return end
  local original, own = a.SendPress, rawget(a, "SendPress")
  local function finish(self, value, ...)
    if running then
      if value == 1 and Spam.state.ability == self then
        S.spamCalls, S.calls = S.spamCalls + 1, S.calls + 1
        D.lastSpamLocalRequestAt = clock()
      elseif value == 0 then
        S.nativeFakePresses = S.nativeFakePresses + 1
      end
    end
    return ...
  end
  local wrapper = function(self, value, ...)
    return finish(self, value, original(self, value, ...))
  end
  hooks[#hooks + 1] = { object = a, method = "SendPress", original = own, wrapper = wrapper }
  a.SendPress = wrapper
  Game.pressObservers[a] = true
end

function Game.resolveTransport()
  local a = Game.blockAbility()
  D.transportReady = a ~= nil and type(a.Deflect) == "function" and type(a.SendPress) == "function"
  if D.transportReady then Game.bindPressObserver(a) end
  D.matchTransport, D.requestedCps = "native Deflect", CONFIG.clickCps
  return D.transportReady
end

function Game.lastClientClick(a)
  local q = a and a.ClickInstances
  return type(q) == "table" and q[#q] or nil
end

function Game.nativeInputBudget(a, now)
  local limit = workspace:GetAttribute("CPS_LIMIT")
  if type(limit) ~= "number" then limit = 50 end
  local cap = finite(limit) and max(0, limit) or 0
  local clicks = a and a.ClickInstances
  local count = type(clicks) == "table" and #clicks or nil
  D.clientCpsLimit, D.nativeClickCount, D.nativeSafeCps = limit, count, cap
  local uis = UserInputService
  local chat = TextChatService:FindFirstChild("ChatInputBarConfiguration")
  local reason
  if uis:GetFocusedTextBox() or (chat and chat.IsFocused) then
    reason = "input-focused"
  elseif not a or type(a.Deflect) ~= "function" or not a:IsOwnerAlive() then
    reason = "owner-unavailable"
  elseif count == nil or cap <= 0 or count >= cap then
    reason = "native-cps-limit"
  elseif finite(a.LastDeflectCallAt) and now - a.LastDeflectCallAt < 0.008 then
    reason = "native-min-gap"
  end
  D.nativeInputWaiting, D.nativeInputReason = reason ~= nil, reason
  return reason == nil, cap
end

function Game.deflect(a, fierce)
  if mode == "training" then
    if not tap or not tap.Parent or not tap:IsA("BindableEvent") then return false end
    tap:Fire()
    return true
  end
  if fierce then
    if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match)
      or AP:blocked(clock()) or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false)
      or not Game.nativeInputBudget(a, clock()) then return false end
    AP.missReceipt.attempted = true
    AP.fierceCallThread = coroutine.running()
    AP.fierceOwnedUntil = clock() + 5 + AP:padding()
    local ok, result = pcall(fierce.ActivateAndBlock, fierce)
    AP.fierceCallThread = nil
    if not ok then error(result, 0) end
    return result ~= false
  end
  if not AP:pressReady(a, clock()) then return false end
  local previous = Game.lastClientClick(a)
  if Spam.state.ability == a then S.spamAttempts = S.spamAttempts + 1 end
  a:Deflect()
  local current = Game.lastClientClick(a)
  return current ~= nil and current ~= previous
end

function Game.abilityEvent(id, event, remaining)
  if id == 1 then
    if Spam.state.ability then
      local now = clock()
      if event == 5.93848805167512e76 and finite(remaining) then
        Spam.state.cooldownServerUntil = remaining > 0 and now + remaining or nil
        if remaining <= 0 then Spam.state.cooldownGateAt = nil end
      elseif event == 6.60750295352893e76 then
        Spam.state.cooldownServerUntil, Spam.state.cooldownGateAt = nil, nil
      else
        return
      end
      -- The native handler may execute before or after this listener.
      Runtime.queue()
    end
    return
  end
  if id ~= 4 and id ~= 19 and id ~= 25 then
    return
  end
  -- A server echo does not identify who pressed the ability. Only a recent,
  -- explicitly script-owned Fierce activation may create its pause.
  if id == 19 and clock() >= (AP.fierceOwnedUntil or -INF) then
    AP.active[19] = nil
    return
  end
  if event == 5.93848805167512e76 and finite(remaining) then
    if remaining > 0 then
      if id == 19 then D.rescueLastAccepted = true end
      local duration = id == 19 and 5 or id == 25 and AP:window() or 0.25
      if id ~= 4 or not (AP.active[4] and AP.active[4].confirmed) then
        AP.active[id] = { untilAt = clock() + duration, pending = id == 4, scripted = id == 19 }
      end
    else
      AP.active[id] = nil
      if id == 19 then AP.fierceOwnedUntil = nil end
    end
  elseif event == 1.853637948345756e76 then
    AP.active[id] = nil
    if id == 19 then AP.fierceOwnedUntil = nil end
  end
  lastEval = -INF
  Runtime.queue()
end

function Game.immunityStart(owner)
  if owner ~= uid then
    return
  end
  AP.active[4], AP.seededRoot, lastEval = { untilAt = clock() + 15, confirmed = true }, root, -INF
  Runtime.queue()
end

function Game.immunityEnd(owner)
  if owner ~= uid then
    return
  end
  AP.active[4], AP.seededRoot, lastEval = nil, root, -INF
  Runtime.queue()
end

function Game.parryConfirm()
  S.serverParryEvents = S.serverParryEvents + 1
  if Spam.state.ability then S.spamServerParryEvents = S.spamServerParryEvents + 1 end
  D.lastServerParryEventAt = clock()
  if confirm(match, clock()) then
    S.confirmations = S.confirmations + 1
  end
  table.clear(AP.recovery)
  AP.missReceipt = nil
  -- A confirmed parry resets the server cooldown in OnParried.
  Spam.state.cooldownAt, Spam.state.cooldownGateAt, Spam.state.cooldownServerUntil = nil, nil, nil
  Runtime.wake()
end

function Game.clashHit(position, by)
  if running then
    AS:hit(position, by, clock())
    Runtime.wake()
  end
end

local guardedIds = { 4, 19, 25 }
local guardEvents = {
  { "manifestRetarget", 9.318024238496386e76, function() AP:onManifest() end },
  { "abilityGuard", 5.520474058077904e76, Game.abilityEvent },
  { "immunityStart", 5.2881199306010444e76, Game.immunityStart },
  { "immunityEnd", 3.5970522122095045e76, Game.immunityEnd },
  { "parryConfirm", 9.611859444202098e76, Game.parryConfirm },
  { "clashEntryHits", 1.1338355046430509e76, Game.clashHit },
}

function Game.bindAbilityEvents()
  local self = AP
  local abilities = Game.client and Game.client.Abilities
  if not abilities then
    return
  end
  for _, id in ipairs(guardedIds) do
    local a, method = abilities[id], id == 4 and "ClientImmunity" or "ActivateAndBlock"
    if type(a) == "table" and type(a[method]) == "function" and not abilityHooks[a] then
      Runtime.hook(a, method, function(object)
        if object:IsOwnerAlive() and object:IsAvailable(false) then
          if id == 19 and self.fierceCallThread ~= coroutine.running() then
            self.active[19], self.fierceOwnedUntil = nil, nil
            return
          end
          self.active[id] = { untilAt = clock() + self:padding() + 0.25, pending = true, scripted = id == 19 }
          Runtime.cancel()
        end
      end, Runtime.queue)
      abilityHooks[a] = true
    end
  end
  local folder = path(RS, "TS/GeneratedNetworkRemotes")
  for _, event in ipairs(guardEvents) do
    Game.bindRemote(event[1], child(folder, "RE_" .. tostring(event[2])), event[3])
  end
  if root and self.seededRoot ~= root then
    self.seededRoot = root
    for _, node in ipairs(root:GetChildren()) do
      if node:GetAttribute("ImmunityVFX") == true and not node:GetAttribute("FadingOut") then
        self.active[4] = { untilAt = clock() + 15, confirmed = true }
        break
      end
    end
  end
end

local readers = {}
for _, name in ipairs({ "BallSyncData", "BallSnapshot" }) do
  readers[name] = function(packet)
    if not running then
      return
    end
    local ok, s = pcall(Game.rep.Decode, Game.rep, packet)
    if not ok then
      Runtime.report(s)
    elseif Game.acceptMatch(s, name) then
      Runtime.queue()
    end
  end
end
Game.bindReaders = function()
  if not Game.rep then
    return
  end
  Game.bindAbilityEvents()
  local folder = child(RS, "Remotes")
  for name, callback in pairs(readers) do
    local r = child(folder, name) or (name == "BallSyncData" and Game.rep.remote or name == "BallSnapshot" and Game.rep.snapshotRemote)
    Game.bindRemote(name, r, callback)
  end
end

function Game.readSpamCooldown(a, now)
  local state = Spam.state
  local direct = localCooldown(a, now)
  if finite(a.HeldServerCooldown) and a.HeldServerCooldown > 0 and not finite(a.HeldServerCooldownAt) then
    if state.heldValue ~= a.HeldServerCooldown then state.heldValue, state.heldAt = a.HeldServerCooldown, now end
    direct = max(direct, a.HeldServerCooldown - max(0, now - state.heldAt))
  else
    state.heldValue, state.heldAt = nil, nil
  end
  local replicated = state.cooldownServerUntil and max(0, state.cooldownServerUntil - now) or 0
  local remaining = max(direct, replicated)
  return remaining > 0, replicated > direct and "server-event" or "native", remaining
end

function Game.observeCooldown(now)
  if not Spam.state.ability then return end
  local active, source = Game.readSpamCooldown(Spam.state.ability, now or clock())
  Spam.state.uiActive = active
  return active, source
end

function Game.cooldownChanged()
  if running and Spam.state.ability then Runtime.queue() end
end

function Game.bindDeflectCooldown(a)
  if cooldownHooks[a] or type(a.SetCooldown) ~= "function" then return end
  Runtime.hook(a, "SetCooldown", nil, function(object)
    if Spam.state.ability == object then Game.cooldownChanged() end
  end)
  if type(a.OnClientTick) == "function" then
    Runtime.hook(a, "OnClientTick", nil, function(object)
      if Spam.state.ability == object then
        local previous = Spam.state.uiActive
        Game.observeCooldown(clock())
        if previous ~= Spam.state.uiActive then Game.cooldownChanged() end
      end
    end)
  end
  cooldownHooks[a] = true
end

function Game.observeParry()
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and stamp ~= lastParry and workspace:GetAttribute("LastParryBy") == uid then
    lastParry = stamp
    if confirm(match, clock(), stamp) then
      S.confirmations = S.confirmations + 1
    end
    match.departureFloor = max(match.departureFloor or -INF, stamp)
    table.clear(AP.recovery)
    if not AP.missReceipt or not finite(AP.missReceipt.parryStamp) or stamp > AP.missReceipt.parryStamp then
      AP.missReceipt = nil
    end
  end
end

function Game.maintenance()
  local now = clock()
  if now - lastPing >= 0.1 then
    lastPing = now
    local ok, value = pcall(player.GetNetworkPing, player)
    if ok and finite(value) and value >= 0 then
      jitter, ping = jitter * 0.8 + abs(value - ping) * 0.2, value
    end
  end
  if now - lastMaintenance >= 0.2 then
    lastMaintenance = now
    Game.bindTraining()
    Game.resolveTransport()
    Game.requestModules()
    if D.matchReady then
      Game.bindReaders()
    end
  end
end

function Game.resetMatch()
  Game.closeTargetReceipt = nil
  Game.closeTargetPrevious = workspace:GetAttribute("GameBallTarget")
  Spam.reset()
  table.clear(AP.recovery)
  AP.missReceipt, AP.manifestPending = nil, nil
  D.manifestWaiting = false
  table.clear(AP.active)
  AP.fierceCallThread, AP.fierceOwnedUntil = nil, nil
  AP.seededRoot = nil
  D.missLockout, D.abilityPause = false, nil
  AS.dirty, AS.stamp, AS.parryClock, AS.opponentId, AS.opponent = true, nil, -INF, nil, nil
  AS.entryFloor, AS.by, AS.target, AS.ballTarget = nil, nil, nil, nil
  D.spamAdmissionReason = nil
  match, lastHistory, lastManual, lastAbility, lastTarget, lastManualClick = feed(), nil, nil, nil, nil, nil
  lastEval = -INF
  Runtime.cancel()
end

function Game.invalidateClash()
  AS.dirty = true
  if Spam.state.ability then
    local ok, e = pcall(AS.checkStop)
    if not ok then
      Runtime.report(e)
      if Spam.state.ability then Spam.stop("runtime-error") end
    end
  end
  Runtime.queue()
end

function Game.watchDeaths(who)
  if deathWatches[who] then
    return
  end
  local prefix = "death:" .. tostring(who.UserId) .. ":"
  local state = { lives = who:GetAttribute("Lives"), prefix = prefix }
  deathWatches[who] = state
  local function watchHumanoid(char)
    if who.Character ~= char then
      return
    end
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    Runtime.bind(prefix .. "died", hum, hum and hum.Died, function() Spam.playerDied(who) end)
  end
  local function watchCharacter(char)
    if Spam.state.ability and Spam.state.partnerId == who.UserId then Spam.stop("player-unavailable") end
    Runtime.bind(prefix .. "died", nil)
    Runtime.bind(prefix .. "child", char, char and char.ChildAdded, function() watchHumanoid(char) end)
    watchHumanoid(char)
  end
  Runtime.bind(prefix .. "character", who, who.CharacterAdded, watchCharacter)
  local removing = who.CharacterRemoving
  Runtime.bind(prefix .. "removed", who, removing, function()
    if not Spam.state.ability then return end
    if who == player then Spam.stop("owner-dead")
    elseif Spam.state.partnerId == who.UserId then Spam.stop("player-unavailable") end
  end)
  Runtime.bind(prefix .. "lives", who, who:GetAttributeChangedSignal("Lives"), function()
    local lives, old = who:GetAttribute("Lives"), state.lives
    state.lives = lives
    if finite(lives) and finite(old) and old > 0 and lives < old then
      Spam.playerDied(who)
    end
  end)
  watchCharacter(who.Character)
end

-- AP: timing, movement, immunity, confirmed-miss Fierce and native recovery.

function AP:padding() return ping * 2 + jitter * 2 + max(frame * 2, 0.035) end

function AP:window()
  local speed = Game.rep and Game.rep.syncData and Game.rep.syncData.Speed
  return Game.deflectWindow(finite(speed) and speed or (match.sample and match.sample.speed or Game.baseSpeed or 16))
end

function AP:reserve(at, stamp)
  local shot = reserve(match, at, stamp)
  shot.expires = at + self:window() + 0.15 + self:padding()
  return shot
end

function AP:blocked(now)
  local reason, nextAt = Game.getData(player, "AutoParry", false) == true and "AutoParry" or nil, nil
  for id, state in pairs(self.active) do
    if now >= state.untilAt or (id == 19 and not state.scripted) then
      self.active[id] = nil
    else
      reason = reason or (id == 4 and "imune" or id == 19 and "deflexo feroz" or "deflexo calmo")
      nextAt = min(nextAt or INF, state.untilAt)
    end
  end
  D.abilityPause = reason
  return reason ~= nil, nextAt
end

function AP:targetConfirmed(f)
  local s, rep = f and f.sample, Game.rep
  if workspace:GetAttribute("MatchStatus") ~= (Game.enum and Game.enum.InGame or 6)
    or workspace:GetAttribute("GameBallTarget") ~= uid
    or not s or s.targetId ~= uid or s.locked
    or not Game.fresh(s, clock(), Game.server()) then return false end
  local lastParryAt = workspace:GetAttribute("LastParryAt")
  if (finite(lastParryAt) and s.serverTime < lastParryAt)
    or s.serverTime <= (f.departureFloor or -INF) then return false end
  -- Do not send a defense while the native target state contradicts the packet.
  -- This is a per-attempt check, not a persistent admission lock.
  local sync = rep and rep.syncData
  if sync and (sync.Locked or (finite(sync.TargetPlayerID) and sync.TargetPlayerID ~= uid)) then return false end
  if rep and finite(rep.latestTargetId) and rep.latestTargetId ~= uid then return false end
  local ballData = child(workspace, "BallData")
  return not (ballData and ballData:GetAttribute("Frozen") == true)
end

function AP:manifestSettled(f)
  local pending = self.manifestPending
  if not pending then return true end
  local s = f and f.sample
  local target = workspace:GetAttribute("GameBallTarget")
  -- Only invalidate the pre-Manifest sample. A newer accepted flight with
  -- a matching authoritative target resolves the barrier even if rendering
  -- is delayed, including a later return after the ball went far away.
  if not s or s.serverTime <= pending.flightStamp or not finite(target)
    or s.targetId ~= target or not Game.fresh(s, clock(), Game.server()) then
    return false
  end
  self.manifestPending = nil
  D.manifestWaiting = false
  return true
end

function AP:matchEarly(speed, radius, w, early, factor)
  local speedRadius = clamp(1 + floor(speed / CONFIG.apSpeedDivisor), 1, 300)
  local speedLead = max(0, (speedRadius - radius) / max(speed, 1))
  return min(early, max(0, w * (factor or CONFIG.apWindowFactor), speedLead)), speedLead
end

function AP:apMovement(s, own, velocity)
  local horizontal = Vector3.new(velocity.X, 0, velocity.Z)
  local offset = own - s.position
  local away = Vector3.new(offset.X, 0, offset.Z)
  if away.Magnitude <= 0.01 then return horizontal, false end
  away = away.Unit
  local retreat = horizontal:Dot(away)
  local intent = humanoid and humanoid.MoveDirection
  local walk = humanoid and humanoid.WalkSpeed
  if vector(intent) and finite(walk) and walk > 0 and intent.Magnitude > 0.1
    and horizontal.Magnitude >= walk * 0.5 and retreat > 0.5 then
    local expected = Vector3.new(intent.X, 0, intent.Z) * walk
    if expected:Dot(away) > retreat and horizontal.Unit:Dot(expected.Unit) > 0.8 then
      horizontal = expected
    end
  end
  return horizontal, retreat > 0.5
end

function AP:flightWindowFactor(f, w)
  if f.apFactorEpoch ~= f.epoch then
    -- Keep the random quantile stable for the entire flight. Alternate low
    -- and high bands without letting a changing window exceed the time cap.
    local previous = self.lastAPWindowQuantile
    local from, to = 0, 0.3
    if previous == nil then
      to = 1
    elseif previous < 0.5 then
      from, to = 0.7, 1
    end
    f.apWindowQuantile = from + (to - from) * math.random()
    f.apFactorEpoch = f.epoch
    self.lastAPWindowQuantile = f.apWindowQuantile
  end
  local base = CONFIG.apWindowFactor
  local variation = min(CONFIG.apWindowVariationMax, max(0, w * (CONFIG.apWindowFactorMax - base)))
  local factor = w > 0 and base + variation * f.apWindowQuantile / w or base
  return factor
end

function AP:rescueEvidence(a, now)
  local receipt = self.missReceipt
  return a and receipt and receipt.source == "BallMiss" and receipt.nonfatal == true
    and receipt.character == player.Character and (receipt.ability == nil or receipt.ability == a)
    and not receipt.attempted and a:IsOwnerAlive()
    and (localCooldown(a, now) > 0 or self.recovery.confirmedMiss == true)
end

function AP:rescueDue(f, now)
  local s, stamp, predictionAt = f.sample, Game.server(), clock()
  local ballData = child(workspace, "BallData")
  local target = workspace:GetAttribute("GameBallTarget")
  if not self:manifestSettled(f) or not self:targetConfirmed(f) then return false, nil end
  if not self:rescueEvidence(Game.blockAbility(), now) or not root or f.red ~= true or not s or s.targetId ~= uid
    or s.receivedAt < self.missReceipt.at or s.serverTime <= self.missReceipt.flightStamp
    or target ~= uid or s.locked
    or (s.speed <= 0 and not s.grace) or s.serverTime <= (f.departureFloor or -INF)
    or (ballData and ballData:GetAttribute("Frozen") == true) then
    return false, nil
  end
  local age, limit = stamp - s.serverTime, Game.ageLimit("match")
  if age < -0.02 or age > limit or now - s.receivedAt > limit then return false, nil end
  local radius, w = Game.range(), Game.deflectWindow(s.speed, false)
  local uncertainty = min(frame * 0.5, 0.025) + min(jitter * 2, 0.05)
  local early = self:matchEarly(s.speed, radius, w, max(0, w - uncertainty))
  local lead = ping + early
  local impact = predict(f, age, root.Position, Game.rootVelocity(), radius, max(0.06, lead + max(frame * 2, 0.035)), H)
  D.rescueImpactMs, D.rescueLeadMs = impact and impact * 1000 or nil, lead * 1000
  if not impact then return false, nil end
  local deadline = predictionAt + impact - lead
  return deadline <= clock() + 0.000001, deadline
end

function AP:onManifest()
  if not running or workspace:GetAttribute("MatchStatus") ~= (Game.enum and Game.enum.InGame or 6) then return end
  self.manifestPending = { flightStamp = match.sample and match.sample.serverTime or -INF }
  Game.closeTargetReceipt = nil
  D.manifestWaiting, D.lastManifestAt = true, clock()
  if Spam.state.ability then Spam.stop("manifest-retarget") end
  AS:forget()
  lastEval = -INF
  Runtime.cancel()
  Runtime.queue()
end

function AP:pressReady(a, now)
  local reason
  if not running or Game.blockAbility() ~= a or not a or not a:IsOwnerAlive() then
    reason = "owner-unavailable"
  elseif not self:manifestSettled(match) or not self:targetConfirmed(match) then
    reason = "target-unconfirmed"
  elseif self:blocked(now) or self.recovery.confirmedMiss then
    reason = "ability-or-miss"
  elseif localCooldown(a, now) > 0 or (type(a.IsAvailable) ~= "function" or not a:IsAvailable(true)) then
    reason = "native-cooldown"
  elseif Spam.state.ability == a and Game.readSpamCooldown(a, now) == true then
    reason = "native-cooldown"
  elseif not Game.nativeInputBudget(a, now) then
    reason = D.nativeInputReason
  end
  D.lastPressGateReason = reason
  return reason == nil
end

function AP.dispatch(f, a)
  if f.spent or f.red ~= true or not running then
    return
  end
  local now, training = clock(), mode == "training"
  local b = budgets[mode]
  local at
  if training then
    if not tap or not tap.Parent or not tap:IsA("BindableEvent") then
      return
    end
    at = max(now, b.last + CONFIG.trainGap, lockout, trainPending)
  else
    if f ~= match or Game.observeMatch() ~= true or not a or (type(a.IsOwnerAlive) == "function" and not a:IsOwnerAlive()) then
      return
    end
    if not AP:manifestSettled(f) or not AP:targetConfirmed(f) then
      D.status = "aguardando alvo confirmado"
      return
    end
    -- Do not reserve a flight if native input cannot currently be admitted.
    if not AP:pressReady(a, now) then
      D.status = "aguardando entrada nativa: " .. tostring(D.lastPressGateReason)
      if D.lastPressGateReason == "native-min-gap" then
        Runtime.schedule(a.LastDeflectCallAt + 0.008)
      end
      return
    end
    at = now
  end
  if at > now then
    Runtime.schedule(at)
    return
  end
  local shot = training and reserve(f, now, Game.server()) or AP:reserve(now, Game.server())
  local ok, result
  if training then
    ok, result = pcall(Game.deflect, a)
    D.trainingTransport = "TouchTap"
    if ok then
      trainPending = now + T.MissCooldown
    end
  else
    ok, result = pcall(Game.deflect, a)
  end
  if not ok then
    release(f, shot)
    S.transportErrors = S.transportErrors + 1
    Runtime.report(result)
    return
  end
  if not training and result == false then
    release(f, shot)
    D.status = "defesa nao admitida"
    return
  end
  if training then
    Game.record(b, now, false)
  else
    -- Native admission is observed, not forced; server confirmation is separate.
    lastManual, lastAbility, lastManualClick = a.LastDeflectCallAt, a, Game.lastClientClick(a)
  end
  S.calls, D.status = S.calls + 1, "defesa solicitada"
  Runtime.log("press", mode)
  Runtime.cancel()
  if not training then
    Runtime.queue()
  end
end

function AP.pause(status, at)
  D.status = status
  Runtime.cancel()
  if at then
    Runtime.schedule(at)
  end
end

function AP.evaluate()
  local now = clock()
  local chosen, zone = Game.choose()
  if chosen ~= mode or zone ~= area then
    mode, area, active, lastEval = chosen, zone, nil, -INF
    Spam.reset()
    Runtime.cancel()
    Runtime.log("mode", chosen or "idle")
  end
  if not mode then
    D.status = "idle"
    return
  end
  local f, a, red
  if mode == "match" then
    local history = Game.rep.history
    local s = history[#history]
    if s and s ~= lastHistory then
      lastHistory, S.matchPacketsSeen = s, (S.matchPacketsSeen or 0) + 1
      Game.acceptMatch(s, "history")
    end
    red = Game.readMatch()
    f, a = match, Game.blockAbility()
    if not AP:manifestSettled(f) then
      AP.pause("manifest: aguardando nova trajetoria")
      return
    end
    if a ~= lastAbility then
      lastAbility, lastManual, lastManualClick = a, a and a.LastDeflectCallAt, Game.lastClientClick(a)
    end
    if a and finite(a.LastDeflectCallAt) and a.LastDeflectCallAt ~= lastManual then
      local t, click = a.LastDeflectCallAt, Game.lastClientClick(a)
      local admitted = type(a.ClickInstances) ~= "table" or (click ~= nil and click ~= lastManualClick)
      lastManual, lastManualClick = t, click
      if admitted and t >= budgets.match.last and now - t <= 1 then
        local fromSpam = Spam.state.ability == a
        if not fromSpam then
          S.manualCalls = S.manualCalls + 1
        end
        Game.record(budgets.match, t, not fromSpam)
        if red and not f.spent and f.sample and f.sample.targetId == uid then
          AP:reserve(t, Game.server() - max(0, now - t))
        end
      end
    end
    local recoveryAt
    if a then
      local blocked, at, missed, rearmed = recover(f, AP.recovery, a, now, AP:window(), AP:padding())
      recoveryAt, D.missLockout = at, blocked
      if missed then
        Runtime.log("recovery-timeout", "janela local encerrada; sem confirmacao de miss do servidor")
      end
      if rearmed then
        lastEval = -INF
        Runtime.log("match-rearm", "cooldown encerrado")
      end
      -- Fierce only rescues a newer flight after a confirmed, nonfatal BallMiss.
      local rescueAt
      if AP:rescueEvidence(a, now) then
        -- A historical rescue receipt alone is not a current miss. The
        -- actual recovery lock or an imminent rescue can interrupt spam.
        if blocked and Spam.state.ability then Spam.stop("confirmed-miss") end
        local fierce = Game.client and Game.client.Abilities and Game.client.Abilities[19]
        D.rescueAbilityAvailable = type(fierce) == "table" and type(fierce.IsAvailable) == "function"
          and fierce:IsOwnerAlive() and fierce:IsAvailable(false) or false
        if not AP:blocked(now) and type(fierce) == "table"
          and type(fierce.ActivateAndBlock) == "function"
          and fierce:IsOwnerAlive() and fierce:IsAvailable(false) then
          local due, deadline = AP:rescueDue(f, now)
          if due and AP:rescueEvidence(a, clock()) then
            if Spam.state.ability then Spam.stop("confirmed-miss") end
            Game.bindAbilityEvents()
            D.rescueLastSource = AP.missReceipt.source
            local ok, result = pcall(Game.deflect, a, fierce)
            D.rescueLastAttemptAt, D.rescueLastRequested = clock(), ok and result ~= false
            D.rescueLastAccepted = nil
            if not ok or result == false then
              AP.active[19], AP.fierceOwnedUntil = nil, nil
              if not ok then Runtime.report(result) end
            else
              D.spamming, active = false, f
              AP.pause("deflexo feroz solicitado", at)
              return
            end
          else
            rescueAt = deadline
          end
        end
      end
      if blocked and (not Spam.state.ability or AP.recovery.confirmedMiss) then
        if Spam.state.ability then Spam.stop("confirmed-miss") end
        D.spamming, active = false, f
        AP.pause(AP.missReceipt and AP.missReceipt.attempted and "deflexo feroz solicitado"
          or AP.missReceipt and "miss confirmado; aguardando timing de deflexo"
          or "aguardando recuperacao da defesa", rescueAt and min(at or INF, rescueAt) or at)
        return
      end
      if rescueAt then Runtime.schedule(rescueAt) end
    end
    local protected, untilAt = AP:blocked(now)
    active = f
    if protected and not Spam.state.ability then
      D.spamming = false
      AP.pause("aguardando habilidade: " .. D.abilityPause, untilAt)
      return
    end
    if Spam.update(a, now) then return end
    if f.spent then
      AP.pause("aguardando resultado da defesa", recoveryAt)
      return
    end
    if red ~= true then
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
  local stamp, predictionAt, limit = Game.server(), clock(), Game.ageLimit(mode)
  local age = stamp - s.serverTime
  if age < -0.02 or age > limit or now - s.receivedAt > limit then
    AP.pause("estado antigo")
    return
  end
  if now - lastEval < 0.001 and s == lastSample and f.epoch == lastEpoch then
    return
  end
  lastEval, lastSample, lastEpoch = now, s, f.epoch
  local radius, w = s.training and T.DeflectDistance or Game.range(), Game.deflectWindow(s.speed, s.training)
  local uncertainty = (s.training and min(frame, 0.05) or min(frame * 0.5, 0.025)) + min(jitter * 2, 0.05)
  local early = max(0, w - uncertainty)
  if s.training then
    local cap = finite(T.MaxSpeed) and max(1, T.MaxSpeed) or 600
    local threshold = cap * CONFIG.trainInstantRedFraction
    -- Fixed native training radius; adapt anticipation using the same
    -- timing calculation as match mode, bounded by the training window.
    early = AP:matchEarly(s.speed, radius, w, early)
    D.trainingRadius, D.trainingWindowMs = radius, w * 1000
    D.trainingEarlyMs, D.trainingInstantRedSpeed = early * 1000, threshold
    D.trainingEffectiveReach = radius + s.speed * (ping + early)
    D.trainingInstantRed = s.speed >= threshold and s.targetId == uid
    if D.trainingInstantRed then
      D.status = "treino: defesa imediata no vermelho"
      AP.dispatch(f, a)
      return
    end
  else
    local round = f.rallyAt and now - f.rallyAt <= CONFIG.rallyAge and f.rally
    local speedLead
    local factor = AP:flightWindowFactor(f, w)
    early, speedLead = AP:matchEarly(s.speed, radius, w, early, factor)
    D.apWindowFactor, D.apWindowFactorEpoch = factor, f.epoch
    D.speedLeadMs = speedLead * 1000
    D.roundTripMs, D.earlyMs, D.rallyWeight, D.windowMs = round and round * 1000 or nil, early * 1000, 0, w * 1000
    D.syncTarget, D.snapshotTarget = Game.rep.syncData and Game.rep.syncData.TargetPlayerID, s.targetId
  end
  local own, velocity, apMotion = root.Position, Game.rootVelocity(), nil
  if not s.training then
    local retreat
    apMotion, retreat = AP:apMovement(s, own, velocity)
    D.apRetreating, D.apMovementSpeed = retreat, apMotion.Magnitude
    if retreat then
      -- Do not let randomized early timing widen the window during retreat.
      local normalEarly = AP:matchEarly(s.speed, radius, w, max(0, w - uncertainty))
      early = min(early, normalEarly)
    end
    D.earlyMs = early * 1000
  end
  local lead, start = ping + early, clock()
  S.evaluations = S.evaluations + 1
  local horizon = max(0.06, lead + (s.training and frame * 2 or max(frame * 2, 0.035)))
  local impact
  if s.training then
    impact = predict(f, age, own, velocity, radius, horizon, H)
  else
    -- Both simulations start at the same current player position and reconstruct
    -- the same elapsed ball trajectory. Only their future player paths differ.
    -- A movement prediction may delay a click, never advance it.
    local stationary = predict(f, age, own, velocity, radius, horizon, H, apMotion, true)
    local moving
    if stationary == 0 or (apMotion == ZERO and velocity.Y == 0) then
      -- Both trajectories already touch, or their future player paths coincide.
      moving = stationary
    elseif stationary ~= nil then
      moving = predict(f, age, own, velocity, radius, horizon, H, apMotion)
    end
    D.apStationaryImpactMs = stationary and stationary * 1000 or nil
    D.apMovingImpactMs = moving and moving * 1000 or nil
    impact = stationary ~= nil and moving ~= nil and max(stationary, moving) or nil
    D.apMotionDelayMs = impact and (impact - stationary) * 1000 or nil
  end
  D.predictionMs, D.timeToImpactMs, D.leadMs = (clock() - start) * 1000, impact and impact * 1000, lead * 1000
  if s.training then
    D.trainingDistance = (s.position + s.velocity * max(0, age) - own).Magnitude
  else
    D.snapshotDistance = (s.position - own).Magnitude
    D.renderDistance = ball and ball.Parent and (ball.Position - own).Magnitude or nil
  end
  if not impact then
    AP.pause("prevendo alcance")
    return
  end
  local deadline = predictionAt + impact - lead
  if deadline <= clock() + 0.000001 then
    AP.dispatch(f, a)
  else
    D.status = "defesa agendada"
    Runtime.schedule(deadline)
  end
end

-- AS: preserve close-transition, reciprocal-contact, server-grace and cadence activation.

function AS:forget()
  self.entryFloor = max(self.entryFloor or -INF, finite(self.stamp) and self.stamp or -INF)
  self.lastHit, self.entry = nil, nil
  self.ownAt, self.ownPressAt, self.ownClick, self.ownCycle = nil, nil, nil, nil
end

function AS:hit(position, by, now)
  if not finite(by) or not vector(position) then
    return
  end
  if by == uid then
    local a = Game.blockAbility()
    local q = a and a.ClickInstances
    self.ownCycle = self.ownAt and max(CONFIG.step, now - self.ownAt) or nil
    self.ownAt, self.ownPressAt = now, a and a.LastDeflectCallAt
    self.ownClick = type(q) == "table" and q[#q] or nil
  end
  local previous = self.lastHit
  local lifetime = min(CONFIG.clashRecent, max(0.2, ping * 2 + frame * 2 + jitter * 2))
  if previous and previous.by ~= by and (previous.by == uid or by == uid) and now - previous.at <= lifetime then
    local partner = by == uid and previous.by or by
    self.entry = partner ~= 0 and { partner = partner, at = now, lifetime = lifetime } or nil
  else
    self.entry = nil
  end
  self.lastHit = { by = by, at = now, lifetime = lifetime }
end

function AS.read(now)
  if not AS.dirty then
    return
  end
  AS.dirty = false
  local stamp = workspace:GetAttribute("LastParryAt")
  AS.by, AS.target, AS.ballTarget =
    workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget"), workspace:GetAttribute("GameBallTarget")
  if stamp ~= AS.stamp then
    AS.stamp = stamp
    if AS.by == uid then
      Spam.state.cooldownAt = nil
    end
    AS.parryClock = finite(stamp) and now - (Game.server() - stamp) or -INF
  end
end

function AS.localClash(now)
  AS.read(now)
  local entry, s, stamp = AS.entry or AS.lastHit, match.sample, Game.server()
  if
    not entry
    or now - entry.at > entry.lifetime
    or not finite(AS.stamp)
    or AS.stamp <= (AS.entryFloor or -INF)
    or now - AS.parryClock < -0.02
    or now - AS.parryClock > entry.lifetime + ping
    or AS.ballTarget ~= AS.target
    or AS.by == uid
    or AS.target ~= uid
    or AS.ballTarget ~= uid
    or not s
    or s.targetId ~= uid
    or s.locked
    or (s.possessed and not s.grace)
    or (s.speed <= 0 and not s.grace)
    or s.serverTime < AS.stamp
    or not Game.fresh(s, now, stamp)
  then
    return false
  end
  local id = AS.by
  if not finite(id) or id == uid or id ~= (entry.partner or entry.by) or not root then
    return false
  end
  if id ~= AS.opponentId then
    AS.opponentId, AS.opponent = id, nil
  end
  if not AS.opponent then
    AS.opponent = Game.opponent(id)
  end
  local other = child(AS.opponent and AS.opponent.Character, "HumanoidRootPart")
  if not other then
    return false
  end
  local ownRange = Game.range()
  local reach, delta = ownRange + Game.range(AS.opponent) + H.kill, root.Position - other.Position
  if delta:Dot(delta) > reach * reach then
    return false
  end
  local lead = ping + min(frame, 0.025) + min(jitter, 0.02)
  local hit = predict(match, stamp - s.serverTime, root.Position, Game.rootVelocity(), ownRange, min(1, lead + CONFIG.step), H)
  D.spamEntryReach = reach
  return hit ~= nil and hit <= lead
end

function AS.exitReason(a, now, observedActive, observedSource)
  now = now or clock()
  if not root or not root.Parent or root.Parent ~= player.Character
    or not humanoid or humanoid.Health <= 0 or not a:IsOwnerAlive() then
    return "owner-dead"
  end
  if Game.blockAbility() ~= a then return "transport-unavailable" end
  if workspace:GetAttribute("MatchStatus") ~= (Game.enum and Game.enum.InGame or 6) then
    return "match-ended"
  end
  if not ball or not ball.Parent or not ball:IsA("BasePart") then return "ball-unavailable" end
  local currentBall = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
  if currentBall ~= ball then return "ball-unavailable" end
  local ballData = child(workspace, "BallData")
  if ballData and ballData:GetAttribute("Frozen") == true then return "ball-frozen" end
  if AP.recovery.confirmedMiss then return "confirmed-miss" end
  if AP:blocked(now) then return "ability-active" end
  local target = workspace:GetAttribute("GameBallTarget")
  if finite(target) and target ~= 0 and target ~= uid and target ~= Spam.state.partnerId then
    -- A third target is not itself evidence that the defense window is lost.
    -- Track the new participant without restarting the motor or grace period.
    Spam.state.partnerId, Spam.state.retargeted = target, true
    Spam.state.targetId, Spam.state.targetPlayer, Spam.state.targetCharacter, Spam.state.targetRoot = nil, nil, nil, nil
    D.spamThirdTarget = target
  end
  local who, other, unavailable = Game.liveOpponent(Spam.state.partnerId, Spam.state.targetId == Spam.state.partnerId and Spam.state.targetPlayer or nil)
  if not who then
    if Spam.state.retargeted and unavailable == "player-unavailable" then
      D.spamExitUncertain = "retarget-character-unavailable"
      return "retarget-character-unavailable", "hold"
    end
    return unavailable
  end
  if Spam.state.targetCharacter and Spam.state.targetCharacter ~= who.Character then return "player-unavailable" end
  Spam.state.targetId, Spam.state.targetPlayer, Spam.state.targetCharacter, Spam.state.targetRoot = Spam.state.partnerId, who, who.Character, other
  local delta, ballDelta = root.Position - other.Position, root.Position - ball.Position
  local ownRaw, otherRaw = Game.rawRange(), Game.rawRange(who)
  local fullRadius = Game.range(player, ownRaw) + Game.range(who, otherRaw) + H.kill
  D.spamDistanceSq, D.spamBallDistanceSq = delta:Dot(delta), ballDelta:Dot(ballDelta)
  D.spamRawRadius, D.spamRadius = ownRaw + otherRaw + H.kill, fullRadius
  D.spamTargetReach = fullRadius
  Spam.state.inFullRadius = D.spamDistanceSq <= fullRadius * fullRadius
  Spam.state.outsideRawRadius = D.spamDistanceSq > D.spamRawRadius * D.spamRawRadius
  D.spamInFullRadius, D.spamOutsideRawRadius = Spam.state.inFullRadius, Spam.state.outsideRawRadius
  -- Preventive exit gate: the native clash, synchronized flight and dynamic
  -- defense window are the decision inputs. Cooldown observations are diagnostic.
  D.spamGateImpactMs, D.spamGateReturnMs, D.spamGateWindowMs = nil, nil, nil
  D.spamGateMarginMs, D.spamGatePendingMs = nil, nil
  Spam.state.cooldownGateAt = nil
  if observedSource ~= nil then
    D.spamCooldownSource, D.spamCooldownReadable = observedSource, observedActive ~= nil
  end
  local stamp, s = Game.server(), match.sample
  D.spamExitUncertain = nil
  local nativeClash = Game.game and Game.game:IsInClash(player)
  if nativeClash then Spam.state.nativeClashSeen = true end
  D.spamNativeClash = nativeClash == true
  -- A confirmed native clash inside the combined defense radius is stronger
  -- evidence than a temporarily stale flight or an uncertain impact estimate.
  -- All structural/authoritative stops above still take priority.
  D.spamGateNativeClose = false
  -- Missing, outdated or mismatched replication is not evidence of clash exit.
  -- Never pause/stop on an uncertain flight; wait for a current snapshot.
  local lastParryAt = workspace:GetAttribute("LastParryAt")
  local uncertain
  if not Game.fresh(s, now, stamp) then
    uncertain = "flight-stale"
  elseif finite(lastParryAt) and s.serverTime < lastParryAt then
    uncertain = "flight-before-latest-parry"
  elseif target ~= uid and target ~= Spam.state.partnerId then
    uncertain = "target-unconfirmed"
  elseif s.targetId ~= target then
    uncertain = "flight-target-transition"
  elseif s.locked or not finite(s.speed) or s.speed <= 0 then
    uncertain = "flight-unavailable"
  end
  if uncertain then
    D.spamExitUncertain = uncertain
    return uncertain, "hold"
  end
  if not Spam.state.retargeted and nativeClash and Spam.state.inFullRadius and target == uid then
    D.spamGateNativeClose = true
    return nil
  end
  if not Spam.state.retargeted and Spam.state.nativeClashSeen and not nativeClash and not Spam.state.inFullRadius then
    return "native-clash-ended"
  end
  local w = Game.deflectWindow(s.speed, false)
  local margin = max(CONFIG.step, frame * 0.5) + min(jitter * 2, 0.05)
  D.spamGateWindowMs, D.spamGateMarginMs = w * 1000, margin * 1000
  if w <= margin then return "clash-window-exhausted" end

  -- An early press must still have a plausible ball contact inside its
  -- native defense window. Use the existing trajectory predictor for incoming
  -- flights, not the distance between characters or the locally rendered ball.
  local radius = Game.range(player, ownRaw)
  local usable = max(0, w - margin)
  if target == uid then
    local lead = min(1, max(0, ping) + usable)
    local impact = predict(match, stamp - s.serverTime, root.Position, Game.rootVelocity(), radius, lead, H)
    D.spamGateImpactMs = impact and impact * 1000 or nil
    if impact == nil or impact > lead then
      return "incoming-outside-window", Spam.state.inFullRadius and "hold" or "stop"
    end
    -- A fresh incoming flight has returned from the replacement participant.
    Spam.state.retargeted = nil
    -- A still-pending native prediction is not confirmation. If its deadline
    -- is already too short for this same incoming flight, hand off to AP.
    local pendingUntil, pressedAt = a.PendingPredictUntil, a.PendingPressAt
    local lastParryAt, lastParryBy = workspace:GetAttribute("LastParryAt"), workspace:GetAttribute("LastParryBy")
    if finite(pendingUntil) and finite(pressedAt) and pressedAt >= (Spam.state.clickAt or now)
      and not (lastParryBy == uid and finite(lastParryAt) and lastParryAt >= stamp - max(0, now - pressedAt)) then
      local remaining = pendingUntil - now
      D.spamGatePendingMs = remaining * 1000
      if remaining <= margin and impact > max(0, remaining) then
        return "pending-window-expiring", Spam.state.inFullRadius and "hold" or "stop"
      end
    end
  else
    -- For an outbound flight use a conservative geometric lower bound on
    -- the return, allowing for both players' movement and maximum ball speed.
    local opponentRange = Game.range(who, otherRaw)
    local speedCap = max(1, s.speed, s.maxSpeed, Game.maxSpeed or s.maxSpeed)
    local movement = (Game.rootVelocity().Magnitude + other.AssemblyLinearVelocity.Magnitude) * min(1, w + max(0, ping))
    local separation = max(0, delta.Magnitude - radius - opponentRange - movement)
    local outbound = max(0, (s.position - other.Position).Magnitude - opponentRange
      - speedCap * max(0, stamp - s.serverTime) - movement)
    local earliestReturn = (separation + outbound) / speedCap
    D.spamGateReturnMs = earliestReturn * 1000
    if Spam.state.retargeted then
      -- Only a fresh, matching flight outside the usable window ends this
      -- transfer. Neither the old clash nor a fixed player radius is decisive.
      if earliestReturn > usable + max(0, ping) then
        return "retarget-outside-window"
      end
      return "await-own-target", "hold"
    end
    if earliestReturn > usable + max(0, ping) then
      return "return-outside-window"
    end
    if not Spam.state.inFullRadius and D.spamBallDistanceSq > (fullRadius * 2)^2 then
      return "ball-far"
    end
    return "await-own-target", "hold"
  end
  return nil
end

function AS.exitDecision(a, now, observedActive, observedSource)
  now = now or clock()
  local reason, action = AS.exitReason(a, now, observedActive, observedSource)
  local preventive = reason == "native-clash-ended" or reason == "clash-window-exhausted"
    or reason == "incoming-outside-window" or reason == "pending-window-expiring"
    or reason == "return-outside-window" or reason == "ball-far"
    or reason == "flight-stale" or reason == "target-unconfirmed"
    or reason == "flight-target-transition" or reason == "flight-unavailable"
  local started = Spam.state.clashGraceStartedAt or Spam.state.clickAt or now
  if not Spam.state.nativeGraceStamp and Game.game and Game.game:IsInClash(player) then
    local stamp = workspace:GetAttribute("ClashStartedAt")
    local hits = workspace:GetAttribute("ClashHits")
    if finite(stamp) and stamp > 0 and finite(hits) and hits >= 2 then
      started = now - max(0, Game.server() - stamp)
      Spam.state.nativeGraceStamp = stamp
    end
  end
  Spam.state.clashGraceStartedAt = started
  local remaining = max(0, CONFIG.spamExitGrace - max(0, now - started))
  D.spamExitGraceRemainingMs = remaining * 1000
  D.spamExitPendingReason = preventive and remaining > 0 and reason or nil
  -- Grace may preserve the exchange, but never authorize a click while held.
  if preventive and remaining > 0 and action ~= "hold" then action = "hold" end
  local uncertainHold = action == "hold" and (reason == "flight-stale"
    or reason == "flight-before-latest-parry" or reason == "target-unconfirmed"
    or reason == "flight-target-transition" or reason == "flight-unavailable"
    or reason == "retarget-character-unavailable")
  if uncertainHold then
    Spam.state.uncertainSince = Spam.state.uncertainSince or now
    if now - Spam.state.uncertainSince > max(CONFIG.spamExitGrace, AP:window() + max(ping * 2, 0.05)) then
      reason, action = "flight-confirmation-timeout", "stop"
    end
  else
    Spam.state.uncertainSince = nil
  end
  return reason, action
end

function AS.checkStop(now, observedActive, observedSource)
  local a = Spam.state.ability
  if not a then return false end
  local reason, action = AS.exitDecision(a, now, observedActive, observedSource)
  D.spamGate, D.spamGateReason = reason and (action or "stop") or "run", reason
  if action == "hold" then
    D.spamming = false
    return false
  end
  if reason then
    local stopped = Spam.stop(reason)
    Runtime.queue()
    return stopped
  end
  D.spamming = true
  return false
end

function AS.preflight(a, now)
  local active, source = Game.observeCooldown(now)
  local reason, action = AS.exitDecision(a, now, active, source)
  action = reason and (action or "stop") or "run"
  D.spamGate, D.spamGateReason = action, reason
  return action, reason
end

function AS.cadenceEntry(a, now, s, stamp, partner)
  local hit = AS.lastHit
  if not finite(partner) or partner == uid or partner == 0 or not hit
    or (hit.by ~= uid and hit.by ~= partner) or now - hit.at > CONFIG.clashRecent
    or not finite(AS.stamp) or AS.stamp <= (AS.entryFloor or -INF)
    or now - AS.parryClock > CONFIG.clashTargetAge then return end
  local incoming = s.targetId == uid
  if not incoming and (s.targetId ~= partner or AS.by ~= uid or AS.target ~= partner) then return end
  if incoming and (AS.by ~= partner or AS.target ~= uid) then return end
  local who, other = Game.liveOpponent(partner)
  if not who then
    return
  end
  local delta = root.Position - other.Position
  local distance = delta.Magnitude
  if distance > CONFIG.clashPlayerDistance then
    return
  end
  local ownRange, otherRange = Game.range(), Game.range(who)
  local fullRadius = ownRange + otherRange + H.kill
  if not incoming and distance > fullRadius then
    return
  end
  local gap = clickGap(a, now) or INF
  local cycle = max(CONFIG.step, 2 * max(0, distance - ownRange - otherRange) / max(1, s.speed))
  if finite(AS.ownCycle) and AS.ownAt and now - AS.ownAt <= CONFIG.clashTargetAge then
    cycle = min(cycle, AS.ownCycle)
  end
  local w = Game.deflectWindow(s.speed, false)
  local uncertainty = min(frame, 0.05) + min(jitter * 2, 0.05)
  local interval = max(CONFIG.matchGap, min(w, cycle) * CONFIG.spamCadenceFactor - uncertainty)
  D.spamObservedCps, D.spamRequiredCps = gap < INF and gap > 0 and 1 / gap or 0, 1 / interval
  if gap <= interval then
    return
  end
  local impact
  if incoming then
    local lead = ping + max(0, w - uncertainty)
    impact = predict(match, stamp - s.serverTime, root.Position, Game.rootVelocity(), ownRange, min(1, max(0.06, lead + CONFIG.step)), H)
    if impact == nil or (distance > fullRadius and impact > lead) then
      return
    end
  else
    local velocity = other.AssemblyLinearVelocity
    local horizon = min(1, max(0.06, ping + w + frame * 2))
    local outward = predict(match, stamp - s.serverTime, other.Position, vector(velocity) and velocity or ZERO, otherRange, horizon, H)
    if outward == nil then
      return
    end
    impact = outward + cycle * 0.5
    if impact > ping + max(w, cycle) + uncertainty then
      return
    end
  end
  D.spamCadenceImpactMs, D.spamEntryReach = impact * 1000, fullRadius
  return true, partner, incoming and "cadence-deficit" or "predicted-return"
end

function AS.pressureEntry(a, now)
  local s, stamp = match.sample, Game.server()
  if not s or not root or s.locked or AP.recovery.miss or AP.recovery.timedOut or AP:blocked(now)
    or (s.possessed and not s.grace) or (s.speed <= 0 and not s.grace) or not Game.fresh(s, now, stamp) then
    return
  end
  local ballData = child(workspace, "BallData")
  if ballData and ballData:GetAttribute("Frozen") == true then
    return
  end
  local partner = AS.by == uid and AS.target or AS.target == uid and AS.by or nil
  local incoming = s.targetId == uid
  if incoming and s.serverTime <= (match.departureFloor or -INF) then return end
  local pressStamp = finite(a.LastDeflectCallAt) and stamp - max(0, now - a.LastDeflectCallAt) or -INF
  if incoming and s.grace and s.serverTime > pressStamp then
    return true, finite(partner) and partner ~= uid and partner ~= 0 and partner or nil, "server-grace"
  end
  return AS.cadenceEntry(a, now, s, stamp, partner)
end

function AS:admit(a, now)
  local function reject(reason)
    D.spamAdmissionReason = reason
    return false
  end
  if not a then return reject("transport-unavailable") end
  AS.read(now)
  -- Manifest retains its synchronization barrier. Ordinary clash admission
  -- already validates the actual target in both entry paths.
  if not AP:manifestSettled(match) then
    D.spamGateReason = "await-new-manifest-flight"
    return reject("await-new-manifest-flight")
  end
  if not AP:targetConfirmed(match) then return reject("await-current-incoming-flight") end
  if localCooldown(a, now) > 0 or type(a.IsAvailable) ~= "function" or not a:IsAvailable(true) then
    return reject("native-cooldown")
  end
  local close = Game.closeTargetReceipt
  -- A receipt is sampled on the actual target change and cleared on stop,
  -- miss, departure and match reset. Do not compare it to old parry clocks.
  if close and (now - close.at >= CONFIG.spamExitGrace or close.ball ~= ball
    or close.character ~= player.Character or workspace:GetAttribute("GameBallTarget") ~= uid) then
    Game.closeTargetReceipt, close = nil, nil
  end
  local partner, demand, reason
  if close and not AP.recovery.miss and not AP.recovery.timedOut and not AP:blocked(now)
    and a:IsOwnerAlive() then
    local _, other = Game.liveOpponent(close.previousTarget)
    local ballData = child(workspace, "BallData")
    if other and root and not (ballData and ballData:GetAttribute("Frozen") == true) then
      partner, demand, reason = close.previousTarget, true, "close-target-transition"
    end
  end
  if not partner then
    close = nil
    if now < (D.spamRearmAt or 0) then return reject("rearm-delay") end
    if Spam.state.blocked and not (finite(AS.stamp) and AS.stamp > (Spam.state.stopStamp or INF)) then
      return reject("await-new-parry")
    end
    -- The original admission path requires a confirmed reciprocal exchange.
    -- A predicted return, grace snapshot or isolated opponent hit is not
    -- sufficient evidence that we have already received/parried the ball.
    local s, entry = match.sample, AS.entry
    local stamp = Game.server()
    -- AP:targetConfirmed already validates target, freshness, lock and departure floor.
    local incoming = match.red == true and finite(AS.stamp) and s.serverTime >= AS.stamp
    if not incoming then return reject("await-current-incoming-flight") end
    if not entry or not AS.ownAt then return reject("await-reciprocal-receipt") end
    if now - entry.at > entry.lifetime or now - AS.ownAt > CONFIG.clashTargetAge then
      return reject("reciprocal-receipt-expired")
    end
    if AS.by ~= entry.partner or AS.target ~= uid then
      return reject("reciprocal-target-mismatch")
    end
    demand, partner, reason = AS.pressureEntry(a, now)
    local standard = not demand and AS.localClash(now)
    if not standard and not demand then
      return reject("contact-or-cadence-not-ready")
    end
    if standard then
      partner = AS.opponentId
    end
    if partner ~= entry.partner then return reject("partner-mismatch") end
    D.spamGateReason = nil
    local _, other = Game.liveOpponent(partner)
    if not root or not other then
      return reject("partner-unavailable")
    end
    -- Shared admission cap for every gate, including server-grace fallback.
    local delta = root.Position - other.Position
    if delta:Dot(delta) >= CONFIG.clashActivationMaxDistance ^ 2 then
      return reject("activation-distance")
    end
  end
  return { partner = partner, close = close, demand = demand, reason = reason }
end

function AS:decide(a, now)
  if not a then return "stop", "transport-unavailable" end
  if Spam.state.ability ~= a then
    local entry = self:admit(a, now)
    return entry and "start" or "idle", nil, entry
  end
  return AS.preflight(a, now)
end

-- SPAM: lifecycle and paced clicks; all sends go through Game.deflect.

function Spam.reset()
  Runtime.cancel()
  spamEpoch = spamEpoch + 1
  if Spam.stopMotor then Spam.stopMotor() end
  AS:forget()
  table.clear(Spam.state)
  D.spamRearmAt = nil
  D.spamExitPendingReason, D.spamExitGraceRemainingMs = nil, nil
  D.spamNativeClash, D.spamGateNativeClose = nil, nil
  D.spamming, D.inClash, D.spamCooldownMs, D.spamStopReason = false, false, nil, nil
  D.spamDistanceSq, D.spamRadius, D.spamTargetReach, D.spamInFullRadius = nil, nil, nil, nil
  D.spamBallDistanceSq, D.spamOutsideRawRadius = nil, nil
  D.spamCooldownSource, D.spamCooldownReadable = nil, nil
  D.spamCooldownNativeRemainingMs, D.spamCooldownHeldRemainingMs, D.spamCooldownServerRemainingMs = nil, nil, nil
  D.spamThirdTarget, D.spamSwitchRadius = nil, nil
end

function Spam.stop(reason)
  local state, now = Spam.state, clock()
  local wasActive, cooldownAt, previousStamp = state.ability ~= nil, state.cooldownAt, state.stopStamp or -INF
  local windowExit = reason == "retarget-outside-window" or reason == "return-outside-window"
    or reason == "incoming-outside-window" or reason == "pending-window-expiring"
    or reason == "native-clash-ended" or reason == "ball-far" or reason == "clash-window-exhausted"
    or reason == "manifest-retarget" or reason == "flight-confirmation-timeout"
  AS.read(now)
  local observedStamp = finite(AS.stamp) and AS.stamp or -INF
  Game.closeTargetReceipt = nil
  Spam.reset()
  state.blocked = true
  state.stopStamp = max(previousStamp, observedStamp, windowExit and -INF or Game.server())
  if wasActive and not windowExit then D.spamRearmAt = now + 0.1 end
  S.spamStops = S.spamStops + 1
  D.spamming, D.inClash, D.spamStopReason = false, false, reason
  D.spamCooldownMs = cooldownAt and (now - cooldownAt) * 1000 or 0
  D.status = "spam encerrado: " .. reason
  Runtime.log("spam-stop", reason)
  return true
end

function Spam.playerDied(who)
  if mode ~= "match" or not Spam.state.ability or not who then return end
  if who == player then
    Spam.stop("owner-dead")
    return
  end
  if who.UserId ~= Spam.state.partnerId then return end
  AS.read(clock())
  Spam.stop("player-death")
  Spam.state.stopStamp, D.spamDeathUserId = max(Spam.state.stopStamp or -INF, Game.server()), who and who.UserId or nil
end

function Spam.stopMotor()
  Spam.state.nextAt, Spam.state.motorEpoch = nil, nil
end

function Spam.startMotor(a)
  D.spamNominalCps, D.spamEffectiveTargetCps = CONFIG.spamCps, CONFIG.spamCps
  D.spamInputMethod, D.spamMeasuredCps = "native Deflect", 0
  Spam.state.motorEpoch, Spam.state.nextAt = spamEpoch, clock()
  Spam.state.sampleAt, Spam.state.sampleAttempts = clock(), S.spamAttempts
end

function Spam.step(dt)
  local state = Spam.state
  if not running or busy or state.motorEpoch ~= spamEpoch or not state.ability then return end
  local now, interval = clock(), 1 / CONFIG.spamCps
  if D.spamGate == "hold" then
    state.nextAt = now
    return
  end
  local halfFrame = min(max(0, dt) * 0.5, interval * 0.5)
  if now + halfFrame < state.nextAt then return end
  state.nextAt = max(state.nextAt + interval, now + interval * 0.5)
  local ok, result = pcall(Game.deflect, state.ability)
  if not ok then
    S.transportErrors = S.transportErrors + 1
    Runtime.report(result)
    Spam.stop("runtime-error")
  elseif now - state.sampleAt >= 0.5 then
    D.spamMeasuredCps = (S.spamAttempts - state.sampleAttempts) / (now - state.sampleAt)
    state.sampleAt, state.sampleAttempts = now, S.spamAttempts
  end
end

function Spam.update(a, now)
  if Spam.state.ability and Spam.state.ability ~= a then Spam.stop("transport-unavailable") end
  local action, reason, entry = AS:decide(a, now)
  if action == "idle" then return false end
  if action == "stop" then
    if Spam.state.ability then Spam.stop(reason) end
    return false
  end
  if action == "start" then
    Game.closeTargetReceipt = nil
    Spam.reset()
    Spam.state.ability, Spam.state.partnerId, Spam.state.clickAt = a, entry.partner, now
    if entry.close then
      Spam.state.clashGraceStartedAt, Spam.state.nativeGraceStamp = entry.close.at, true
    end
    Game.bindDeflectCooldown(a)
    D.clashDetector = entry.close and "close-target-transition"
      or entry.demand and ("pressure:" .. entry.reason) or "confirmed-reciprocal-contact"
    D.spamAdmissionReason = "admitted"
    action, reason = AS.preflight(a, now)
    if action == "stop" then
      Spam.stop(reason)
      return false
    end
  end
  D.inClash, D.spamming = true, action == "run"
  if not D.transportReady and not Game.resolveTransport() then
    Spam.stop("transport-unavailable")
    return false
  end
  if Spam.state.motorEpoch ~= spamEpoch then Spam.startMotor(a) end
  D.status = action == "hold" and ("spam aguardando: " .. tostring(reason)) or "spam de clash local"
  return action == "run"
end

-- LIFECYCLE / DIAGNOSTICS: event wiring, readiness, shutdown and immutable updates.

Runtime.wake = function()
  queued = false
  if not running then
    return
  end
  if busy then
    -- Keep cancellation responsive to yielding callbacks.
    local ok, e = xpcall(AS.checkStop, debug.traceback)
    if not ok then
      if Spam.state.ability then Spam.stop("runtime-error") else Runtime.cancel() end
      Runtime.report(e)
    end
    pending = true
    return
  end
  busy = true
  local started = clock()
  -- Drain one pending update immediately without recursive entry or unbounded loops.
  local ok, e = xpcall(AP.evaluate, debug.traceback)
  if ok and pending and running then
    pending = false
    ok, e = xpcall(AP.evaluate, debug.traceback)
  end
  busy = false
  local elapsed = (clock() - started) * 1000
  D.lastEvaluationMs = elapsed
  D.maxEvaluationMs = max(D.maxEvaluationMs or 0, elapsed)
  if not ok then
    if Spam.state.ability then Spam.stop("runtime-error") else Runtime.cancel() end
    Runtime.report(e)
  end
  if pending then
    pending = false
    Runtime.queue()
  end
end

Runtime.stats = function(includeTrace)
  local out = table.clone(S)
  for key, value in pairs(D) do out[key] = value end
  out.running, out.mode = running, mode or "idle"
  out.pingMs, out.jitterMs, out.frameMs = ping * 1000, jitter * 1000, frame * 1000
  out.spent, out.snapshotTarget = active and active.spent or false, active and active.sample and active.sample.targetId
  if includeTrace then
    out.trace = {}
    for i = max(1, traceIndex - 159), traceIndex do out.trace[#out.trace + 1] = table.clone(trace[(i - 1) % 160 + 1]) end
  end
  return out
end

if type(env.AutoParryLabStop) == "function" then pcall(env.AutoParryLabStop) end
savedSwordSounds = player:GetAttribute("Setting_SwordSounds")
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
  Runtime.wake()
end))
Runtime.track(Tags:GetInstanceRemovedSignal(T.Tag):Connect(function(a)
  areas[a], feeds[a] = nil, nil
  Runtime.wake()
end))
Runtime.track(player.CharacterAdded:Connect(function()
  Game.resetMatch()
  local stamp = Game.server()
  match.floor, lockout, trainPending = stamp, 0, 0
  for a, f in pairs(feeds) do
    Game.trainReset(f, "character", a)
    f.floor = max(f.floor, stamp)
  end
  Runtime.wake()
end))
Runtime.track(workspace:GetAttributeChangedSignal("MatchStatus"):Connect(function()
  Game.resetMatch()
  Runtime.wake()
end))
for _, key in ipairs({ "LastParryAt", "LastParryBy", "LastParryTarget" }) do
  Runtime.track(workspace:GetAttributeChangedSignal(key):Connect(Game.invalidateClash))
end
-- Sample once at the target transition, never when the ball approaches later.
Game.closeTargetPrevious = workspace:GetAttribute("GameBallTarget")
Runtime.track(workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(function()
  local target, previous = workspace:GetAttribute("GameBallTarget"), Game.closeTargetPrevious
  Game.closeTargetPrevious = target
  if target ~= previous then
    Game.closeTargetReceipt = nil
    if running and not Spam.state.ability and target == uid and finite(previous)
      and previous ~= uid and previous ~= 0
      and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
      local b = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
      local char = player.Character
      local ownRoot = child(char, "HumanoidRootPart")
      local ballData = child(workspace, "BallData")
      if b and b:IsA("BasePart") and ownRoot and ownRoot:IsA("BasePart")
        and not (ballData and ballData:GetAttribute("Frozen") == true) then
        local distance = (b.Position - ownRoot.Position).Magnitude
        D.closeTargetObservedDistance = distance
        if distance <= CONFIG.closeTargetSpamDistance then
          Game.closeTargetReceipt = { at = clock(), stamp = Game.server(), ball = b,
            character = char, previousTarget = previous, distance = distance }
        end
      end
    end
  end
  -- Record each target transition even when several signals arrive before
  -- the deferred evaluator; otherwise a whole departure/return can disappear.
  if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
    Game.observeMatch()
  end
  Game.invalidateClash()
end))
Runtime.track(workspace:GetAttributeChangedSignal("ClashHits"):Connect(Runtime.queue))
Runtime.track(workspace:GetAttributeChangedSignal("ClashStartedAt"):Connect(Runtime.queue))
for _, key in ipairs({ "Lives", "DeflectRange", "AutoParry" }) do
  Runtime.track(player:GetAttributeChangedSignal(key):Connect(Game.invalidateClash))
end
Runtime.track(Run.Heartbeat:Connect(function(dt)
  -- wake() checks the exit gate before evaluation, including when busy.
  D.maxFrameMs = max(D.maxFrameMs or 0, dt * 1000)
  if dt >= 0.05 then S.frameStalls = (S.frameStalls or 0) + 1 end
  frame = frame * 0.8 + clamp(dt, 0.001, 0.1) * 0.2
  if clock() - lastPing >= 0.1 then
    local ok, e = pcall(Game.maintenance)
    if not ok then
      Runtime.report(e)
    end
  end
  Game.observeParry()
  Runtime.wake()
  local ok, err = pcall(Spam.step, dt)
  if not ok then
    Runtime.report(err)
    Spam.stop("runtime-error")
  end
end))

Runtime.track(Players.PlayerAdded:Connect(Game.watchDeaths))
Runtime.track(Players.PlayerRemoving:Connect(function(who)
  if Spam.state.ability and Spam.state.partnerId == who.UserId then
    Spam.stop("player-left")
    Spam.state.stopStamp = max(Spam.state.stopStamp or -INF, Game.server())
    Runtime.queue()
  end
  if AS.opponent == who then
    AS.opponent = nil
  end
  local state = deathWatches[who]
  if not state then
    return
  end
  for _, suffix in ipairs({ "character", "removed", "child", "died", "lives" }) do
    Runtime.bind(state.prefix .. suffix, nil)
  end
  deathWatches[who] = nil
end))
for _, who in ipairs(Players:GetPlayers()) do
  Game.watchDeaths(who)
end

-- startup
env.AutoParryLabDiagnostics, env.AutoParryLabStop, env.AutoParryLabStats = D, Runtime.stop, Runtime.stats
D.ready, D.phase, lastParry = true, "running", workspace:GetAttribute("LastParryAt")
Game.bindTraining()
Game.resolveTransport()
Game.requestModules()
do
  local stamp = "horario indisponivel"
  if loadedMarker == "AutoParryLabLoader:v2" and type(loadedCommitDate) == "string" then
    local ok, formatted = pcall(function()
      local date = DateTime.fromIsoDate(loadedCommitDate)
      return os.date("!%H:%M:%S", date.UnixTimestamp - 3 * 3600) .. " (UTC-3)"
    end)
    if ok then stamp = formatted end
  end
  print("[Auto Parry] Iniciado. | " .. stamp)

end

pcall(function()
  game:GetService("StarterGui"):SetCore("SendNotification", {
    Title = "Auto Parry", Text = "Iniciado com sucesso", Duration = 3,
  })
end)

-- Check the public commit feed instead of spending the REST API quota every
-- five seconds. A changed revision is fetched by immutable SHA and compiled
-- before the running instance is replaced.
do
  D.currentRevision, D.autoUpdateInterval = loadedRevision, CONFIG.autoUpdateInterval
  D.updateStatus = "waiting"
  local http = game:GetService("HttpService")
  local function updateError(detail)
    detail = tostring(detail)
    if detail ~= D.lastUpdateError then warn("[Auto Parry] Atualizacao: " .. detail) end
    D.lastUpdateError, D.updateStatus = detail, "retry"
  end
  Runtime.updater = task.spawn(function()
    while running do
      task.wait(CONFIG.autoUpdateInterval)
      if not running or env.AutoParryLabStop ~= Runtime.stop then return end
      if workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
        D.updateStatus = "deferred-match"
        continue
      end
      D.lastUpdateCheck = clock()
      local candidateRevision
      local ok, chunk, revision, date, source = pcall(function()
        local feedUrl = "https://github.com/Repp35/random-/commits/main.atom?_=" .. http:GenerateGUID(false)
        local feedText = game:HttpGet(feedUrl, true)
        local sha = feedText:match("Grit::Commit/(%x+)") or feedText:match("/commit/(%x+)")
        assert(type(sha) == "string" and #sha == 40, "Feed de commits indisponivel")
        local rejected = env.AutoParryLabFailedUpdate
        if sha == D.currentRevision or (type(rejected) == "table" and rejected.revision == sha) then
          return nil, sha
        end
        if workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
          return nil, nil
        end
        local text = game:HttpGet("https://raw.githubusercontent.com/Repp35/random-/" .. sha .. "/ap_lab.luau", true)
        assert(type(text) == "string" and #text > 0, "Versao vazia")
        if text == loadedSource then return nil, sha end
        if workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
          return nil, nil
        end
        candidateRevision = sha
        assert(type(loadstring) == "function", "loadstring indisponivel")
        local compiled, compileError = loadstring(text)
        assert(type(compiled) == "function", compileError or "Falha ao compilar atualizacao")
        return compiled, sha, feedText:match("<updated>(.-)</updated>"), text
      end)
      if not running or env.AutoParryLabStop ~= Runtime.stop then return end
      if workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
        D.updateStatus = "deferred-match"
        continue
      end
      if ok and not chunk and revision == nil then
        D.updateStatus = "deferred-match"
        continue
      end
      if not ok then
        if candidateRevision then
          env.AutoParryLabFailedUpdate = { revision = candidateRevision, error = tostring(chunk) }
        end
        updateError(chunk)
      elseif not chunk then
        local rejected = env.AutoParryLabFailedUpdate
        if type(rejected) == "table" and rejected.revision == revision then
          D.updateStatus = "rejected"
        else
          D.currentRevision, D.updateStatus, D.lastUpdateError = revision, "current", nil
        end
      else
        D.updateStatus = "applying"
        local applied, result = pcall(chunk, "AutoParryLabLoader:v2", date, revision, source)
        if applied and env.AutoParryLabStop ~= Runtime.stop and type(env.AutoParryLabStop) == "function" then
          env.AutoParryLabFailedUpdate = nil
          return
        end
        local detail = applied and "A nova versao nao iniciou" or tostring(result)
        env.AutoParryLabFailedUpdate = { revision = revision, error = detail }
        updateError(detail)
        if not running then
          if type(env.AutoParryLabStop) == "function" then pcall(env.AutoParryLabStop) end
savedSwordSounds = player:GetAttribute("Setting_SwordSounds")
if CONFIG.muteSwordSounds then
  Runtime.track(player:GetAttributeChangedSignal("Setting_SwordSounds"):Connect(Game.muteSwordAudio))
  Game.muteSwordAudio()
  for _, node in ipairs(workspace:GetChildren()) do
    local sound = node:IsA("BasePart") and node:FindFirstChildOfClass("Sound")
    if sound and sound:GetAttribute("SFXKind") == "SwordSounds" then sound:Stop() end
  end
end
          if type(loadedSource) == "string" then
            local restored, restoreError = pcall(function()
              local previous, compileError = loadstring(loadedSource)
              assert(type(previous) == "function", compileError)
              return previous("AutoParryLabLoader:v2", loadedCommitDate, loadedRevision, loadedSource)
            end)
            if not restored then updateError("Falha ao recuperar versao anterior: " .. tostring(restoreError)) end
          end
          return
        end
      end
    end
  end)
end

return Runtime.stop
end)()
