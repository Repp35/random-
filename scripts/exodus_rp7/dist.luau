--!strict
-- [[ updater ]]

-- loader
local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
local LOADER_MARKER = "AutoParryLabBlockLoader:v2"
local function httpGet(url)
  local ok, value = pcall(function() return game:HttpGet(url, true) end)
  if ok and type(value) == "string" and #value > 0 then return value end
  if not ok and tostring(value):lower():find("resolve", 1, true) then error(value) end
  return game:HttpGet(url)
end
local function latestRevision(preferFeed)
  local http = game:GetService("HttpService")
  local nonce = http:GenerateGUID(false)
  local function api()
    local url = "https://api.github.com/repos/Repp35/random-/commits?sha=main&path=scripts/exodus_rp7/dist.luau&per_page=1&_=" .. nonce
    local first = http:JSONDecode(httpGet(url))[1]
    return first.sha, first.commit and first.commit.committer and first.commit.committer.date
  end
  local function atom()
    local feed = httpGet("https://github.com/Repp35/random-/commits/main.atom?_=" .. nonce)
    return feed:match("Grit::Commit/(%x+)") or feed:match("/commit/(%x+)"), feed:match("<updated>(.-)</updated>")
  end
  for _, read in ipairs(preferFeed and { atom, api } or { api, atom }) do
    local ok, sha, date = pcall(read)
    if ok and type(sha) == "string" and #sha == 40 and sha:match("^%x+$") then return sha, date end
  end
  return nil
end
local function downloadLatest(currentRevision, currentSource, rejected)
  local resolved, sha, date = pcall(latestRevision, currentRevision ~= nil)
  if not resolved then
    sha, date = nil, nil
  end
  if sha and (sha == currentRevision or (type(rejected) == "table" and rejected.revision == sha)) then return nil, sha end
  local path = "/scripts/exodus_rp7/dist.luau"
  local ref = sha or "main"
  if not sha then path = path .. "?_=" .. tostring(DateTime.now().UnixTimestampMillis) end
  local lastError
  for _, url in ipairs({
    "https://raw.githubusercontent.com/Repp35/random-/" .. ref .. path,
    "https://cdn.jsdelivr.net/gh/Repp35/random-@" .. ref .. path,
  }) do
    local ok, source = pcall(httpGet, url)
    if ok and type(source) == "string" and source:find(LOADER_MARKER, 1, true) then
      if source == currentSource then return nil, sha or currentRevision or ref end
      if not sha then
        local fingerprint = 0
        for i = 1, #source do
          fingerprint = (fingerprint * 31 + string.byte(source, i)) % 4294967296
        end
        sha = "main-" .. tostring(fingerprint)
        if type(rejected) == "table" and rejected.revision == sha then return nil, sha end
      end
      local chunk, err = loadstring(source)
      if type(chunk) == "function" then return chunk, sha, date, source end
      if ref == "main" then sha = nil end
      lastError = err
    else
      lastError = ok and "dist invalida" or tostring(source)
    end
  end
  error("RP7: falha no download da dist: " .. tostring(lastError))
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
  buildEvidence = {
    placeId = 12979690461,
    placeVersion = 7242,
    archive = "SrcDump_12979690461_1798591003.zip",
    sha256 = "f6062c635763955720b911187093bf07498f1691fb6d37179e0397c6cb018098",
    nativeGapSource = "0862 DeflectAbility.Deflect",
    buttonSource = "0853 AbilityBase.StandardAbilityInterface; 0164 TrainingAreaClient",
  },
  blockButtonPath = "Interface/HUD/Bottom/Abilities/Deflect/Button",
  mobileBlockButtonPath = "Interface/MobileUI/Buttons/Jump/BLOCK/Button",
  autoUpdateInterval = 10,
  defaultCps = 50,
  nativeClickGap = 0.008,
  dashDuration = 0.2,
  spamWindowFactor = 0.7,
  muteSwordSounds = false,
  reduceCosmeticVFX = true,
  trainGap = 0.03,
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
  version = "10.3.7",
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
  if old and old.object == object and old.signal == signal then return end
  if old then
    connections[old.connection] = nil
    bindings[key] = nil
    local ok, err = pcall(old.connection.Disconnect, old.connection)
    if not ok then Runtime.report(err) end
  end
  if object and signal then bindings[key] = { object = object, signal = signal, connection = Runtime.track(signal:Connect(callback)) } end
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
  if not mode and s and s.targetId ~= uid then return end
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
  if Spam.stopExchange then
    local ok, err = pcall(Spam.stopExchange, "stopped")
    if not ok then Runtime.report(err) end
  end
  if Runtime.setRecording then
    local ok, err = pcall(Runtime.setRecording, false)
    if not ok then Runtime.report(err) end
  end
  if Spam.cancelAutomatic then Spam.cancelAutomatic() end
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
    local ok, err = pcall(c.Disconnect, c)
    if not ok then Runtime.report(err) end
  end
  table.clear(hooks)
  table.clear(connections)
  table.clear(bindings)
  if CONFIG.muteSwordSounds then
    local ok, err = pcall(function()
      if player:GetAttribute("Setting_SwordSounds") == false then player:SetAttribute("Setting_SwordSounds", savedSwordSounds) end
    end)
    if not ok then Runtime.report(err) end
  end
  if Game.restoreCosmeticVFX then
    local ok, err = pcall(Game.restoreCosmeticVFX)
    if not ok then Runtime.report(err) end
  end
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
function Game.ballWindow(speed)
  local base, cap = Game.baseSpeed or T.BaseSpeed, Game.maxSpeed or T.MaxSpeed
  local ratio = clamp((speed - base) / max(1, cap - base), 0, 1)
  return 0.85 + (0.2 - 0.85) * ratio
end
function Game.deflectWindow(speed, training, _, who)
  if training then
    if type(T.GetBlockWindow) == "function" then return T.GetBlockWindow(speed) end
    return T.WindowSlow + (T.WindowFast - T.WindowSlow) * clamp((speed - T.BaseSpeed) / max(1, T.MaxSpeed - T.BaseSpeed), 0, 1)
  end
  local gameBall = Game.game
  local window = Game.ballWindow(speed)
  who = who or player
  if gameBall and gameBall:IsInClash(who) then window = gameBall:ApplyClashPressure(max(window, gameBall:GetClashMinWindow(speed)), who) end
  return max(0, window)
end
function Game.restartFlight(s, reason)
  local prediction = AP.predictionAttempt
  local predictedAttempt = prediction
      and AP.attempt
      and AP.attempt.call == prediction.call
      and s.targetId == uid
      and s.flightId == (prediction.flight + 1) % 4294967296
      and AP.attempt
    or nil
  if not predictedAttempt then AP.predictionAttempt = nil end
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
    AP.manualFlight, AP.manualAbility = nil, nil
    AP.simpleLatched, AP.targetLatched = false, false
    AP.attempt, AP.missReceipt, AP.pull = nil, nil, nil
  end
  if mode == "match" then Runtime.cancel() end
end
function Game.rejectBall(reason, rearm)
  if reason == "reset" and Spam.opponentId then Spam.stopExchange("reset") end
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
  if s.teleported or s.targetId == -99999 or s.targetId == -1 or s.targetId == 0 then return Game.rejectBall("reset", true) end
  if s.speed <= 0 or s.possessed or (s.possessorId or 0) ~= 0 or Game.oldFlight(s.flightId) then return Game.rejectBall("inactive") end
  s.receivedAtServer = stamp
  D.packetAgeMs, D.matchStateSource = (stamp - s.serverTime) * 1000, source
  D.flightId, D.returning, D.returnTimeMs = s.flightId, s.returning == true, s.returnTime * 1000
  if s.targetId == uid and (not old or old.targetId ~= uid) then D.targetPacketAt = clock() end
  S.packets = S.packets + 1
  if old and s.targetId == uid then
    if old.targetId ~= uid and not old.unaligned and not old.locked then
      s.returnFrom, s.returnAfter, s.returnFlight = old.targetId, old.serverTime, old.flightId
    elseif old.targetId == uid and old.returnFrom and (s.flightId == old.flightId or old.pendingFrom) then
      s.returnFrom, s.returnAfter, s.returnFlight = old.returnFrom, old.returnAfter, old.returnFlight
    end
  end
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
  if old and old.locked and not s.locked and old.flightId == s.flightId then
    AP.simpleLatched, match.blockedFlight = false, nil
  end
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
function Game.matchMiss(eliminated, lastDeflector, flightId)
  if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then
    if Game.oldFlight(flightId) then return end
    local nonfatal = eliminated == false
    if not finite(flightId) then flightId = match.sample and match.sample.flightId end
    if Runtime.capture then Runtime.capture("BallMiss", flightId, nonfatal) end
    if Spam.opponentId then Spam.stopExchange("BallMiss") end
    local a = Game.blockAbility()
    AP.missReceipt = {
      ability = a,
      character = player.Character,
      at = clock(),
      flightStamp = match.sample and match.sample.serverTime or -INF,
      parryStamp = workspace:GetAttribute("LastParryAt"),
      source = "BallMiss",
      attempted = false,
      nonfatal = nonfatal,
      flightId = flightId,
    }
    D.missSource, D.missReceivedAt = "BallMiss", AP.missReceipt.at
    D.missNonfatal, D.missLastDeflector = nonfatal, lastDeflector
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
  local early = target ~= uid and AP.packetReturn(sample, target)
  local targeted = target == uid or early
  if early then target = uid end
  D.apTargetSource = early and "packet-return" or "attribute"
  if not targeted then
    AP.manualFlight, AP.manualAbility = nil, nil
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
function Game.clickLimit()
  local limit = workspace:GetAttribute("CPS_LIMIT")
  return finite(limit) and max(0, floor(limit)) or CONFIG.defaultCps
end

--!strict
-- [[ cosmetics ]]

function Game.muteSwordAudio()
  if running and CONFIG.muteSwordSounds and player:GetAttribute("Setting_SwordSounds") ~= false then player:SetAttribute("Setting_SwordSounds", false) end
end
function Game.setMuteSwordSounds(value)
  local previous = CONFIG.muteSwordSounds
  CONFIG.muteSwordSounds = value == true
  if CONFIG.muteSwordSounds then
    Game.muteSwordAudio()
    for _, node in ipairs(workspace:GetChildren()) do
      local sound = node:IsA("BasePart") and node:FindFirstChildOfClass("Sound")
      if sound and sound:GetAttribute("SFXKind") == "SwordSounds" then sound:Stop() end
    end
  elseif previous then
    player:SetAttribute("Setting_SwordSounds", savedSwordSounds)
  end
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

--!strict
-- [[ press observer ]]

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
    if mode == "match" and self == Game.observedAbility and self:IsAvailable(true) and not Game.inputBusy then Runtime.ballChanged(match.sample) end
  end
  if type(a.OnCooldownStopped) == "function" then Runtime.hook(a, "OnCooldownStopped", nil, ready) end
  if type(a.SetCooldown) == "function" then Runtime.hook(a, "SetCooldown", nil, ready) end
  local original, own = a.SendPress, rawget(a, "SendPress")
  local function finish(self, value, camera, ...)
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
    if value == 1 and AP.attempt and AP.attempt.call == self.LastDeflectCallAt then AP.attempt.camera = camera end
    return ...
  end
  local wrapper = function(self, value, ...)
    Game.pressSerial[self] = (Game.pressSerial[self] or 0) + 1
    local camera = value == 1 and workspace.CurrentCamera and workspace.CurrentCamera.CFrame or nil
    return finish(self, value, camera, original(self, value, ...))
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

--!strict
-- [[ click method ]]

CONFIG.clickMethod = "Nativo"

-- input
local UIS = game:GetService("UserInputService")
function Game.rp7FireConnections(instance, signalName)
  if not instance or type(getconnections) ~= "function" then return false end
  local fired = false
  local ok = pcall(function()
    local signal = instance[signalName]
    if not signal then return end
    for _, connection in pairs(getconnections(signal)) do
      if type(connection.Fire) == "function" then
        if pcall(connection.Fire, connection) then fired = true end
      end
    end
  end)
  return ok and fired
end
function Game.rp7BlockButtons()
  local client = Game.client
  local ability = client and client.Abilities and client.Abilities[1]
  local first, second = Game.blockFirst, Game.blockSecond
  if
    Game.buttonsEpoch == spamEpoch
    and Game.buttonsAbility == ability
    and (not first or first:IsDescendantOf(player))
    and (not second or second:IsDescendantOf(player))
  then
    return first, second
  end
  Game.buttonsEpoch, Game.buttonsAbility = spamEpoch, ability
  local interface = ability and ability.Interface
  first, second = interface and interface.UIAbilityButton, interface and interface.MobileUIAbilityButton
  local pg = child(player, "PlayerGui")
  if not first or not first:IsDescendantOf(player) then first = path(pg, CONFIG.blockButtonPath) end
  if not second or not second:IsDescendantOf(player) then second = path(pg, CONFIG.mobileBlockButtonPath) end
  Game.blockFirst, Game.blockSecond = first, second
  return first, second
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
  local method = origin ~= "spam" and CONFIG.apClickMethod or CONFIG.clickMethod
  if origin == "button-retry" then method = "Nativo" end
  if method == "Nativo otimizado" then
    ok, fired = Game.inputAttempt("Deflect nativo otimizado", Game.optimizedNativeClick, a)
  elseif method == "Nativo" then
    ok, fired = Game.inputAttempt("Deflect nativo", a.Deflect, a)
    fired = ok and changed()
  else
    local prepared = origin == nil and AP.prepared or nil
    ok, fired = Game.inputAttempt("RP7 button", Game.rp7Click, changed, false, prepared)
    if
      (origin == nil or origin == "release")
      and ok
      and fired == false
      and not changed()
      and AP:pressReady(a, origin == "release")
      and not Game.nativePressGate(a, clock())
    then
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
  D.matchTransport = CONFIG.clickMethod == "Button" and "RP7 button" or CONFIG.clickMethod
  D.requestedCps = CONFIG.spamCps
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
  if finite(last) and now - last < CONFIG.nativeClickGap then return "native-spacing" end
  local clicks = Game.clickQueue(a)
  if type(clicks) ~= "table" then return "native-queue-unavailable" end
  if #clicks >= Game.clickLimit() then return "native-capacity" end
end
function Game.optimizedNativeClick(a)
  if not a or type(a.Deflect) ~= "function" then return false, "native-unavailable" end
  local now = clock()
  if finite(a.LastDeflectCallAt) and now - a.LastDeflectCallAt < CONFIG.nativeClickGap then return false, "native-spacing" end
  local queue = Game.clickQueue(a)
  if not queue then return false, "native-queue-unavailable" end
  if #queue >= Game.clickLimit() then return false, "native-capacity" end
  local previous = Game.lastClientClick(a)
  a:Deflect()
  if Game.lastClientClick(a) == previous then return false, "input-unobserved" end
  return true
end
function AP:clickReadyAt(a)
  if not a then return (self.lastClickAt or -INF) + CONFIG.trainGap end
  return finite(a.LastDeflectCallAt) and a.LastDeflectCallAt + CONFIG.nativeClickGap or -INF
end
function Game.deflect(a, origin, fierce)
  if mode == "training" then
    local now = clock()
    if now < AP:clickReadyAt(nil) then return false, "ap-click-gap" end
    if not Game.rp7Click(nil, false) then return false, "button-unavailable" end
    AP.lastClickAt = now
    return true
  end
  if origin ~= "spam" and (Spam.opponentId or Spam.manualEnabled or Spam.state.busy) then return false, "spam-active" end
  if not running or not a or Game.blockAbility() ~= a then return false end
  if Game.frozenUntil() then return false, "illusion-frozen" end
  if origin == "release" and not AP.releaseReady() then return false, "release-unconfirmed" end
  if origin == "fierce" then
    if not AP:rescueEvidence(a, clock()) or not AP:targetConfirmed(match) or not fierce:IsOwnerAlive() or not fierce:IsAvailable(false) then return false end
    return AP:useFierce(match, a, fierce, "miss")
  end
  if origin == "illusion" then
    if not a:IsOwnerAlive() or not a:IsAvailable(true) then return false end
  elseif origin ~= "spam" and not AP:pressReady(a, origin == "prediction" or origin == "release") then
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
    AP:observePress(a, clock(), true)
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

--!strict
-- [[ returns ]]

function AP.duel(who, roster)
  if not who or who == player or #roster ~= 2 then return false end
  return (roster[1] == player and roster[2] == who) or (roster[2] == player and roster[1] == who)
end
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
    or workspace:GetAttribute("GameBallTarget") ~= watch.id
  then
    return
  end
  local animation = track.Animation
  local name = animation and animation.Name or track.Name
  if name ~= "BlockStart" then return end
  local now = clock()
  if not Game.fresh(s, now, Game.server()) or not watch.part.Parent then return end
  if track.IsPlaying == false then return end
  if watch.track ~= track then
    local elapsed = finite(track.TimePosition) and max(0, track.TimePosition) or 0
    if finite(track.Speed) and track.Speed > 0 then elapsed = elapsed / track.Speed end
    watch.blockAt = now - elapsed
  end
  if now - watch.blockAt > CONFIG.targetPredictionMaxAge then
    watch.track = nil
    return
  end
  watch.track, watch.checked = track, s
  local who, pos = watch.who, watch.part.Position
  local window = Game.deflectWindow(s.speed, false, nil, who)
  local reach = Game.range(who) + s.speed * (window * 0.8 + (Game.apPing or ping))
  if not finite(reach) or (s.position - pos).Magnitude > reach then return end
  local roster = AP.roster()
  local duel = AP.duel(who, roster)
  local candidate = duel and player or Spam.aimedAt(who, watch.part, Game.getData(who, "CamCFrame", nil), roster)
  if not candidate then return end
  if AP.hint and AP.hint.track == track and AP.hint.flight == s.flightId then
    if not AP.hint.resolved and not AP.hint.apSent and not AP.hint.sent then AP.hint.target = candidate.UserId end
    if candidate == player and AP.tryPrediction then AP.tryPrediction() end
    return
  end
  watch.armed, watch.track = true, track
  D.predictedTarget, D.predictionEvidence = candidate.UserId, name
  D.predictionStatus, D.predictionResolution, D.predictionError = duel and "duel" or "camera", nil, nil
  S.predictionCalls = (S.predictionCalls or 0) + 1
  AP.hint = { track = track, evidence = "BlockStart", by = watch.id, flight = s.flightId, target = D.predictedTarget, at = watch.blockAt }
  if candidate == player and (CONFIG.apClickMethod or CONFIG.clickMethod) == "Button" then
    local first, second = Game.rp7BlockButtons()
    AP.hint.first, AP.hint.second = first, second
  end
  if Spam.opponentId then Spam.recheck() end
  if candidate == player and AP.tryPrediction then AP.tryPrediction() end
  if candidate == player and Spam.enabled and Spam.tryBlock then Spam.tryBlock(AP.hint) end
end
function AP.predictionReady()
  local hint, s = AP.hint, match.sample
  if not running or not AP.enabled or mode ~= "match" or not root or not hint or not s then return false end
  local age = clock() - hint.at
  if
    hint.apSent
    or hint.sent
    or hint.resolved
    or hint.evidence ~= "BlockStart"
    or hint.target ~= uid
    or hint.by ~= s.targetId
    or hint.flight ~= s.flightId
    or not hint.track
    or hint.track.IsPlaying ~= true
    or age < 0
    or age > CONFIG.targetPredictionMaxAge
    or s.pendingFrom
    or s.unaligned
    or s.bounced
    or s.locked
    or s.teleported
    or s.possessed
    or not finite(s.speed)
    or s.speed <= 0
    or not Game.targetConfirmed(match, hint.by)
    or AP.pendingPull(clock())
    or Spam.frozen()
  then
    return false
  end
  local who, part = Game.liveOpponent(hint.by)
  local a = Game.blockAbility()
  if not who or not part or not a or AP:missed(a) then return false end
  local own, theirs = Game.range(player, nil, a), Game.range(who)
  if (part.Position - root.Position).Magnitude > own + theirs then return false end
  local aimed = AP.duel(who, AP.roster()) or Spam.mutualAim(who, part, false)
  if not aimed then return false end
  local lead = math.max(0, Game.apPing or ping) + jitter + Game.frameBudget()
  return (s.position - part.Position).Magnitude <= theirs + s.speed * lead and (s.position - root.Position).Magnitude <= own + s.speed * lead
end
function AP.tryPrediction()
  if Spam.opponentId or Spam.manualEnabled then return false end
  if not AP.predictionReady() then return false end
  local a, hint = Game.blockAbility(), AP.hint
  local ok, fired = pcall(Game.deflect, a, "prediction")
  if not ok then
    Runtime.report(fired)
    return false
  end
  if fired then
    hint.apSent = true
    AP.predictionAttempt = { call = a.LastDeflectCallAt, flight = hint.flight }
    D.decisionSource = "overlap-block-start"
    S.calls = S.calls + 1
    if Spam.enabled then Spam.startBlock(hint) end
  end
  return fired == true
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
    or (s.targetId ~= workspace:GetAttribute("GameBallTarget") and not (s.returnFrom and AP.packetReturn(s, workspace:GetAttribute("GameBallTarget"))))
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
  if hint.target == uid and s.targetId == uid then
    AP.prepared = hint
    local attempt = AP.attempt
    if hint.apSent and attempt and AP.predictionAttempt and AP.predictionAttempt.flight == hint.flight and attempt.call == AP.predictionAttempt.call then
      attempt.flightId = s.flightId
      if now < attempt.untilAt then
        match.blockedFlight, AP.targetLatched, AP.simpleLatched = s.flightId, true, true
      end
    end
  end
end
function Game.syncCameraSignals()
  local watched = AP.watch and AP.watch.who
  local opponent = Spam.boundWho
  if watched == opponent then watched = nil end
  local function bind(key, who)
    local owner = who and who.GetAttributeChangedSignal and who or nil
    Runtime.bind(key, owner, owner and owner:GetAttributeChangedSignal("CamCFrame"), function() Game.cameraReceived(owner) end)
  end
  bind("ap-camera", watched)
  bind("as-remote", opponent)
end
function AP.watchOpponent(s)
  if not s or s.targetId == uid or not root or not Game.fresh(s, clock(), Game.server()) then
    AP.clearWatch()
    return
  end
  local watch = AP.watch
  if watch and watch.id == s.targetId and watch.flight == s.flightId and watch.part.Parent and watch.animator.Parent then
    if watch.track then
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
  Game.syncCameraSignals()
  for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
    if track.IsPlaying then AP.blockHint(track) end
  end
end
function AP.clearWatch()
  if AP.watch then
    Runtime.bind("ap-block", nil)
    AP.watch = nil
    Game.syncCameraSignals()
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
    or (workspace:GetAttribute("GameBallTarget") ~= uid and not (s.pendingFrom and AP.packetReturn(s, workspace:GetAttribute("GameBallTarget"))))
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
  if running and AP.enabled and AP.frozenSample and workspace:GetAttribute("GameBallTarget") == uid then
    Runtime.wake()
    return
  end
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
  if running and mode == "match" and AP.enabled and s and s.returnFrom and AP.packetReturn(s, workspace:GetAttribute("GameBallTarget")) then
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
function AP:manualBlock(a)
  local flight = workspace:GetAttribute("GameBallFlight")
  if mode ~= "match" or not finite(flight) or workspace:GetAttribute("GameBallTarget") ~= uid then return end
  self.manualFlight, self.manualAbility = flight, a
  if match.sample and match.sample.flightId == flight then
    match.blockedFlight, self.targetLatched, self.simpleLatched = flight, true, true
  end
  Runtime.cancel()
end
function AP:observePress(a, now, automated)
  if Spam.state.busy then
    if self.nativePress and self.nativePress.ability == a and self.nativePress.ready then Spam.trackDefense(a, now) end
    return
  end
  local call = a.LastDeflectCallAt
  if not finite(call) or (self.attempt and self.attempt.call == call) then return end
  local press = self.nativePress
  if not press or press.ability ~= a or Game.lastClientClick(a) == press.click then return end
  if not press.ready then return end
  if not automated and not Game.inputBusy then self:manualBlock(a) end
  if self:missed(a) then self:recover() end
  self.lastClickAt = call
  self.attempt = {
    ability = a,
    character = player.Character,
    call = call,
    flightId = match.sample and match.sample.flightId,
    roundTrip = 2 * max(0, ping),
    untilAt = finite(a.PendingPredictUntil) and a.PendingPredictUntil > call and a.PendingPredictUntil or call + self:window(),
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
  match.spent, self.targetLatched, self.simpleLatched = false, false, false
  self.manualFlight, self.manualAbility = nil, nil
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
  if receipt and (receipt.ability ~= a or receipt.character ~= player.Character or a:IsAvailable(true)) then
    if self:missed(a) and receipt.nonfatal and not receipt.attempted and receipt.flightId and self.simpleLatched then self.retryMiss = receipt end
    self:recover()
  end
  if not window then return end
  if window.ability ~= a or window.character ~= player.Character or (match.sample and window.flightId ~= match.sample.flightId) then
    self.attempt = nil
    return
  end
  if
    now < window.untilAt
    or (finite(a.PendingPredictUntil) and now < a.PendingPredictUntil)
    or (finite(a.PredictedResetUntil) and now < a.PredictedResetUntil)
    or a.HeldServerCooldown ~= nil
  then
    return
  end
  if self:missed(a) or not finite(a.Cooldown) or a.Cooldown <= 0 or a:IsAvailable(true) or not a:IsOwnerAlive() then
    self.attempt = nil
    return
  end
  if now < window.untilAt + window.roundTrip then return end
  self.attempt = nil
  if Spam.opponentId and Spam.sharedContact(a) then return end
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
  if Spam.opponentId then Spam.stopExchange("window-expired") end
end
function AP:window()
  local speed = Game.rep and Game.rep.syncData and Game.rep.syncData.Speed
  return Game.deflectWindow(finite(speed) and speed or (match.sample and match.sample.speed or Game.baseSpeed or 16))
end
function AP:reserve(at, stamp)
  local shot = reserve(match, at, stamp)
  shot.flightId = match.sample.flightId
  return shot
end
function AP.packetReturn(s, target)
  if not s or not s.returnFrom or s.returnFrom ~= target or s.targetId ~= uid or s.locked or s.bounced or s.contact then return false end
  local flight = workspace:GetAttribute("GameBallFlight")
  local stamp = workspace:GetAttribute("LastParryAt")
  if
    flight ~= (s.returnFlight + 1) % 4294967296
    or (s.flightId ~= flight and not s.pendingFrom)
    or not finite(stamp)
    or stamp <= s.returnAfter
    or stamp > s.serverTime
    or workspace:GetAttribute("LastParryBy") ~= target
    or workspace:GetAttribute("LastParryTarget") ~= uid
    or not Game.fresh(s, clock(), Game.server())
  then
    return false
  end
  local rep = Game.rep
  local history = rep and rep.history
  local last = history and history[#history]
  return last ~= nil and rep.hasState == true and rep.latestTargetId == uid and last.targetId == uid and last.seq == s.seq and last.serverTime == s.serverTime
end
function Game.targetConfirmed(f, id, forAP)
  local s = f.sample
  if
    not s
    or s.pendingFrom ~= nil
    or s.locked
    or s.targetId ~= id
    or (workspace:GetAttribute("GameBallTarget") ~= id and not (forAP and AP.packetReturn(s, workspace:GetAttribute("GameBallTarget"))))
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
function AP:targetConfirmed(f) return Game.targetConfirmed(f, uid, true) end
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
  local s = match.sample
  return CONFIG.autoFierce
    and self:missed(a)
    and not receipt.attempted
    and a:IsOwnerAlive()
    and (receipt.source == "window-expired" or receipt.nonfatal == true)
    and s
    and (not receipt.flightId or receipt.flightId == s.flightId)
end
function AP:pressReady(a, predicted)
  local reason
  if not running or not a or Game.blockAbility() ~= a or not a:IsOwnerAlive() then
    reason = "owner-unavailable"
  elseif not a:IsAvailable(true) then
    reason = "block-active-or-unavailable"
  elseif Game.frozenUntil() then
    reason = "illusion-frozen"
  elseif
    not (predicted and ((self.predictionReady and self.predictionReady()) or (self.releaseReady and self.releaseReady())) or self:targetConfirmed(match))
  then
    reason = "target-unconfirmed"
  end
  D.lastPressGateReason = reason
  return reason == nil
end
function AP.checkRetry(f, a, now)
  local s, shot = f.sample, f.shot
  if shot and shot.waitButton then
    local click = Game.lastClientClick(a)
    if shot.ability ~= a or not s or s.flightId ~= shot.flightId then
      release(f, shot)
    elseif shot.confirmed or (click ~= nil and click ~= shot.previous) then
      shot.waitButton = nil
      f.blockedFlight, AP.targetLatched, AP.simpleLatched = shot.flightId, true, true
    elseif now < shot.waitButton or not a:IsAvailable(true) or Game.inputBusy then
      D.status = "aguardando confirmação da entrada"
      return true
    else
      release(f, shot)
      return false, "button-retry"
    end
  end
  if AP.simpleLatched and f.blockedFlight and s and f.blockedFlight ~= s.flightId and AP:targetConfirmed(f) then
    AP.simpleLatched, AP.targetLatched, f.blockedFlight = false, false, nil
  end
  local miss = AP.retryMiss
  if miss then
    if
      not s
      or miss.ability ~= a
      or miss.character ~= player.Character
      or s.flightId ~= miss.flightId
      or not AP.simpleLatched
      or AP.attempt
      or (f.shot and f.shot.confirmed)
    then
      AP.retryMiss = nil
    elseif
      s.serverTime > miss.flightStamp
      and s.receivedAt >= miss.at
      and AP:targetConfirmed(f)
      and a:IsAvailable(true)
      and (s.position - root.Position).Magnitude <= Game.range(player, nil, a)
    then
      AP.retryMiss = nil
      AP:rearm(s.flightId, miss.at)
    end
  end
  return false
end
function AP.dispatch(f, a, impactAt, route)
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
  D.apClickGapMs, D.apClickWaitMs = (training and CONFIG.trainGap or CONFIG.nativeClickGap) * 1000, max(0, at - now) * 1000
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
    ok, result, reason = pcall(Game.deflect, a, route)
  end
  if not ok then
    release(f, shot)
    S.transportErrors = S.transportErrors + 1
    Runtime.report(result)
    return
  end
  if result == false then
    if not training and reason == "button-input-unobserved" then
      shot.ability, shot.previous = a, Game.lastClientClick(a)
      shot.waitButton = now + max(CONFIG.nativeClickGap, Game.frameBudget())
      Runtime.schedule(shot.waitButton)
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
  if Runtime and Runtime.mark then Runtime.mark("defense") end
  Runtime.log("press", mode)
  Runtime.cancel()
end
function AP.pause(status, at)
  D.status = status
  Runtime.cancel()
  if at then Runtime.schedule(at) end
end
function AP.matchRadius(s, offset, distance, radius, window, net, frameTime, age, confirmedReturn, playerVelocity)
  local closing = s.locked and 0 or s.speed
  if not s.locked and s.previousPosition and distance > 0 then
    local delta = s.position - s.previousPosition
    local radial = -delta:Dot(offset) / (distance * s.sampleInterval)
    if not finite(radial) then return nil end
    closing = clamp(radial, 0, s.speed)
  end
  if not s.locked and playerVelocity and vector(playerVelocity) and distance > 0 then closing = max(0, closing + playerVelocity:Dot(offset) / distance) end
  local step = min(frameTime, 0.05)
  local transit = clamp(s.receivedAtServer - s.serverTime, 0, net + step)
  local interval = min(s.sampleInterval or step, 0.05)
  local ceiling = window * CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100)
  local elapsed = clamp(age or 0, 0, min(interval + step, 0.05))
  local bonus = confirmedReturn and min(step, interval) or 0
  local lead = net + min(ceiling, transit + interval + step + elapsed + bonus)
  return radius + closing * lead, lead, closing
end
function AP:tryMissRescue(a, now)
  if Spam.opponentId or Spam.manualEnabled or not a or not self:rescueEvidence(a, now) or not root or not match.red or not self:targetConfirmed(match) then
    return false
  end
  local s = match.sample
  if s.unaligned or s.locked or s.teleported or s.speed <= 0 then return false end
  local offset = s.position - root.Position
  local distance = offset.Magnitude
  local direction = s.direction or (s.previousPosition and (s.position - s.previousPosition))
  if not direction or direction:Dot(offset) >= 0 then return false end
  local radius = Game.range(nil, nil, a)
  if not s.contact then
    radius = AP.matchRadius(
      s,
      offset,
      distance,
      radius,
      Game.deflectWindow(s.speed),
      Game.apPing or ping,
      Game.frameBudget(),
      now - s.receivedAt,
      AP.prepared ~= nil,
      root and root.AssemblyLinearVelocity
    )
  end
  if not finite(radius) or distance > radius then return false end
  local fierce = Game.client and Game.client.Abilities and Game.client.Abilities[19]
  if not fierce or not Game.deflect(a, "fierce", fierce) then return false end
  match.blockedFlight, self.targetLatched, self.simpleLatched = s.flightId, true, true
  return true
end
function AP.evaluate()
  local now = clock()
  AP.prepared = nil
  D.effectiveTarget = workspace:GetAttribute("GameBallTarget")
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
  if not AP.enabled then
    if mode == "match" and (Spam.dynamicEnabled or CONFIG.autoDash or CONFIG.autoFierce) then
      Game.readMatch()
      Game.observeParry()
      if CONFIG.autoFierce then
        local a = Game.blockAbility()
        if a then
          AP:observeWindow(a, now)
          AP:tryMissRescue(a, now)
        end
      end
    end
    AP.clearWatch()
    AP.hint, match.hit = nil, nil
    D.status = "auto parry desativado"
    Runtime.cancel()
    return
  end
  if not mode then
    D.status = "idle"
    if Game.getData(player, "Lives", 0) > 0 and not D.matchReady then D.status = "match modules not ready" end
    return
  end
  local f, a, red, retryRoute
  if mode == "match" then
    red = Game.readMatch()
    if AP.observeFrozen then AP.observeFrozen() end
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
        local fromSpam = Spam.state.lastSpamAbility == a and Spam.state.lastSpamCall == t
        if not fromSpam then S.manualCalls = S.manualCalls + 1 end
        Game.record(budgets.match, t, not fromSpam)
        local opened = AP.attempt and AP.attempt.ability == a and AP.attempt.call == t
        if
          not fromSpam
          and red
          and t >= (f.incomingAt or -INF)
          and f.sample
          and f.sample.targetId == uid
          and (not AP.attempt or (opened and AP.attempt.flightId == f.sample.flightId))
        then
          AP:manualBlock(a)
          if opened and not f.spent then AP:reserve(t, Game.server() - max(0, now - t)) end
        end
      end
    end
    if a then AP:observeWindow(a, now) end
    active = f
    if
      red
      and Spam.enabled
      and Spam.tryStart
      and not Spam.opponentId
      and not Spam.manualEnabled
      and f.sample
      and f.sample.targetId == uid
      and not AP.simpleLatched
      and not (f.shot and f.shot.waitButton)
      and (Spam.startSample ~= f.sample or Spam.startStamp ~= AP.observedStamp)
    then
      Spam.startSample, Spam.startStamp, Spam.startBlocked = f.sample, AP.observedStamp, f.blockedFlight
      local ok, err = pcall(Spam.tryStart)
      if not ok then D.spamGateReason = tostring(err) end
    end
    if Spam.opponentId or Spam.manualEnabled or Spam.state.busy then
      if not red then AP.watchOpponent(f.sample) end
      AP.pause("spam ativo")
      return
    end
    if CONFIG.autoFierce and AP:tryMissRescue(a, now) then
      AP.pause("deflexo feroz durante miss")
      return
    end
    if red and f.sample and AP.manualAbility == a and AP.manualFlight == f.sample.flightId then
      f.blockedFlight, AP.targetLatched, AP.simpleLatched = f.sample.flightId, true, true
    end
    if red ~= true then
      AP.watchOpponent(f.sample)
      if AP.tryPrediction then AP.tryPrediction() end
      if AP.tryRelease then AP.tryRelease() end
      AP.pause("aguardando alvo")
      return
    end
    local waiting
    waiting, retryRoute = AP.checkRetry(f, a, now)
    if waiting then return end
    if AP.simpleLatched then
      AP.pause("aguardando troca de alvo")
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
    fullRadius, marginTime, closing = AP.matchRadius(
      s,
      offset,
      distance,
      radius,
      window,
      Game.apPing or ping,
      Game.frameBudget(),
      now - s.receivedAt,
      AP.prepared ~= nil,
      root and root.AssemblyLinearVelocity
    )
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
  local impactAt
  if not s.training and (distance <= radius or closing > 0) then impactAt = now + max(0, distance - radius) / max(1, closing) end
  AP.dispatch(f, a, impactAt, retryRoute)
end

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

--!strict
-- [[ recorder ]]

do
  local active
  function Runtime.setRecording(enabled)
    if not enabled then
      if not active then return end
      active, Runtime.mark, Runtime.capture = nil, nil, nil
      for _, key in ipairs({ "rp7-death", "rp7-humanoid", "rp7-character", "rp7-lives", "rp7-sample" }) do
        Runtime.bind(key, nil)
      end
      return
    end
    if active then return end
    local writer = env.writefile or writefile
    if type(writer) ~= "function" then return false end
    local token = {}
    local http = game:GetService("HttpService")
    local session = tostring(os.time()) .. "_" .. http:GenerateGUID(false):sub(1, 8)
    active = token
    local writes = 0
    local rows, head, count, sequence, last = {}, 0, 0, 0, -math.huge
    local capacity, started = 256, clock()
    local ids, nextId = {}, 0
    local function alias(id)
      if not finite(id) or id <= 0 or id == uid then return id == uid and "me" or nil end
      if not ids[id] then
        nextId = nextId + 1
        ids[id] = "p" .. nextId
      end
      return ids[id]
    end
    local function num(n)
      if finite(n) then return math.floor(n * 1000 + 0.5) / 1000 end
    end
    local function xyz(v)
      if v and vector(v) then return { num(v.X), num(v.Y), num(v.Z) } end
    end
    local function insert(row)
      head = head % capacity + 1
      rows[head], count = row, math.min(capacity, count + 1)
    end
    function Runtime.mark(kind, reason) insert({ t = num(clock() - started), event = kind, reason = reason, flight = workspace:GetAttribute("GameBallFlight") }) end
    local function sample(now, dt)
      local s, cam = match.sample, workspace.CurrentCamera
      local part = Spam.dashPart
      local remote = Spam.dashWho and Game.getData(Spam.dashWho, "CamCFrame", nil)
      insert({
        t = num(now - started),
        frameMs = dt and num(dt * 1000),
        pingMs = num(ping * 1000),
        jitterMs = num(jitter * 1000),
        lives = player:GetAttribute("Lives"),
        hp = humanoid and num(humanoid.Health),
        pos = root and xyz(root.Position),
        velocity = root and xyz(root.AssemblyLinearVelocity),
        look = cam and xyz(cam.CFrame.LookVector),
        opponent = alias(Spam.opponentId),
        otherPos = part and xyz(part.Position),
        otherVelocity = part and xyz(part.AssemblyLinearVelocity),
        otherLook = typeof(remote) == "CFrame" and xyz(remote.LookVector) or nil,
        flight = workspace:GetAttribute("GameBallFlight"),
        target = alias(workspace:GetAttribute("GameBallTarget")),
        parryAt = num(workspace:GetAttribute("LastParryAt")),
        parryBy = alias(workspace:GetAttribute("LastParryBy")),
        parryTo = alias(workspace:GetAttribute("LastParryTarget")),
        serverTime = num(Game.server()),
        ball = s and xyz(s.position),
        speed = s and num(s.speed),
        direction = s and xyz(s.direction),
        packetTarget = s and alias(s.targetId),
        packetFlight = s and s.flightId,
        packetAgeMs = s and s.receivedAt and num((now - s.receivedAt) * 1000),
        unaligned = s and s.unaligned == true,
        pending = s and s.pendingFrom ~= nil,
        ap = AP.enabled,
        spam = Spam.enabled,
        active = Spam.opponentId ~= nil,
        status = D.status,
        lastGate = D.spamGateReason,
        lastExit = D.lastSpamExit,
        lastPress = D.lastPressGateReason,
        lastDistance = num(D.apDistance),
        lastRadius = num(D.apFullRadius),
        lastImpactMs = num(D.timeToImpactMs),
        lastReturnMs = num(D.spamRemainingMs),
        lastLimitMs = num(D.spamLimitMs),
        lastMarginMs = num(D.spamMarginMs),
        calls = S.calls,
        spamCalls = S.spamCalls,
        attempts = S.spamAttempts,
        rejected = S.rejectedPackets,
      })
    end
    local warned = false
    local function report(err)
      if not warned then
        warned = true
        warn("[RP7] Gravador: " .. tostring(err))
      end
    end
    local pending
    local function capture(kind, flight, nonfatal)
      if active ~= token then return end
      local now = clock()
      if pending and now - pending.at <= 0.2 and not pending.seen[kind] then
        pending.seen[kind] = true
        local data = pending.data
        data.events[#data.events + 1] = { event = kind, t = num(now - started) }
        if kind == "BallMiss" then
          data.event, data.flight, data.nonfatal = kind, num(flight), nonfatal
        end
        return
      end
      if writes >= 8 then
        D.recordingDropped = (D.recordingDropped or 0) + 1
        return
      end
      local history = {}
      local ok, err = pcall(sample, now)
      if not ok then report(err) end
      local n = 0
      while n < count and rows[(head - n - 1) % capacity + 1].t >= now - started - 5 do
        n = n + 1
      end
      for i = n - 1, 0, -1 do
        history[n - i] = rows[(head - i - 1) % capacity + 1]
      end
      sequence = sequence + 1
      local prefix = "RP7_" .. session .. "_" .. sequence .. "_"
      local data = {
        schema = 1,
        session = session,
        revision = loadedRevision,
        event = kind,
        t = num(now - started),
        flight = num(flight),
        nonfatal = nonfatal,
        events = { { event = kind, t = num(now - started) } },
      }
      pending = { at = now, data = data, seen = { [kind] = true } }
      writes = writes + 1
      task.delay(0.21, function()
        if active ~= token or not running then
          writes = writes - 1
          return
        end
        if pending and pending.data == data then pending = nil end
        local name = prefix .. data.event .. ".json"
        local saved, problem = pcall(function()
          local chunks = {}
          for first = 1, #history, 12 do
            if active ~= token or not running then return end
            local batch = {}
            for i = first, math.min(first + 11, #history) do
              batch[#batch + 1] = history[i]
            end
            chunks[#chunks + 1] = http:JSONEncode(batch):sub(2, -2)
            if first + 11 < #history then task.wait() end
          end
          if active == token and running then writer(name, http:JSONEncode(data):sub(1, -2) .. ",\"history\":[" .. table.concat(chunks, ",") .. "]}") end
        end)
        writes = writes - 1
        if not saved then report(problem) end
      end)
    end
    function Runtime.capture(...)
      local ok, err = pcall(capture, ...)
      if not ok then report(err) end
    end
    local function bindDeath(char)
      if active ~= token then return end
      local function attach(h)
        if h and h:IsA("Humanoid") then
          Runtime.bind("rp7-death", h, h.Died, function()
            if active == token then Runtime.capture("Died") end
          end)
        end
      end
      Runtime.bind("rp7-death", nil)
      Runtime.bind("rp7-humanoid", char, char and char.ChildAdded, attach)
      if char then attach(char:FindFirstChildOfClass("Humanoid")) end
    end
    Runtime.bind("rp7-character", player, player.CharacterAdded, bindDeath)
    bindDeath(player.Character)
    local lives = player:GetAttribute("Lives")
    Runtime.bind("rp7-lives", player, player:GetAttributeChangedSignal("Lives"), function()
      if active ~= token then return end
      local value = player:GetAttribute("Lives")
      if finite(value) and finite(lives) and value < lives and lives > 0 then Runtime.capture(value <= 0 and "LivesZero" or "LifeLost") end
      lives = value
    end)
    Runtime.bind("rp7-sample", Run, Run.Heartbeat, function(dt)
      if mode ~= "match" or active ~= token then return end
      local now = clock()
      if now - last < 0.049 then return end
      last = now
      local ok, err = pcall(sample, now, dt)
      if not ok then report(err) end
    end)
    return true
  end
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
  if ok and Spam.enabled and not Spam.opponentId and Spam.tryStart and mode == "match" then
    local s = match.sample
    if s and (Spam.startSample ~= s or Spam.startStamp ~= AP.observedStamp or Spam.startBlocked ~= match.blockedFlight) then
      Spam.startSample, Spam.startStamp, Spam.startBlocked = s, AP.observedStamp, match.blockedFlight
      ok, e = xpcall(Spam.tryStart, debug.traceback)
    end
  end
  busy = false
  local elapsed = (clock() - started) * 1000
  Runtime.frameEvaluationMs = (Runtime.frameEvaluationMs or 0) + elapsed
  Runtime.framePasses = (Runtime.framePasses or 0) + 1
  D.lastEvaluationMs = elapsed
  D.maxEvaluationMs = max(D.maxEvaluationMs or 0, elapsed)
  if not ok then
    Runtime.cancel()
    Runtime.report(e)
  end
  if pending then
    pending = false
    if Runtime.retryEpoch ~= spamEpoch then
      Runtime.retryEpoch = spamEpoch
      Runtime.queue()
    else
      Runtime.retryNextFrame = true
    end
  end
end
if type(env.AutoParryLabBlockStop) == "function" then pcall(env.AutoParryLabBlockStop) end
if type(env.AutoParryLabStop) == "function" then pcall(env.AutoParryLabStop) end
savedSwordSounds = player:GetAttribute("Setting_SwordSounds")
Runtime.track(player:GetAttributeChangedSignal("Setting_SwordSounds"):Connect(Game.muteSwordAudio))
if CONFIG.reduceCosmeticVFX then
  savedWeaponVFX = player:GetAttribute("Setting_WeaponVFX")
  Runtime.track(player:GetAttributeChangedSignal("Setting_WeaponVFX"):Connect(Game.muteWeaponVFX))
  Game.muteWeaponVFX()
  savedShowAuras = workspace:GetAttribute("ShowAuras")
  Runtime.track(workspace:GetAttributeChangedSignal("ShowAuras"):Connect(Game.hideAuras))
  Game.hideAuras()
  task.defer(Game.muteResilienceVFX)
end
Game.setMuteSwordSounds(CONFIG.muteSwordSounds)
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
  Runtime.track(workspace:GetAttributeChangedSignal(key):Connect(function()
    if Spam.opponentId then Spam.viewGate() end
    Game.returnSignal()
  end))
end
Runtime.track(workspace:GetAttributeChangedSignal("GameBallFlight"):Connect(function() Game.returnSignal(true) end))
Runtime.track(workspace:GetAttributeChangedSignal("RankedServer"):Connect(Game.queueEvaluation))
Runtime.track(workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(function()
  if Spam.opponentId then Spam.recheck() end
  if running and workspace:GetAttribute("MatchStatus") == (Game.enum and Game.enum.InGame or 6) then Game.observeMatch() end
  if AP.frozenSample then
    Runtime.wake()
  elseif match.hit or (match.sample and match.sample.pendingFrom) then
    Game.returnSignal()
  else
    Runtime.ballChanged(match.sample)
  end
end))
Runtime.track(workspace:GetAttributeChangedSignal("ClashHits"):Connect(Game.queueEvaluation))
Runtime.track(workspace:GetAttributeChangedSignal("ClashStartedAt"):Connect(Game.queueEvaluation))
function Spam.bindViews(who, camera)
  if who == Spam.boundWho and camera == Spam.boundCamera then return end
  Spam.boundWho, Spam.boundCamera = who, camera
  Runtime.bind("as-view", camera, camera and camera:GetPropertyChangedSignal("CFrame"), Spam.localViewChanged)
  Game.syncCameraSignals()
  Runtime.bind("as-dash", who, who and who:GetAttributeChangedSignal("IsDashing"), Spam.recheck)
end
Runtime.track(player:GetAttributeChangedSignal("IsDashing"):Connect(Game.motionSignal))
Runtime.track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(Spam.localViewChanged))
Run:BindToRenderStep("AutoParryLabSpamAim", Enum.RenderPriority.Camera.Value + 1, Spam.viewGate)
Runtime.track({ Disconnect = function() Run:UnbindFromRenderStep("AutoParryLabSpamAim") end })
Runtime.track(Run.PostSimulation:Connect(function()
  Game.motionTick()
  if Spam.opponentId and root and Spam.dashPart then
    local a = Game.blockAbility()
    if a and Spam.dashRisk(a, Spam.dashWho, Spam.dashPart, workspace:GetAttribute("GameBallTarget")) then Spam.stopExchange("dash-return") end
  end
end))
function Game.bindSpamExitSignals()
  local data = child(workspace, "BallData")
  Runtime.bind("spam-frozen", data, data and data:GetAttributeChangedSignal("Frozen"), function()
    Spam.recheck()
    Runtime.wake()
  end)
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
  spamEpoch = spamEpoch + 1
  D.frameEvaluationMs, D.framePasses = Runtime.frameEvaluationMs or 0, Runtime.framePasses or 0
  Runtime.frameEvaluationMs, Runtime.framePasses = 0, 0
  if dt >= 0.05 then
    D.stallFrameMs, D.stallEvaluationMs, D.stallPasses = dt * 1000, D.frameEvaluationMs, D.framePasses
  end
  D.maxFrameMs = max(D.maxFrameMs or 0, dt * 1000)
  if dt >= 0.05 then S.frameStalls = (S.frameStalls or 0) + 1 end
  Game.lastFrame = clamp(dt, 0.001, 0.25)
  frame = frame * 0.8 + Game.lastFrame * 0.2
  if clock() - lastPing >= 0.1 then
    local ok, e = pcall(Game.maintenance)
    if not ok then Runtime.report(e) end
  end
  if Runtime.retryNextFrame or (AP.enabled and mode) then
    Runtime.retryNextFrame = false
    Runtime.queue()
  end
end))
Runtime.track(Players.PlayerAdded:Connect(Game.watchCosmetics))
Runtime.track(Players.PlayerRemoving:Connect(function(who)
  local state = cosmeticWatches[who]
  if not state then return end
  Spam.darkPlayers[who] = nil
  for _, suffix in ipairs({ "character", "cosmetic-vfx", "sword-vfx", "IsDashing", "DarkSealed" }) do
    Runtime.bind(state.prefix .. suffix, nil)
  end
  cosmeticWatches[who] = nil
end))
for _, who in ipairs(Players:GetPlayers()) do
  Game.watchCosmetics(who)
end

--!strict
-- [[ automatic rate ]]

do
  local timer, timerAt, nextAt, owner, method, manualMode, intervalUsed
  local generation, busy = 0, false
  function Spam.cancelAutomatic()
    generation = generation + 1
    if timer then pcall(task.cancel, timer) end
    timer, timerAt, nextAt, owner, method, manualMode = nil, nil, nil, nil, nil, nil
    D.automaticNextAt, intervalUsed = nil, nil
  end
  local function capacity() return max(0, Game.clickLimit()) end
  local function remember(a, manual)
    if owner ~= a or method ~= CONFIG.clickMethod or manualMode ~= manual then
      Spam.cancelAutomatic()
      owner, method, manualMode = a, CONFIG.clickMethod, manual
    end
  end
  function Spam.automaticReady(a, manual, now)
    if not a then return false end
    local q = Game.clickQueue(a)
    if not q or #q >= capacity() then return false end
    return not finite(a.LastDeflectCallAt) or now - a.LastDeflectCallAt >= CONFIG.nativeClickGap
  end
  local function cadence(limit)
    local interval = max(CONFIG.nativeClickGap, 1 / limit)
    if intervalUsed and nextAt and intervalUsed ~= interval then nextAt = max(clock(), nextAt + interval - intervalUsed) end
    intervalUsed = interval
    return interval
  end
  function Spam.noteAutomatic(a, manual)
    remember(a, manual)
    local now, limit = clock(), capacity()
    if limit <= 0 then return end
    local interval = cadence(limit)
    nextAt = max((nextAt or now) + interval, now + CONFIG.nativeClickGap)
    D.automaticTargetCps = 1 / interval
    D.automaticNextAt = nextAt
  end
  function Spam.runAutomatic(manual, dispatch)
    if busy then return end
    if not running or CONFIG.spamMode ~= "Automático" or Spam.manualEnabled ~= manual or (not manual and not Spam.enabled) then
      Spam.cancelAutomatic()
      return
    end
    local a = Game.blockAbility()
    remember(a, manual)
    local limit, q, now = capacity(), Game.clickQueue(a), clock()
    if not a or not q or limit <= 0 then
      Spam.cancelAutomatic()
      D.automaticTargetCps = 0
      return
    end
    local interval = cadence(limit)
    D.automaticTargetCps = 1 / interval
    local at = max(nextAt or now, finite(a.LastDeflectCallAt) and a.LastDeflectCallAt + CONFIG.nativeClickGap or now)
    if #q >= limit then
      local first = q[1]
      local remaining = type(first) == "table" and first.Time
      local wait = finite(remaining) and remaining or interval
      at = max(at, now + min(0.05, max(CONFIG.nativeClickGap, wait)))
    end
    if at > now then
      if timer and timerAt <= at then return end
      if timer then pcall(task.cancel, timer) end
      generation = generation + 1
      local token, scheduledOwner, scheduledMethod = generation, a, CONFIG.clickMethod
      timerAt, D.automaticNextAt = at, at
      timer = task.delay(at - now, function()
        if token ~= generation then return end
        timer, timerAt = nil, nil
        if Game.blockAbility() ~= scheduledOwner or CONFIG.clickMethod ~= scheduledMethod then return end
        Spam.runAutomatic(manual, dispatch)
      end)
      return
    end
    if timer then pcall(task.cancel, timer) end
    timer, timerAt = nil, nil
    generation = generation + 1
    local token = generation
    busy = true
    local ok, fired = pcall(dispatch, manual)
    busy = false
    if not ok then Runtime.report(fired) end
    if ok and fired and token == generation then Spam.runAutomatic(manual, dispatch) end
  end
end

--!strict
-- [[ manual spam ]]

CONFIG.spamMode = "CPF"
CONFIG.spamCpf = 5
CONFIG.spamCps = 300
CONFIG.spamMs = 1000 / 300
task.spawn(function()
  local credit, lastMode = 0, nil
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
  local function permitted(a, hint, revalidate)
    local state = Spam.state
    state.allowed = false
    if not running or Spam.manualEnabled or not Spam.enabled or not a or (revalidate and Game.blockAbility() ~= a) or Game.inputBusy then return false end
    local queue = Game.clickQueue(a)
    if not queue or #queue >= Game.clickLimit() then
      if Spam.opponentId and not Spam.viewGate() then return false end
      D.spamGateReason = "native-capacity"
      return false
    end
    local generation = Spam.generation
    local ok, allowed, reason
    if hint then
      local stamp = workspace:GetAttribute("LastParryAt")
      if raid or Spam.opponentId or Spam.locked(a) or not finite(stamp) or (Spam.stoppedAt and stamp <= Spam.stoppedAt) or Game.nativePressGate(a, clock()) then
        return false
      end
      ok, allowed, reason = pcall(Spam.checkExchange, a, stamp, hint)
    else
      ok, allowed, reason = pcall(raid and bossReady or Spam.authorize, a)
    end
    D.spamGateReason = ok and reason or tostring(allowed)
    if not ok and Spam.opponentId then Spam.stopExchange("authorization-error") end
    if not ok or not allowed or generation ~= Spam.generation then return false end
    state.ability, state.sample, state.allowed = a, match.sample, true
    return queue
  end
  local function sendInput(known, hint)
    local ok, fired
    if CONFIG.clickMethod == "Nativo otimizado" then
      local ability = known or Game.blockAbility()
      ok, fired = pcall(Game.optimizedNativeClick, ability)
    elseif CONFIG.clickMethod == "Nativo" then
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
        if not Spam.state.allowed or not permitted(known, hint, true) then return false end
        ok = pcall(known.Deflect, known)
        fired = ok and known.LastDeflectCallAt ~= before
      end
    end
    D.manualSpamStatus = ok and fired and CONFIG.clickMethod or "input-unavailable"
    return ok and fired == true
  end
  local function sendOne(manual, hint)
    if not running or Spam.manualEnabled ~= manual then return false end
    if manual then return sendInput() end
    if not Spam.enabled then return false end
    local state, a = Spam.state, Game.blockAbility()
    if
      not hint
      and AP.hint
      and AP.hint.sent
      and match.sample
      and match.sample.targetId == AP.hint.by
      and match.sample.flightId == AP.hint.flight
      and not Spam.opponentId
    then
      state.allowed = false
      return false
    end
    local queue = permitted(a, hint)
    if not queue then return false end
    local before, token = S.spamCalls, queue[#queue] or Game.lastClientClick(a)
    S.spamAttempts, state.busy = S.spamAttempts + 1, true
    local ok, fired, current
    if CONFIG.clickMethod == "Nativo" then
      local last = a.LastDeflectCallAt
      ok = pcall(a.Deflect, a)
      state.busy = false
      current = Game.lastClientClick(a)
      fired = ok and (last ~= a.LastDeflectCallAt or current ~= token)
      D.manualSpamStatus = fired and "Nativo" or "input-unavailable"
    else
      ok, fired = pcall(sendInput, a, hint)
      state.busy = false
      current = Game.lastClientClick(a)
    end
    if current and current ~= token then
      state.lastSpamAbility, state.lastSpamCall = a, a.LastDeflectCallAt
      if before == S.spamCalls then
        S.spamCalls, S.calls = before + 1, S.calls + 1
      end
    end
    D.spamming = state.allowed and (ok and fired or D.spamming) or false
    return ok and fired
  end
  local function send(manual, hint)
    if CONFIG.spamMode ~= "Automático" then return sendOne(manual, hint) end
    local a = Game.blockAbility()
    if not Spam.automaticReady(a, manual, clock()) then return false end
    local previous = Game.lastClientClick(a)
    local generation = Spam.generation
    local fired = sendOne(manual, hint)
    if generation ~= Spam.generation then return false end
    local admitted = Game.lastClientClick(a) ~= previous
    if admitted then Spam.noteAutomatic(a, manual) end
    return fired and admitted
  end
  function Spam.tryBlock(hint)
    if
      not hint
      or not running
      or not Spam.enabled
      or Spam.manualEnabled
      or Spam.opponentId
      or Spam.state.busy
      or hint.sent
      or hint.target ~= uid
      or hint.resolved
    then
      return
    end
    local now, current = clock(), CONFIG.spamMode
    if now - hint.at > CONFIG.targetPredictionMaxAge then return end
    local interval = current == "MS" and CONFIG.spamMs / 1000 or current == "CPS" and 1 / CONFIG.spamCps or 0
    if Spam.lastPreview and now - Spam.lastPreview < interval then return end
    if current == "Automático" and not Spam.automaticReady(Game.blockAbility(), false, now) then return end
    local pending = Spam.state.pendingButton
    if pending and now - pending.at < CONFIG.nativeClickGap then return end
    local generation = Spam.generation
    local fired = send(false, hint)
    if generation ~= Spam.generation then return end
    if fired or (Spam.state.pendingButton and Spam.state.pendingButton ~= pending) then
      hint.sent, Spam.lastPreview = true, now
      Spam.startBlock(hint)
    end
  end
  local advanced
  function Spam.resetCadence()
    advanced, credit, Spam.lastPreview = nil, 0, nil
  end
  function Spam.tryStart()
    if
      not running
      or not Spam.enabled
      or Spam.manualEnabled
      or not AP.enabled
      or mode ~= "match"
      or raid
      or advanced
      or Spam.opponentId
      or Spam.state.busy
      or Game.inputBusy
    then
      return
    end
    local s = match.sample
    if not s or s.pendingFrom or s.unaligned or s.bounced then return end
    local incoming = s.targetId == uid
    if not incoming and workspace:GetAttribute("LastParryBy") ~= uid then return end
    local current = CONFIG.spamMode
    local a = Game.blockAbility()
    if not a then return end
    local now = clock()
    if current == "Automático" then
      if not Spam.automaticReady(a, false, now) then return end
    elseif current == "CPF" then
      if CONFIG.spamCpf < 1 then return end
    else
      local rate = current == "MS" and 1000 / max(0.000001, CONFIG.spamMs) or CONFIG.spamCps
      if credit + Game.frameBudget() * rate < 1 then return end
    end
    local attempts, generation = S.spamAttempts, Spam.generation
    send(false)
    if generation == Spam.generation and S.spamAttempts ~= attempts then
      if current ~= "Automático" then advanced = current end
    end
  end
  while running do
    local dt = Run.Heartbeat:Wait()
    if not running then break end
    local currentMode = CONFIG.spamMode
    if lastMode == "Automático" and currentMode ~= lastMode then Spam.cancelAutomatic() end
    if Spam.dynamicActive then
      local ok, err = pcall(Spam.dynamicGate)
      if not ok then
        Spam.endDynamic()
        Runtime.report(err)
      end
    end
    local manual = Spam.manualEnabled
    if manual or not Spam.enabled or advanced ~= currentMode then advanced = nil end
    local enabled = manual or Spam.enabled
    local boss = enabled and not manual and child(workspace, "BossRaidState")
    raid = boss and boss:GetAttribute("Active") == true
    if raid and Spam.opponentId then Spam.stopExchange("boss-start") end
    if enabled and not manual and not raid and not Spam.opponentId and not AP.hint then
      local sample = match.sample
      enabled = AP.enabled
        and mode == "match"
        and sample
        and not sample.pendingFrom
        and not sample.unaligned
        and not sample.bounced
        and (sample.targetId == uid or workspace:GetAttribute("LastParryBy") == uid)
    end
    Spam.checked = false
    if Spam.opponentId and not Spam.dynamicWatching then
      if manual or not Spam.enabled then
        Spam.stopExchange("disabled")
      else
        local ok, allowed, reason = pcall(Spam.authorize, Game.blockAbility())
        if not ok or not allowed then
          if not ok and Spam.opponentId then Spam.stopExchange("authorization-error") end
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
        Spam.runAutomatic(manual, send)
      else
        local rate = currentMode == "MS" and 1000 / max(0.000001, CONFIG.spamMs) or CONFIG.spamCps
        credit = credit + max(dt, 0) * rate
        count = floor(credit)
        credit = credit - count
      end
      if advanced and count > 0 then
        count, advanced = count - 1, nil
      end
      local generation = Spam.generation
      for _ = 1, count do
        if not manual and generation ~= Spam.generation then break end
        if not running or Spam.manualEnabled ~= manual or CONFIG.spamMode ~= currentMode or (not manual and not Spam.enabled) then break end
        send(manual)
        if not manual and not Spam.state.allowed then break end
      end
    end
  end
end)

--!strict
-- [[ features ]]

do
  CONFIG.autoFierce, CONFIG.autoDash = true, true
  Spam.dynamicMode, Spam.manualMode = "Hold", "Toggle"
  local dynamicLabels = {}
  local lastFirst, lastSecond, lastActive, lastDynamicMode
  function Spam.refreshDynamicUI(first, second, scanned)
    if not scanned and Spam.dynamicEnabled then
      first, second = Game.rp7BlockButtons()
    end
    if
      first == lastFirst
      and second == lastSecond
      and lastActive == Spam.dynamicActive
      and lastDynamicMode == Spam.dynamicMode
      and (not first or (dynamicLabels[first] and dynamicLabels[first].Parent == first))
      and (not second or (dynamicLabels[second] and dynamicLabels[second].Parent == second))
    then
      return
    end
    lastFirst, lastSecond, lastActive, lastDynamicMode = first, second, Spam.dynamicActive, Spam.dynamicMode
    for button, label in pairs(dynamicLabels) do
      if button ~= first and button ~= second then
        label:Destroy()
        dynamicLabels[button] = nil
      end
    end
    local function decorate(button)
      if not button or not button.Parent then return end
      local label = dynamicLabels[button]
      if not label then
        label = Instance.new("TextLabel")
        label.Name = "ExodusDynamicParry"
        label.BackgroundTransparency = 1
        label.AnchorPoint = Vector2.new(0.5, 1)
        label.Position = UDim2.fromScale(0.5, 0.95)
        label.Size = UDim2.fromScale(0.96, 0.3)
        label.Font = Enum.Font.GothamBold
        label.TextScaled, label.TextWrapped, label.Active = true, true, false
        label.TextStrokeTransparency = 0.25
        label.ZIndex = button.ZIndex + 10
        label.Parent = button
        dynamicLabels[button] = label
      end
      label.Text = Spam.dynamicActive and "DYNAMIC · ON" or "DYNAMIC · " .. string.upper(Spam.dynamicMode)
      label.TextColor3 = Spam.dynamicActive and Color3.fromRGB(52, 203, 108) or Color3.fromRGB(240, 240, 255)
    end
    decorate(first)
    if second ~= first then decorate(second) end
  end
  Runtime.track({
    Disconnect = function()
      for button, label in pairs(dynamicLabels) do
        label:Destroy()
        dynamicLabels[button] = nil
      end
    end,
  })
  function Spam.endDynamic()
    if not Spam.dynamicActive then return end
    Spam.dynamicActive, Spam.manualEnabled = false, false
    if Spam.dynamicWatching then Spam.stopExchange("dynamic-release") end
    if AP.enabled and Runtime.queue then Runtime.queue() end
    Spam.refreshDynamicUI()
  end
  function Spam.dynamicInput(down, source)
    if not down then
      if source == Spam.dynamicSource and Spam.dynamicMode == "Hold" then Spam.endDynamic() end
      return
    end
    if not running or not Spam.dynamicEnabled or mode ~= "match" or Game.inputBusy then return end
    if Spam.dynamicActive then
      if Spam.dynamicMode == "Toggle" then Spam.endDynamic() end
      return
    end
    if Spam.manualEnabled then return end
    Spam.dynamicSource, Spam.dynamicActive, Spam.manualEnabled = source, true, true
    if Spam.dynamicDeact and Spam.opponentId then Spam.dynamicWatching = true end
    Spam.refreshDynamicUI()
  end
  function Spam.dynamicGate()
    if not Spam.dynamicActive then return end
    if mode ~= "match" or not humanoid or humanoid.Health <= 0 then
      Spam.endDynamic()
      return
    end
    if not Spam.dynamicDeact then return end
    local a = Game.blockAbility()
    if not a then return end
    if not Spam.dynamicWatching then
      local by, target = workspace:GetAttribute("LastParryBy"), workspace:GetAttribute("LastParryTarget")
      local id = by == uid and target or (target == uid and by)
      if not finite(id) or id <= 0 or id == uid then return end
      Spam.opponentId = id
      Spam.observeClash()
      if not Spam.clash then
        Spam.opponentId = nil
        return
      end
      Spam.dynamicWatching, Spam.exchangeBall, Spam.activeStamp = true, Game.currentBall(), Spam.clash.stamp
    end
    if Game.currentBall() ~= Spam.exchangeBall then
      Spam.stopExchange("ball-removed")
    elseif Spam.defense and Spam.expired(a) then
      Spam.stopExchange("window-expired")
    else
      Spam.checkActive(a)
    end
  end
  local function onDeath()
    Spam.endDynamic()
    if AP.onDeath and Game.apToggle then Game.apToggle:SetValue(true) end
  end
  local previous = player:GetAttribute("Lives")
  Runtime.track(player:GetAttributeChangedSignal("Lives"):Connect(function()
    local n = player:GetAttribute("Lives")
    if finite(previous) and previous > 0 and n == 0 then onDeath() end
    previous = n
  end))
  Runtime.track(UIS.WindowFocusReleased:Connect(Spam.endDynamic))
  Runtime.track(UIS.InputEnded:Connect(function(input) Spam.dynamicInput(false, input) end))
  local function mobile(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then Spam.dynamicInput(true, input) end
  end
  local function ability(id)
    local client = Game.client
    local a = client and ((client.Abilities and client.Abilities[id]) or (client.AbilityInfo and client.AbilityInfo[id]))
    if a and a:IsOwnerAlive() and a:IsAvailable(false) then return a end
  end
  function Game.upDash()
    if not running or mode ~= "match" then return end
    local a = ability(2)
    if not a or a.DashRoot or a.Dashing then return end
    a:Dash()
    if a.DashRoot or a.Dashing then
      local up = Vector3.new(0, 1, 0)
      if typeof(a.MoveDir) == "Instance" and a.MoveDir:IsA("Vector3Value") then
        a.MoveDir.Value = up
      else
        a.MoveDir = up
      end
      return true
    end
  end
  local nextPoll, nextError = 0, 0
  local dashPart, dashUntil, answered, dashAnimation
  local statusWasActive, statusUntil = false, 0
  local function onAnimation(track)
    local anim = track.Animation
    if
      anim
      and (anim == dashAnimation or (dashAnimation and anim.AnimationId == dashAnimation.AnimationId) or (anim.Name == "Dash" and anim.Parent and anim.Parent.Name == "Movement"))
      and track.IsPlaying ~= false
    then
      local elapsed = finite(track.TimePosition) and math.max(0, track.TimePosition) or 0
      if finite(track.Speed) and track.Speed > 0 then elapsed = elapsed / track.Speed end
      if elapsed >= CONFIG.dashDuration then return end
      dashUntil = clock() + CONFIG.dashDuration - elapsed
    end
  end
  local function watchDash(part)
    if dashPart == part then return end
    dashPart, dashUntil, answered = part, 0, false
    statusWasActive, statusUntil = false, 0
    local hum = part and part.Parent and part.Parent:FindFirstChildOfClass("Humanoid")
    local animator = hum and hum:FindFirstChildOfClass("Animator")
    Runtime.bind("counter-dash", animator, animator and animator.AnimationPlayed, onAnimation)
    if animator then
      dashAnimation = dashAnimation or path(RS, "Animations/Movement/Dash")
      for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
        onAnimation(track)
      end
    end
  end
  local function counterDash()
    if mode ~= "match" or not root then return watchDash(nil) end
    local last, prev = match.latestParry, match.previousParry
    local id = Spam.opponentId
    if
      not id
      and last
      and prev
      and last.by == prev.target
      and last.target == prev.by
      and last.stamp > prev.stamp
      and last.stamp - prev.stamp <= 1
      and Game.server() - last.stamp <= 1
    then
      id = last.by == uid and last.target or (last.target == uid and last.by)
    end
    if not id then return watchDash(nil) end
    local target = workspace:GetAttribute("GameBallTarget")
    if target ~= uid and target ~= id then return watchDash(nil) end
    local who, part = Game.liveOpponent(id)
    if not part or (root.Position - part.Position).Magnitude > 35 then return watchDash(nil) end
    watchDash(part)
    local v = part.AssemblyLinearVelocity
    if not v or not finite(v.X) or not finite(v.Y) or not finite(v.Z) then return end
    local horizontal = math.sqrt(v.X * v.X + v.Z * v.Z)
    local status = Game.getData(who, "IsDashing", false) == true
    local now = clock()
    if status and not statusWasActive then statusUntil = now + CONFIG.dashDuration end
    statusWasActive = status
    local signaled = now < dashUntil or (status and now < statusUntil)
    if not status and now >= dashUntil then
      answered = false
      return
    end
    if answered or not signaled or v.Y < 108 or v.Y > 132 or horizontal > 12 then return end
    if Game.upDash() then answered = true end
  end
  local nextDark, blockedBy = 0, nil
  local function darkReady()
    if not running or not CONFIG.autoDark or not workspace.CurrentCamera then return end
    if blockedBy and blockedBy.Parent and blockedBy:GetAttribute("DarkSealed") then return end
    blockedBy = nil
    local now = clock()
    if now < nextDark then return end
    local dark = ability(20)
    if not dark then return end
    for _, who in ipairs(Players:GetPlayers()) do
      if who:GetAttribute("DarkSealed") then
        blockedBy = who
        Runtime.bind("dark-release", who, who:GetAttributeChangedSignal("DarkSealed"), function()
          if not who:GetAttribute("DarkSealed") then
            nextDark = 0
            local ok, err = pcall(darkReady)
            if not ok then Runtime.report(err) end
          end
        end)
        return
      end
    end
    nextDark = now + math.max(0.25, 2 * ping + jitter)
    dark:SendEvent(2.4141700243704228e76, workspace.CurrentCamera.CFrame)
  end
  Game.darkReady = darkReady
  local function tickFeatures()
    if not AP.enabled or not mode then Runtime.queue() end
    Runtime.bind("ap-death", humanoid, humanoid and humanoid.Died, onDeath)
    local first, second
    if Spam.dynamicEnabled then
      first, second = Game.rp7BlockButtons()
    end
    Runtime.bind("dynamic-first", first, first and first.InputBegan, mobile)
    Runtime.bind("dynamic-second", second, second and second.InputBegan, mobile)
    Spam.refreshDynamicUI(first, second, true)
    if Spam.refreshPanel then Spam.refreshPanel() end
  end
  local function attempt(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and clock() >= nextError then
      nextError = clock() + 3
      Runtime.report(err)
    end
  end
  Runtime.track(Run.Heartbeat:Connect(function()
    if not running then return end
    local now = clock()
    if now >= nextPoll then
      nextPoll = now + 0.12
      attempt(tickFeatures)
    end
    if CONFIG.autoDark then attempt(darkReady) end
    if CONFIG.autoDash then
      attempt(counterDash)
    elseif dashPart then
      watchDash(nil)
    end
  end))
end
do
  local active, generation, network = nil, 0, nil
  function Game.rotate(option, crate, enabled)
    if not enabled and active ~= option then return end
    if enabled and active == option then return end
    local old = active
    generation = generation + 1
    active = enabled and option or nil
    if old and old ~= option then old:SetValue(false) end
    if not enabled then return end
    local token = generation
    local function current() return running and token == generation and active == option end
    task.spawn(function()
      local ok, err = pcall(function()
        if not network then
          for _, name in ipairs({ "TS", "Shared" }) do
            local folder = path(RS, name .. "/Network")
            local mod = Game.loadModule(child(folder, "Network") or folder, { "network", "", "Network", "new" })
            if mod then
              network = mod.new()
              break
            end
          end
        end
        assert(network, "Network indisponível")
        while current() do
          local owned = network:CSendFunction(4.702176977990345e76, crate)
          if not current() then return end
          assert(type(owned) == "boolean", "Resposta da roleta inválida")
          network:CSendEvent(owned and 1.796923298985336e75 or 1.0038569313364564e77, crate)
          task.wait(0.3)
        end
      end)
      if not ok and current() then
        option:SetValue(false)
        Runtime.report(err)
      end
    end)
  end
end

--!strict
-- [[ welcome ]]

function Game.showWelcome(ui)
  local note = ui:Notify({ Title = "Phantom Ball", Content = "Exodus Hub", Stacked = true, Channel = "bubble", Duration = 3 })
  if not note then return end
  Runtime.track({ Disconnect = function() note.Close() end })
end

--!strict
-- [[ interface ]]

task.spawn(function()
  local ok, err = pcall(function()
    local fetched, source = pcall(httpGet, "https://raw.githubusercontent.com/Repp35/ExodusUI/main/dist/main.luau")
    if not fetched then source = httpGet("https://cdn.jsdelivr.net/gh/Repp35/ExodusUI@main/dist/main.luau") end
    local chunk, compileError = loadstring(source)
    assert(chunk, compileError)
    local ui = chunk()
    if not running then return end
    ui:SetConfigFolder("ExodusRP7")
    ui:SetTheme("Dark")
    local title = "Exodus Hub [ RP7 remake ] - v" .. D.version
    local window = ui:CreateWindow({ Title = title, SubTitle = "By deltapolinha_2915", Theme = "Dark", Logo = true })
    Game.uiWindow = window
    local combat = window:AddTab({ Title = "Combat", Icon = "exodus.catalog.swords" })
    local restarting = false
    Game.restartUi = function()
      if not running or restarting then return false end
      restarting = true
      local ready, restart, revision, date, source = pcall(downloadLatest)
      if not ready then
        restarting = false
        Runtime.report(restart)
        ui:Notify({ Title = "Restart", Content = "Download failed. Try again.", Channel = "toast" })
        return false
      end
      Runtime.stop()
      local started, reason = pcall(restart, LOADER_MARKER, date, revision, source)
      if not started then Runtime.report(reason) end
      return started
    end
    window:AddFooterButton({ Id = "restart", Title = "Restart", Icon = "exodus.restart", Callback = Game.restartUi })
    local parrySection = combat:AddSection("Auto Parry")
    local autoParry = parrySection:AddToggle("AutoParry", {
      Title = "Auto Parry",
      Default = true,
      Callback = function(value)
        AP.enabled = value == true
        Runtime.queue()
      end,
    })
    Game.apToggle = autoParry
    autoParry:AddChildren({ AlwaysVisible = true }):AddToggle("ParryOnDeath", {
      Title = "Re-enable on Death",
      Default = false,
      Callback = function(value) AP.onDeath = value end,
    })
    local apMethods = { ["Deflect()"] = "Nativo", ["optimizedNativeClick()"] = "Nativo otimizado", ["MouseButton1Down"] = "Button" }
    autoParry:AddChildren():AddDropdown("APClickMethod", {
      Title = "AP Click Method",
      Values = { "Same as Spam", "Deflect()", "optimizedNativeClick()", "MouseButton1Down" },
      Default = "Same as Spam",
      Callback = function(value) CONFIG.apClickMethod = apMethods[value] end,
    })
    autoParry:AddChildren():AddSlider("APPrecision", {
      Title = "AP Precision",
      Default = 100,
      Min = 1,
      Max = 100,
      Step = 1,
      Suffix = "%",
      Callback = function(value)
        if finite(value) then CONFIG.apPrecision = clamp(value, 1, 100) end
      end,
    })
    local dynamic = parrySection:AddToggle("DynamicParry", {
      Title = "Dynamic Parry",
      Description = "Ativa o spam ao tocar no botão de defesa.",
      Default = false,
      Callback = function(value)
        Spam.dynamicEnabled = value
        if not value then Spam.endDynamic() end
        if Spam.refreshDynamicUI then Spam.refreshDynamicUI() end
      end,
    })
    local options = dynamic:AddChildren()
    local function activation(parent, id, default, change)
      parent:AddSegmented(id, {
        Title = "Activation Mode",
        Values = { "Hold", "Toggle" },
        Default = default,
        Callback = change,
      })
    end
    activation(options, "DynamicParryMode", "Hold", function(value)
      Spam.endDynamic()
      Spam.dynamicMode = value
    end)
    options:AddToggle("DynamicParryDeactivation", {
      Title = "Auto Deactivation",
      Description = "Usa os mesmos critérios do Auto Spam para parar.",
      Default = false,
      Callback = function(value)
        if Spam.dynamicDeact ~= value then Spam.endDynamic() end
        Spam.dynamicDeact = value
      end,
    })
    local spamSection = combat:AddSection("Spam")
    local autoSpam = spamSection:AddToggle("AutoSpam", {
      Title = "Auto Spam",
      Default = true,
      Callback = function(value)
        Spam.enabled = value == true
        if not Spam.enabled and not Spam.dynamicWatching then Spam.stopExchange("disabled") end
      end,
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
      Default = CONFIG.spamCpf,
      Min = 1,
      Step = 1,
      Callback = function(value)
        if finite(value) and value >= 1 then CONFIG.spamCpf = floor(value) end
      end,
    })
    local ms = spamSection:AddNumber("SpamMS", {
      Default = CONFIG.spamMs,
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
      Title = "Spam Mode",
      Default = CONFIG.spamMode,
      Modes = {
        { Value = "CPS", Option = "SpamCPS", Min = 1 },
        { Value = "CPF", Option = "SpamCPF", Min = 1 },
        { Value = "MS", Option = "SpamMS", Min = 0.000001 },
        { Value = "Automático", Label = "Auto", ReadOnly = true },
      },
      Callback = function(value) CONFIG.spamMode = value end,
    })
    local methods = apMethods
    local method = spamSection:AddDropdown("ClickMethod", {
      Title = "Click Method",
      Values = { "Deflect()", "optimizedNativeClick()", "MouseButton1Down" },
      Default = "Deflect()",
      Callback = function(value) CONFIG.clickMethod = methods[value] or CONFIG.clickMethod end,
    })
    local setMethod = method.SetValue
    function method:SetValue(value)
      for label, legacy in pairs(methods) do
        if legacy == value then
          value = label
          break
        end
      end
      return setMethod(self, value)
    end
    local rgb = Color3.fromRGB
    local miniPalette = {
      AutoParryMini = { rgb(52, 203, 108), rgb(29, 98, 66) },
      AutoSpamMini = { rgb(36, 164, 207), rgb(34, 80, 111) },
      ManualSpamMini = { rgb(250, 130, 193), rgb(112, 48, 83) },
      AutoDarkMini = { rgb(163, 84, 227), rgb(60, 42, 93) },
      UpDashMini = { rgb(232, 148, 57) },
    }
    local function createMini(id, options, settings)
      local palette = miniPalette[id]
      local width, height = 56, 56
      options.Shape, options.Size, options.CornerRadius = "square", width, 12
      options.Width, options.Height = width, height
      options.Config = false
      if options.Action then
        options.Color = palette[1]
      else
        options.States = {
          { Value = false, Text = "OFF", Color = palette[2] },
          { Value = true, Text = "ON", Color = palette[1] },
        }
      end
      local button = window:AddMini(id, options)
      button:SetScale(1.2)
      local dimensions = id == "ManualSpamMini" and "ManualSpamButton" or id
      local function slider(key, default, low, high, suffix, callback)
        settings:AddSlider((key == "Scale" and id or dimensions) .. "." .. key, {
          Title = key,
          Default = default,
          Min = low,
          Max = high,
          Step = 1,
          Suffix = suffix,
          Callback = callback,
        })
      end
      slider("Scale", 100, 50, 200, "%", function(value) button:SetScale(1.2 * value / 100) end)
      slider("Width", width, 28, 512, "px", function(value)
        width = value
        button:SetDimensions(width, height)
      end)
      slider("Height", height, 28, 384, "px", function(value)
        height = value
        button:SetDimensions(width, height)
      end)
      settings:AddToggle(id .. ".Invisible", {
        Title = "Invisible",
        Description = "O botão continua respondendo ao toque.",
        Default = false,
        Callback = function(value) button:SetInvisible(value) end,
      })
      settings:AddToggle(id .. ".Locked", {
        Title = "Lock Position",
        Default = false,
        Callback = function(value) button:SetLocked(value) end,
      })
      return button
    end
    local manualSection = combat:AddSection("Manual Spam")
    local mini, manualSpam, duel
    local function manual(value)
      if value then Spam.endDynamic() end
      if not Spam.dynamicActive and Spam.manualEnabled ~= value then
        Spam.manualEnabled = value
        if not value and AP.enabled then Runtime.queue() end
      end
      if mini then mini:SetState(value) end
    end
    local visible = false
    function Spam.refreshPanel()
      if not mini then return end
      local show = manualSpam.Value
        or (duel and duel.Value and mode == "match" and humanoid and humanoid.Health > 0 and Game.getData(player, "Lives", 0) > 0 and #AP.roster() == 2)
        or false
      if show == visible then return end
      visible = show
      if not show then manual(false) end
      mini:SetVisible(show)
    end
    manualSpam = manualSection:AddToggle("ManualSpam", {
      Title = "Manual Spam",
      Default = false,
      Callback = function() Spam.refreshPanel() end,
    })
    local manualOptions = manualSpam:AddChildren()
    activation(manualOptions, "ManualSpamMode", "Toggle", function(value)
      manual(false)
      Spam.manualMode = value
    end)
    duel = manualSpam:AddChildren({ AlwaysVisible = true }):AddToggle("ManualSpamUIOnDuel", {
      Title = "Show Mini UI in 1v1",
      Description = "Exibe o botão sem iniciar o spam.",
      Default = false,
      Callback = function() Spam.refreshPanel() end,
    })
    mini = createMini("ManualSpamMini", {
      Title = "Manual Spam",
      Position = UDim2.fromOffset(104, 160),
      Visible = false,
      Default = false,
      OnPress = function()
        if Spam.manualMode == "Hold" then manual(true) end
      end,
      OnRelease = function()
        if Spam.manualMode == "Hold" then manual(false) end
      end,
      Callback = function(value) manual(Spam.manualMode == "Toggle" and value == true) end,
    }, manualOptions)
    Spam.refreshPanel()
    local audio = combat:AddSection("Audio")
    audio:AddToggle("MuteSwordSounds", {
      Title = "Mute Sword Sounds",
      Default = CONFIG.muteSwordSounds,
      Callback = Game.setMuteSwordSounds,
    })
    local quickMinis = {}
    local function addShortcut(parent, bind, title, y)
      local id = bind .. "Mini"
      local visible = "Mini." .. id .. ".Visible"
      local control = parent:AddChildren({ AlwaysVisible = true }):AddToggle(visible, { Title = "Mini UI", Default = false })
      quickMinis[id] = createMini(id, {
        Title = title,
        Bind = bind,
        VisibleWhen = visible,
        Position = UDim2.fromOffset(24, y),
      }, control:AddChildren())
    end
    addShortcut(autoParry, "AutoParry", "Auto Parry", 160)
    addShortcut(autoSpam, "AutoSpam", "Auto Spam", 260)
    local abilities = window:AddTab({ Title = "Abilities", Icon = "exodus.catalog.sparkles" })
    local automatic = abilities:AddSection("Automatic")
    local function ability(id, title, key, description)
      local toggle = automatic:AddToggle(id, {
        Title = title,
        Description = description,
        Default = CONFIG[key] == true,
        Callback = function(value)
          CONFIG[key] = value
          if key == "autoDark" and value and Game.darkReady then Game.darkReady() end
        end,
      })
      return toggle
    end
    local dark = ability("AutoDark", "Auto Dark", "autoDark", "Ativa automaticamente a habilidade Força Negra.")
    addShortcut(dark, "AutoDark", "Auto Dark", 60)
    ability("AutoFierce", "Auto Fierce Deflect", "autoFierce", "Após um miss, usa o Deflexo Feroz quando a bola entra no raio de defesa.")
    ability("AutoDash", "Auto Dash in Clash", "autoDash", "Repete o dash para cima do oponente durante o clash.")
    local actions = abilities:AddSection("Quick Actions")
    local upDash = actions:AddToggle("UpDashBallVisible", {
      Title = "Up Dash Mini UI",
      Description = "Toque no botão flutuante para dar um dash para cima.",
      Default = false,
    })
    quickMinis.UpDashMini = createMini("UpDashMini", {
      Title = "Up Dash",
      Action = true,
      VisibleWhen = "UpDashBallVisible",
      Position = UDim2.fromOffset(184, 60),
      Callback = Game.upDash,
    }, upDash:AddChildren())
    local spins = window:AddTab({ Title = "Crates", Icon = "exodus.catalog.gift" }):AddSection("Auto Spin")
    local function rotation(id, title, crate)
      local handle
      handle = spins:AddToggle(id, {
        Title = title,
        Default = false,
        IgnoreConfig = true,
        Callback = function(value)
          if handle then Game.rotate(handle, crate, value) end
        end,
      })
    end
    rotation("SpinSword", "Swords", "SwordCrate")
    rotation("SpinEmote", "Emotes", "EmoteCrate")
    rotation("SpinExplosion", "Explosions", "FinisherCrate")
    window:AddConfigTab({
      Icon = "exodus.settings",
      Title = "Settings",
      FileName = "settings",
      Description = "",
      SectionTitle = "Settings",
      AppearanceTitle = "Appearance",
      SaveTitle = "Save Settings",
      LoadTitle = "Load Settings",
      SaveDescription = "",
      LoadDescription = "",
      OnSave = function(ok)
        if ok then
          D.uiSettingsError = nil
        else
          D.uiSettingsError = "config-write-unavailable"
        end
        if ok and Game.saveUiPositions then Game.saveUiPositions() end
      end,
      Extra = function(tab)
        local controls = tab:AddSection("Script")
        local recording
        recording = controls:AddToggle("RecordMatchData", {
          Title = "Auto Save Match Data",
          Description = "Salva os últimos 5 segundos antes de um miss ou morte.",
          Default = false,
          Callback = function(value)
            if not value and not Runtime.setRecording then return end
            if Runtime.setRecording(value) == false then
              if recording then recording:SetValue(false) end
              ui:Notify({ Title = "Auto Save Match Data", Content = "writefile indisponível.", Channel = "toast" })
            end
          end,
        })
        controls:AddButton({
          Title = "Restore Defaults",
          Callback = function() ui:ResetConfig() end,
        })
        controls:AddButton({ Title = "Stop Script", Callback = Runtime.stop })
      end,
    })
    window:AddInfoTab({
      Icon = "exodus.information",
      Description = "",
      SectionTitle = "About",
      Name = title,
      Version = D.version,
      AboutTitle = "Platform",
      About = "Mobile",
      Extra = function(tab) tab:AddSection("Credits"):AddDisplay({ Title = "Author", Content = "deltapolinha_2915" }) end,
    })
    local autoload = ui:GetAutoloadConfig()
    pcall(ui.LoadConfig, ui, autoload or "settings")
    Spam.refreshPanel()
    local settingsSavePending = false
    Game.saveUiSettings = function()
      local ok, result = pcall(ui.SaveConfig, ui, "settings")
      if ok and result then
        D.uiSettingsError = nil
      else
        D.uiSettingsError = "config-write-unavailable"
      end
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
    for id, quick in pairs(quickMinis) do
      items[id] = quick.Instance
    end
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
    if running then Game.showWelcome(ui) end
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
    evidencePlaceId = CONFIG.buildEvidence.placeId,
    evidencePlaceVersion = CONFIG.buildEvidence.placeVersion,
    runtimePlaceId = game.PlaceId,
    runtimePlaceVersion = game.PlaceVersion,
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
    frameEvaluationMs = D.frameEvaluationMs,
    framePasses = D.framePasses,
    stallFrameMs = D.stallFrameMs,
    stallEvaluationMs = D.stallEvaluationMs,
    stallPasses = D.stallPasses,
    recordingDropped = D.recordingDropped or 0,
    updateStatus = D.updateStatus,
  }
end
env.AutoParryLabStats = function()
  return {
    active = Spam.enabled,
    spamming = D.spamming == true,
    reason = D.spamGateReason,
    spamMarginMs = D.spamMarginMs,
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
    clickMethod = CONFIG.clickMethod,
    apClickMethod = CONFIG.apClickMethod or CONFIG.clickMethod,
    apTargetSource = D.apTargetSource,
    automaticTargetCps = D.automaticTargetCps,
    automaticNextAt = D.automaticNextAt,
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
