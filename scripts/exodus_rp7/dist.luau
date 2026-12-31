--!strict
-- [[ updater ]]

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
  local source = httpGet("https://raw.githubusercontent.com/Repp35/random-/" .. sha .. "/scripts/exodus_rp7/dist.luau")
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

--!strict
-- [[ config ]]

-- configuration
local CONFIG = {
  autoUpdateInterval = 10,
  defaultCps = 50,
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
  auxWindowFactor = 0.45,
  targetPredictionMaxAge = 0.10,
  targetPredictionAngleGap = 0.06,
  targetPredictionDistanceGap = 2,
}

--!strict
-- [[ helpers ]]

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

--!strict
-- [[ flights ]]

-- flights
local function feed() return { epoch = 0, floor = -INF, spent = false, shots = {} } end
local function reset(f, reason)
  if reason ~= "target-left" then
    f.previousParry, f.latestParry = nil, nil
  end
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

--!strict
-- [[ trajectory ]]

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

--!strict
-- [[ context ]]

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
  version = "10.3.0-Returns",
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
AP.enabled = true
Spam.manualEnabled = false
local spamEpoch = 0
local cosmeticWatches = {}
local savedSwordSounds, savedWeaponVFX, savedShowAuras
local mutedVisuals = setmetatable({}, { __mode = "k" })
local specs = {
  { "bossHook", "Gameplay/BossRaid/BossHook", false },
  { "info", "GameInfo", "GameInfo" },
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

--!strict
-- [[ scheduler ]]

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
function Runtime.ballChanged(s)
  if s and s.targetId == uid and AP.enabled and not AP.simpleLatched and mode == "match" then
    Runtime.wake()
  else
    Runtime.queue()
  end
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
    Runtime.wake()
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
  Spam.manualEnabled = false
  if Game.saveUiPositions then pcall(Game.saveUiPositions) end
  if Game.saveUiSettings then pcall(Game.saveUiSettings) end
  if Game.uiWindow then
    pcall(Game.uiWindow.Destroy, Game.uiWindow)
    Game.uiWindow = nil
  end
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

--!strict
-- [[ click method ]]

CONFIG.clickMethod = "Button"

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
function Game.rp7Click(observed, allowRemote, prepared)
  local state = Spam.state
  local ability = state.busy and not observed and state.ability
  local token = ability and Game.lastClientClick(ability)
  local before = ability and ability.LastDeflectCallAt
  local pending = state.pendingButton
  if ability and pending then
    if pending.ability == ability and pending.token == token and pending.before == before then
      if clock() - pending.at < CONFIG.nativeClickGap then return nil end
      state.pendingButton = nil
      return false
    end
    state.pendingButton = nil
  end
  local function result(sent)
    if sent and ability and ability.LastDeflectCallAt == before and Game.lastClientClick(ability) == token then
      if finite(before) and clock() - before < CONFIG.nativeClickGap then return nil end
      state.pendingButton = { ability = ability, token = token, before = before, at = clock() }
      return nil
    end
    return sent
  end
  local anime, phantom
  if prepared and prepared.first and prepared.first:IsDescendantOf(player) then
    anime = prepared.first
    if prepared.second and prepared.second:IsDescendantOf(player) then phantom = prepared.second end
  elseif prepared and not prepared.first and prepared.second and prepared.second:IsDescendantOf(player) then
    phantom = prepared.second
  else
    anime, phantom = Game.rp7BlockButtons()
  end
  if anime then
    local down = Game.rp7FireConnections(anime, "MouseButton1Down")
    if down then
      Game.rp7FireConnections(anime, "MouseButton1Up")
      return result(true)
    end
  end
  if phantom then return result(Game.rp7FireConnections(phantom, "MouseButton1Down")) end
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
  local chat = Game.chatInput or game:GetService("TextChatService"):FindFirstChild("ChatInputBarConfiguration")
  Game.chatInput = chat
  if UIS:GetFocusedTextBox() or (chat and chat.IsFocused) then return false, "keyboard-text-focused" end
  if not running or mode ~= "match" or Game.blockAbility() ~= a or not a:IsOwnerAlive() or Game.frozenUntil() or not AP:inputTargetReady(origin) then
    return false, "button-gate"
  end
  local before = a.LastDeflectCallAt
  local function changed() return a.LastDeflectCallAt ~= before or Game.lastClientClick(a) ~= previous end
  local ok, fired
  if CONFIG.clickMethod == "Nativo" then
    ok, fired = Game.inputAttempt("Deflect nativo", a.Deflect, a)
    fired = ok and changed()
  else
    local prepared = origin == nil and AP.prepared or nil
    ok, fired = Game.inputAttempt("RP7 button", Game.rp7Click, changed, false, prepared)
    if origin == nil and ok and fired == false and not changed() and AP:pressReady(a) and not Game.nativePressGate(a, clock()) then
      ok, fired = Game.inputAttempt("Deflect nativo (sem botão)", a.Deflect, a)
      fired = ok and changed()
    end
  end
  if not ok or not fired then return false, "input-unavailable" end
  if changed() then return true end
  return false, "button-input-unobserved"
end
function Game.resolveTransport()
  local a = Game.blockAbility()
  D.transportReady = a ~= nil and type(a.Deflect) == "function" and type(a.SendPress) == "function" and Game.clickQueue(a) ~= nil
  if D.transportReady then Game.bindPressObserver(a) end
  D.matchTransport, D.requestedCps = "RP7 button", CONFIG.spamCps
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
    local now = clock()
    if now < AP:clickReadyAt(nil) then return false, "ap-click-gap" end
    if not Game.rp7Click(nil, false) then return false, "button-unavailable" end
    AP.lastClickAt = now
    return true
  end
  if not running or not a or Game.blockAbility() ~= a then return false end
  if Game.frozenUntil() then return false, "illusion-frozen" end
  if origin == "fierce" then
    if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match) or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
    return AP:useFierce(match, a, fierce, "miss")
  end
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
  Spam.defense = nil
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
  local s = match.sample
  if
    not running
    or not AP.enabled
    or mode ~= "match"
    or not s
    or s.targetId ~= by
    or by == uid
    or not finite(by)
    or not vector(position)
    or not finite(speed)
    or speed <= 0
    or (flightId ~= nil and flightId ~= (s.flightId + 1) % 4294967296)
    or not Game.fresh(s, clock(), Game.server())
  then
    return
  end
  match.hit = { at = clock(), position = position, by = by, speed = speed, flight = s.flightId }
  Game.returnSignal()
end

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
function AP:inputTargetReady(origin) return origin == "illusion" or Game.targetConfirmed(match, uid) end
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
    local native = table.clone(decoded)
    native.bufferSnapshot = true
    decoded.flightId, decoded.nativeSeq, decoded.returnTime, decoded.returning = flightId, decoded.seq, 0, false
    decoded.nativeFlight = native
    if Game.acceptMatch(decoded, "decoded-buffer") then Runtime.ballChanged(decoded) end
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
    bounced = bounced == true,
    nativeFlight = native,
  }
  if Game.acceptMatch(s, "BallSyncData") then Runtime.ballChanged(s) end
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
  AP.clearWatch()
  AP.hint, AP.prepared = nil, nil
  AP.pull = nil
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
  local function watchCharacter(char) Game.watchCosmeticVFX(char, prefix) end
  Runtime.bind(prefix .. "character", who, who.CharacterAdded, watchCharacter)
  watchCharacter(who.Character)
end

--!strict
-- [[ returns ]]

function AP.readBlock(track)
  local s, watch = match.sample, AP.watch
  if
    not running
    or not AP.enabled
    or mode ~= "match"
    or not s
    or not watch
    or not root
    or s.targetId ~= watch.id
    or s.flightId ~= watch.flight
    or watch.armed
    or workspace:GetAttribute("GameBallTarget") ~= watch.id
  then
    return
  end
  local animation = track.Animation
  local name = animation and animation.Name or track.Name
  if name ~= "BlockStart" and name ~= "BlockLoop" and name ~= "Parry" then return end
  if not Game.fresh(s, clock(), Game.server()) or not watch.part.Parent then return end
  if track.IsPlaying == false then return end
  watch.track, watch.checked = track, s
  local who, pos = watch.who, watch.part.Position
  local window = Game.deflectWindow(s.speed, false, nil, who)
  local reach = Game.range(who) + s.speed * (window * 0.8 + (Game.apPing or ping))
  if not finite(reach) or (s.position - pos).Magnitude > reach then return end
  local camera = Game.getData(who, "CamCFrame", nil)
  if typeof(camera) ~= "CFrame" or not vector(camera.Position) or not vector(camera.LookVector) or not Game.aim then return end
  local origin = (camera.Position - pos).Magnitude > 64 and pos or camera.Position
  local team = who:GetAttribute("PlayerTeam")
  local candidate = Game.aim:FindClosestPlayerToCameraFromArray(who, origin, camera.LookVector, AP.roster(), team ~= nil)
  if not candidate then return end
  watch.armed, watch.track = true, nil
  D.predictedTarget, D.predictionEvidence = candidate.UserId, name
  D.predictionStatus, D.predictionResolution, D.predictionError = "camera", nil, nil
  S.predictionCalls = (S.predictionCalls or 0) + 1
  AP.hint = { track = track, by = watch.id, flight = s.flightId, target = D.predictedTarget, at = clock() }
  if candidate == player and CONFIG.clickMethod == "Button" then
    local first, second = Game.rp7BlockButtons()
    AP.hint.first, AP.hint.second = first, second
  end
  if candidate == player and Spam.enabled and Spam.tryBlock then Spam.tryBlock(AP.hint) end
end
function AP.blockHint(track)
  local ok, err = pcall(AP.readBlock, track)
  if not ok then D.predictionError = tostring(err) end
end
function AP.resolveHint(s, now)
  local hint = AP.hint
  if not hint then return end
  if now - hint.at > CONFIG.targetPredictionMaxAge then
    AP.hint = nil
    if not hint.resolved then D.predictionStatus = "expired" end
    return
  end
  if
    not s
    or s.pendingFrom
    or s.flightId ~= workspace:GetAttribute("GameBallFlight")
    or s.flightId ~= (hint.flight + 1) % 4294967296
    or s.targetId ~= workspace:GetAttribute("GameBallTarget")
    or hint.by ~= workspace:GetAttribute("LastParryBy")
    or s.targetId ~= workspace:GetAttribute("LastParryTarget")
  then
    return
  end
  if not hint.resolved then
    hint.resolved = true
    local correct = hint.target == s.targetId
    local counter = correct and "predictionConfirmations" or "predictionRejections"
    S[counter] = (S[counter] or 0) + 1
    D.predictionStatus = correct and "confirmed" or "rejected"
    D.predictionResolution = s.targetId
    D.hintLeadMs = (now - hint.at) * 1000
  end
  if hint.target == uid and s.targetId == uid then AP.prepared = hint end
end
function AP.watchOpponent(s)
  if not s or s.targetId == uid or not root or not Game.fresh(s, clock(), Game.server()) then
    AP.clearWatch()
    return
  end
  local watch = AP.watch
  if watch and watch.id == s.targetId and watch.flight == s.flightId and watch.part.Parent and watch.animator.Parent then
    if watch.track and watch.checked ~= s then
      if watch.track.IsPlaying then
        AP.blockHint(watch.track)
      else
        watch.track = nil
      end
    end
    return
  end
  AP.clearWatch()
  local who, part = Game.liveOpponent(s.targetId)
  if not who or not Game.opponentInfo then return end
  local animator = Game.opponentInfo.humanoid:FindFirstChildOfClass("Animator")
  if not animator then return end
  AP.watch = { id = s.targetId, flight = s.flightId, who = who, part = part, animator = animator }
  Runtime.bind("ap-block", animator, animator.AnimationPlayed, AP.blockHint)
  for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
    if track.IsPlaying then AP.blockHint(track) end
  end
end
function AP.clearWatch()
  if AP.watch then
    Runtime.bind("ap-block", nil)
    AP.watch = nil
  end
end
function Game.resolveReturn(now)
  local s = match.sample
  if not s or not (match.hit or s.pendingFrom) then return end
  local flight = workspace:GetAttribute("GameBallFlight")
  local stamp = workspace:GetAttribute("LastParryAt")
  local by = workspace:GetAttribute("LastParryBy")
  if
    not finite(flight)
    or not finite(stamp)
    or not finite(by)
    or by == uid
    or workspace:GetAttribute("GameBallTarget") ~= uid
    or workspace:GetAttribute("LastParryTarget") ~= uid
    or not Game.fresh(s, now, Game.server())
  then
    return
  end
  if s.pendingFrom then
    if s.pendingFrom == by and flight == (s.flightId + 1) % 4294967296 and stamp >= s.pendingAfter and stamp <= s.serverTime then
      s.flightId, s.pendingFrom, s.pendingAfter = flight, nil, nil
      AP.simpleLatched, match.hit = false, nil
      D.flightId, D.matchStateSource = flight, "buffer-reconciled"
      S.reconciled = (S.reconciled or 0) + 1
    end
    return
  end
  local hit = match.hit
  if not hit or now - hit.at > 0.075 then
    match.hit = nil
    return
  end
  if
    s.targetId ~= by
    or hit.by ~= by
    or hit.flight ~= s.flightId
    or flight ~= (s.flightId + 1) % 4294967296
    or stamp <= s.serverTime
    or stamp - s.serverTime > 0.12
    or stamp == AP.observedStamp
    or not Game.info
    or Game.info.BallRespawnToCenter ~= false
  then
    return
  end
  local server = Game.server()
  if stamp > server + 0.02 or server - stamp > min(Game.ageLimit("match"), (Game.apPing or ping) + 0.075) then return end
  if not root or (hit.position - root.Position).Magnitude > CONFIG.maxRadius then return end
  local travel = math.max(s.speed, hit.speed) * (stamp - s.serverTime) + 2
  if (hit.position - s.position).Magnitude > travel then return end
  local contact = {
    contact = true,
    targetId = uid,
    flightId = flight,
    position = hit.position,
    speed = hit.speed,
    receivedAt = hit.at,
    serverTime = stamp,
    receivedAtServer = server,
  }
  match.hit, match.sample = nil, contact
  Game.restartFlight(contact, "confirmed-hit")
  AP.simpleLatched = false
  D.matchStateSource, D.flightId = "confirmed-hit", flight
  S.confirmedHits = (S.confirmedHits or 0) + 1
end
function Game.returnSignal(flightChanged)
  local s = match.sample
  if
    running
    and mode == "match"
    and AP.enabled
    and not AP.simpleLatched
    and s
    and s.targetId == uid
    and not s.pendingFrom
    and not s.contact
    and s.flightId == workspace:GetAttribute("GameBallFlight")
    and workspace:GetAttribute("GameBallTarget") == uid
    and flightChanged == true
  then
    Runtime.wake()
    return
  end
  local by = s and (s.pendingFrom or (match.hit and match.hit.by))
  if
    by
    and running
    and mode == "match"
    and AP.enabled
    and workspace:GetAttribute("GameBallTarget") == uid
    and workspace:GetAttribute("GameBallFlight") == (s.flightId + 1) % 4294967296
    and workspace:GetAttribute("LastParryBy") == by
    and workspace:GetAttribute("LastParryTarget") == uid
  then
    Runtime.wake()
  else
    Runtime.queue()
  end
end

--!strict
-- [[ auto parry ]]

CONFIG.apWindowFactorMax = 0.4
CONFIG.apPrecision = 100
function AP:observePress(a, now)
  if Spam.state.busy then return end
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
    if now >= window.untilAt then self.attempt = nil end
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
  local s = f.sample
  if
    not s
    or s.pendingFrom ~= nil
    or s.targetId ~= id
    or workspace:GetAttribute("GameBallTarget") ~= id
    or s.flightId ~= workspace:GetAttribute("GameBallFlight")
    or (s.contact and clock() - s.receivedAt > 0.075)
    or not Game.fresh(s, clock(), Game.server())
    or not ball
    or ball ~= Game.currentBall()
  then
    return false
  end
  local data = child(workspace, "BallData")
  return data ~= nil and data:GetAttribute("Frozen") ~= true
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
  elseif not a:IsAvailable(true) then
    reason = "block-active-or-unavailable"
  elseif Game.frozenUntil() then
    reason = "illusion-frozen"
  elseif not self:targetConfirmed(match) then
    reason = "target-unconfirmed"
  end
  D.lastPressGateReason = reason
  return reason == nil
end
function AP.dispatch(f, a, impactAt)
  if f.red ~= true or not running then return end
  local now, training = clock(), mode == "training"
  if training and f.spent then return end
  local b = budgets[mode]
  local at
  if training then
    at = max(now, b.last + CONFIG.trainGap, lockout, trainPending, AP:clickReadyAt(nil))
  else
    if f ~= match or AP.simpleLatched then
      D.status = "aguardando novo alvo confirmado"
      return
    end
    at = max(now, AP:clickReadyAt(a))
  end
  D.apClickGapMs, D.apClickWaitMs = (training and CONFIG.trainGap or CONFIG.serverClickGap) * 1000, max(0, at - now) * 1000
  if at > now then
    D.status = "aguardando intervalo do AP"
    Runtime.schedule(at)
    return
  end
  if not training and (not f.sample or not a) then return end
  local shot = training and reserve(f, now, Game.server()) or AP:reserve(now, Game.server())
  local ok, result, reason
  if training then
    ok, result, reason = pcall(Game.deflect, a)
    D.trainingTransport = "RP7 button"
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
    if not training and reason == "button-input-unobserved" then
      f.blockedFlight, AP.targetLatched, AP.simpleLatched = shot.flightId, true, true
      D.status = "aguardando confirmação da entrada"
      return
    end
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
    f.blockedFlight, AP.targetLatched, AP.simpleLatched = shot.flightId, true, true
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
function AP.matchRadius(s, offset, distance, radius, window, net, frameTime, age, confirmedReturn)
  local closing = s.speed
  if s.previousPosition and distance > 0 then
    local delta = s.position - s.previousPosition
    local radial = -delta:Dot(offset) / (distance * s.sampleInterval)
    if not finite(radial) then return nil end
    closing = clamp(radial, 0, s.speed)
  end
  local step = min(frameTime, 0.05)
  local transit = clamp(s.receivedAtServer - s.serverTime, 0, net + step)
  local interval = min(s.sampleInterval or step, 0.05)
  local ceiling = window * CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100)
  local elapsed = clamp(age or 0, 0, min(interval + step, 0.05))
  local bonus = confirmedReturn and min(step, interval) or 0
  local lead = net + min(ceiling, transit + interval + step + elapsed + bonus)
  return radius + closing * lead, lead, closing
end
function AP.evaluate()
  local now = clock()
  AP.prepared = nil
  D.effectiveTarget = workspace:GetAttribute("GameBallTarget")
  if not AP.enabled then
    AP.clearWatch()
    AP.hint, match.hit = nil, nil
    D.status = "auto parry desativado"
    Runtime.cancel()
    return
  end
  local chosen, zone = Game.choose()
  D.mode = chosen or "idle"
  if chosen ~= mode or zone ~= area then
    AP.clearWatch()
    AP.hint, match.hit = nil, nil
    mode, area, active = chosen, zone, nil
    AP.bossArmed = chosen == "boss"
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
    if red then
      Game.resolveReturn(now)
      AP.clearWatch()
    end
    AP.resolveHint(match.sample, now)
    Game.observeParry()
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
    if a then AP:observeWindow(a, now) end
    active = f
    if AP.simpleLatched then
      AP.pause("aguardando troca de alvo")
      return
    end
    if red ~= true then
      AP.watchOpponent(f.sample)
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
  if f.red ~= true or not s or (s.training and f.spent) then
    AP.pause("aguardando passagem")
    return
  end
  if not s.training and (AP.simpleLatched or not AP:targetConfirmed(f)) then
    AP.pause("aguardando novo alvo confirmado")
    return
  end
  local radius = s.training and T.DeflectDistance or Game.range(nil, nil, a)
  local window = not s.contact and Game.deflectWindow(s.speed, s.training) or nil
  if not finite(radius) or radius <= 0 or not finite(s.speed) or (not s.contact and (not finite(window) or window <= 0)) then
    AP.pause("raio ou janela indisponivel")
    return
  end
  local marginTime = 0
  local offset = s.position - root.Position
  local distance = offset.Magnitude
  local fullRadius, closing
  if s.contact then
    fullRadius, marginTime, closing = radius, 0, 0
  elseif s.training then
    marginTime = window * CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100) + max(0, ping)
    fullRadius, closing = radius + max(0, s.speed) * marginTime, s.speed
  else
    fullRadius, marginTime, closing =
      AP.matchRadius(s, offset, distance, radius, window, Game.apPing or ping, Game.frameBudget(), now - s.receivedAt, AP.prepared ~= nil)
    if not finite(fullRadius) then
      AP.pause("movimento invalido")
      return
    end
  end
  D.closingSpeed = closing
  D.apWindowFactor, D.windowMs, D.leadMs = CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100), window and window * 1000 or nil, marginTime * 1000
  D.apBaseRadius, D.apFullRadius, D.apDistance = radius, fullRadius, distance
  D.snapshotDistance, D.timeToImpactMs, D.predictionMs = distance, nil, nil
  S.evaluations = S.evaluations + 1
  if not finite(distance) or not finite(fullRadius) or distance > fullRadius then
    AP.pause("aguardando bola no raio")
    return
  end
  D.decisionReadyAt = clock()
  D.packetToDecisionMs = (D.decisionReadyAt - s.receivedAt) * 1000
  D.decisionSource = s.training and "training" or D.matchStateSource
  AP.dispatch(f, a)
end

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
  if player:GetAttribute("DarkSealed") or who:GetAttribute("DarkSealed") then return false, "dark-seal" end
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
  elseif vector(s.direction) and s.direction.Magnitude > 0 and (not s.nativeFlight or s.nativeFlight.bufferSnapshot or s.nativeFlight.dir) then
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
  return true, incoming and "incoming" or "return"
end
function Spam.activeAim(who, part, view, roster)
  local selected = Spam.aimedAt(who, part, view, roster)
  if not selected then return nil end
  local origin = (view.Position - part.Position).Magnitude > 64 and part.Position or view.Position
  local char = selected and selected.Character
  local target = char and child(char, "HumanoidRootPart")
  if target and (target.Position - origin):Dot(view.LookVector) < 0 then return nil end
  return selected
end
function Spam.travelTime(distance, speed, accel, cap, closing)
  if distance <= 0 then return 0 end
  local rate = speed + closing
  if accel <= 0 or speed >= cap then return distance / rate end
  local ramp = (cap - speed) / accel
  local covered = (rate + 0.5 * accel * ramp) * ramp
  if distance > covered then return ramp + (distance - covered) / (cap + closing) end
  return 2 * distance / (rate + sqrt(rate * rate + 2 * accel * distance))
end
function Spam.canHandOff(a, who, other, target, stamp)
  local s = match.sample
  if
    not s
    or s.targetId ~= target
    or s.pendingFrom
    or s.unaligned
    or s.bounced
    or not finite(stamp)
    or stamp ~= Spam.activeStamp
    or s.serverTime < stamp
    or not finite(s.speed)
    or s.speed <= 0
    or not Game.targetConfirmed(match, target)
  then
    return nil
  end
  local delta = other.Position - root.Position
  local span = delta.Magnitude
  local own, theirs = Game.range(player, nil, a), Game.range(who)
  local gap = span - own - theirs
  if not finite(gap) then return nil end
  if Game.deflectWindow(s.speed) <= 0 then return true end
  if span <= 0 or ((s.position - root.Position).Magnitude <= own and (s.position - other.Position).Magnitude <= theirs) then return false end
  local axis = delta.Unit
  local offset = s.position - root.Position
  local along = offset:Dot(axis)
  if along < -own or along > span + theirs or (offset - axis * along).Magnitude > max(own, theirs) then return nil end
  local net, step = Game.apPing or ping, Game.frameBudget()
  local age = max(0, Game.server() - s.serverTime)
  local accel = max(0, s.accel or 0)
  local cap = max(s.speed, s.maxSpeed or Game.maxSpeed or s.speed)
  if s.previousPosition and s.sampleInterval and s.sampleInterval > 0 then
    local movement = (s.position - s.previousPosition):Dot(axis)
    if (target == uid and movement > 0) or (target ~= uid and movement < 0) then return nil end
  end
  local pressSpeed = min(cap, s.speed + accel * (age + net))
  local toward = max(0, root.AssemblyLinearVelocity:Dot(axis))
  local outbound, backDistance, speed = 0, max(0, along - own), s.speed
  if target ~= uid then
    local approach = max(0, -other.AssemblyLinearVelocity:Dot(axis))
    outbound = Spam.travelTime(span - theirs - along, speed, accel, cap, approach)
    local turn = max(along, span - theirs - approach * outbound)
    backDistance = max(0, min(span, turn) - own - toward * outbound)
    local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect() or 0
    local atTurn = min(cap, speed + accel * outbound)
    cap = max(atTurn, Game.maxSpeed or s.maxSpeed or atTurn + bonus)
    speed = min(cap, atTurn + max(0, bonus))
  end
  if outbound <= age + net then pressSpeed = min(cap, speed + accel * (age + net - outbound)) end
  local back = Spam.travelTime(backDistance, speed, accel, cap, toward)
  local early = outbound + back - age - net
  if not finite(early) then return nil end
  if early <= 0 then return false end
  local transit = max(0, (s.receivedAtServer or s.serverTime) - s.serverTime)
  local window = Game.deflectWindow(pressSpeed)
  local limit = min(window, window * CONFIG.apWindowFactorMax)
  if not finite(limit) or limit <= 0 then return nil end
  if early <= limit then return false end
  local projected = {
    speed = speed,
    serverTime = s.serverTime,
    receivedAtServer = s.serverTime + transit,
    sampleInterval = s.sampleInterval,
  }
  local full = AP.matchRadius(projected, axis * (own + backDistance), own + backDistance, own, Game.deflectWindow(speed), net, step)
  if not finite(full) then return nil end
  local toFull = Spam.travelTime(backDistance - (full - own), speed, accel, cap, toward)
  local untilAP = outbound + toFull - age + transit
  if early < window and untilAP <= jitter + step then return false end
  D.spamFullRadius, D.spamUntilAP = full, untilAP * 1000
  local available = max(0, age + net + limit - outbound)
  local ramp = accel > 0 and min(available, (cap - speed) / accel) or 0
  D.spamHandoffGap = backDistance
  D.spamHandoffReach = (speed + toward) * available + accel * ramp * (available - ramp * 0.5)
  D.spamOutboundMs, D.spamReturnMs = outbound * 1000, back * 1000
  D.spamEarlyMs, D.spamLimitMs = early * 1000, limit * 1000
  return true
end
function Spam.stopExchange(reason)
  local stamp = workspace:GetAttribute("LastParryAt")
  if finite(stamp) and (not Spam.activeStamp or stamp > Spam.activeStamp) then Spam.activeStamp = stamp end
  D.lastSpamExit, D.spamGateReason, D.spamming = reason, reason, false
  if Spam.watched then
    Runtime.bind("as-view", nil)
    Runtime.bind("as-opponent-view", nil)
    Spam.watched, Spam.watchedCamera = nil, nil
  end
  Spam.stoppedAt, Spam.activeStamp, Spam.opponentId = Spam.activeStamp, nil, nil
  Spam.defense = nil
  Spam.state.pendingButton = nil
  Spam.state.allowed = false
  return false, reason
end
function Spam.watchAim(who, other, camera)
  if Spam.watched == who and Spam.watchedCamera == camera then return end
  if not camera or not camera.GetPropertyChangedSignal then return end
  Spam.watched, Spam.watchedCamera = who, camera
  Runtime.bind("as-view", camera, camera:GetPropertyChangedSignal("CFrame"), function()
    if not running or Spam.watchedCamera ~= camera or workspace.CurrentCamera ~= camera or not root then return end
    local selected = Spam.activeAim(player, root, camera.CFrame, AP.roster())
    if selected ~= Spam.watched and Spam.opponentId then Spam.stopExchange("local-aim") end
  end)
  if who.GetAttributeChangedSignal then
    Runtime.bind("as-opponent-view", who, who:GetAttributeChangedSignal("CamCFrame"), function()
      if not running or Spam.watched ~= who or not Spam.opponentId then return end
      local view = Game.getData(who, "CamCFrame", nil)
      if view and Spam.activeAim(who, other, view, AP.roster()) ~= player then Spam.stopExchange("remote-aim") end
    end)
  end
end
function Spam.locked(a)
  if not a or not finite(a.Cooldown) or a.Cooldown <= 0 then return false end
  local now = clock()
  if finite(a.PendingPredictUntil) and now < a.PendingPredictUntil then return false end
  if finite(a.PredictedResetUntil) and now < a.PredictedResetUntil then return false end
  return true
end
function Spam.authorize(a)
  local stamp = workspace:GetAttribute("LastParryAt")
  local id = Spam.opponentId
  if Spam.locked(a) then
    if id and a.Cooldown > Game.frameBudget() then return Spam.stopExchange("miss-lockout") end
    return false, "cooldown"
  end
  if not id then
    if finite(stamp) and Spam.stoppedAt and stamp <= Spam.stoppedAt then return false, "await-parry" end
    local allowed, reason = Spam.checkExchange(a, stamp)
    if allowed then
      Spam.activeStamp = stamp
      Spam.opponentId = match.sample.targetId == uid and workspace:GetAttribute("LastParryBy") or match.sample.targetId
      local who, other = Game.liveOpponent(Spam.opponentId)
      Spam.watchAim(who, other, workspace.CurrentCamera)
    end
    return allowed, reason
  end
  local target = workspace:GetAttribute("GameBallTarget")
  local by = workspace:GetAttribute("LastParryBy")
  local to = workspace:GetAttribute("LastParryTarget")
  if not AP.enabled or mode ~= "match" or not root or not a or not a:IsOwnerAlive() or AP:missed(a) then return Spam.stopExchange("inactive") end
  if target == 0 then return Spam.stopExchange("reset") end
  if finite(target) and target ~= uid and target ~= id then return Spam.stopExchange("third-target") end
  if finite(stamp) and stamp > Spam.activeStamp then
    if not ((by == uid and to == id) or (by == id and to == uid)) then return Spam.stopExchange("pair-changed") end
    Spam.activeStamp = stamp
  end
  local who, other = Game.liveOpponent(id)
  if not other then return Spam.stopExchange("opponent") end
  if player:GetAttribute("DarkSealed") == true or who:GetAttribute("DarkSealed") == true then return Spam.stopExchange("dark-seal") end
  if Game.frozenUntil() then return Spam.stopExchange("illusion-frozen") end
  local roster, camera = AP.roster(), workspace.CurrentCamera
  Spam.watchAim(who, other, camera)
  local view = camera and camera.CFrame
  local remote = Game.getData(who, "CamCFrame", nil)
  if not view or not remote then return false, "camera-unavailable" end
  if Spam.activeAim(player, root, view, roster) ~= who then return Spam.stopExchange("local-aim") end
  if Spam.activeAim(who, other, remote, roster) ~= player then return Spam.stopExchange("remote-aim") end
  if to ~= target or not ((by == uid and to == id) or (by == id and to == uid)) then return false, "pair-unconfirmed" end
  if Game.inputBusy or AP.pendingPull(clock()) then return false, "input-pending" end
  local handoff = Spam.canHandOff(a, who, other, target, stamp)
  if handoff == nil then return false, "flight-unconfirmed" end
  if handoff then return Spam.stopExchange("ap-handoff") end
  return true, "exchange"
end

--!strict
-- [[ runtime ]]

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
for _, key in ipairs({ "LastParryAt", "LastParryBy", "LastParryTarget" }) do
  Runtime.track(workspace:GetAttributeChangedSignal(key):Connect(Game.returnSignal))
end
Runtime.track(workspace:GetAttributeChangedSignal("GameBallFlight"):Connect(function() Game.returnSignal(true) end))
Runtime.track(workspace:GetAttributeChangedSignal("RankedServer"):Connect(Game.queueEvaluation))
Runtime.track(workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(function()
  if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then Game.observeMatch() end
  if match.hit or (match.sample and match.sample.pendingFrom) then
    Game.returnSignal()
  else
    Runtime.ballChanged(match.sample)
  end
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
function Spam.dashMotion(part, localOwner)
  local v = part.AssemblyLinearVelocity
  if localOwner and Game.client and Game.client.Abilities then
    for _, ability in pairs(Game.client.Abilities) do
      if type(ability) == "table" and ability.DashRoot == part and vector(ability.MoveDir) then return ability.MoveDir * 120, 0.2 end
    end
  end
  local speed = v.Magnitude
  if speed >= 119 and speed <= 121 and (v.Y or 0) >= 0 then return v, 0.2 end
  if part:GetAttribute("WindDashUntil") and speed >= 149 and speed <= 201 then return v, 0.8 end
  return v, nil
end
function Spam.checkDash()
  local id, s = Spam.opponentId, match.sample
  if not id or not root or not s or s.speed <= 0 or s.pendingFrom or s.unaligned or s.bounced then return end
  local who, other = Game.liveOpponent(id)
  if not other then return end
  local mine, t1 = Spam.dashMotion(root, true)
  local theirs, t2 = Spam.dashMotion(other, false)
  if not t1 and not t2 then
    Spam.dashStart, Spam.dashOther = nil, nil
    return
  end
  local now = clock()
  if t1 then
    Spam.dashStart = Spam.dashStart or now
  else
    Spam.dashStart = nil
  end
  if t2 then
    Spam.dashOther = Spam.dashOther or now
  else
    Spam.dashOther = nil
  end
  local ownLeft = t1 and max(0, t1 - (now - Spam.dashStart)) or 0
  local otherLeft = t2 and max(0, t2 - (now - Spam.dashOther)) or 0
  local left = max(ownLeft, otherLeft)
  if left <= 0 or s.serverTime < Spam.activeStamp or not Game.targetConfirmed(match, s.targetId) then return end
  if s.targetId ~= id and s.targetId ~= uid then return end
  local delta = other.Position - root.Position
  local window = Game.deflectWindow(s.speed)
  local dt = min(window, left)
  local move = theirs * (t2 and min(dt, otherLeft) or dt) - mine * (t1 and min(dt, ownLeft) or dt)
  if delta:Dot(move) < 0 or move.Magnitude == 0 then return end
  local gap = (delta + move).Magnitude - Game.range(player) - Game.range(who)
  if gap <= 0 then return end
  local net, step = Game.apPing or ping, Game.frameBudget()
  local budget = min(window, net * 2 + jitter + step + max(step, s.sampleInterval or 0))
  local bonus = Game.game and Game.game.GetSpeedOnDeflect and Game.game:GetSpeedOnDeflect() or 0
  local speed = s.speed + bonus + max(0, s.accel or 0) * (dt + budget)
  if gap <= speed * budget then return end
  if s.targetId == uid and (match.blockedFlight ~= s.flightId or not AP.simpleLatched) then
    local lead = max(0, Game.server() - s.serverTime) + net + jitter + step
    if (s.position - root.Position).Magnitude <= Game.range(player) + (speed + mine.Magnitude) * lead then return end
  end
  local stamp = workspace:GetAttribute("LastParryAt")
  if not finite(stamp) or stamp > s.serverTime then return end
  Spam.activeStamp = max(Spam.activeStamp, stamp)
  Spam.stopExchange("dash-separation")
end
Runtime.track(Run.PostSimulation:Connect(function()
  if running and Spam.opponentId then
    Spam.checkDash()
  else
    Spam.dashStart, Spam.dashOther = nil, nil
  end
end))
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

--!strict
-- [[ manual spam ]]

CONFIG.spamCps = 1000
CONFIG.spamMode = "CPS"
CONFIG.spamCpf = 17
CONFIG.spamMs = 1
task.spawn(function()
  local credit, lastMode, automaticClicks = 0, nil, {}
  local raid
  local function bossReady(a)
    local hook = Game.bossHook
    if
      not AP.enabled
      or not a
      or not a:IsOwnerAlive()
      or player:GetAttribute("BossDowned") == true
      or Game.frozenUntil()
      or not hook
      or type(hook.BallDistance) ~= "function"
      or not finite(hook.Speed)
      or hook.Speed <= 0
    then
      return false, "boss-inactive"
    end
    local distance = hook.BallDistance(player)
    local lead = (Game.apPing or ping) + jitter + Game.frameBudget()
    if not finite(distance) or distance < 0 or distance >= 10000 or distance > Game.range(player, nil, a) + hook.Speed * lead then return false, "boss-wait" end
    return true, "boss-incoming"
  end
  local function permitted(a, hint)
    local state = Spam.state
    state.allowed = false
    if not running or Spam.manualEnabled or not Spam.enabled or not a or Game.blockAbility() ~= a or Game.inputBusy then return false end
    local queue = Game.clickQueue(a)
    if not queue or #queue >= Game.clickLimit() - 1 then
      D.spamGateReason = "reserve-ap"
      return false
    end
    local ok, allowed, reason
    if hint then
      local stamp = workspace:GetAttribute("LastParryAt")
      if raid or Spam.opponentId or Spam.locked(a) or not finite(stamp)
        or (Spam.stoppedAt and stamp <= Spam.stoppedAt) or Game.nativePressGate(a, clock()) then return false end
      ok, allowed, reason = pcall(Spam.checkExchange, a, stamp, hint)
    else
      ok, allowed, reason = pcall(raid and bossReady or Spam.authorize, a)
    end
    D.spamGateReason = ok and reason or tostring(allowed)
    if not ok or not allowed then return false end
    state.ability, state.sample, state.allowed = a, match.sample, true
    return true
  end
  local function sendInput(known, hint)
    local ok, fired
    if CONFIG.clickMethod == "Nativo" then
      local ability = known or Game.blockAbility()
      if not ability or type(ability.Deflect) ~= "function" then
        D.manualSpamStatus = "native-unavailable"
        return false
      end
      local before, last = ability.LastDeflectCallAt, Game.lastClientClick(ability)
      ok = pcall(ability.Deflect, ability)
      fired = ok and (ability.LastDeflectCallAt ~= before or Game.lastClientClick(ability) ~= last)
    else
      local before = known and known.LastDeflectCallAt
      ok, fired = pcall(Game.rp7Click, nil, false, hint)
      if known and ok and fired == false and known.LastDeflectCallAt == before then
        if not Spam.state.allowed or not permitted(known, hint) then return false end
        ok = pcall(known.Deflect, known)
        fired = ok and known.LastDeflectCallAt ~= before
      end
    end
    D.manualSpamStatus = ok and fired and CONFIG.clickMethod or "input-unavailable"
    return ok and fired == true
  end
  local function send(manual, hint)
    if not running or Spam.manualEnabled ~= manual then return false end
    if manual then return sendInput() end
    if not Spam.enabled then return false end
    local state, a = Spam.state, Game.blockAbility()
    if not hint and AP.hint and AP.hint.sent and match.sample and match.sample.targetId == AP.hint.by
      and match.sample.flightId == AP.hint.flight and not Spam.opponentId then
      state.allowed = false
      return false
    end
    if not permitted(a, hint) then return false end
    local before, token = S.spamCalls, Game.lastClientClick(a)
    S.spamAttempts, state.busy = S.spamAttempts + 1, true
    local ok, fired = pcall(sendInput, a, hint)
    state.busy = false
    local current = Game.lastClientClick(a)
    if current and current ~= token then
      state.lastSpamCall = a.LastDeflectCallAt
      if before == S.spamCalls then
        S.spamCalls, S.calls = before + 1, S.calls + 1
      end
    end
    D.spamming = state.allowed and (ok and fired or D.spamming) or false
    return ok and fired
  end
  function Spam.tryBlock(hint)
    if not hint or not running or not Spam.enabled or Spam.manualEnabled or Spam.opponentId
      or Spam.state.busy or hint.sent or hint.target ~= uid or hint.resolved then return end
    local now, current = clock(), CONFIG.spamMode
    if now - hint.at > CONFIG.targetPredictionMaxAge then return end
    local interval = current == "MS" and CONFIG.spamMs / 1000 or current == "CPS" and 1 / CONFIG.spamCps or 0
    if Spam.lastPreview and now - Spam.lastPreview < interval then return end
    if current == "Automático" and #automaticClicks >= Game.clickLimit() then return end
    local pending = Spam.state.pendingButton
    if pending and now - pending.at < CONFIG.nativeClickGap then return end
    if send(false, hint) or (Spam.state.pendingButton and Spam.state.pendingButton ~= pending) then
      hint.sent, Spam.lastPreview = true, now
      if current == "Automático" then automaticClicks[#automaticClicks + 1] = now end
      D.spamGateReason = "block-preview"
    end
  end
  while running do
    local dt = Run.Heartbeat:Wait()
    if not running then break end
    local currentMode = CONFIG.spamMode
    local manual = Spam.manualEnabled
    local enabled = manual or Spam.enabled
    local boss = enabled and not manual and child(workspace, "BossRaidState")
    raid = boss and boss:GetAttribute("Active") == true
    if raid and Spam.opponentId then Spam.stopExchange("boss-start") end
    if Spam.opponentId then
      if manual or not Spam.enabled then
        Spam.stopExchange("disabled")
      else
        local ok, allowed, reason = pcall(Spam.authorize, Game.blockAbility())
        if not ok or not allowed then
          D.spamGateReason = ok and reason or tostring(allowed)
          enabled = false
        end
      end
    end
    D.spamming = false
    if Spam.state then
      Spam.state.allowed, Spam.state.ability = false, nil
    end
    if currentMode ~= lastMode or not enabled then
      credit, lastMode = 0, currentMode
    end
    if enabled then
      if not manual and not raid and not Spam.opponentId and AP.hint then Spam.tryBlock(AP.hint) end
      local count = 0
      if currentMode == "CPF" then
        count = CONFIG.spamCpf
      elseif currentMode == "Automático" then
        local now, limit = clock(), Game.clickLimit()
        while automaticClicks[1] and now - automaticClicks[1] >= 1 do
          table.remove(automaticClicks, 1)
        end
        local ability = Game.blockAbility()
        if ability and limit > 0 and #automaticClicks < limit and not Game.nativePressGate(ability, now) then
          if send(manual) then automaticClicks[#automaticClicks + 1] = now end
        end
      else
        local rate = currentMode == "MS" and 1000 / max(0.000001, CONFIG.spamMs) or CONFIG.spamCps
        credit = credit + max(dt, 0) * rate
        count = floor(credit)
        credit = credit - count
      end
      for _ = 1, count do
        if not running or Spam.manualEnabled ~= manual or CONFIG.spamMode ~= currentMode or (not manual and not Spam.enabled) then break end
        if not send(manual) and not manual and not Spam.state.allowed then break end
      end
    end
  end
end)

--!strict
-- [[ interface ]]

task.spawn(function()
  local ok, err = pcall(function()
    local source = httpGet("https://raw.githubusercontent.com/Repp35/ExodusUI/main/dist/main.luau")
    local chunk, compileError = loadstring(source)
    assert(chunk, compileError)
    local ui = chunk()
    if not running then return end
    ui:SetConfigFolder("ExodusRP7")
    local window = ui:CreateWindow({ Title = "Exodus RP7 remake", Logo = true })
    Game.uiWindow = window
    local combat = window:AddTab({ Title = "Combate" })
    local parrySection = combat:AddSection("Auto Parry")
    local autoParry = parrySection:AddToggle("AutoParry", {
      Title = "Auto Parry",
      Default = true,
      Callback = function(value)
        AP.enabled = value == true
        Runtime.queue()
      end,
    })
    autoParry:AddChildren():AddSlider("APPrecision", {
      Title = "Precisão do AP",
      Default = 100,
      Min = 1,
      Max = 100,
      Step = 1,
      Suffix = "%",
      Callback = function(value)
        if finite(value) then CONFIG.apPrecision = clamp(value, 1, 100) end
      end,
    })
    local spamSection = combat:AddSection("Spam")
    spamSection:AddToggle("AutoSpam", {
      Title = "Auto Spam",
      Default = false,
      Callback = function(value) Spam.enabled = value == true end,
    })
    local cps = spamSection:AddNumber("SpamCPS", {
      Default = CONFIG.spamCps,
      Min = 1,
      Step = 1,
      Callback = function(value)
        if finite(value) and value >= 1 then CONFIG.spamCps = floor(value) end
      end,
    })
    local cpf = spamSection:AddNumber("SpamCPF", {
      Default = 17,
      Min = 1,
      Step = 1,
      Callback = function(value)
        if finite(value) and value >= 1 then CONFIG.spamCpf = floor(value) end
      end,
    })
    local ms = spamSection:AddNumber("SpamMS", {
      Default = 1,
      Min = 0.000001,
      Step = 0.000001,
      Callback = function(value)
        if finite(value) and value > 0 then CONFIG.spamMs = value end
      end,
    })
    cps:SetVisible(false)
    cpf:SetVisible(false)
    ms:SetVisible(false)
    spamSection:AddRateSelector("SpamMode", {
      Title = "Modo de spam",
      Default = "CPS",
      Modes = {
        { Value = "CPS", Option = "SpamCPS", Min = 1 },
        { Value = "CPF", Option = "SpamCPF", Min = 1 },
        { Value = "MS", Option = "SpamMS", Min = 0.000001 },
        { Value = "Automático", ReadOnly = true },
      },
      Callback = function(value) CONFIG.spamMode = value end,
    })
    spamSection:AddDropdown("ClickMethod", {
      Title = "Método de clique",
      Values = { "Button", "Nativo" },
      Default = "Button",
      Callback = function(value) CONFIG.clickMethod = value end,
    })
    local manualSpam = spamSection:AddToggle("ManualSpam", { Title = "Manual Spam", Default = false })
    local manualOptions = manualSpam:AddChildren()
    local mini = window:AddMini("ManualSpamMini", {
      Title = "Spam",
      Shape = "panel",
      VisibleWhen = "ManualSpam",
      Default = false,
      Config = false,
      Callback = function(value) Spam.manualEnabled = value == true end,
    })
    local miniWidth, miniHeight = mini.Instance.Size.X.Offset, mini.Instance.Size.Y.Offset
    manualOptions:AddSlider("ManualSpamMini.Scale", {
      Title = "Tamanho",
      Default = 100,
      Min = 50,
      Max = 200,
      Step = 1,
      Suffix = "%",
      Callback = function(value) mini:SetScale(value / 100) end,
    })
    manualOptions:AddSlider("ManualSpamMini.Width", {
      Title = "Largura",
      Default = miniWidth,
      Min = 28,
      Max = 512,
      Step = 1,
      Suffix = "px",
      Callback = function(value)
        miniWidth = value
        mini:SetDimensions(miniWidth, miniHeight)
      end,
    })
    manualOptions:AddSlider("ManualSpamMini.Height", {
      Title = "Altura",
      Default = miniHeight,
      Min = 28,
      Max = 384,
      Step = 1,
      Suffix = "px",
      Callback = function(value)
        miniHeight = value
        mini:SetDimensions(miniWidth, miniHeight)
      end,
    })
    manualOptions:AddToggle("ManualSpamMini.Invisible", {
      Title = "Invisível (segue clicável)",
      Default = false,
      Callback = function(value) mini:SetInvisible(value) end,
    })
    manualOptions:AddToggle("ManualSpamMini.Locked", {
      Title = "Travar posição",
      Default = false,
      Callback = function(value) mini:SetLocked(value) end,
    })
    pcall(ui.LoadConfig, ui, "settings")
    local settingsSavePending = false
    Game.saveUiSettings = function()
      local ok, result = pcall(ui.SaveConfig, ui, "settings")
      D.uiSettingsError = ok and result and nil or "config-write-unavailable"
    end
    for _, option in pairs(ui.Options) do
      if type(option.OnChanged) == "function" then
        option:OnChanged(function()
          if settingsSavePending then return end
          settingsSavePending = true
          task.delay(0.5, function()
            settingsSavePending = false
            if running then Game.saveUiSettings() end
          end)
        end)
      end
    end
    local filename = "APLabBlockPositions.json"
    local reader, writer = env.readfile or readfile, env.writefile or writefile
    local http = game:GetService("HttpService")
    local launcher = window.Gui:FindFirstChild("Launcher", true)
    local items = { window = window.Instance, mini = mini.Instance, launcher = launcher }
    local function packPosition(position) return { position.X.Scale, position.X.Offset, position.Y.Scale, position.Y.Offset } end
    local function unpackPosition(value)
      if type(value) ~= "table" then return nil end
      for i = 1, 4 do
        if not finite(value[i]) or math.abs(value[i]) > 100000 then return nil end
      end
      return UDim2.new(value[1], value[2], value[3], value[4])
    end
    if type(reader) == "function" then
      local readOk, data = pcall(reader, filename)
      if readOk and type(data) == "string" then
        local decodeOk, saved = pcall(http.JSONDecode, http, data)
        if decodeOk and type(saved) == "table" then
          for name, object in pairs(items) do
            local position = unpackPosition(saved[name])
            if object and position then object.Position = position end
          end
        end
      end
    end
    local scheduled = false
    Game.saveUiPositions = function()
      if type(writer) ~= "function" then return end
      local values = {}
      for name, object in pairs(items) do
        if object and object.Parent then values[name] = packPosition(object.Position) end
      end
      local ok, encoded = pcall(http.JSONEncode, http, values)
      if ok then
        local written, reason = pcall(writer, filename, encoded)
        D.uiPositionError = written and nil or tostring(reason)
      end
    end
    for _, object in pairs(items) do
      if object then
        Runtime.track(object:GetPropertyChangedSignal("Position"):Connect(function()
          if scheduled then return end
          scheduled = true
          task.delay(0.5, function()
            scheduled = false
            if running then Game.saveUiPositions() end
          end)
        end))
      end
    end
  end)
  if not ok then
    D.uiError = tostring(err)
    Runtime.report(err)
  end
end)

--!strict
-- [[ startup ]]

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
    hintLeadMs = D.hintLeadMs,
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
    decisionSource = D.decisionSource,
    reconciledBuffers = S.reconciled or 0,
    confirmedHits = S.confirmedHits or 0,
    targetToEvaluationMs = D.signalToEvaluationMs,
    apBaseRadius = D.apBaseRadius,
    apFullRadius = D.apFullRadius,
    apDistance = D.apDistance,
    windowMs = D.windowMs,
    leadMs = D.leadMs,
    closingSpeed = D.closingSpeed,
    packetToDecisionMs = D.packetToDecisionMs,
    inputDelayMs = D.inputDelayMs,
    apPingMs = (Game.apPing or ping) * 1000,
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
    active = Spam.enabled,
    spamming = D.spamming == true,
    reason = D.spamGateReason,
    lastSpamExit = D.lastSpamExit,
    lastHandoffGap = D.spamHandoffGap,
    lastHandoffReach = D.spamHandoffReach,
    lastOutboundMs = D.spamOutboundMs,
    lastReturnMs = D.spamReturnMs,
    lastEarlyMs = D.spamEarlyMs,
    lastEarlyLimitMs = D.spamLimitMs,
    lastReturnFullRadius = D.spamFullRadius,
    lastUntilAPMs = D.spamUntilAP,
    attempts = S.spamAttempts,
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
