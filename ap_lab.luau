-- Auto Parry Lab | readable, centralized runtime; native game behavior preserved.

local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
local LOADER_MARKER = "AutoParryLabLoader:v2"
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
  local source = httpGet("https://raw.githubusercontent.com/Repp35/random-/" .. sha .. "/ap_lab.luau")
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
  autoSpamEnabled = true,
  nativeClashOnly = true, -- Temporary: use only native clash state for spam activation.
  nativeClashCps = 10, -- Native ClashLab client default; bounded by server debounce.
  autoUpdateInterval = 10,
  defaultCps = 50,
  spamCps = 50,
  serverClickGap = 0.09,
  nativeClickGap = 0.008,
  muteSwordSounds = false,
  reduceCosmeticVFX = true,
  trainGap = 0.03,
  serverWindowAllowance = 0, -- The new server uses a fixed native parry window.
  maxFrameCompensation = 0.1,
  matchAge = 0.5,
  trainAge = 0.6,
  step = 1 / 120,
  radius = 9,
  maxRadius = 16,
  rallyAge = 2,
  naturalLead = 0.035,
  speedLead = 0.1,
  apWindowFactorMax = 0.8,
  auxWindowFactor = 0.45,
  clashTargetAge = 1.75,
  spamMinHits = 2,
  clashPressureEnd = 22,
  clashActivationMaxDistance = 32,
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
  f.incomingAt, f.blockedFlight, f.redirectFlight = nil, nil, nil
  f.fierceFlight, f.fierceUsedFlight = nil, nil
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
  to.p = from.p
  to.native = table.clone(from.native)
end

-- Use the game's current flight integrator on a private copy. The native
-- replicator owns its flight table; forecasting must never mutate live state.
local function step(q, dt, goal, h)
  local old, flight = q.p, q.native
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
      q.p, q.native = s.position, table.clone(s.nativeFlight)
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
local player = Players.LocalPlayer
while not player do
  Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
  player = Players.LocalPlayer
end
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
local D = { spamMotorReady = true, version = "10.0.5-NativeClashSpam", phase = "loading", modules = {}, matchReady = false, trainingReady = false, access = accessState }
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
local Spam, AS, AP = {}, { state = {}, dirty = true, parryClock = -INF }, {}
local spamEpoch = 0

local deathWatches = {}
local savedSwordSounds, savedWeaponVFX, savedShowAuras
local mutedVisuals = setmetatable({}, { __mode = "k" })

local specs = {
  { "aim", "Utils", "Utils", "FindClosestPlayerToCameraFromArray" },
  { "roster", "Gameplay/BGameMatch", "BGameMatch", "CGetAlivePlayers" },
  { "rep", "BallReplicator/BallReplicator", "BallReplicator", "Advance", "GetVisualTargetId" },
  { "physics", "BallReplicator/ParryPhysics", false, "step", "launch", "speedAt" },
  { "parryConfig", "BallReplicator/ParryConfig" },
  { "client", "ClientAbilities" },
  { "keybinds", "KeybindObject", "KeybindObject", "Get" },
  { "input", "Input", "Input" },
  { "clientFeel", "BallReplicator/BallFeel", false, "IsInBlockRange" },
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
  local ok, reason = pcall(function() object[method] = wrapper end)
  if not ok then
    D.hookError = tostring(reason)
    return false
  end
  hooks[#hooks + 1] = { object = object, method = method, original = own, wrapper = wrapper }
  return true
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
      pcall(function() h.object[h.method] = h.original end)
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
    env.AutoParryLabStop, env.AutoParryLabStats, env.AutoParryLabDiagnostics = nil, nil, nil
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
  for _, key in ipairs({ "rep", "client", "game", "physics", "parryConfig", "bounce" }) do
    if not Game[key] then
      missing[#missing + 1] = key
    end
  end
  if not remote(path(RS, "Remotes/BallSyncData")) and (not Game.rep or not remote(Game.rep.remote)) then
    missing[#missing + 1] = "BallSyncData"
  end
  if Game.parryConfig and (not finite(Game.parryConfig.ParryWindow) or not finite(Game.parryConfig.ParryRange)
    or not finite(Game.parryConfig.ClickDebounce)) then
    missing[#missing + 1] = "ParryConfig"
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
  CONFIG.radius = Game.parryConfig.ParryRange
  CONFIG.serverClickGap = Game.parryConfig.ClickDebounce
  local kill = Game.game:GetKillDistance()
  H = {
    kill = kill,
    physics = Game.physics,
    bounce = Game.bounce.Move,
    config = Game.parryConfig,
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
  local client = Game.client
  local a = client and client.Abilities and client.Abilities[1]
  if client and type(client.Get) == "function" then
    local ok, value = pcall(client.Get, 1)
    if ok and value then a = value end
  end
  local function valid(value)
    return type(value) == "table" and type(value.Deflect) == "function" and value.Owner == player
      and type(value.IsAvailable) == "function"
  end
  local source = "ClientAbilities"
  if not valid(a) then
    source = "AbilityManager"
    local manager = path(RS, "TS/BindableManager")
    local getter = child(manager, "BF/AbilityManager::GetAbility")
    if getter and getter:IsA("BindableFunction") and player:GetAttribute("AbilityManagerLoaded") == true then
      if not Game.abilityQuery and clock() >= (Game.nextAbilityQuery or 0) then
        Game.abilityQuery = true
        Game.nextAbilityQuery = clock() + 0.5
        task.spawn(function()
          local ok, value = pcall(function() return getter:Invoke(1) end)
          if ok and valid(value) then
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
  if valid(a) then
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
  return finite(radius) and clamp(radius, CONFIG.radius, CONFIG.maxRadius) or CONFIG.radius
end

function Game.range(who, knownRadius)
  who = who or player
  if who == player and not knownRadius then
    local a = Game.blockAbility()
    if a and type(a.GetParryRange) == "function" then return a:GetParryRange() end
  end
  local radius = knownRadius or Game.rawRange(who)
  return radius > CONFIG.radius and Game.deflectModule and Game.deflectModule.IsCloseRally(who, radius) and CONFIG.radius or radius
end

function Game.deflectWindow(speed, training, _)
  if training then
    if type(T.GetBlockWindow) == "function" then
      return T.GetBlockWindow(speed)
    end
    return T.WindowSlow + (T.WindowFast - T.WindowSlow) * clamp((speed - T.BaseSpeed) / max(1, T.MaxSpeed - T.BaseSpeed), 0, 1)
  end
  local a = Game.blockAbility()
  if a and type(a.GetDeflectionWindow) == "function" then
    return max(0, a:GetDeflectionWindow(speed))
  end
  return Game.parryConfig.ParryWindow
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
      flightId = finite(flightId) and flightId or (match.sample and match.sample.flightId),
    }
    D.missSource, D.missReceivedAt = "BallMiss", AP.missReceipt.at
    D.missNonfatal, D.missLastDeflector = nonfatal == true, lastDeflector
    S.misses = S.misses + 1
    match.spent = true
    AP.attempt = nil
    match.departureFloor = max(match.departureFloor or -INF, match.sample and match.sample.serverTime or -INF)
    D.missLockout = true
    if AS.state.ability then AS.stop("confirmed-miss") end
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
  local lead = ping + min(CONFIG.naturalLead + Game.frameBudget(), Game.deflectWindow(speed, false) * CONFIG.auxWindowFactor)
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
Game.pressSerial = setmetatable({}, { __mode = "k" })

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
  -- A queued request can still be waiting for the local cooldown to end.
  local function ready(self)
    if mode == "match" and self == Game.observedAbility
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
      if value == 1 and AS.state.ability == self and (AS.state.busy
        or (CONFIG.nativeClashOnly and clock() <= (AS.state.pendingSpamUntil or -INF))) then
        S.spamCalls, S.calls = S.spamCalls + 1, S.calls + 1
        local now, state = clock(), AS.state
        D.spamLastNativeGapMs = state.lastNativeAt and (now - state.lastNativeAt) * 1000 or nil
        D.spamMaxNativeGapMs = max(D.spamMaxNativeGapMs or 0, D.spamLastNativeGapMs or 0)
        state.lastNativeAt, D.lastSpamLocalRequestAt = now, now
        state.pendingSpamUntil, state.lastSpamCall = nil, self.LastDeflectCallAt
      elseif value == 0 then
        S.nativeFakePresses = S.nativeFakePresses + 1
        D.lastNativeFakeAt = clock()
      end
    end
    return ...
  end
  local wrapper = function(self, value, ...)
    Game.pressSerial[self] = (Game.pressSerial[self] or 0) + 1
    return finish(self, value, original(self, value, ...))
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
  Zero = 0x30, One = 0x31, Two = 0x32, Three = 0x33, Four = 0x34,
  Five = 0x35, Six = 0x36, Seven = 0x37, Eight = 0x38, Nine = 0x39,
  Space = 0x20, Tab = 0x09, Return = 0x0D, Backspace = 0x08,
  LeftShift = 0xA0, RightShift = 0xA1, LeftControl = 0xA2, RightControl = 0xA3,
  LeftAlt = 0xA4, RightAlt = 0xA5, Insert = 0x2D, Delete = 0x2E,
  Home = 0x24, End = 0x23, PageUp = 0x21, PageDown = 0x22,
  Left = 0x25, Up = 0x26, Right = 0x27, Down = 0x28,
  Semicolon = 0xBA, Equals = 0xBB, Comma = 0xBC, Minus = 0xBD,
  Period = 0xBE, Slash = 0xBF, Backquote = 0xC0,
  LeftBracket = 0xDB, BackSlash = 0xDC, RightBracket = 0xDD, Quote = 0xDE,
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
    return typeof(key) == "EnumItem" and key.EnumType == Enum.KeyCode
      and key ~= Enum.KeyCode.Unknown and not key.Name:match("^Button") and not key.Name:match("^DPad")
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
  -- Native keyboard listeners may run on the following scheduler phase.
  local deadline = clock() + 0.07
  while running and Game.lastClientClick(a) == previous and clock() < deadline do task.wait() end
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
  while running and Game.lastClientClick(a) == previous and a.LastDeflectCallAt == before and clock() < deadline do task.wait() end
  if Game.lastClientClick(a) ~= previous then return true end
  if a.LastDeflectCallAt ~= before then return false, "native-input-declined" end
  return false, "native-input-unobserved"
end

-- Each route must stop on observed native admission. A successfully dispatched
-- asynchronous input without an observable result is ambiguous, not a license
-- to send another request for the same flight.
function Game.inputFallbacks(a, previous, origin)
  local chat = game:GetService("TextChatService"):FindFirstChild("ChatInputBarConfiguration")
  if UIS:GetFocusedTextBox() or (chat and chat.IsFocused) then return false, "keyboard-text-focused" end
  local flight = match.sample and match.sample.flightId
  local before, serial = a.LastDeflectCallAt, Game.pressSerial[a] or 0
  local ready = a:IsAvailable(true)
  local function changed()
    return (Game.pressSerial[a] or 0) ~= serial or a.LastDeflectCallAt ~= before or Game.lastClientClick(a) ~= previous
  end
  local function safe()
    return running and mode == "match" and Game.blockAbility() == a and a:IsOwnerAlive()
      and a:IsAvailable(true) and not Game.frozenUntil() and not AP:missed(a)
      and not UIS:GetFocusedTextBox() and not (chat and chat.IsFocused)
      and match.sample and match.sample.flightId == flight
      and (origin == "illusion" or Game.targetConfirmed(match, uid))
      and not Game.nativePressGate(a, clock())
  end
  local function attempt(name, callback)
    D.inputRoute = name
    local ok, result, reason = pcall(callback)
    if not ok then
      D.inputRouteError = name .. ": " .. tostring(result)
    elseif result == false then
      D.inputRouteError = name .. ": " .. tostring(reason)
    else
      D.inputRouteError = nil
    end
    return ok, result, reason
  end
  -- Prefer the actual live ability, regardless of platform.
  if type(a.Deflect) == "function" then
    local ok = attempt("Deflect", function() a:Deflect(); return true end)
    if changed() then
      -- Recover only a native call that admitted a click and raised before
      -- invoking SendPress. A hooked send attempt is never retried.
      if not ok and ready and Game.pressObservers[a] == "hooked"
        and (Game.pressSerial[a] or 0) == serial
        and Game.lastClientClick(a) ~= previous
        and a.LastDeflectCallAt ~= before and type(a.SendPress) == "function"
        and running and mode == "match" and not Game.frozenUntil()
        and a:IsOwnerAlive() and match.sample and match.sample.flightId == flight
        and (origin == "illusion" or Game.targetConfirmed(match, uid))
        and not UIS:GetFocusedTextBox() and not (chat and chat.IsFocused) then
        local recovered = attempt("SendPress (native admitted-click recovery)", function()
          a:SendPress(1)
          return true
        end)
        return recovered, recovered and nil or "native-send-error"
      end
      return ok, ok and nil or "native-call-error"
    end
    if not safe() then return false, "native-input-declined" end
  end
  -- OnKeyDown is the native configured keyboard handler, not a raw remote.
  if Game.desktopInput() and type(a.OnKeyDown) == "function" and safe() then
    local key = Game.desktopKey(a)
    if key then
      local ok = attempt("OnKeyDown", function()
        a:OnKeyDown({ KeyCode = key, UserInputType = Enum.UserInputType.Keyboard }, false)
        return true
      end)
      if changed() then return ok, ok and nil or "native-call-error" end
    end
  end
  if safe() then
    local ok, result, reason = attempt("TouchTap", function() return Game.matchTouchTap(a, previous) end)
    if changed() then return ok and result == true, reason end
    -- Fire may have reached a different VM; do not immediately double-send.
    if ok and reason ~= "touch-tap-unavailable" then return false, reason or "native-input-unobserved" end
    if not ok then return false, "native-input-uncertain" end
  end
  if Game.desktopInput() and safe() then
    local ok, result, reason = attempt("configured keyboard", function() return Game.keyboardPress(a, previous) end)
    return ok and result == true, reason or (not ok and "keyboard-api-error" or nil)
  end
  return false, "input-unavailable"
end

function Game.resolveTransport()
  local a = Game.blockAbility()
  D.transportReady = a ~= nil and type(a.Deflect) == "function" and type(a.SendPress) == "function" and type(a.ClickTimestamps) == "table"
  if D.transportReady then Game.bindPressObserver(a) end
  D.matchTransport, D.requestedCps = "native input fallbacks", CONFIG.spamCps
  return D.transportReady
end

function Game.lastClientClick(a)
  local q = a and a.ClickTimestamps
  return type(q) == "table" and q[#q] or nil
end

-- Respect native admission without changing its state, limits or transport.
function Game.nativePressGate(a, now)
  local last = a.LastDeflectCallAt
  if finite(last) and now - last < CONFIG.serverClickGap then return "native-spacing" end
  local clicks = a.ClickTimestamps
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
    if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match)
      or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
    return AP:useFierce(match, a, fierce, "miss")
  end
  if AP:missed(a) then return false end
  if origin == "illusion" then
    if not a:IsOwnerAlive() or not a:IsAvailable(true) then return false end
  elseif origin ~= "spam" and not AP:pressReady(a) then return false end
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
  -- Observe the public native call even when executor tables cannot be hooked.
  if admitted and wasReady then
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
  if AS.state.ability then S.spamServerParryEvents = S.spamServerParryEvents + 1 end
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

-- Mirror the native camera ranking. A seal never targets its own caster.
function AS.cameraTarget(actor, part, camera, roster, teams, nearest)
  local origin, look
  if not nearest and typeof(camera) == "CFrame" and vector(camera.Position)
    and vector(camera.LookVector) and camera.LookVector.Magnitude >= 0.5 then
    origin, look = camera.Position, camera.LookVector.Unit
    if (origin - part.Position).Magnitude > 64 then origin = part.Position end
  end
  if look and Game.aim then
    local ok, selected = pcall(Game.aim.FindClosestPlayerToCameraFromArray,
      Game.aim, actor, origin, look, roster, teams)
    if ok and selected then return selected.UserId end
  end
  -- Missing remote camera, spatial targeting or unavailable native selector.
  local best, score, count, only = nil, -INF, 0, nil
  for _, candidate in ipairs(roster) do
    if candidate.UserId ~= actor.UserId and (nearest or candidate:GetAttribute("IsCloaked") ~= true)
      and (not teams or candidate:GetAttribute("PlayerTeam") ~= actor:GetAttribute("PlayerTeam")) then
      local target = child(candidate.Character, "HumanoidRootPart")
      if target then
        if candidate:GetAttribute("DarkSealed") == true and (not nearest or not teams) then
          return candidate.UserId
        end
        count, only = count + 1, candidate.UserId
        if nearest or look then
          local delta = target.Position - (origin or part.Position)
          local value = nearest and -delta.Magnitude or (delta.Magnitude > 0 and look:Dot(delta.Unit) or -INF)
          if value > score then best, score = candidate.UserId, value end
        end
      end
    end
  end
  if count == 1 then return only end
  return best
end

-- Use the new recipient's own selection, including forced Dark Seal targets.
function AS.redirect(id, roster, teams, now, reason)
  local who, part = Game.liveOpponent(id)
  local s = match.sample
  if not who or not part or not s or not Game.fresh(s, now, Game.server()) then
    return "redirect-unconfirmed", "wait"
  end
  if AS.state.ability and typeof(who) == "Instance" then
    Runtime.bind("spam-recipient", who, who:GetAttributeChangedSignal("CamCFrame"), AS.routeChanged)
  end
  local aim = AS.cameraTarget(who, part, who:GetAttribute("CamCFrame"), roster, teams, false)
  local window = Game.deflectWindow(s.speed, false, true)
  local attempt = AP.attempt
  if attempt and attempt.ability == AS.state.ability and attempt.flightId == s.flightId then
    window = min(window, max(0, attempt.untilAt - now))
  end
  -- Estimate the fastest direct return from the recipient's block radius.
  local gap = max(0, (part.Position - root.Position).Magnitude - Game.range(who) - Game.range())
  local horizon = window + ping
  local speed = s.speed + Game.game:GetSpeedOnDeflect()
  local travel = speed * horizon + 0.5 * max(0, s.accel) * horizon * horizon
  local outside = gap > travel
  D.redirectTarget, D.redirectAim, D.redirectOutside = id, aim, outside
  if aim and aim ~= uid and outside then return reason, "stop" end
  if not aim and outside then return "redirect-aim-unconfirmed", "wait" end
end

function AS.route(who, other, now, admitting)
  local cam = workspace.CurrentCamera
  local ownCamera = cam and cam.CFrame
  local theirCamera = who:GetAttribute("CamCFrame")
  local gamemode = workspace:GetAttribute("CurGamemode")
  local teams = gamemode == 1 or gamemode == 2
  local spatial = Game.client and Game.client.Abilities and Game.client.Abilities[28]
  local nearest = gamemode ~= 3 and spatial and finite(spatial.HitCounter) and finite(spatial.HitsRequired)
    and spatial.HitCounter >= spatial.HitsRequired - 1
  local roster = AS.roster()
  local target = workspace:GetAttribute("GameBallTarget")
  if AS.pendingPull(now) then
    local caster = AS.pull.id
    if not caster then return "manifest-unconfirmed", "wait" end
    if caster ~= uid and caster ~= who.UserId then target = caster
    elseif target ~= caster then return "manifest-retarget", "wait" end
  end
  if finite(target) and target ~= 0 and target ~= uid and target ~= who.UserId then
    local reason, action = AS.redirect(target, roster, teams, now, "target-redirect")
    if reason then return reason, action end
    return "await-incoming-ball", "wait"
  end
  local mine = AS.cameraTarget(player, root, ownCamera, roster, teams, nearest)
  local theirs = AS.cameraTarget(who, other, theirCamera, roster, teams, false)
  D.spamCameraPartner, D.spamLocalCameraTarget, D.spamRemoteCameraTarget = who.UserId, mine, theirs
  if admitting and theirs ~= uid then return "await-reciprocal-aim", "wait" end
  local pending
  if mine and mine ~= who.UserId then
    local reason, action = AS.redirect(mine, roster, teams, now, nearest and "spatial-redirect" or "local-redirect")
    if action == "stop" then return reason, action end
    pending = reason
  end
  if theirs and theirs ~= uid and (theirs ~= mine or mine == who.UserId) then
    local reason, action = AS.redirect(theirs, roster, teams, now, "opponent-redirect")
    if action == "stop" then return reason, action end
    pending = pending or reason
  end
  if pending then return pending, "wait" end
  if not mine then return "local-aim-unconfirmed", "wait" end
  if not theirs then return "opponent-aim-unconfirmed", "wait" end
  -- The server may still have the previous direction when we turn back.
  local synced = player:GetAttribute("CamCFrame")
  if not nearest and typeof(synced) == "CFrame" and synced ~= ownCamera then
    local predicted = AS.cameraTarget(player, root, synced, roster, teams, false)
    if not predicted then return "local-camera-sync", "wait" end
    if predicted ~= who.UserId then return AS.redirect(predicted, roster, teams, now, "local-redirect") end
  end
end

function AS.checkRoute()
  if CONFIG.nativeClashOnly then
    return AS.state.ability ~= nil and not AS.checkStop(clock())
  end
  local state = AS.state
  if not state.ability or not state.targetPlayer or not state.targetRoot or not root then return false end
  local reason, action = AS.route(state.targetPlayer, state.targetRoot, clock())
  if action == "stop" then
    AS.stop(reason)
  elseif action == "wait" then
    D.spamming, D.spamGate, D.spamGateReason = false, action, reason
  else
    return true
  end
  return false
end

function AS.routeChanged()
  if not running or not AS.state.ability then return end
  AS.checkRoute()
  Runtime.queue()
end

function AS.watchRoute(who)
  Runtime.bind("spam-recipient", nil)
  local camera = who and workspace.CurrentCamera
  Runtime.bind("spam-camera", camera, camera and camera:GetPropertyChangedSignal("CFrame"), AS.routeChanged)
  Runtime.bind("spam-own-camera", who and player, who and player:GetAttributeChangedSignal("CamCFrame"), AS.routeChanged)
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

-- The event now carries positional arguments and a native flight table.
-- It no longer exposes Decode, history, or a separate binary snapshot.
function Game.readFlight(seq, stamp, position, target, highlight, flight, possessor, locked, teleported, bounced)
  if not running or not finite(seq) or not finite(stamp) or not vector(position) or not finite(target)
    or type(flight) ~= "table" or not finite(flight.id) or not finite(flight.speed) then return end
  if flight.speed < 0 or (flight.speedRate ~= nil and not finite(flight.speedRate))
    or (flight.speedLimit ~= nil and not finite(flight.speedLimit)) then return end
  if not flight.homing and (not vector(flight.p0) or not vector(flight.p1) or not vector(flight.p2)
    or (not flight.dribble and not vector(flight.p3)) or not finite(flight.timer)) then return end
  local native = table.clone(flight)
  local direction = vector(native.dir) and native.dir or FORWARD
  local s = {
    seq = seq % 65536, nativeSeq = seq, serverTime = stamp, position = position, targetId = target,
    direction = direction, speed = native.speed, accel = native.speedRate or 0,
    maxSpeed = native.speedLimit or native.speed, flightId = native.id,
    curveTime = 0, curveTimeMax = 0, flightTime = INF, returnTime = 0,
    returning = false, locked = locked == true, teleported = teleported == true,
    possessed = (possessor or 0) ~= 0 or native.possessed == true,
    bouncesLeft = native.bouncesLeft or 0, nativeFlight = native,
  }
  if Game.acceptMatch(s, "BallSyncData") then
    if AS.state.ability then Game.invalidateClash() else Runtime.queue() end
  end
end

Game.bindReaders = function()
  if not Game.rep then return end
  Game.bindEvents()
  local actual = path(RS, "Remotes/BallSyncData")
  Game.bindRemote("BallSyncData", remote(actual) and actual or Game.rep.remote, Game.readFlight)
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
  AS.pull = nil
  AS.dash, AS.dashEnd = nil, nil
  table.clear(Game.illusionShots)
  AS.reset()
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
  if AS.state.ability then
    local ok, e = pcall(AS.checkStop)
    if not ok then
      Runtime.report(e)
      if AS.state.ability then AS.stop("runtime-error") end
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
    Runtime.bind(prefix .. "died", hum, hum and hum.Died, function() AS.playerDied(who) end)
  end
  local function watchCharacter(char)
    if AS.state.ability and AS.state.partnerId == who.UserId then AS.stop("player-unavailable") end
    Runtime.bind(prefix .. "died", nil)
    Runtime.bind(prefix .. "child", char, char and char.ChildAdded, function() watchHumanoid(char) end)
    watchHumanoid(char)
    Game.watchCosmeticVFX(char, prefix)
  end
  Runtime.bind(prefix .. "character", who, who.CharacterAdded, watchCharacter)
  local removing = who.CharacterRemoving
  Runtime.bind(prefix .. "removed", who, removing, function()
    if not AS.state.ability then return end
    if who == player then AS.stop("owner-dead")
    elseif AS.state.partnerId == who.UserId then AS.stop("player-unavailable") end
  end)
  Runtime.bind(prefix .. "lives", who, who:GetAttributeChangedSignal("Lives"), function()
    local lives, old = who:GetAttribute("Lives"), state.lives
    state.lives = lives
    if finite(lives) and finite(old) and old > 0 and lives < old then
      AS.playerDied(who)
    end
  end)
  watchCharacter(who.Character)
end

-- AP: target-based timing, physical prediction and confirmed-miss recovery.

function AP.forecast(f, age, own, velocity, radius, horizon, helpers, movement, stationary)
  if f.sample.training then
    return predict(f, age, own, velocity, radius, horizon, helpers, movement, stationary)
  end
  -- The native integrator handles curved, homing and dribble flights.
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
    flightId = match.sample and match.sample.flightId,
    untilAt = call + self:window(),
  }
end

function AP:missed(a)
  local receipt = self.missReceipt
  return receipt ~= nil and receipt.ability == a and receipt.character == player.Character
end

-- Release only the failed input. Keep the packet floor and a later defense intact.
function AP:rearm(flight, at)
  local shot = match.shot
  if shot and (shot.confirmed or shot.at > at or (flight and shot.flightId ~= flight)) then return end
  if shot then release(match, shot) end
  match.spent = false
  if flight then
    if match.blockedFlight == flight then match.blockedFlight = nil end
    if match.fierceFlight == flight then match.fierceFlight = nil end
  end
  match.forecast, lastEval = nil, -INF
  D.rearmedFlight = flight
end

function AP:recover()
  local receipt = self.missReceipt
  self.missReceipt, D.missLockout = nil, false
  if receipt then self:rearm(receipt.flightId, receipt.at) end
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
    -- Cooldown can finish before the deferred miss check. Never reopen
    -- on an early cooldown reset or an already confirmed parry.
    if now >= window.untilAt and window.flightId and match.sample
      and match.sample.flightId == window.flightId and self:targetConfirmed(match) then
      self:rearm(window.flightId, now)
    end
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
    source = "window-expired", ability = a, character = player.Character, flightId = window.flightId,
    at = now, flightStamp = match.sample and match.sample.serverTime or -INF,
    attempted = false, nonfatal = true,
  }
  match.spent, D.missLockout, D.missSource = true, true, "window-expired"
  if AS.state.ability then AS.stop("miss") end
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
  -- A require in a separate client environment can expose an uninitialized
  -- replicator. Only compare native state when it has consumed this packet.
  local sync = rep and rep.hasState == true and finite(rep.lastSeq) and finite(s.nativeSeq)
    and rep.lastSeq >= s.nativeSeq and rep.syncData
  if sync and (sync.Locked or (finite(sync.TargetPlayerID) and sync.TargetPlayerID ~= id)) then
    D.targetGate = "native-state-conflict"
    return false
  end
  D.targetGate = sync and "native-and-packet" or "packet-and-workspace"
  local ballData = child(workspace, "BallData")
  return not (ballData and ballData:GetAttribute("Frozen") == true)
end

function AP:targetConfirmed(f)
  return Game.targetConfirmed(f, uid)
end

function AP:matchEarly(speed, radius, w, usable)
  if mode == "training" then
    return max(0, min(usable, w * CONFIG.auxWindowFactor)), 0
  end
  local ratio = clamp((speed - Game.baseSpeed) / max(1, Game.maxSpeed - Game.baseSpeed), 0, 1)
  local limit = max(0, min(usable, w * CONFIG.apWindowFactorMax))
  local early = min(limit, CONFIG.naturalLead + CONFIG.speedLead * ratio)
  return early, max(0, early - min(limit, CONFIG.naturalLead))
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

function AP:useFierce(f, a, fierce, reason)
  local s = f.sample
  if not running or mode ~= "match" or f ~= match or not s or not f.red
    or f.fierceUsedFlight == s.flightId or Game.blockAbility() ~= a or not a:IsOwnerAlive()
    or not self:targetConfirmed(f) or AS.pendingPull(clock())
    or type(fierce) ~= "table" or type(fierce.ActivateAndBlock) ~= "function"
    or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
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

-- Reserve Fierce for an imminent hit that a normal input cannot cover.
function AP:emergencyFierce(a, f, now)
  local s = f.sample
  if not s or not f.red or not H or not root or self:missed(a)
    or (s.possessed and not s.grace) or (s.speed <= 0 and not s.grace) then return false end
  local fierce = Game.client.Abilities[19]
  if type(fierce) ~= "table" or not fierce:IsAvailable(false) then return false end
  local cooldown = not a:IsAvailable(true) and finite(a.Cooldown) and max(0, a.Cooldown) or 0
  local delay = max(cooldown, self:clickReadyAt(a) - now)
  local window = Game.deflectWindow(s.speed, false, true)
  if window <= 0 or delay <= 0 then return false end
  if not self:targetConfirmed(f) or AS.pendingPull(now) then return false end
  local age = max(0, Game.server() - s.serverTime)
  local lead = min(1, ping + Game.frameBudget() + Game.uncertainty(false))
  local release = AS.returnLeft(s, age)
  if release > lead then return false end
  local velocity = Game.rootVelocity()
  local motion = self:apMovement(s, root.Position, velocity)
  local impact = AP.forecast(f, age, root.Position, velocity, Game.range(), lead, H, motion)
  if not impact then return false end
  impact = max(impact, release)
  if impact > lead or delay + ping <= impact then return false end
  local attempt = self.attempt
  if attempt and attempt.ability == a and attempt.flightId == s.flightId
    and attempt.untilAt + ping >= now + impact then return false end
  if f.sample ~= s or not self:useFierce(f, a, fierce, "input-too-late") then
    return false
  end
  D.fierceWindowMs, D.rescueImpactMs = window * 1000, impact * 1000
  return true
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
  local radius, w = Game.range(), Game.deflectWindow(s.speed, false, true)
  if w <= 0 then return false, nil end
  local uncertainty = Game.uncertainty(false)
  local early = self:matchEarly(s.speed, radius, w, max(0, w - uncertainty))
  local lead = ping + early
  local impact = AP.forecast(f, age, root.Position, Game.rootVelocity(), radius, max(0.06, lead + max(Game.frameBudget() * 2, 0.035)), H)
  if impact then impact = max(impact, AS.returnLeft(s, age)) end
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
  elseif not a:IsAvailable(true) then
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

function AP.dispatch(f, a, impactAt)
  if f.red ~= true or not running then return end
  local now, training = clock(), mode == "training"
  if f.spent or (not training and f.sample and f.blockedFlight == f.sample.flightId) then return end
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
  local shot = training and reserve(f, now, Game.server()) or AP:reserve(now, Game.server())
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
    release(f, shot)
    S.transportErrors = S.transportErrors + 1
    Runtime.report(result)
    return
  end
  if result == false then
    release(f, shot)
    D.status = "defesa nao admitida: " .. tostring(reason)
    -- Only a rejected real AP input with no time for a retry warrants Fierce.
    if not training and reason == "input-declined" and impactAt
      and f.sample and f.sample.flightId == shot.flightId and not shot.confirmed
      and not f.spent and f.blockedFlight ~= shot.flightId and not AP.attempt
      and impactAt <= clock() + ping + max(Game.frameBudget(), CONFIG.nativeClickGap) + Game.uncertainty(false)
      and AP:useFierce(f, a, Game.client.Abilities[19], "ap-declined") then
      f.blockedFlight = shot.flightId
      AP.pause("deflexo feroz apos entrada recusada")
      return
    end
    if reason == "ap-click-gap" or reason == "native-spacing" then
      Runtime.schedule(AP:clickReadyAt(training and nil or a))
    end
    return
  end
  if training then
    Game.record(b, now, false)
  else
    -- A cooldown reset can arrive before the next flight packet.
    f.blockedFlight = shot.flightId
    lastManual, lastAbility, lastManualClick = a.LastDeflectCallAt, a, Game.lastClientClick(a)
  end
  S.calls, D.status = S.calls + 1, "defesa solicitada"
  Runtime.log("press", mode)
  Runtime.cancel()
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
  D.mode = chosen or "idle"
  if chosen ~= mode or zone ~= area then
    mode, area, active, lastEval = chosen, zone, nil, -INF
    AP.attempt, AP.missReceipt = nil, nil
    AS.reset()
    Runtime.cancel()
    Runtime.log("mode", chosen or "idle")
  end
  if not mode then
    D.status = "idle"
    if Game.getData(player, "Lives", 0) > 0 and not D.matchReady then
      D.status = "match modules not ready"
    end
    return
  end
  local f, a, red
  if mode == "match" then
    red = Game.readMatch()
    Game.observeParry()
    f, a = match, Game.blockAbility()
    if not a then
      AP.pause("native match ability unavailable")
      return
    end
    local frozenUntil = Game.frozenUntil()
    if frozenUntil then
      if AS.state.ability then AS.stop("illusion-frozen") end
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
      local admitted = type(a.ClickTimestamps) ~= "table" or (click ~= nil and click ~= lastManualClick)
      lastManual, lastManualClick = t, click
      if admitted and t >= budgets.match.last and now - t <= 1 then
        local fromSpam = AS.state.ability == a and AS.state.lastSpamCall == t
        if not fromSpam then
          S.manualCalls = S.manualCalls + 1
        end
        Game.record(budgets.match, t, not fromSpam)
        local opened = AP.attempt and AP.attempt.ability == a and AP.attempt.call == t
        if opened and red and t >= (f.incomingAt or -INF) and not f.spent and f.sample and f.sample.targetId == uid then
          f.blockedFlight = AP:reserve(t, Game.server() - max(0, now - t)).flightId
        end
      end
    end
    if a then
      AP:observeWindow(a, now)
      if red and ((f.sample and f.fierceFlight == f.sample.flightId) or AP:emergencyFierce(a, f, now)) then
        if AS.state.ability then AS.stop("fierce") end
        AP.pause("deflexo feroz solicitado")
        return
      end
      if Game.evaluateIllusions(a, now) then return end
      if AP:missed(a) then
        if AS.state.ability then AS.stop("miss") end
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
    end
    active = f
    if AS.update(a, now) then return end
    if f.spent or (f.sample and f.blockedFlight == f.sample.flightId) then
      AP.pause("aguardando nova trajetoria")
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
  lastEval, lastSample, lastEpoch = now, s, f.epoch
  local radius, w = s.training and T.DeflectDistance or Game.range(), Game.deflectWindow(s.speed, s.training, true)
  local uncertainty = Game.uncertainty(s.training)
  if not s.training then uncertainty = min(uncertainty, w * 0.5) end
  local usable = max(0, w - uncertainty)
  local early, speedLead = AP:matchEarly(s.speed, radius, w, usable)
  D.apWindowFactor, D.apWindowFactorEpoch = w > 0 and early / w or 0, f.epoch
  D.speedLeadMs, D.windowMs = speedLead * 1000, w * 1000
  local own, velocity, apMotion = root.Position, Game.rootVelocity(), nil
  if not s.training then
    local retreat
    apMotion, retreat = AP:apMovement(s, own, velocity)
    D.apRetreating, D.apMovementSpeed = retreat, apMotion.Magnitude
  end
  if not s.training and w <= 0 then
    AP.pause("janela encerrada")
    return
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
    -- Range alone does not make a returning ball deflectable.
    if impact then impact = max(impact, AS.returnLeft(s, age)) end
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
    AP.dispatch(f, a, predictionAt + impact)
  else
    D.status = "defesa agendada"
    Runtime.schedule(deadline)
  end
end

-- Auto Spam uses the native consecutive parry counter.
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

function AS.activationReach(ownRange, otherRange)
  return min(CONFIG.clashActivationMaxDistance, (ownRange + otherRange) * 1.3)
end

function AS.confirmedPair()
  local hits = workspace:GetAttribute("ClashHits")
  return finite(hits) and hits >= CONFIG.spamMinHits
end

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
    uncertain = (s.targetId == uid or s.targetId == AS.state.partnerId)
      and "flight-target-transition" or "exchange-changed"
  elseif target == uid and s.serverTime <= (match.departureFloor or -INF) then
    uncertain = "flight-before-departure"
  elseif s.locked or (s.possessed and not s.grace) or not finite(s.speed) or s.speed <= 0 then
    uncertain = "flight-unavailable"
  else
    local rep = Game.rep
    local sync = rep and rep.hasState == true and finite(rep.lastSeq) and finite(s.nativeSeq)
      and rep.lastSeq >= s.nativeSeq and rep.syncData
    if sync and sync.Locked then
      uncertain = "flight-unavailable"
    elseif sync and finite(sync.TargetPlayerID) and sync.TargetPlayerID ~= target then
      local id = sync.TargetPlayerID
      uncertain = (id == uid or id == AS.state.partnerId) and "flight-target-transition" or "exchange-changed"
    end
  end
  if uncertain then
    D.spamExitUncertain = uncertain
    return uncertain, "wait"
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

function AS.clashExit(_, now, context)
  local by, target = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
  local hits, stamp = workspace:GetAttribute("ClashHits"), workspace:GetAttribute("LastParryAt")
  if not finite(by) or not finite(target) or by == 0 or target == 0 or by == target
    or not finite(hits) or not finite(stamp) then return "clash-data-unconfirmed", "wait" end
  local partner = by == uid and target or (target == uid and by or nil)
  local state, sample = AS.state, context.sample
  local flight = workspace:GetAttribute("GameBallFlight")
  local coherent = Game.fresh(sample, now, context.stamp) and finite(flight)
    and sample.flightId == flight and sample.targetId == context.target and sample.serverTime >= stamp
  local started = workspace:GetAttribute("ClashStartedAt")
  local reset = finite(started) and finite(state.clashStartedAt) and started ~= state.clashStartedAt
  if partner ~= state.partnerId then return "partner-transition", "wait" end
  if reset then return "exchange-reset", coherent and "stop" or "wait" end
  if not Game.game:IsInClash(player) then
    -- Native false also covers missing data. Require a coherent snapshot plus
    -- an explicit native distance or elapsed-time violation before ending.
    local elapsed = context.stamp - stamp
    local expired = elapsed > 1 and (elapsed > 2 or context.target ~= target)
    local outside = (root.Position - context.other.Position).Magnitude > CONFIG.clashActivationMaxDistance
    return "native-clash-ended", coherent and (expired or outside) and "stop" or "wait"
  end
end

-- Both entry and exit use the same projected hitbox and packet arrival.
function AS.walkHorizon()
  return clamp(ping + min(0.05, 2 * jitter), 0.12, 0.25)
end

function AS.localPlan(plan, velocity, now)
  local dash, left, controlled = AS.trackDash(now)
  plan.velocity = controlled or (dash and dash.MoveDir * dash.DashSpeed or velocity)
  plan.duration = dash and left or AS.walkHorizon()
  plan.earliest = 0
  return dash
end

function AS.outsideClash(delta, plan, velocity, duration, t)
  local offset = delta + plan.velocity * min(plan.duration, t) - velocity * min(duration, t)
  return offset:Dot(offset) > plan.exitReach ^ 2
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
  if delta:Dot(delta) > plan.exitReach ^ 2 or AS.outsideClash(delta, plan, velocity, duration, horizon)
    or (plan.duration < horizon and AS.outsideClash(delta, plan, velocity, duration, plan.duration))
    or (duration < horizon and AS.outsideClash(delta, plan, velocity, duration, duration)) then
    return "leaving-clash-before-arrival"
  end
end

-- Exchange admission is geometric. Only this gate decides when a native
-- press can cover the incoming flight; waiting keeps ordinary AP available.
function AS.ballWindowExit(a, now, context)
  if context.target ~= uid then return "await-incoming-ball", "wait" end
  if match.fierceFlight == context.sample.flightId then return "fierce", "stop" end
  local s, plan = context.sample, context.plan
  AS.state.queueDeadline = nil
  -- Only the last opponent in this exchange can authorize an incoming return.
  if workspace:GetAttribute("LastParryBy") ~= AS.state.partnerId
    or workspace:GetAttribute("LastParryTarget") ~= uid
    or workspace:GetAttribute("GameBallFlight") ~= s.flightId then
    return "await-confirmed-return", "wait"
  end
  local age = max(0, context.stamp - s.serverTime)
  local speed = min(max(s.speed, s.maxSpeed), s.speed + max(0, s.accel) * (age + ping))
  local window = min(Game.deflectWindow(speed, false, true), Game.deflectWindow(s.speed, false, true))
  local opening = a:IsAvailable(true)
  local attempt = AP.attempt
  local sameAttempt = attempt and attempt.ability == a and attempt.flightId == s.flightId
  local opened = match.blockedFlight == s.flightId or sameAttempt
  if opened then
    if opening or not sameAttempt then return "flight-already-blocked", "wait" end
    window = min(window, attempt.untilAt - now)
  end
  -- Use the window at packet receipt, leaving room for sampling and jitter.
  local usable = max(0, window - min(window * 0.5, Game.uncertainty(false)))
  if not opened then usable = min(usable, window * CONFIG.apWindowFactorMax) end
  D.spamWindowMs = usable * 1000
  if usable <= 0 then return "no-native-window", "wait" end
  local velocity = Game.rootVelocity()
  AS.localPlan(plan, velocity, now)
  plan.release = AS.returnLeft(s, age)
  plan.exitReach = CONFIG.clashActivationMaxDistance
  local remoteVelocity = context.other.AssemblyLinearVelocity
  if not vector(remoteVelocity) then remoteVelocity = ZERO end
  local risk = AS.arrivalRisk(context.stamp, context.target, context.other, plan, remoteVelocity, AS.walkHorizon())
  if risk then return risk, "wait" end
  local horizon = min(1, ping + usable)
  if plan.release > horizon then return "return-outside-window", "wait" end
  local radius = Game.range()
  local impact = predict(match, age, root.Position, velocity, radius, horizon, H, nil, false, plan)
  if not impact then return "ball-outside-native-window", "wait" end
  -- Opening must cover the later contact. A repeat must arrive before
  -- the earlier parry, including if a moving player stops suddenly.
  local first = impact
  if plan.velocity.Magnitude > 0.01 then
    plan.velocity = ZERO
    local stationary = predict(match, age, root.Position, velocity, radius, horizon, H, nil, false, plan)
    if not stationary and not opened then return "movement-unconfirmed", "wait" end
    if stationary then
      first, impact = min(first, stationary), max(impact, stationary)
    end
  end
  D.spamBallImpactMs = impact * 1000
  local state = AS.state
  if opened or (not opening and state.lastRequestFlight == s.flightId) then
    local deadline = now + first - ping - Game.uncertainty(false)
    state.queueDeadline = deadline
    if deadline <= now then return "queue-after-parry", "wait" end
  end
end

AS.deactivationGates = { AS.clashExit, AS.flightExit, AS.ballWindowExit }
AS.exitContext = { plan = {} }

function AS.exitReason(a, now)
  now = now or clock()
  local state = AS.state
  local status = workspace:GetAttribute("MatchStatus")
  local target = workspace:GetAttribute("GameBallTarget")
  local lives = Game.getData(player, "Lives", nil)
  -- Stop only for affirmative terminal evidence. Missing dependencies wait.
  if finite(status) and status ~= (Game.enum and Game.enum.InGame or 6) then return "match-ended", "stop" end
  if (humanoid and humanoid.Health <= 0) or (finite(lives) and lives <= 0) then return "owner-dead", "stop" end
  if AP:missed(a) then return "confirmed-miss", "stop" end
  if Game.frozenUntil() then return "illusion-frozen", "stop" end
  local ballData = child(workspace, "BallData")
  if ballData and ballData:GetAttribute("Frozen") == true then return "ball-frozen", "stop" end
  -- Follow a confirmed new return without treating a changed pair as a miss.
  local by = workspace:GetAttribute("LastParryBy")
  if target == uid and finite(by) and by ~= 0 and by ~= uid and by ~= state.partnerId
    and workspace:GetAttribute("LastParryTarget") == uid and Game.targetConfirmed(match, uid)
    and AS.nativePartner() == by then
    local nextPlayer, nextRoot = Game.liveOpponent(by)
    if not nextPlayer then return "partner-transition", "wait" end
    state.partnerId, state.targetId, state.targetPlayer = by, by, nextPlayer
    state.targetRoot, state.targetCharacter = nextRoot, nextPlayer.Character
    state.clashStartedAt = workspace:GetAttribute("ClashStartedAt")
    AS.watchRoute(nextPlayer)
  end
  local who, other, unavailable = Game.liveOpponent(state.partnerId, state.targetId == state.partnerId and state.targetPlayer or nil)
  if not who and unavailable == "player-death" then return unavailable, "stop" end
  if who and state.targetCharacter and state.targetCharacter ~= who.Character then return "character-replaced", "stop" end
  if mode ~= "match" or not finite(status) then return "match-data-unconfirmed", "wait" end
  if not root or not root.Parent or root.Parent ~= player.Character
    or not humanoid or humanoid.Parent ~= player.Character then return "owner-data-unconfirmed", "wait" end
  if not a:IsOwnerAlive() then return "owner-state-unconfirmed", "wait" end
  local currentAbility = Game.blockAbility()
  if currentAbility and currentAbility ~= a then return "transport-replaced", "stop" end
  if not currentAbility or not H or not Game.game then return "transport-unavailable", "wait" end
  if not ball or not ball.Parent or not ball:IsA("BasePart") then return "ball-unavailable", "wait" end
  local currentBall = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
  if currentBall ~= ball then return "ball-unavailable", "wait" end
  if not finite(target) or target == 0 then return "target-unconfirmed", "wait" end
  if not who then return unavailable or "player-unavailable", "wait" end
  state.targetId, state.targetPlayer, state.targetCharacter, state.targetRoot = state.partnerId, who, who.Character, other
  local routeReason, routeAction = AS.route(who, other, now)
  if routeAction == "stop" or routeAction == "wait" then return routeReason, routeAction end
  local context = AS.exitContext
  context.sample, context.stamp, context.target = match.sample, Game.server(), target
  context.who, context.other = who, other
  for _, gate in ipairs(AS.deactivationGates) do
    local reason, action = gate(a, now, context)
    if reason then return reason, action or "wait" end
  end
end

function AS.checkStop(now)
  local a = AS.state.ability
  if not a then return false end
  local action, reason = AS.preflight(a, now or clock())
  if action == "stop" then
    AS.stop(reason)
    Runtime.queue()
    return true
  end
  D.spamming = action == "run"
  return action ~= "run"
end

function AS.preflight(a, now)
  if CONFIG.nativeClashOnly then
    local inClash = mode == "match" and Game.game ~= nil and Game.game:IsInClash(player) == true
    local action, reason = inClash and "run" or "stop", inClash and "native-clash-on" or "native-clash-off"
    D.spamGate, D.spamGateReason, D.inClash = action, reason, inClash
    D.spamExitEvidence = "native-clash"
    return action, reason
  end
  local reason, disposition = AS.exitReason(a, now)
  -- No timeout converts absent evidence into a terminal exit.
  local action = disposition == "stop" and "stop" or (disposition == "wait" and "wait" or "run")
  if action == "wait" and D.spamGateReason ~= reason then
    AS.state.lastWait, AS.state.waitAt = reason, now
  end
  D.spamGate, D.spamGateReason = action, reason
  D.spamExitEvidence = disposition or "verified"
  return action, reason
end

function AS:admit(a, now)
  local function reject(reason)
    D.spamAdmissionReason = reason
    return false
  end
  if not a or not a:IsOwnerAlive() then return reject("transport-unavailable") end
  if AP:missed(a) then return reject("miss") end
  local target, s = workspace:GetAttribute("GameBallTarget"), match.sample
  if s and match.redirectFlight == s.flightId then return reject("redirected-flight") end
  if not root or not H or not s or not finite(target) or target == 0 or not Game.targetConfirmed(match, target) then
    return reject("await-current-flight")
  end
  if (s.possessed and not s.grace) or (s.speed <= 0 and not s.grace) then return reject("flight-unavailable") end
  local partner = AS.nativePartner()
  if not finite(partner) or partner == uid or partner == 0 then return reject("no-native-clash") end
  if target ~= uid and target ~= partner then return reject("exchange-changed") end
  AS.read(now)
  if not AS.confirmedPair() then return reject("await-established-clash") end
  if not finite(AS.stamp) or now - AS.parryClock < -0.02
    or now - AS.parryClock > CONFIG.clashTargetAge then return reject("await-recent-parry") end
  local who, other = Game.liveOpponent(partner)
  if not who then return reject("player-unavailable") end
  local reach = AS.activationReach(Game.range(), Game.range(who))
  if (root.Position - other.Position).Magnitude > reach then return reject("activation-outside-radius") end
  local reason = AS.route(who, other, now, true)
  if reason then return reject(reason) end
  D.spamEntryGate, D.spamEntryReach = "established-clash", reach
  return { partner = partner, reason = D.spamEntryGate }
end

function AS:decide(a, now)
  if AS.state.ability then return AS.preflight(AS.state.ability, now) end
  if not a then return "idle", "transport-unavailable" end
  local entry = self:admit(a, now)
  return entry and "start" or "idle", nil, entry
end

-- Auto Spam owns the exchange, scheduling and the decision to send.

function AS.snapshot(reason)
  local state, now = AS.state, clock()
  return {
    at = now, stop = reason, gate = D.spamGate, reason = D.spamGateReason,
    lastWait = state.lastWait, waitAt = state.waitAt,
    redirectTarget = D.redirectTarget, redirectAim = D.redirectAim, outsideWindow = D.redirectOutside,
    partner = state.partnerId, localAim = D.spamLocalCameraTarget, remoteAim = D.spamRemoteCameraTarget,
    flight = match.sample and match.sample.flightId,
    lastRequestFlight = state.lastRequestFlight, request = state.lastRequestKind,
    impactMs = state.lastImpactMs, windowMs = state.lastWindowMs, queueSlackMs = state.lastQueueSlackMs,
    sinceRequestMs = state.lastNativeAt and (now - state.lastNativeAt) * 1000,
    blocked = state.lastBlocked, pingMs = ping * 1000,
  }
end

function AS.reset(reason)
  if AS.state.ability then AS.lastExchange = AS.snapshot(reason or "reset") end
  AS.watchRoute(nil)
  Runtime.cancel()
  spamEpoch = spamEpoch + 1
  table.clear(AS.state)
  D.spamming, D.inClash, D.spamStopReason = false, false, nil
end

function AS.stop(reason)
  if not AS.state.ability then return false end
  if reason == "target-redirect" or reason == "local-redirect" or reason == "opponent-redirect" or reason == "spatial-redirect" then
    match.redirectFlight = match.sample and match.sample.flightId
  end
  AS.reset(reason)
  S.spamStops = S.spamStops + 1
  D.spamming, D.inClash, D.spamStopReason = false, false, reason
  D.spamGate, D.spamGateReason = "stop", reason
  D.status = "spam encerrado: " .. reason
  Runtime.log("spam-stop", reason)
  return true
end

function AS.playerDied(who)
  if mode ~= "match" or not AS.state.ability or not who then return end
  if who == player then
    AS.stop("owner-dead")
    return
  end
  if who.UserId ~= AS.state.partnerId then return end
  AS.read(clock())
  AS.stop("player-death")
  D.spamDeathUserId = who.UserId
end

-- The click sender has no exchange state or targeting logic.
function Spam.click(a)
  if not CONFIG.nativeClashOnly then return Game.deflect(a, "spam") end
  -- The temporary clash motor is an input driver, not a flight predictor.
  -- TouchTap is the same native entry used by the game's ClashLab client.
  if not running or mode ~= "match" or not a or Game.blockAbility() ~= a
    or not a:IsOwnerAlive() then return false, "transport-unavailable" end
  if Game.frozenUntil() then return false, "illusion-frozen" end
  if Game.inputBusy then return false, "input-busy" end
  local chat = game:GetService("TextChatService"):FindFirstChild("ChatInputBarConfiguration")
  if UIS:GetFocusedTextBox() or (chat and chat.IsFocused) then return false, "keyboard-text-focused" end
  if not a:IsAvailable(true) then return false, "native-cooldown" end
  local gate = Game.nativePressGate(a, clock())
  if gate then return false, gate end
  if not Game.game or Game.game:IsInClash(player) ~= true then return false, "native-clash-off" end
  S.spamAttempts = S.spamAttempts + 1
  local event = child(RS, "TouchTap")
  local state = AS.state
  state.pendingSpamUntil = clock() + CONFIG.serverClickGap
  if event and event:IsA("BindableEvent") then
    local ok, reason = pcall(event.Fire, event)
    if ok then
      D.spamInputRoute = "TouchTap"
      return true
    end
    D.spamInputError = tostring(reason)
    state.pendingSpamUntil = nil
    -- Do not fall through after a possibly dispatched native input.
    return false, "touch-tap-error"
  end
  if type(a.Deflect) ~= "function" then
    state.pendingSpamUntil = nil
    return false, "native-deflect-unavailable"
  end
  local ok, reason = pcall(a.Deflect, a)
  if ok then
    D.spamInputRoute = "Deflect"
    return true
  end
  state.pendingSpamUntil = nil
  D.spamInputError = tostring(reason)
  return false, "native-call-error"
end

function AS.nativeTick(a, now, epoch)
  local state = AS.state
  if AS.checkStop(now) then return end
  if now < (state.clickAt or 0) or Game.inputBusy then return end
  local limit = Game.clickLimit()
  if limit <= 0 then
    state.lastBlocked = "native-capacity"
    return
  end
  local interval = max(CONFIG.serverClickGap, 1 / min(CONFIG.nativeClashCps, limit))
  -- Reserve the next dispatch slot even when a call fails. No retry bursts.
  state.clickAt = now + interval
  state.busy = true
  local dispatched, reason = Spam.click(a)
  if epoch ~= spamEpoch then return end
  state.busy = false
  if dispatched then
    state.lastBlocked = nil
    state.lastDispatchAt = now
    D.spamLastDispatchAt = now
    S.spamDispatches = (S.spamDispatches or 0) + 1
  else
    state.lastBlocked = reason or "input-declined"
    -- A blocked admission never sent an input; reconsider on the next phase.
    -- Actual native-call errors retain the reserved cadence.
    if reason == "native-cooldown" or reason == "native-spacing" or reason == "input-busy" then
      state.clickAt = now
    end
  end
  D.spamLastBlocked = state.lastBlocked
end

function AS.tick(checked)
  local state, now = AS.state, clock()
  local a, epoch = state.ability, spamEpoch
  if not running or not a or state.busy then return end
  if CONFIG.nativeClashOnly then
    AS.nativeTick(a, now, epoch)
    return
  end
  local flight = match.sample and match.sample.flightId
  local opening = a:IsAvailable(true)
  -- Rejected server presses also advance its debounce. Never repeat into
  -- an active cooldown or consume the next flight's available press.
  if not opening or state.lastRequestFlight == flight then
    if not checked then AS.checkRoute() end
    return
  end
  if now + 1e-6 < (state.clickAt or 0) then
    if not checked then AS.checkRoute() end
    return
  end
  if not checked then
    if AS.checkStop(now) then return end
  end
  local interval = max(CONFIG.serverClickGap, 1 / max(1, Game.clickLimit()))
  if checked and not AS.checkRoute() then return end
  if epoch ~= spamEpoch or match.sample == nil or match.sample.flightId ~= flight
    or match.sample.targetId ~= uid or workspace:GetAttribute("GameBallTarget") ~= uid then return end
  -- Recheck after camera and prediction work. Never spend the next
  -- flight's cooldown on a delayed repeat for the previous flight.
  if state.queueDeadline and clock() >= state.queueDeadline then
    state.lastBlocked = "queue-after-parry"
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
    state.lastImpactMs, state.lastWindowMs = D.spamBallImpactMs, D.spamWindowMs
    state.lastQueueSlackMs = state.queueDeadline and (state.queueDeadline - now) * 1000
    state.lastBlocked = nil
    if opening then match.blockedFlight = flight end
  else
    state.lastBlocked = blocked or "input-declined"
    if blocked == "native-spacing" and finite(a.LastDeflectCallAt) then
      Runtime.schedule(a.LastDeflectCallAt + CONFIG.serverClickGap)
    end
  end
end

function AS.pump(checked)
  local state = AS.state
  if not running or not state.ability or state.busy then return end
  local epoch = spamEpoch
  local ok, err = pcall(AS.tick, checked == true)
  if not ok then
    if spamEpoch == epoch then AS.stop("runtime-error") end
    Runtime.report(err)
  end
end

function AS.update(a, now)
  if not CONFIG.autoSpamEnabled then
    if AS.state.ability then AS.stop("disabled") end
    return false
  end
  if AS.state.ability and AS.state.ability ~= a then AS.stop("transport-replaced") end
  if CONFIG.nativeClashOnly then
    local action, reason = AS.preflight(a, now)
    if action == "stop" or not a then
      if AS.state.ability then AS.stop(action == "stop" and reason or "transport-unavailable") end
      return false
    end
    if not AS.state.ability then
      AS.reset()
      AS.state.ability, AS.state.clickAt = a, now
      D.clashDetector, D.spamAdmissionReason = "native-clash-only", "admitted"
    end
    D.inClash, D.spamming = true, true
    D.status = "spam de clash nativo"
    AS.pump(true)
    return AS.state.ability ~= nil and D.inClash == true
  end
  local action, reason, entry = AS:decide(a, now)
  if action == "idle" then return false end
  if action == "stop" then
    if AS.state.ability then AS.stop(reason) end
    return false
  end
  if action == "start" then
    local who = Game.liveOpponent(entry.partner)
    if not who then return false end
    AS.reset()
    AS.watchRoute(who)
    AS.state.ability, AS.state.partnerId, AS.state.clickAt = a, entry.partner, now
    AS.state.clashStartedAt = workspace:GetAttribute("ClashStartedAt")
    D.clashDetector = entry.reason
    D.spamAdmissionReason = "admitted"
    action, reason = AS.preflight(a, now)
    if action == "stop" then
      AS.stop(reason)
      return false
    end
  end
  D.inClash, D.spamming = true, action == "run"
  if action == "wait" then return false end
  if not D.transportReady and not Game.resolveTransport() then
    D.spamming, D.spamGate, D.spamGateReason = false, "wait", "transport-unavailable"
    return false
  end
  D.status = "spam de clash local"
  AS.pump(true)
  return D.spamming == true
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
  if AS.state.ability then
    local ok, e = xpcall(AS.checkStop, debug.traceback)
    if not ok then
      if AS.state.ability then AS.stop("runtime-error") else Runtime.cancel() end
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
    if AS.state.ability then AS.stop("runtime-error") else Runtime.cancel() end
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
Runtime.track(workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(function()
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
-- Multiple scheduler phases share the same native server debounce.
-- Event-driven evaluation can still admit or stop spam independently.
for _, phase in ipairs({ "PreRender", "PreSimulation", "PostSimulation" }) do
  local ok, connection = pcall(function() return Run[phase]:Connect(AS.pump) end)
  if ok then Runtime.track(connection) end
end
Runtime.track(Run.Heartbeat:Connect(function(dt)
  AS.trackDash(clock())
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
  AS.pump()
end))

Runtime.track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
  AS.watchRoute(AS.state.targetPlayer)
  AS.routeChanged()
end))
Runtime.track(Players.PlayerAdded:Connect(Game.watchDeaths))
Runtime.track(Players.PlayerRemoving:Connect(function(who)
  if AS.state.ability and AS.state.partnerId == who.UserId then
    AS.stop("player-left")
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
env.AutoParryLabDiagnostics = function()
  return { version = D.version, phase = D.phase, matchPhase = D.matchPhase, matchReady = D.matchReady,
    modules = table.clone(D.modules), missing = D.missing and table.clone(D.missing) or {},
    abilityStatus = D.abilityStatus, transportReady = D.transportReady, transport = D.matchTransport,
    pressObservation = D.pressObservation, hookError = D.hookError, lastError = D.lastError,
    desktopKey = D.desktopKey, keyboardBackend = D.keyboardBackend, keyboardError = D.keyboardError,
    inputRoute = D.inputRoute, inputRouteError = D.inputRouteError,
    mode = D.mode, abilitySource = D.abilitySource, abilityQueryStatus = D.abilityQueryStatus, targetGate = D.targetGate,
    matchStatus = workspace:GetAttribute("MatchStatus"), lives = player:GetAttribute("Lives"), nativeRepState = Game.rep and Game.rep.hasState,
    status = D.status, lastPressGateReason = D.lastPressGateReason, packetRejection = D.lastPacketRejection,
    packets = S.packets, calls = S.calls, updateStatus = D.updateStatus,
    spamActive = D.inClash, spamGate = D.spamGate, spamGateReason = D.spamGateReason,
    spamAttempts = S.spamAttempts, spamDispatches = S.spamDispatches or 0, spamNativePresses = S.spamCalls,
    spamInputRoute = D.spamInputRoute, spamInputError = D.spamInputError,
    spamLastBlocked = D.spamLastBlocked, spamLastDispatchAt = D.spamLastDispatchAt }
end
env.AutoParryLabStats = function()
  return {
    active = AS.state.ability ~= nil, spamming = D.spamming, matchReady = D.matchReady,
    abilityStatus = D.abilityStatus, transportReady = D.transportReady, hookError = D.hookError,
    current = AS.state.ability and AS.snapshot() or nil,
    lastExchange = AS.lastExchange and table.clone(AS.lastExchange) or nil,
    nativeCpsLimit = Game.clickLimit(), requests = S.spamCalls, dispatches = S.spamDispatches or 0,
    attempts = S.spamAttempts, spamGate = D.spamGate, spamBlocked = D.spamLastBlocked,
    inputRoute = D.spamInputRoute, lastError = D.lastError, rearmedFlight = D.rearmedFlight,
    lastFierceReason = D.lastFierceReason, lastFierceFlight = D.lastFierceFlight,
    fierceWindowMs = D.fierceWindowMs,
  }
end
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
