-- Auto Parry Lab | readable, centralized runtime; native game behavior preserved.

local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
local LOADER_MARKER = "AutoParryLabLoader:v2"
local function downloadLatest(currentRevision, currentSource, rejected)
  local http = game:GetService("HttpService")
  local feed = game:HttpGet("https://github.com/Repp35/random-/commits/main.atom?_=" .. http:GenerateGUID(false), true)
  local sha = feed:match("Grit::Commit/(%x+)") or feed:match("/commit/(%x+)")
  assert(sha and #sha == 40, "Feed de commits indisponivel")
  if sha == currentRevision or (type(rejected) == "table" and rejected.revision == sha) then return nil, sha end
  local source = game:HttpGet("https://raw.githubusercontent.com/Repp35/random-/" .. sha .. "/ap_lab.luau", true)
  assert(type(source) == "string" and #source > 0, "Versao vazia")
  if source == currentSource then return nil, sha end
  local chunk, err = loadstring(source)
  assert(type(chunk) == "function", err or "Falha ao compilar")
  return chunk, sha, feed:match("<updated>(.-)</updated>"), source
end

if loadedMarker ~= LOADER_MARKER then
  local ok, chunk, revision, date, source = pcall(downloadLatest)
  if ok then return chunk(LOADER_MARKER, date, revision, source) end
  warn("[Auto Parry] Loader indisponivel; usando copia local: " .. tostring(chunk))
end

-- configuration
local CONFIG = {
  autoSpamEnabled = false,
  autoUpdateInterval = 10,
  defaultCps = 50,
  nativeClickGap = 0.008,
  closeTargetSpamDistance = 5,
  closeReceiptAge = 0.15,
  muteSwordSounds = false,
  reduceCosmeticVFX = true,
  trainGap = 0.03,
  serverWindowAllowance = 0.15, -- Server noob allowance; never infer it from cooldown.
  maxFrameCompensation = 0.1,
  matchAge = 0.5,
  trainAge = 0.6,
  step = 1 / 128,
  radius = 8.5,
  maxRadius = 16,
  rallyAge = 2,
  naturalLead = 0.035,
  speedLead = 0.1,
  apWindowFactorMax = 0.85,
  clashRecent = 0.7,
  clashTargetAge = 1.75,
  clashActivationMaxDistance = 35,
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
  f.sample, f.seq, f.red, f.shot, f.spent, f.departureFloor, f.cache, f.forecast = nil, nil, nil, nil, false, nil, nil, nil
  table.clear(f.shots)
  f.incomingAt = nil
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
    if not shot.confirmed and now - shot.at <= 2 and (stamp and shot.stamp <= stamp + 0.02 or not stamp) then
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
local function returnFlight(f, old, s, id)
  if old and finite(s.flightId) and s.flightId ~= old.flightId then
    f.epoch, f.spent, f.shot = f.epoch + 1, false, nil
    return true
  end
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
  to.returning, to.returnTime = from.returning, from.returnTime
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
  if q.returning and not free and q.flight < q.returnTime then
    travel = min(travel, max(0, distance - 2) * dt / max(dt, q.returnTime - q.flight))
  end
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
local function predict(f, age, own, velocity, radius, horizon, h, apMotion, stationaryFuture, pathPlan)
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
  local movingHistory = (apMotion ~= nil or pathPlan ~= nil) and velocity.Magnitude > 0.01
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
      q.returning, q.returnTime = s.returning == true, s.returnTime or 0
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
  local earliest = pathPlan and pathPlan.earliest or 0
  -- For an outgoing flight, keep simulating a buffered block up to release.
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
  game:GetService("Players"),
  game:GetService("ReplicatedStorage"),
  game:GetService("RunService"),
  game:GetService("CollectionService")
local player = assert(Players.LocalPlayer, "Execute no cliente")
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
local D = { spamMotorReady = true, version = "9.1.0-WinterUpdate", phase = "loading", modules = {}, matchReady = false, trainingReady = false, access = accessState }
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
local Spam, AS, AP = { state = {} }, { dirty = true, parryClock = -INF }, {}
local spamEpoch = 0

local deathWatches = {}
local savedSwordSounds, savedWeaponVFX, savedShowAuras
local mutedVisuals = setmetatable({}, { __mode = "k" })

local specs = {
  { "aim", "Utils", "Utils", "FindClosestPlayerToCameraFromArray" },
  { "roster", "Gameplay/BGameMatch", "BGameMatch", "CGetAlivePlayers" },
  { "rep", "BallReplicator/BallReplicator", "BallReplicator", "Decode" },
  { "client", "ClientAbilities" },
  { "clientFeel", "BallReplicator/BallFeel", false, "IsInBlockRange" },
  { "illusions", "Gameplay/IllusionBalls", false, "Step" },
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

function Game.frozenUntil()
  local untilAt = player:GetAttribute("IllusionFrozenUntil")
  return finite(untilAt) and untilAt > Game.server() and untilAt or nil
end

function Game.windowAllowance()
  return workspace:GetAttribute("RankedServer") and 0 or CONFIG.serverWindowAllowance
end

function Game.oldFlight(id)
  local current = workspace:GetAttribute("GameBallFlight")
  if not finite(id) or not finite(current) then return false end
  local behind = (current - id) % 4294967296
  return behind > 0 and behind < 2147483648
end

function Runtime.log() end

function Runtime.report(e)
  S.errors = S.errors + 1
  D.lastError = tostring(e)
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
  if Game.restoreCosmeticVFX then Game.restoreCosmeticVFX() end
  D.ready, D.phase = false, "stopped"
  if env.AutoParryLabStop == Runtime.stop then
    env.AutoParryLabStop = nil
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

-- Cosmetic-only: native sword effect setting, attached sword emitters,
-- and the native aura and Resilience growth effects. Preserve the ring.
function Game.muteWeaponVFX()
  if running and CONFIG.reduceCosmeticVFX and player:GetAttribute("Setting_WeaponVFX") ~= false then
    player:SetAttribute("Setting_WeaponVFX", false)
  end
end

function Game.hideAuras()
  if running and CONFIG.reduceCosmeticVFX and workspace:GetAttribute("ShowAuras") ~= false then
    workspace:SetAttribute("ShowAuras", false)
  end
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
  if not CONFIG.reduceCosmeticVFX or not char then Runtime.bind(key, nil); return end
  local function inspect(node)
    if not running then return end
    local sword = char:FindFirstChild("Sword")
    if not sword then return end
    if node == sword then
      for _, effect in ipairs(sword:GetDescendants()) do Game.muteSwordVisual(effect) end
    elseif node:IsDescendantOf(sword) then
      Game.muteSwordVisual(node)
    end
  end
  Runtime.bind(key, char, char.DescendantAdded, inspect)
  for _, node in ipairs(char:GetChildren()) do inspect(node) end
end

function Game.restoreCosmeticVFX()
  if not CONFIG.reduceCosmeticVFX then return end
  if player:GetAttribute("Setting_WeaponVFX") == false then
    player:SetAttribute("Setting_WeaponVFX", savedWeaponVFX)
  end
  for node, enabled in pairs(mutedVisuals) do
    if node.Parent then node.Enabled = enabled end
  end
  if workspace:GetAttribute("ShowAuras") == false then
    workspace:SetAttribute("ShowAuras", savedShowAuras)
  end
  table.clear(mutedVisuals)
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
  for _, key in ipairs({ "rep", "client", "clientFeel", "game", "vectors", "feel", "bounds", "bounce", "deflectModule" }) do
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
    if Game.observedAbility ~= a then
      Game.bindPressObserver(a)
      Game.observedAbility = a
    end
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
    or not finite(s.flightId) or s.flightId % 1 ~= 0 or s.flightId < 0 or s.flightId > 4294967295
    or not finite(s.returnTime) or s.returnTime < 0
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
  if s.targetId == uid and (not old or old.targetId ~= uid) then
    D.targetPacketAt = clock()
  end
  S.packets, accepted[source] = S.packets + 1, (accepted[source] or 0) + 1
  local returned = returnFlight(match, old, match.sample, uid)
  if old and match.sample.teleported and not returned then
    match.epoch, match.spent, match.shot, match.forecast = match.epoch + 1, false, nil, nil
  end
  if returned or (old and match.sample.teleported) then
    if match.sample.targetId == uid then match.incomingAt = clock() end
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

function Game.matchMiss(nonfatal, lastDeflector, flightId)
  if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
    if Game.oldFlight(flightId) then return end
    local a = Game.blockAbility()
    AP.missReceipt = {
      ability = a, character = player.Character, at = clock(),
      flightStamp = match.sample and match.sample.serverTime or -INF,
      parryStamp = workspace:GetAttribute("LastParryAt"),
      source = "BallMiss", attempted = false, nonfatal = nonfatal == true,
      flightId = flightId,
    }
    D.missSource, D.missReceivedAt = "BallMiss", AP.missReceipt.at
    D.missNonfatal, D.missLastDeflector = nonfatal == true, lastDeflector
    S.misses = S.misses + 1
    match.spent = true
    AP.attempt = nil
    match.departureFloor = max(match.departureFloor or -INF, match.sample and match.sample.serverTime or -INF)
    D.missLockout = true
    Game.closeTargetReceipt = nil
    if Spam.state.ability then Spam.stop("confirmed-miss") end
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

Game.illusionShots = {}

function Game.illusionEvent(kind, value)
  if kind == "clear" then
    table.clear(Game.illusionShots)
  elseif kind == "end" then
    Game.illusionShots[value] = nil
  elseif kind == "spawn" and type(value) == "table" then
    local ownRoot = child(player.Character, "HumanoidRootPart")
    for _, shot in pairs(value) do
      if type(shot) == "table" and finite(shot.Id) and shot.Part == ownRoot and ownRoot
        and vector(shot.Origin) and vector(shot.Dir) and finite(shot.Speed) and shot.Speed > 0 then
        Game.illusionShots[shot.Id] = {
          Pos = shot.Origin, Dir = shot.Dir, Speed = shot.Speed, Age = 0,
          Part = ownRoot, at = clock() - min(ping, 1),
        }
      end
    end
  end
  Runtime.queue()
end

function Game.evaluateIllusions(a, now)
  if not Game.illusions or not a or not a:IsOwnerAlive() or AP:missed(a) then return false end
  local earliest, speed
  local radius = Game.range()
  for id, shot in pairs(Game.illusionShots) do
    if shot.Part ~= root or shot.Age >= Game.illusions.MAX_LIFE then
      Game.illusionShots[id] = nil
    else
      local elapsed = min(max(0, now - shot.at), Game.illusions.MAX_LIFE - shot.Age)
      local distance
      while elapsed > 0.000001 do
        local dt = min(CONFIG.step, elapsed)
        local _, separation = Game.illusions.Step(shot, root.Position, dt)
        distance = separation
        elapsed = elapsed - dt
      end
      shot.at = now
      local impact = distance and distance <= radius and 0 or nil
      local work, future = table.clone(shot), 0
      local lead = ping + CONFIG.naturalLead + Game.frameBudget()
      while not impact and future < min(1, lead + Game.frameBudget() * 2) do
        local dt = CONFIG.step
        future = future + dt
        local goal = root.Position + Game.rootVelocity() * min(future, 0.12)
        local _, separation = Game.illusions.Step(work, goal, dt)
        if separation <= radius then impact = future end
      end
      if impact and (not earliest or impact < earliest) then earliest, speed = impact, shot.Speed end
    end
  end
  D.illusionImpactMs = earliest and earliest * 1000 or nil
  if not earliest or not a:IsAvailable(true) or now < AP:clickReadyAt(a) then return false end
  local lead = ping + min(CONFIG.naturalLead + Game.frameBudget(), Game.deflectWindow(speed, false) * CONFIG.apWindowFactorMax)
  if earliest > lead then return false end
  local ok, sent = pcall(Game.deflect, a, "illusion")
  if not ok then Runtime.report(sent); return false end
  if not sent then return false end
  lastManual, lastManualClick = a.LastDeflectCallAt, Game.lastClientClick(a)
  S.calls, S.illusionCalls = S.calls + 1, (S.illusionCalls or 0) + 1
  D.status = "defesa de ilusao solicitada"
  return true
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
  Game.bindRemote("illusions", path(RS, "Remotes/IllusionShot"), Game.illusionEvent)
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
  local target, now, sample = workspace:GetAttribute("GameBallTarget"), clock(), match.sample
  local targeted = target == uid
  if target ~= lastTarget then
    lastTarget, lastEval = target, -INF
    if target == uid then
      D.targetObservedAt = now
      D.targetSignalId = (D.targetSignalId or 0) + 1
    end
    Runtime.cancel()
  end
  if not targeted and match.red == true then
    local stamp = workspace:GetAttribute("LastParryAt")
    if not finite(stamp) or workspace:GetAttribute("LastParryBy") ~= uid then
      stamp = sample and sample.targetId == uid and sample.serverTime or -INF
    end
    match.departureFloor = max(match.departureFloor or -INF, stamp)
  end
  if color(match, targeted, now) then
    S.newFlights, lastEval = S.newFlights + 1, -INF
    D.targetStateDelayMs = D.targetObservedAt and (clock() - D.targetObservedAt) * 1000 or nil
  end
  return targeted
end

function Game.readMatch()
  local b = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
  b = b and b:IsA("BasePart") and b or nil
  if b ~= ball then
    if ball and not finite(workspace:GetAttribute("GameBallTarget")) then
      match, lastHistory = feed(), nil
    end
    ball = b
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
  return s and stamp - s.serverTime >= -0.02 and stamp - s.serverTime <= Game.ageLimit("match") and now - s.receivedAt <= max(0.12, min(Game.frameBudget() * 3, 0.3))
end

function Game.rootVelocity()
  local v = root.AssemblyLinearVelocity
  return vector(v) and v or ZERO
end

Game.pressObservers = setmetatable({}, { __mode = "k" })

function Game.bindPressObserver(a)
  if Game.pressObservers[a] or type(a.SendPress) ~= "function" then return end
  Runtime.hook(a, "Deflect", function(self)
    -- The winter client no longer publishes PendingPressAt or predicts resets.
    -- Observe availability before Deflect changes the local cooldown.
    AP.nativePress = { ability = self, ready = self:IsAvailable(true), click = Game.lastClientClick(self) }
  end, function(self)
    if AP.nativePress and AP.nativePress.ability == self then AP.nativePress = nil end
  end)
  -- Re-evaluate after the native transition, outside the ability callback.
  -- This is only a wake-up for ordinary AP, never a spam exit condition.
  local function ready(self)
    if mode == "match" and not Spam.state.ability and self == Game.observedAbility
      and self:IsAvailable(true) then
      Runtime.queue()
    end
  end
  if type(a.OnCooldownStopped) == "function" then Runtime.hook(a, "OnCooldownStopped", nil, ready) end
  if type(a.SetCooldown) == "function" then Runtime.hook(a, "SetCooldown", nil, ready) end
  local original, own = a.SendPress, rawget(a, "SendPress")
  local function finish(self, value, ...)
    if running then
      if value == 1 then AP:observePress(self, clock()) end
      if value == 1 and Spam.state.ability == self then
        AS.notePress(self)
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
    return finish(self, value, original(self, value, ...))
  end
  hooks[#hooks + 1] = { object = a, method = "SendPress", original = own, wrapper = wrapper }
  a.SendPress = wrapper
  Game.pressObservers[a] = true
end

function Game.clickLimit()
  local limit = workspace:GetAttribute("CPS_LIMIT")
  return finite(limit) and max(0, floor(limit)) or CONFIG.defaultCps
end

function Game.resolveTransport()
  local a = Game.blockAbility()
  D.transportReady = a ~= nil and type(a.Deflect) == "function" and type(a.SendPress) == "function"
  if D.transportReady then Game.bindPressObserver(a) end
  D.matchTransport, D.requestedCps = "native Deflect", Game.clickLimit()
  return D.transportReady
end

function Game.lastClientClick(a)
  local q = a and a.ClickInstances
  return type(q) == "table" and q[#q] or nil
end

-- Respect native admission without changing its state, limits or transport.
function Game.nativePressGate(a, now)
  local last = a.LastDeflectCallAt
  if finite(last) and now - last < CONFIG.nativeClickGap then return "native-spacing" end
  local clicks = a.ClickInstances
  if type(clicks) ~= "table" then return "native-queue-unavailable" end
  if #clicks >= Game.clickLimit() then return "native-capacity" end
end

function AP:clickReadyAt(a)
  if not a then return (self.lastClickAt or -INF) + CONFIG.trainGap end
  return finite(a.LastDeflectCallAt) and a.LastDeflectCallAt + CONFIG.nativeClickGap or -INF
end

-- Only refresh a defense opened by ordinary AP for this exact flight.
-- A manual input, a parry or a change of target ends ownership.
function AP:canRefresh(f, a, now)
  local shot, window, s = f.shot, self.attempt, f.sample
  return a and shot and shot.autoCall and not shot.confirmed and shot.epoch == f.epoch
    and s and s.flightId == shot.flightId and s.targetId == uid and f.red == true
    and a.LastDeflectCallAt == shot.lastCall and not Spam.state.ability
    and window and window.ability == a and window.call == shot.autoCall
    and window.character == player.Character and now < window.untilAt
    and not a:IsAvailable(true)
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
    if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match)
      or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
    AP.missReceipt.attempted = true
    fierce:ActivateAndBlock()
    return true
  end
  if AP:missed(a) then return false end
  if origin == "illusion" then
    if not a:IsOwnerAlive() or not a:IsAvailable(true) then return false end
  elseif origin ~= "spam" and not AP:pressReady(a) then return false end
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
  a:Deflect()
  if origin ~= "spam" and D.decisionReadyAt then D.inputDelayMs = (clock() - D.decisionReadyAt) * 1000 end
  local current = Game.lastClientClick(a)
  local admitted = current ~= nil and current ~= previous
  if admitted and origin ~= "spam" then AP.lastClickAt = a.LastDeflectCallAt or clock() end
  return admitted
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
  AS:hit(position, by, clock())
  Runtime.queue()
end

-- The camera is a forecast. Replicated targets always take precedence.
function AS.roster()
  if Game.roster then
    local ok, list = pcall(Game.roster.CGetAlivePlayers, Game.roster)
    if ok and type(list) == "table" then return list end
  end
  local list = {}
  for _, who in ipairs(Players:GetPlayers()) do
    if Game.getData(who, "Lives", 0) > 0 and who:GetAttribute("Playing") ~= false then
      list[#list + 1] = who
    end
  end
  return list
end

function AS.manifest(caster)
  if not running or mode ~= "match" then return end
  -- The effect carries a CFrame, not an ID. Do not guess between stacked players.
  local id, best, nextBest = nil, INF, INF
  if typeof(caster) == "CFrame" then
    for _, who in ipairs(AS.roster()) do
      local part = child(who.Character, "HumanoidRootPart")
      if part then
        local d = (part.Position - caster.Position).Magnitude
        if d < best then
          nextBest, best, id = best, d, who.UserId
        elseif d < nextBest then nextBest = d end
      end
    end
  end
  if best > 6 or nextBest - best < 2 then id = nil end
  local now = clock()
  AS.pull = { id = id, sample = match.sample, untilAt = now + clamp(ping + 2 * jitter + 2 * Game.frameBudget(), 0.05, 0.18) }
  Game.invalidateClash()
end

function AS.pendingPull(now)
  local p = AS.pull
  if not p then return false end
  local s = match.sample
  if now >= p.untilAt or (s and s ~= p.sample and s.targetId == workspace:GetAttribute("GameBallTarget")
    and (not p.id or s.targetId == p.id or s.flightId ~= (p.sample and p.sample.flightId))) then
    AS.pull = nil
    return false
  end
  return true
end

function AS.pick(actor, part, camera, roster, teams, nearest)
  local origin, look
  if typeof(camera) == "CFrame" and vector(camera.Position) and vector(camera.LookVector)
    and camera.LookVector.Magnitude >= 0.5 then
    origin, look = camera.Position, camera.LookVector.Unit
    if (origin - part.Position).Magnitude > 64 then origin = part.Position end
  end
  if look and Game.aim and not nearest then
    local ok, chosen = pcall(Game.aim.FindClosestPlayerToCameraFromArray, Game.aim, actor, origin, look, roster, teams)
    if ok and chosen then return chosen.UserId end
  end
  local best, score = nil, -INF
  for _, who in ipairs(roster) do
    if who ~= actor and who:GetAttribute("IsCloaked") ~= true
      and (not teams or actor:GetAttribute("PlayerTeam") ~= who:GetAttribute("PlayerTeam")) then
      local other = child(who.Character, "HumanoidRootPart")
      if other then
        if who:GetAttribute("DarkSealed") == true then return who.UserId end
        local value
        if nearest then value = -(other.Position - part.Position).Magnitude
        elseif look then
          local delta = other.Position - origin
          if delta.Magnitude > 0.001 then value = look:Dot(delta.Unit) end
        end
        if value and value > score then best, score = who.UserId, value end
      end
    end
  end
  return best
end

function AS.route(who, other, now)
  if AS.pendingPull(now) then
    local caster = AS.pull.id
    if not caster or (caster ~= uid and caster ~= who.UserId) then return "manifest-redirect" end
    if workspace:GetAttribute("GameBallTarget") ~= caster then return "manifest-retarget" end
  end
  local cam = workspace.CurrentCamera
  local ownCamera = cam and cam.CFrame
  local theirCamera = who:GetAttribute("CamCFrame")
  local gamemode = workspace:GetAttribute("CurGamemode")
  local teams = gamemode == 1 or gamemode == 2
  local spatial = Game.client and Game.client.Abilities and Game.client.Abilities[28]
  local nearest = gamemode ~= 3 and spatial and finite(spatial.HitCounter) and finite(spatial.HitsRequired)
    and spatial.HitCounter >= spatial.HitsRequired - 1
  local r = AS.routeCache
  if r and r.who == who and r.own == ownCamera and r.remote == theirCamera
    and r.origin == root.Position and r.partner == other.Position and r.mode == gamemode
    and r.nearest == nearest then return r.reason end

  -- Require positive evidence for both directions. A seal forces only
  -- the return to its owner. The owner's own shot still needs a target.
  local roster = AS.roster()
  local mine = AS.pick(player, root, ownCamera, roster, teams, false)
  local theirs = AS.pick(who, other, theirCamera, roster, teams, false)
  local reason
  if not mine then reason = "local-aim-unconfirmed"
  elseif mine ~= who.UserId then reason = "local-redirect"
  elseif not theirs then reason = "opponent-aim-unconfirmed"
  elseif theirs ~= uid then reason = "opponent-redirect"
  elseif nearest and AS.pick(player, root, nil, roster, teams, true) ~= who.UserId then
    reason = "spatial-redirect"
  end
  AS.routeCache = { who = who, own = ownCamera, remote = theirCamera, reason = reason,
    origin = root.Position, partner = other.Position, mode = gamemode, nearest = nearest }
  return reason
end

function AS.routeChanged()
  AS.routeCache = nil
  if running and Spam.state.ability then
    local state = Spam.state
    if state.targetPlayer and state.targetRoot and root and root.Parent then
      local reason = AS.route(state.targetPlayer, state.targetRoot, clock())
      if reason then
        Spam.stop(reason)
        Runtime.queue()
      end
    end
  end
end

function AS.watchRoute(who)
  local camera = who and workspace.CurrentCamera
  Runtime.bind("spam-camera", camera, camera and camera:GetPropertyChangedSignal("CFrame"), AS.routeChanged)
  local remotePlayer = typeof(who) == "Instance" and who or nil
  Runtime.bind("spam-remote-camera", remotePlayer, remotePlayer and remotePlayer:GetAttributeChangedSignal("CamCFrame"), AS.routeChanged)
end

local gameEvents = {
  { "manifest", 9.318024238496386e76, AS.manifest },
  { "parry", 9.611859444202098e76, Game.parryConfirm },
  { "hit", 1.1338355046430509e76, Game.clashHit },
}

function Game.bindEvents()
  local folder = path(RS, "TS/GeneratedNetworkRemotes")
  for _, event in ipairs(gameEvents) do
    Game.bindRemote(event[1], child(folder, "RE_" .. tostring(event[2])), event[3])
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
      if Spam.state.ability then Game.invalidateClash() else Runtime.queue() end
    end
  end
end
Game.bindReaders = function()
  if not Game.rep then
    return
  end
  Game.bindEvents()
  local folder = child(RS, "Remotes")
  for name, callback in pairs(readers) do
    local r = child(folder, name) or (name == "BallSyncData" and Game.rep.remote or name == "BallSnapshot" and Game.rep.snapshotRemote)
    Game.bindRemote(name, r, callback)
  end
end

function Game.observeParry()
  local sample = match.sample
  local stamp = workspace:GetAttribute("LastParryAt")
  local by, target = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
  if not sample or not finite(stamp) or stamp == AS.observedStamp or not finite(by) or not finite(target)
    or by == target or sample.serverTime < stamp or sample.targetId ~= target
    or workspace:GetAttribute("GameBallTarget") ~= target then return end
  AS.observedStamp = stamp
  if by == uid then
    AS.consumeQueue(stamp, target, sample.flightId)
    lastParry = stamp
    if confirm(match, clock(), stamp) then S.confirmations = S.confirmations + 1 end
    match.departureFloor = max(match.departureFloor or -INF, stamp)
    AP.attempt, AP.missReceipt = nil, nil
  end
end

function Game.frameBudget()
  return min(CONFIG.maxFrameCompensation, max(frame, Game.lastFrame or frame))
end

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
    if D.matchReady then
      Game.bindReaders()
    end
  end
end

function Game.resetMatch()
  AS.routeCache, AS.pull = nil, nil
  AS.remoteMotion = nil
  AS.dash, AS.dashEnd = nil, nil
  table.clear(Game.illusionShots)
  Game.closeTargetReceipt = nil
  Game.closeTargetPrevious = workspace:GetAttribute("GameBallTarget")
  Spam.reset()
  AP.lastClickAt = nil
  AP.attempt, AP.missReceipt = nil, nil
  D.missLockout = false
  AS.dirty, AS.stamp, AS.parryClock = true, nil, -INF
  AS.by, AS.target, AS.observedStamp = nil, nil, nil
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
  for _, key in ipairs({ "DarkSealed", "IsCloaked", "PlayerTeam", "Playing" }) do
    Runtime.bind(prefix .. key, who, who:GetAttributeChangedSignal(key), AS.routeChanged)
  end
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
    Game.watchCosmeticVFX(char, prefix)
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
    AS.routeCache = nil
    if finite(lives) and finite(old) and old > 0 and lives < old then
      Spam.playerDied(who)
    end
  end)
  watchCharacter(who.Character)
end

-- AP: target-based timing, physical prediction and confirmed-miss recovery.

function AP.forecast(f, age, own, velocity, radius, horizon, helpers, movement, stationary)
  if f.sample.training then
    return predict(f, age, own, velocity, radius, horizon, helpers, movement, stationary)
  end
  local sample = f.sample
  if not sample.oldGrace then
    local _, clamped = helpers.bounds(sample.position, own)
    if not clamped then
      local span = min(1, age) + min(1, horizon)
      local speed = min(max(sample.speed, sample.maxSpeed), sample.speed + max(0, sample.accel) * span)
      local movementReach = (velocity.Magnitude + (movement and movement.Magnitude or 0)) * horizon
      local bounceReach = (sample.bouncesLeft or 0) > 0 and math.ceil(span / CONFIG.step) * 0.15 or 0
      if (sample.position - own).Magnitude > radius + speed * span + movementReach + bounceReach then return nil end
    end
  end
  if velocity.Magnitude > 0 or (movement and movement.Magnitude > 0) then
    return predict(f, age, own, velocity, radius, horizon, helpers, movement, stationary)
  end
  local cache = f.forecast
  if not cache or cache.sample ~= f.sample or cache.epoch ~= f.epoch or cache.own ~= own
    or cache.radius ~= radius or cache.helpers ~= helpers or age < cache.age
    or (cache.contact == nil and age + horizon > cache.untilAge) then
    local searched = min(1, horizon + 1 / 30)
    local impact = predict(f, age, own, velocity, radius, searched, helpers, movement, stationary)
    cache = cache or {}
    cache.sample, cache.epoch, cache.own, cache.radius, cache.helpers = f.sample, f.epoch, own, radius, helpers
    cache.age, cache.untilAge = age, age + searched
    cache.contact = impact and age + impact or nil
    f.forecast = cache
  end
  if cache.contact then
    local impact = max(0, cache.contact - age)
    if impact <= horizon then return impact end
  end
end

function AP:observePress(a, now)
  local call = a.LastDeflectCallAt
  if not finite(call) or (self.attempt and self.attempt.call == call) then return end
  local press = self.nativePress
  if not press or press.ability ~= a or Game.lastClientClick(a) == press.click then return end
  if not press.ready then return end
  -- A player can reopen block before the deferred recovery check runs.
  -- Retire the previous miss without dropping the newly opened window.
  if self:missed(a) then self:recover() end
  self.lastClickAt = call
  self.attempt = {
    ability = a, character = player.Character, call = call,
    untilAt = call + self:window(),
  }
end

function AP:missed(a)
  local receipt = self.missReceipt
  return receipt ~= nil and receipt.ability == a and receipt.character == player.Character
end

function AP:recover()
  self.missReceipt, D.missLockout = nil, false
  if match.shot and not match.shot.confirmed then release(match, match.shot) end
  if not match.shot then match.spent = false end
  lastEval = -INF
end

function AP:observeWindow(a, now)
  local receipt, window = self.missReceipt, self.attempt
  if receipt and (receipt.ability ~= a or receipt.character ~= player.Character or a:IsAvailable(true)) then
    self:recover()
  end
  if not window then return end
  if window.ability ~= a or window.character ~= player.Character then
    self.attempt = nil
    return
  end
  if a:IsAvailable(true) then
    self.attempt = nil
    if match.shot and not match.shot.confirmed then release(match, match.shot) end
    return
  end
  if now < window.untilAt then
    return
  end
  -- Allow the press/confirmation round trip to finish before classifying the lost window.
  if now < window.untilAt + Game.windowAllowance() + self:padding() then return end
  self.attempt = nil
  if self:missed(a) then return end
  self.missReceipt = {
    source = "window-expired", ability = a, character = player.Character,
    at = now, flightStamp = match.sample and match.sample.serverTime or -INF,
    attempted = false, nonfatal = true,
  }
  match.spent, D.missLockout, D.missSource = true, true, "window-expired"
  Game.closeTargetReceipt = nil
  if Spam.state.ability then Spam.stop("miss") end
end

function AP:retryAt(f, now)
  local shot = f.shot
  if not f.spent or not shot or shot.confirmed then return nil end
  if now < shot.expires then return shot.expires end
  release(f, shot)
  lastEval = -INF
  return nil
end

function AP:padding() return ping * 2 + jitter * 2 + max(Game.frameBudget() * 2, 0.035) end

function AP:window()
  local speed = Game.rep and Game.rep.syncData and Game.rep.syncData.Speed
  return Game.deflectWindow(finite(speed) and speed or (match.sample and match.sample.speed or Game.baseSpeed or 16))
end

function AP:reserve(at, stamp)
  local shot = reserve(match, at, stamp)
  shot.expires = at + self:window() + Game.windowAllowance() + self:padding()
  return shot
end

function Game.targetConfirmed(f, id)
  local s, rep = f and f.sample, Game.rep
  if workspace:GetAttribute("MatchStatus") ~= (Game.enum and Game.enum.InGame or 6)
    or workspace:GetAttribute("GameBallTarget") ~= id
    or not s or s.targetId ~= id or s.locked
    or not Game.fresh(s, clock(), Game.server()) then return false end
  local flightId = workspace:GetAttribute("GameBallFlight")
  if finite(flightId) and s.flightId ~= flightId then return false end
  if Game.frozenUntil() then return false end
  local lastParryAt = workspace:GetAttribute("LastParryAt")
  if (finite(lastParryAt) and s.serverTime < lastParryAt)
    or (id == uid and s.serverTime <= (f.departureFloor or -INF)) then return false end
  -- Do not send a defense while the native target state contradicts the packet.
  -- This is a per-attempt check, not a persistent admission lock.
  local sync = rep and rep.syncData
  if sync and (sync.Locked or (finite(sync.TargetPlayerID) and sync.TargetPlayerID ~= id)) then return false end
  local ballData = child(workspace, "BallData")
  return not (ballData and ballData:GetAttribute("Frozen") == true)
end

function AP:targetConfirmed(f)
  return Game.targetConfirmed(f, uid)
end

function AP:matchEarly(speed, radius, w, usable, factor)
  local base = mode == "training" and T.BaseSpeed or Game.baseSpeed
  local cap = mode == "training" and T.MaxSpeed or Game.maxSpeed
  local ratio = clamp((speed - base) / max(1, cap - base), 0, 1)
  local wanted = CONFIG.naturalLead + CONFIG.speedLead * ratio
  local early = factor and w * factor or wanted
  return min(usable, w * CONFIG.apWindowFactorMax, early), CONFIG.speedLead * ratio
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
  if w <= 0 then return 0 end
  local base = CONFIG.naturalLead
  local s = f.sample
  if not s or not root or s.locked or s.grace or s.possessed or AS.pendingPull(clock()) then
    return min(CONFIG.apWindowFactorMax, base / w)
  end
  local delta = root.Position - s.position
  local distance = delta.Magnitude
  local direction = s.predictDirection or s.direction
  if distance <= 0.01 or not vector(direction) or direction.Magnitude < 0.01 then
    return min(CONFIG.apWindowFactorMax, base / w)
  end
  -- Only the component approaching the player can justify an earlier block.
  local alignment = clamp(direction.Unit:Dot(delta.Unit), 0, 1)
  local closing = s.speed * alignment
  if s.returning and finite(s.flightTime) and s.returnTime > s.flightTime then
    closing = min(closing, max(0, distance - 2) / (s.returnTime - s.flightTime))
  end
  local urgency = clamp((closing - 150) / 300, 0, 1) * alignment
  local extra = min(0.025, Game.frameBudget() + 2 * jitter, 12 / max(1, s.speed))
  local early = base + urgency * min(extra, max(0, w - base - Game.uncertainty(false)))
  return min(CONFIG.apWindowFactorMax, early / w)
end

function AP:rescueEvidence(a, now)
  local receipt = self.missReceipt
  return self:missed(a) and not receipt.attempted and a:IsOwnerAlive()
    and (receipt.source == "window-expired" or receipt.nonfatal == true)
end

function AP:rescueDue(f, now)
  local s, stamp, predictionAt = f.sample, Game.server(), clock()
  local ballData = child(workspace, "BallData")
  local target = workspace:GetAttribute("GameBallTarget")
  if not self:targetConfirmed(f) then return false, nil end
  if not self:rescueEvidence(Game.blockAbility(), now) or not root or f.red ~= true or not s or s.targetId ~= uid
    or target ~= uid or s.locked
    or (s.speed <= 0 and not s.grace) or s.serverTime <= (f.departureFloor or -INF)
    or (ballData and ballData:GetAttribute("Frozen") == true) then
    return false, nil
  end
  if self.missReceipt.source == "BallMiss" and
    (s.receivedAt < self.missReceipt.at or s.serverTime <= self.missReceipt.flightStamp) then return false, nil end
  local age, limit = stamp - s.serverTime, Game.ageLimit("match")
  if age < -0.02 or age > limit or now - s.receivedAt > limit then return false, nil end
  local radius, w = Game.range(), Game.deflectWindow(s.speed, false)
  local uncertainty = Game.uncertainty(false)
  local early = self:matchEarly(s.speed, radius, w, max(0, w - uncertainty))
  early = min(max(0, w - uncertainty), w * CONFIG.apWindowFactorMax, early + Game.frameBudget())
  local lead = ping + early
  local impact = AP.forecast(f, age, root.Position, Game.rootVelocity(), radius, max(0.06, lead + max(Game.frameBudget() * 2, 0.035)), H)
  D.rescueImpactMs, D.rescueLeadMs = impact and impact * 1000 or nil, lead * 1000
  if not impact then return false, nil end
  local deadline = predictionAt + impact - lead
  return deadline <= clock() + 0.000001, deadline
end

function AP:pressReady(a)
  local reason
  if not running or not a or Game.blockAbility() ~= a or not a:IsOwnerAlive() then
    reason = "owner-unavailable"
  elseif self:missed(a) then
    reason = "miss"
  elseif not a:IsAvailable(true) and not self:canRefresh(match, a, clock()) then
    reason = "block-active-or-unavailable"
  elseif Game.frozenUntil() then
    reason = "illusion-frozen"
  elseif AS.pendingPull(clock()) and AS.pull.id ~= uid then
    reason = "manifest-redirect"
  elseif not self:targetConfirmed(match) then
    reason = "target-unconfirmed"
  end
  D.lastPressGateReason = reason
  return reason == nil
end

function AP.dispatch(f, a)
  if f.red ~= true or not running then return end
  local now, training = clock(), mode == "training"
  local refresh = not training and f.spent and AP:canRefresh(f, a, now)
  if f.spent and not refresh then return end
  local b = budgets[mode]
  local at
  if training then
    if not tap or not tap.Parent or not tap:IsA("BindableEvent") then
      return
    end
    at = max(now, b.last + CONFIG.trainGap, lockout, trainPending, AP:clickReadyAt(nil))
  else
    if f ~= match or Game.observeMatch() ~= true or not a or (type(a.IsOwnerAlive) == "function" and not a:IsOwnerAlive()) then
      return
    end
    if not AP:targetConfirmed(f) then
      D.status = "aguardando alvo confirmado"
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
  local shot = refresh and f.shot or (training and reserve(f, now, Game.server()) or AP:reserve(now, Game.server()))
  local ok, result, reason
  if training then
    ok, result, reason = pcall(Game.deflect, a)
    D.trainingTransport = "TouchTap"
    if ok and result then
      trainPending = now + T.MissCooldown
    end
  else
    ok, result, reason = pcall(Game.deflect, a)
  end
  if not ok then
    if not refresh then release(f, shot) end
    S.transportErrors = S.transportErrors + 1
    Runtime.report(result)
    return
  end
  if result == false then
    if not refresh then release(f, shot) end
    D.status = "defesa nao admitida"
    if reason == "ap-click-gap" or reason == "native-spacing" then
      Runtime.schedule(AP:clickReadyAt(training and nil or a))
    end
    return
  end
  if training then
    Game.record(b, now, false)
  else
    -- Additional native inputs share one reservation and its original deadline.
    if not refresh then
      shot.autoCall, shot.flightId = a.LastDeflectCallAt, f.sample.flightId
    end
    shot.lastCall = a.LastDeflectCallAt
    lastManual, lastAbility, lastManualClick = a.LastDeflectCallAt, a, Game.lastClientClick(a)
  end
  S.calls, D.status = S.calls + 1, "defesa solicitada"
  Runtime.log("press", mode)
  Runtime.cancel()
  if not training then
    Runtime.schedule(AP:clickReadyAt(a))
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
    AP.attempt, AP.missReceipt = nil, nil
    Spam.reset()
    Runtime.cancel()
    Runtime.log("mode", chosen or "idle")
  end
  if not mode then
    D.status = "idle"
    return
  end
  local f, a, red, refresh
  if mode == "match" then
    local history = Game.rep.history
    local s = history[#history]
    if s and s ~= lastHistory then
      lastHistory, S.matchPacketsSeen = s, (S.matchPacketsSeen or 0) + 1
      Game.acceptMatch(s, "history")
    end
    red = Game.readMatch()
    Game.observeParry()
    f, a = match, Game.blockAbility()
    local frozenUntil = Game.frozenUntil()
    if frozenUntil then
      if Spam.state.ability then Spam.stop("illusion-frozen") end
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
      local admitted = type(a.ClickInstances) ~= "table" or (click ~= nil and click ~= lastManualClick)
      lastManual, lastManualClick = t, click
      if admitted and t >= budgets.match.last and now - t <= 1 then
        local fromSpam = Spam.state.ability == a
        if not fromSpam then
          S.manualCalls = S.manualCalls + 1
        end
        Game.record(budgets.match, t, not fromSpam)
        local opened = AP.attempt and AP.attempt.ability == a and AP.attempt.call == t
        if opened and red and t >= (f.incomingAt or -INF) and not f.spent and f.sample and f.sample.targetId == uid then
          AP:reserve(t, Game.server() - max(0, now - t))
        end
      end
    end
    local recoveryAt
    if a then
      AP:observeWindow(a, now)
      if Game.evaluateIllusions(a, now) then return end
      if AP:missed(a) then
        if Spam.state.ability then Spam.stop("miss") end
        local receipt = AP.missReceipt
        local fierce = Game.client.Abilities[19]
        local deadline
        if AP:rescueEvidence(a, now) and type(fierce) == "table"
          and type(fierce.ActivateAndBlock) == "function" and fierce:IsOwnerAlive() and fierce:IsAvailable(false) then
          local due
          due, deadline = AP:rescueDue(f, now)
          if due then
            local ok, result = pcall(Game.deflect, a, "fierce", fierce)
            D.rescueLastAttemptAt, D.rescueLastRequested = clock(), ok and result == true
            if not ok then Runtime.report(result) end
          end
        end
        active, D.spamming = f, false
        AP.pause(receipt.attempted and "deflexo feroz solicitado" or "janela perdida; aguardando recuperacao", deadline)
        return
      end
      recoveryAt = AP:retryAt(f, now)
    end
    active = f
    if Spam.update(a, now) then return end
    if f.spent then
      refresh = AP:canRefresh(f, a, now)
      if not refresh then
        AP.pause("aguardando resultado da defesa", recoveryAt)
        return
      end
      local due = AP:clickReadyAt(a)
      if now < due then
        Runtime.schedule(due)
        return
      end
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
  if f.red ~= true or (f.spent and not refresh) or not s or s.locked then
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
  lastEval, lastSample, lastEpoch = now, s, f.epoch
  local radius, w = s.training and T.DeflectDistance or Game.range(), Game.deflectWindow(s.speed, s.training)
  local uncertainty = Game.uncertainty(s.training)
  local usable = max(0, w - uncertainty)
  local factor = not s.training and AP:flightWindowFactor(f, w) or nil
  local early, speedLead = AP:matchEarly(s.speed, radius, w, usable, factor)
  D.apWindowFactor, D.apWindowFactorEpoch = factor, f.epoch
  D.speedLeadMs, D.windowMs = (s.training and speedLead or 0) * 1000, w * 1000
  local own, velocity, apMotion = root.Position, Game.rootVelocity(), nil
  if not s.training then
    local retreat
    apMotion, retreat = AP:apMovement(s, own, velocity)
    D.apRetreating, D.apMovementSpeed = retreat, apMotion.Magnitude
    if retreat then
      -- Keep the normal early timing cap during retreat.
      local normalEarly = AP:matchEarly(s.speed, radius, w, max(0, w - uncertainty), factor)
      early = min(early, normalEarly)
    end
    D.earlyMs = early * 1000
  end
  -- Training keeps its original timing. In matches, the scheduled deadline
  -- already accounts for the next evaluation: do not advance by a full frame.
  if s.training then
    early = min(usable, w * CONFIG.apWindowFactorMax, early + Game.frameBudget())
  end
  local lead, start = ping + early, clock()
  D.earlyMs = early * 1000
  S.evaluations = S.evaluations + 1
  local horizon = min(1, max(0.06, lead + Game.frameBudget() * 2))
  local impact
  if s.training then
    impact = AP.forecast(f, age, own, velocity, radius, horizon, H)
  else
    -- Both simulations start at the same current player position and reconstruct
    -- the same elapsed ball trajectory. Only their future player paths differ.
    -- A movement prediction may delay a click, never advance it.
    local stationary = AP.forecast(f, age, own, velocity, radius, horizon, H, apMotion, true)
    local moving
    if stationary == 0 or (apMotion == ZERO and velocity.Y == 0) then
      -- Both trajectories already touch, or their future player paths coincide.
      moving = stationary
    elseif stationary ~= nil then
      moving = AP.forecast(f, age, own, velocity, radius, horizon, H, apMotion)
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
    D.decisionReadyAt = clock()
    AP.dispatch(f, a)
  else
    D.status = "defesa agendada"
    Runtime.schedule(deadline)
  end
end

-- AS: independent activation proposals; shared validation and binary lifecycle.

function AS:forget()
  self.lastHit, self.entry = nil, nil
  self.ownAt = nil
end

function AS:hit(position, by, now)
  if not finite(by) or not vector(position) then
    return
  end
  if by == uid then
    self.ownAt = now
  end
  local previous = self.lastHit
  local lifetime = min(CONFIG.clashRecent, max(0.2, ping * 2 + Game.frameBudget() * 2 + jitter * 2))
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
  AS.by, AS.target = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
  if stamp ~= AS.stamp then
    AS.stamp = stamp
    AS.parryClock = finite(stamp) and now - (Game.server() - stamp) or -INF
  end
end

function AS.nativePartner()
  if not Game.game or not Game.game:IsInClash(player) then return nil end
  local by = workspace:GetAttribute("LastParryBy")
  local target = workspace:GetAttribute("LastParryTarget")
  if by == uid then return target end
  if target == uid then return by end
end

-- ReturnTime is per flight and already includes the curve adjustment.
function AS.returnLeft(s, age)
  if not s.returning or not finite(s.flightTime) or not finite(s.returnTime) then return 0 end
  return max(0, s.returnTime - s.flightTime - max(0, age))
end

function AS.windowLead(a, now)
  local w = Game.deflectWindow(match.sample.speed, false)
  local margin = max(CONFIG.step, Game.frameBudget() * 0.5) + min(jitter * 2, 0.05)
  if w <= margin then return end
  local attempt = AP.attempt
  local remaining = attempt and attempt.ability == a and min(w, attempt.untilAt - now) or w
  local cps = Game.clickLimit()
  if cps <= 0 then return end
  local lead = ping + jitter * 2 + Game.frameBudget() * 2 + max(1 / cps, CONFIG.nativeClickGap)
  local limit = max(0, ping + remaining - margin)
  return min(lead, limit), limit
end

function AS.closeEntry(_, now, target)
  local close = Game.closeTargetReceipt
  if target == uid and close and now - close.at <= CONFIG.closeReceiptAge + AP:padding()
    and close.ball == ball and close.character == player.Character then
    return { partner = close.previousTarget, reason = "close-target-transition", reach = CONFIG.closeTargetSpamDistance }
  end
end

function AS.activationReach(ownRange, otherRange)
  local fullRadius = ownRange + otherRange + H.kill
  return min(CONFIG.clashActivationMaxDistance, fullRadius), fullRadius
end

function AS.reciprocalEntry(_, now, target, partner)
  if target ~= uid or AS.by ~= partner or AS.target ~= uid then return end
  local entry = AS.entry
  local paired = entry and entry.partner == partner and AS.ownAt
    and now - entry.at <= entry.lifetime and now - AS.ownAt <= CONFIG.clashTargetAge
  -- MarkParry increments the counter only for a return by the same pair.
  local hits = workspace:GetAttribute("ClashHits")
  if not paired and not (finite(hits) and hits >= 2) then return end
  if not finite(AS.stamp) or now - AS.parryClock < -0.02
    or now - AS.parryClock > CONFIG.clashTargetAge then return end
  return { partner = partner, reason = "confirmed-reciprocal-contact" }
end

AS.activationGates = { AS.closeEntry, AS.reciprocalEntry }

function AS.flightExit(_, now, context)
  local s, stamp, target = context.sample, context.stamp, context.target
  local lastParryAt = workspace:GetAttribute("LastParryAt")
  local uncertain
  D.spamExitUncertain = nil
  if not Game.fresh(s, now, stamp) then
    uncertain = "flight-stale"
  elseif finite(workspace:GetAttribute("GameBallFlight")) and s.flightId ~= workspace:GetAttribute("GameBallFlight") then
    uncertain = "flight-id-transition"
  elseif finite(lastParryAt) and s.serverTime < lastParryAt then
    uncertain = "flight-before-latest-parry"
  elseif s.targetId ~= target then
    uncertain = (s.targetId == uid or s.targetId == Spam.state.partnerId)
      and "flight-target-transition" or "exchange-changed"
  elseif s.locked or (s.possessed and not s.grace) or not finite(s.speed) or s.speed <= 0 then
    uncertain = "flight-unavailable"
  else
    local sync = Game.rep and Game.rep.syncData
    if sync and sync.Locked then
      uncertain = "flight-unavailable"
    elseif sync and finite(sync.TargetPlayerID) and sync.TargetPlayerID ~= target then
      local id = sync.TargetPlayerID
      uncertain = (id == uid or id == Spam.state.partnerId) and "flight-target-transition" or "exchange-changed"
    end
  end
  if uncertain then
    D.spamExitUncertain = uncertain
    return uncertain
  end
end

-- Track the start even when a dash precedes Auto Spam admission.
function AS.trackDash(now)
  local abilities = Game.client and Game.client.Abilities
  local wind = abilities and abilities[22]
  if type(wind) == "table" and wind.Dashing and finite(wind.DashTime) and finite(wind.DashTime2) then
    if AS.dash ~= wind then
      AS.dash, AS.dashEnd = wind, now + wind.DashTime + wind.DashTime2
    end
    -- Wind Dash can change direction after launch. Use the current physics
    -- velocity and project only a short interval before sampling it again.
    return wind, clamp(AS.dashEnd - now, 0, 0.12), Game.rootVelocity()
  end
  local dash = abilities and abilities[2]
  if type(dash) ~= "table" or not dash.Dashing or not finite(dash.DashTime)
    or not finite(dash.DashSpeed) or not vector(dash.MoveDir) then
    AS.dash, AS.dashEnd = nil, nil
    return
  end
  if AS.dash ~= dash then
    AS.dash, AS.dashEnd = dash, now + dash.DashTime
  end
  return dash, max(0, AS.dashEnd - now)
end

-- Remote players expose replicated physics, not their local dash timer.
-- Record the first fast sample per character; never restart it on each click.
function AS.walkHorizon()
  return clamp(ping + min(0.05, 2 * jitter), 0.12, 0.25)
end

function AS.opponentMotion(other, now)
  local velocity = other.AssemblyLinearVelocity
  if not vector(velocity) then velocity = ZERO end
  local tracker = AS.remoteMotion
  if not tracker or tracker.root ~= other then
    tracker = { root = other }
    AS.remoteMotion = tracker
  end
  local abilities = Game.client and Game.client.Abilities
  local base = abilities and abilities[2]
  local speed = base and base.DashSpeed or 120
  local duration = base and base.DashTime or 0.2
  if velocity.Magnitude >= speed * 0.5 then
    if velocity.Magnitude > speed * 1.08 then tracker.nonstandard = true end
    tracker.untilAt = tracker.untilAt or now + duration
    local left = tracker.untilAt - now
    -- A sustained high speed beyond a standard dash is still motion.
    return velocity, left > 0 and left or min(0.12, Game.frameBudget() * 2), true
  end
  tracker.untilAt, tracker.nonstandard = nil, nil
  return velocity, AS.walkHorizon(), false
end

-- Only a real native input during an open block can be queued. The server
-- keeps the last press, but more recent local inputs may still be in transit.
function AS.notePress(a)
  local state, press, attempt = Spam.state, AP.nativePress, AP.attempt
  if not press or press.ability ~= a then return end
  if press.ready then
    state.queue, state.coverUntil = nil, nil
    return
  end
  local s = match.sample
  if not attempt or attempt.ability ~= a or not s or s.targetId ~= uid
    or not finite(a.LastDeflectCallAt) or a.LastDeflectCallAt >= attempt.untilAt then return end
  local q = state.queue
  if not q or q.flight ~= s.flightId then
    q = { flight = s.flightId }
    state.queue = q
  end
  local arrival = Game.server() + ping
  if #q >= 128 then table.remove(q, 1) end
  q[#q + 1] = arrival
end

function AS.consumeQueue(stamp, target, flight)
  local state = Spam.state
  local q = state.queue
  state.coverUntil = nil
  if not q or not finite(q.flight) or q.flight == flight then return end
  state.queue = nil
  if not state.ability or target ~= state.partnerId or (q.flight + 1) % 4294967296 ~= flight then return end
  local uncertainty = min(0.05, jitter * 2)
  for i = #q, 1, -1 do
    if q[i] + uncertainty <= stamp then
      -- OnParried subtracts the age of the press, not the time since parry.
      local expiry = q[i] - uncertainty + Game.deflectWindow(match.sample.speed, false)
      if expiry > stamp then
        state.coverUntil = expiry
        state.coverFlight = (flight + 1) % 4294967296
      end
      break
    end
  end
end

function AS.clashExit()
  local partner = AS.nativePartner()
  if not partner then return "native-clash-ended" end
  if partner ~= Spam.state.partnerId then return "exchange-changed" end
end

-- Both entry and exit use the same projected hitbox and packet arrival.
function AS.localPlan(plan, velocity, now)
  local dash, left, controlled = AS.trackDash(now)
  plan.velocity = controlled or (dash and dash.MoveDir * dash.DashSpeed or velocity)
  plan.duration = dash and left or AS.walkHorizon()
  plan.earliest = ping
  return dash
end

function AS.outsideClash(delta, plan, velocity, duration, t)
  local offset = delta + plan.velocity * min(plan.duration, t) - velocity * min(duration, t)
  return offset:Dot(offset) > CONFIG.clashActivationMaxDistance ^ 2
end

-- Forecast IsInClash at receipt, independently of the click interval.
function AS.arrivalRisk(stamp, target, other, plan, velocity, duration)
  local horizon = ping + min(0.05, 2 * jitter)
  local last = workspace:GetAttribute("LastParryAt")
  if finite(last) then
    local limit = target == workspace:GetAttribute("LastParryTarget") and 2.5 or 1
    if stamp + horizon - last > limit then return "clash-expiring" end
  end
  local delta = root.Position - other.Position
  if AS.outsideClash(delta, plan, velocity, duration, horizon)
    or (plan.duration < horizon and AS.outsideClash(delta, plan, velocity, duration, plan.duration))
    or (duration < horizon and AS.outsideClash(delta, plan, velocity, duration, duration)) then
    return "leaving-clash-before-arrival"
  end
end

function AS.missExit(a, now, context)
  local s, other = context.sample, context.other
  local age = max(0, context.stamp - s.serverTime)
  local margin = max(CONFIG.step, Game.frameBudget() * 0.5) + min(jitter * 2, 0.05)
  local own, velocity = root.Position, Game.rootVelocity()
  local remoteVelocity, remoteTime, remoteDash = AS.opponentMotion(other, now)
  local plan = context.plan
  local dash = AS.localPlan(plan, velocity, now)
  local risk = AS.arrivalRisk(context.stamp, context.target, other, plan, remoteVelocity, remoteTime)
  if risk then
    D.projectedBlockCooldownMs = 1450
    return risk
  end
  local speedAtReceipt = min(max(s.speed, s.maxSpeed), max(0, s.speed + s.accel * (age + ping)))
  local window = Game.deflectWindow(speedAtReceipt, false)
  local gameBall = Game.game
  D.projectedBlockCooldownMs = type(gameBall.GetClashBlockCooldown) == "function"
    and 1000 * min(window, gameBall:GetClashBlockCooldown(speedAtReceipt)) or nil
  local attempt = AP.attempt
  if attempt and attempt.ability == a then
    window = min(window, attempt.untilAt - now)
  end
  if window <= margin then return "window-will-expire" end
  local deadline = min(1, ping + window - margin)
  -- An estimated carry-over may cover contact before the next press arrives.
  -- Never extend a window, ignore a redirect, or bridge a gap in coverage.
  local state = Spam.state
  if context.target == uid and state.coverUntil and state.coverFlight == s.flightId
    and state.coverUntil >= context.stamp + ping + margin then
    plan.earliest = 0
  end
  local radius = Game.range()
  local impact
  if context.target == uid then
    -- Evaluate the moving hitbox from packet arrival through window expiry.
    impact = predict(match, age, own, velocity, radius, deadline, H, nil, false, plan)
    if not impact then return dash and "dash-outside-window" or "incoming-outside-window" end
  else
    -- An opponent can buffer a block, but the return cannot start until
    -- the current flight is released. Estimate the next flight separately.
    local opponentRange = Game.range(context.who)
    local speed = max(1, s.speed + max(0, s.accel) * (age + deadline))
    speed = min(speed, max(1, s.speed, s.maxSpeed))
    local remote = context.remote
    remote.velocity, remote.duration, remote.earliest = remoteVelocity, remoteTime, 0
    remote.release = AS.returnLeft(s, age)
    if remote.release > deadline then return "return-outside-window" end
    local travel = predict(match, age, other.Position, remoteVelocity, opponentRange, deadline, H, nil, false, remote)
    if not travel then return remoteDash and "opponent-dash-outside-window" or "opponent-outside-window" end
    local turn = travel
    local turnPosition = other.Position + remoteVelocity * min(turn, remoteTime)
    -- The native return caps travel to (distance - 2) over ReturnTime.
    -- Estimate time to enter range, not time to finish the entire flight.
    local returnTime = s.returnTime or 0
    if type(Game.game.GetClashReturn) == "function" then
      local future = own + plan.velocity * min(turn, plan.duration)
      local offset, approach = future - turnPosition, future - remote.contact
      local look
      if context.who and approach.Magnitude > 3 and approach:Dot(offset) > 0
        and not s.possessed and (s.bouncesLeft or 0) == 0 then
        local camera = context.who:GetAttribute("CamCFrame")
        if typeof(camera) == "CFrame" then look = camera.LookVector end
      end
      returnTime = Game.game:GetClashReturn(offset, look)
    end
    impact = turn
    for _ = 1, 3 do
      local future = own + plan.velocity * min(impact, plan.duration)
      local gap = max(0, (future - remote.contact).Magnitude - radius)
      local fraction = gap / max(0.01, gap + radius - 2)
      impact = turn + max(gap / speed, returnTime * fraction)
    end
    if impact > deadline then return dash and "dash-outside-window" or "return-outside-window" end
  end
  if dash or remoteDash then
    local at = max(ping, impact, AS.returnLeft(s, age))
    -- Relative motion is linear between the two dash end times.
    local delta = own - other.Position
    if AS.outsideClash(delta, plan, remoteVelocity, remoteTime, at)
      or (plan.duration < at and AS.outsideClash(delta, plan, remoteVelocity, remoteTime, plan.duration))
      or (remoteTime < at and AS.outsideClash(delta, plan, remoteVelocity, remoteTime, remoteTime)) then
      return "dash-leaving-clash"
    end
  end
end

AS.deactivationGates = { AS.clashExit, AS.flightExit, AS.missExit }
AS.exitContext = { plan = {}, remote = {} }

function AS.exitReason(a, now)
  now = now or clock()
  -- Common validation and one shared snapshot, just as for activation.
  if mode ~= "match" then return "match-ended" end
  if not root or not root.Parent or root.Parent ~= player.Character
    or not humanoid or humanoid.Parent ~= player.Character or humanoid.Health <= 0 or not a:IsOwnerAlive() then
    return "owner-dead"
  end
  local lives = Game.getData(player, "Lives", nil)
  if finite(lives) and lives <= 0 then return "owner-dead" end
  if Game.blockAbility() ~= a or not H or not Game.game then return "transport-unavailable" end
  if workspace:GetAttribute("MatchStatus") ~= (Game.enum and Game.enum.InGame or 6) then
    return "match-ended"
  end
  if not ball or not ball.Parent or not ball:IsA("BasePart") then return "ball-unavailable" end
  local currentBall = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
  if currentBall ~= ball then return "ball-unavailable" end
  local ballData = child(workspace, "BallData")
  if ballData and ballData:GetAttribute("Frozen") == true then return "ball-frozen" end
  if AP:missed(a) then return "confirmed-miss" end
  if Game.frozenUntil() then return "illusion-frozen" end
  local target = workspace:GetAttribute("GameBallTarget")
  if target ~= uid and target ~= Spam.state.partnerId then
    return "exchange-changed"
  end
  local who, other, unavailable = Game.liveOpponent(Spam.state.partnerId, Spam.state.targetId == Spam.state.partnerId and Spam.state.targetPlayer or nil)
  if not who then return unavailable end
  if Spam.state.targetCharacter and Spam.state.targetCharacter ~= who.Character then return "player-unavailable" end
  Spam.state.targetId, Spam.state.targetPlayer, Spam.state.targetCharacter, Spam.state.targetRoot = Spam.state.partnerId, who, who.Character, other
  local redirect = AS.route(who, other, now)
  if redirect then return redirect end
  local context = AS.exitContext
  context.sample, context.stamp, context.target = match.sample, Game.server(), target
  context.who, context.other = who, other
  for _, gate in ipairs(AS.deactivationGates) do
    local reason = gate(a, now, context)
    if reason then return reason end
  end
end

function AS.checkStop(now)
  local a = Spam.state.ability
  if not a then return false end
  local action, reason = AS.preflight(a, now or clock())
  if action == "stop" then
    Spam.stop(reason)
    Runtime.queue()
    return true
  end
  D.spamming = action == "run"
  return action ~= "run"
end

function AS.preflight(a, now)
  local reason = AS.exitReason(a, now)
  -- Replicated attributes may arrive before the matching snapshot.
  -- Never click during a mismatch. A stale snapshot still ends the exchange.
  if reason == "flight-id-transition" or reason == "flight-before-latest-parry"
    or reason == "flight-target-transition" then
    Spam.state.waitSince = Spam.state.waitSince or now
    if now - Spam.state.waitSince < max(0.12, Game.frameBudget() * 3) then
      D.spamGate, D.spamGateReason = "wait", reason
      return "wait", reason
    end
  end
  Spam.state.waitSince = nil
  D.spamGate, D.spamGateReason = reason and "stop" or "run", reason
  return reason and "stop" or "run", reason
end

-- Only the standard dash may advance admission. Remote dash identity is
-- inferred from its replicated speed, direction and remaining burst time.
function AS.dashLead(delta, reach, plan, dash, velocity, duration, fast, now)
  local abilities = Game.client and Game.client.Abilities
  local base = abilities and abilities[2]
  if dash and dash ~= base then return end
  local speed = base and base.DashSpeed or 120
  local tracker = AS.remoteMotion
  if fast and (not tracker or tracker.nonstandard or not tracker.untilAt or tracker.untilAt <= now
    or velocity.Magnitude < speed * 0.85 or velocity.Magnitude > speed * 1.08) then return end
  if not dash and not fast then return end
  local distance = delta.Magnitude
  if distance <= 0.01 or distance > CONFIG.clashActivationMaxDistance then return end
  local toward = delta.Unit
  local ownIn = dash and plan.duration > 0 and -plan.velocity:Dot(toward) or 0
  local otherIn = fast and velocity:Dot(toward) or 0
  local closing = (velocity - plan.velocity):Dot(toward)
  if max(ownIn, otherIn) < speed * 0.7 or closing < speed * 0.5 then return end
  local frame = min(0.02, Game.frameBudget())
  local extra = frame * min(1, closing / speed)
  local t = ping + extra
  local projected = delta + plan.velocity * min(plan.duration, t) - velocity * min(duration, t)
  -- No fixed radius bonus. Reject glancing trajectories and overshoots.
  if projected.Magnitude >= distance or projected.Magnitude > reach or projected:Dot(delta) <= 0 then return end
  return extra
end

function AS:admit(a, now)
  local function reject(reason)
    D.spamAdmissionReason = reason
    return false
  end
  if not a or not a:IsOwnerAlive() then return reject("transport-unavailable") end
  if AP:missed(a) then return reject("miss") end
  local target, s = workspace:GetAttribute("GameBallTarget"), match.sample
  if not root or not H or not s or not finite(target) or target == 0 or not Game.targetConfirmed(match, target) then
    return reject("await-current-flight")
  end
  if (s.possessed and not s.grace) or (s.speed <= 0 and not s.grace) then return reject("flight-unavailable") end
  if target ~= uid then return reject("await-incoming") end
  local partner = AS.nativePartner()
  if not finite(partner) or partner == uid or partner == 0 then return reject("no-native-clash") end
  AS.read(now)
  if AS.by ~= partner or AS.target ~= uid then return reject("await-return") end
  local entry
  for _, gate in ipairs(self.activationGates) do
    local candidate = gate(a, now, target, partner)
    if candidate and candidate.partner == partner then entry = candidate break end
  end
  if not entry then return reject("activation-not-ready") end
  local who, other = Game.liveOpponent(partner)
  if not who then return reject("player-unavailable") end
  -- Shared by closeEntry and reciprocalEntry, regardless of distance.
  AS.routeCache = nil
  local redirect = AS.route(who, other, now)
  if redirect then return reject(redirect) end
  local radius = Game.range()
  local reach = AS.activationReach(radius, Game.range(who))
  local delta = root.Position - other.Position
  local outside = delta.Magnitude > reach
  local lead, limit = AS.windowLead(a, now)
  local age = max(0, Game.server() - s.serverTime)
  -- A block can be buffered while the ball is still returning.
  -- Time admission by contact, not by the later release of the return.
  if not lead or lead <= 0 then return reject("await-return-window") end
  local velocity, plan = Game.rootVelocity(), AS.exitContext.plan
  local dash = AS.localPlan(plan, velocity, now)
  local remoteVelocity, remoteTime, fast = AS.opponentMotion(other, now)
  local extra = AS.dashLead(delta, reach, plan, dash, remoteVelocity, remoteTime, fast, now)
  if outside and not extra then return reject("activation-outside-radius") end
  local risk = AS.arrivalRisk(Game.server(), target, other, plan, remoteVelocity, remoteTime)
  if risk then return reject(risk) end
  local horizon = extra and min(limit, lead + extra) or lead
  local impact = predict(match, age, root.Position, velocity, radius, horizon, H, nil, false, plan)
  if not impact or impact > horizon then return reject("await-contact") end
  if outside or impact > lead then
    local release = max(impact, AS.returnLeft(s, age))
    for _, t in ipairs({ impact, release }) do
      local gap = delta + plan.velocity * min(plan.duration, t) - remoteVelocity * min(remoteTime, t)
      if gap.Magnitude > reach or gap:Dot(delta) <= 0 then return reject("dash-not-converging") end
    end
    D.spamDashAdvanceMs = max(0, impact - lead) * 1000
  else
    D.spamDashAdvanceMs = nil
  end
  D.spamEntryGate, D.spamEntryImpactMs, D.spamEntryReach = entry.reason, impact * 1000, reach
  return entry
end

function AS:decide(a, now)
  if not a then return "stop", "transport-unavailable" end
  if Spam.state.ability then return AS.preflight(a, now) end
  local entry = self:admit(a, now)
  return entry and "start" or "idle", nil, entry
end

-- SPAM: lifecycle and paced clicks; all sends go through Game.deflect.

function Spam.reset(clearHistory)
  AS.watchRoute(nil)
  Runtime.cancel()
  spamEpoch = spamEpoch + 1
  if clearHistory ~= false then
    AS:forget()
    Game.closeTargetReceipt = nil
  end
  table.clear(Spam.state)
  D.spamming, D.inClash, D.spamStopReason = false, false, nil
end

function Spam.stop(reason)
  if not Spam.state.ability then return false end
  Spam.reset(false)
  S.spamStops = S.spamStops + 1
  D.spamming, D.inClash, D.spamStopReason = false, false, reason
  D.spamGate, D.spamGateReason = "stop", reason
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
  D.spamDeathUserId = who.UserId
end

-- The native queue covers all inputs for one second. Only it can free slots.
function Spam.tick()
  local state, now = Spam.state, clock()
  local a, epoch = state.ability, spamEpoch
  if not running or not a or state.busy then return end
  local cps = min(Game.clickLimit(), 1 / CONFIG.nativeClickGap)
  D.requestedCps = cps
  if cps <= 0 then return end
  local interval = 1 / cps
  if state.cps ~= cps then
    state.cps = cps
    state.clickAt = state.lastSent and state.lastSent + interval or now
  end
  local due = state.clickAt
  if now + 1e-6 < due then return end
  -- Third players can move across either camera without rotating it.
  AS.routeCache = nil
  if AS.checkStop(now) then return end
  state.busy = true
  local sent = Game.deflect(a, "spam")
  if spamEpoch ~= epoch then return end
  state.busy = false
  if not sent then return end
  local stamp = a.LastDeflectCallAt
  state.lastSent = finite(stamp) and stamp or now
  -- Keep frame rounding from accumulating, but never replay a stalled frame.
  if now - due >= interval then due = now end
  state.clickAt = due + interval
end

function Spam.update(a, now)
  if not CONFIG.autoSpamEnabled then
    if Spam.state.ability then Spam.stop("disabled") end
    return false
  end
  if Spam.state.ability and Spam.state.ability ~= a then Spam.stop("transport-unavailable") end
  local action, reason, entry = AS:decide(a, now)
  if action == "idle" then return false end
  if action == "stop" then
    if Spam.state.ability then Spam.stop(reason) end
    return false
  end
  if action == "start" then
    local who = Game.liveOpponent(entry.partner)
    if not who then return false end
    Spam.reset(false)
    AS.watchRoute(who)
    Spam.state.ability, Spam.state.partnerId, Spam.state.clickAt = a, entry.partner, now
    D.clashDetector = entry.reason
    D.spamAdmissionReason = "admitted"
    action, reason = AS.preflight(a, now)
    if action == "stop" then
      Spam.stop(reason)
      return false
    end
  end
  D.inClash, D.spamming = true, action == "run"
  if action == "wait" then return true end
  if not D.transportReady and not Game.resolveTransport() then
    Spam.stop("transport-unavailable")
    return false
  end
  D.status = "spam de clash local"
  return action == "run"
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
    env.AutoParryLabFailedUpdate = nil
    return
  end
  Runtime.applying = false
  local detail = ok and "A nova versao nao iniciou" or tostring(result)
  env.AutoParryLabFailedUpdate = { revision = update.revision, error = detail }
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

-- LIFECYCLE / DIAGNOSTICS: event wiring, readiness, shutdown and immutable updates.

Runtime.wake = function()
  queued = false
  if not running then
    return
  end
  -- Check exit gates on every wake, independently of click cadence and
  -- before an evaluator can yield. A stop does not skip ordinary AP.
  if Spam.state.ability then
    local ok, e = xpcall(AS.checkStop, debug.traceback)
    if not ok then
      if Spam.state.ability then Spam.stop("runtime-error") else Runtime.cancel() end
      Runtime.report(e)
    end
  end
  if busy then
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
  Runtime.queue()
  task.defer(Runtime.applyUpdate)
end))
for _, key in ipairs({ "LastParryAt", "LastParryBy", "LastParryTarget", "GameBallFlight", "RankedServer" }) do
  Runtime.track(workspace:GetAttributeChangedSignal(key):Connect(Game.invalidateClash))
end
-- Sample once at the target transition, never when the ball approaches later.
Game.closeTargetPrevious = workspace:GetAttribute("GameBallTarget")
Runtime.track(workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(function()
  local target, previous = workspace:GetAttribute("GameBallTarget"), Game.closeTargetPrevious
  Game.closeTargetPrevious = target
  if target ~= previous then
    AS.routeCache = nil
    if Spam.state.ability and target ~= uid and target ~= Spam.state.partnerId then
      Spam.stop("exchange-changed")
    end
    Game.closeTargetReceipt = nil
    if running and target == uid and finite(previous)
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
Runtime.track(workspace:GetAttributeChangedSignal("ClashHits"):Connect(Game.invalidateClash))
Runtime.track(workspace:GetAttributeChangedSignal("ClashStartedAt"):Connect(Game.invalidateClash))
-- Bind the actual BallData instance, including replacements between matches.
function Game.bindSpamExitSignals()
  local data = child(workspace, "BallData")
  Runtime.bind("spam-frozen", data, data and data:GetAttributeChangedSignal("Frozen"), Game.invalidateClash)
end
Game.bindSpamExitSignals()
Runtime.track(workspace.ChildAdded:Connect(function(object)
  if object.Name == "BallData" then Game.bindSpamExitSignals(); Game.invalidateClash()
  elseif object.Name == "GameBall" then Game.invalidateClash() end
end))
Runtime.track(workspace.ChildRemoved:Connect(function(object)
  if object.Name == "BallData" then Game.bindSpamExitSignals(); Game.invalidateClash()
  elseif object.Name == "GameBall" then Game.invalidateClash() end
end))
for _, key in ipairs({ "Lives", "DeflectRange", "AutoParry", "IllusionFrozenUntil" }) do
  Runtime.track(player:GetAttributeChangedSignal(key):Connect(Game.invalidateClash))
end
-- One motor opportunity per frame, after the native render-phase update.
-- Event-driven evaluation can admit or stop spam but never sends its clicks.
Runtime.track(Run.Heartbeat:Connect(function(dt)
  AS.routeCache = nil
  AS.trackDash(clock())
  local opponent = Game.opponentInfo and Game.opponentInfo.root
  if opponent and opponent.Parent then AS.opponentMotion(opponent, clock()) end
  -- wake() checks the exit gate before evaluation, including when busy.
  D.maxFrameMs = max(D.maxFrameMs or 0, dt * 1000)
  if dt >= 0.05 then S.frameStalls = (S.frameStalls or 0) + 1 end
  Game.lastFrame = clamp(dt, 0.001, 0.25)
  frame = frame * 0.8 + Game.lastFrame * 0.2
  if clock() - lastPing >= 0.1 then
    local ok, e = pcall(Game.maintenance)
    if not ok then
      Runtime.report(e)
    end
  end
  Runtime.wake()
  if running and Spam.state.ability then
    local epoch = spamEpoch
    local ok, err = pcall(Spam.tick)
    if not ok then
      if spamEpoch == epoch then Spam.stop("runtime-error") end
      Runtime.report(err)
    end
  end
end))

Runtime.track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
  AS.watchRoute(Spam.state.targetPlayer)
  AS.routeChanged()
end))
Runtime.track(Players.PlayerAdded:Connect(Game.watchDeaths))
Runtime.track(Players.PlayerRemoving:Connect(function(who)
  if Spam.state.ability and Spam.state.partnerId == who.UserId then
    Spam.stop("player-left")
    Runtime.queue()
  end
  local state = deathWatches[who]
  if not state then
    return
  end
  for _, suffix in ipairs({ "character", "removed", "child", "died", "lives", "cosmetic-vfx", "DarkSealed", "IsCloaked", "PlayerTeam", "Playing" }) do
    Runtime.bind(state.prefix .. suffix, nil)
  end
  deathWatches[who] = nil
end))
for _, who in ipairs(Players:GetPlayers()) do
  Game.watchDeaths(who)
end

-- startup
env.AutoParryLabDiagnostics, env.AutoParryLabStats = nil, nil
env.AutoParryLabStop = Runtime.stop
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
  print("[Auto Parry] " .. D.version .. " iniciado. | " .. stamp)

end

pcall(function()
  game:GetService("StarterGui"):SetCore("SendNotification", {
    Title = "Auto Parry", Text = D.version .. " iniciado", Duration = 3,
  })
end)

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
    local ok, chunk, revision, date, source = pcall(downloadLatest, knownRevision, knownSource, env.AutoParryLabFailedUpdate)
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
      local rejected = env.AutoParryLabFailedUpdate
      D.currentRevision = revision
      D.updateStatus = type(rejected) == "table" and rejected.revision == revision and "rejected" or "current"
      D.lastUpdateError = nil
    end
  end
end)

return Runtime.stop
end)()
