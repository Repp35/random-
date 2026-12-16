-- Auto Parry Lab ALT | Blitz Ball | readable, centralized runtime; native game behavior preserved.

local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
local LOADER_MARKER = "AutoParryLabAltLoader:v2"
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
  local source = httpGet("https://raw.githubusercontent.com/Repp35/random-/" .. sha .. "/ap_lab_alt.luau")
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
  autoUpdateInterval = 10,
  matchAge = 0.5,
  rallyAge = 2,
  naturalLead = 0.035,
  speedLead = 0.1,
  apWindowFactorMax = 0.8,
  nativeClickGap = 0.008,
}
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


local UIS = game:GetService("UserInputService")
local lab = RS:WaitForChild("RallyLab", 12)
assert(lab, "RallyLab unavailable")
local T = require(lab:WaitForChild("Tuning"))
local Flight = require(lab:WaitForChild("Flight"))
local Rules = require(lab:WaitForChild("RallyRules"))
local AbilityFlight = require(lab:WaitForChild("AbilityFlight"))
local Preferences = require(RS:WaitForChild("BlitzPreferences"))
local Motion, Control = lab:WaitForChild("Motion"), lab:WaitForChild("Control")
local running, busy, pending, queued = true, false, false, false
local connections, bindings = {}, {}
local Runtime, Game, AP, AS, Spam = {}, {}, {}, {state = {}}, {}
local match = feed()
local D = {version = "10.0.6-Blitz-ALT", phase = "loading", modules = {flight=true, rules=true}, matchReady=false}
local S = {packets=0, rejectedPackets=0, calls=0, spamCalls=0, spamStops=0, confirmations=0, misses=0, errors=0, evaluations=0, transportErrors=0}
local timer, timerAt, spamEpoch, lastEval = nil, INF, 0, -INF
local lastPress, nextReady, backendAt, backend, backendAction, callbackRetry = -INF, 0, 0, nil, nil, 0
local ping, jitter, pingAt = 0, 0, 0
local humanoid
local settings = env.AutoParryLabAltSettings or {AP = true, AutoSpam = true, Spam = false}
env.AutoParryLabAltSettings = settings
local function now() return workspace:GetServerTimeNow() end
function Game.server() return now() end
function Game.frameBudget() return 1 / 60 end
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


Runtime.stop = function()
  if not running then return end
  running, queued, D.spamming = false, false, false
  if Runtime.updater and Runtime.updater ~= coroutine.running() then pcall(task.cancel, Runtime.updater) end
  Runtime.updater = nil
  Runtime.cancel()
  for c in pairs(connections) do c:Disconnect() end
  table.clear(connections)
  table.clear(bindings)
  D.ready, D.phase = false, "stopped"
  if env.AutoParryLabAltStop == Runtime.stop then
    env.AutoParryLabAltStop, env.AutoParryLabAltStats, env.AutoParryLabAltDiagnostics = nil, nil, nil
  end
end
local function root(id)
  local character
  if id == 0 then character = Tags:GetTagged("RallyTrainingBot")[1]
  elseif type(id) == "number" then
    local p = Players:GetPlayerByUserId(id)
    character = p and p.Character
  end
  return character and character:FindFirstChild("HumanoidRootPart")
end
local function living()
  local c = player.Character
  local h = c and c:FindFirstChildOfClass("Humanoid")
  return h and h.Health > 0 and root(uid)
end

local function valid(s)
  return type(s) == "table" and finite(s.r) and finite(s.l) and finite(s.t)
end
function Game.acceptMatch(s)
  if not valid(s) then return false end
  local old = match.sample
  local prior = old and old.native
  if prior and (s.r < prior.r or (s.r == prior.r and (s.l < prior.l or (s.l == prior.l and s.t < prior.t)))) then
    S.rejectedPackets += 1
    return false
  end
  if not s.active or not finite(s.target) then
    reset(match, "inactive")
    match.floor = -INF
    match.sample = {native = s, serverTime = s.t}
    return true
  end
  if not vector(s.p) or not vector(s.d) or not finite(s.s) then return false end
  if not prior or not prior.active or s.r ~= prior.r then
    reset(match, "rally")
    match.floor, nextReady = -INF, 0
  end
  local flightId = tostring(s.r) .. ":" .. tostring(s.l) .. ":" .. tostring(s.recovery)
  local incoming = {native = s, serverTime = s.t, position = s.p, direction = s.d, speed = s.s, targetId = s.target, flightId = flightId}
  local ok, reason = accept(match, incoming, clock(), now(), CONFIG.matchAge)
  if not ok then D.lastPacketRejection = reason; return false end
  if old and old.flightId ~= flightId then
    if s.hitter == uid and confirm(match, clock(), s.t) then S.confirmations += 1 end
    match.epoch, match.spent, match.shot, match.blockedFlight = match.epoch + 1, false, nil, nil
    nextReady = finite(s.targetReady) and s.targetReady or 0
  end
  color(match, s.target == uid, clock())
  S.packets += 1
  return true
end
-- Use only the public, normal Block input path. Never invent a wire serial.
local virtual
pcall(function() virtual = game:GetService("VirtualInputManager") end)
local function getBlockKey()
  for _, pref in ipairs({"Block1", "Block2"}) do
    local name = Preferences.clean(pref, Preferences.read(player, pref))
    if type(name) == "string" and name ~= "" then
      local ok, key = pcall(function() return Enum.KeyCode[name] end)
      if ok and key and key ~= Enum.KeyCode.Unknown and key ~= Enum.KeyCode.None then return key end
    end
  end
end
local function resolveBackend(t)
  if t < backendAt and backend and (not backendAction or backendAction.Parent) then return backend end
  backendAt = t + 0.5
  backend, backendAction = nil, nil
  local ctx = player:FindFirstChild("BlitzBlock")
  local action = ctx and ctx:FindFirstChild("Block")
  if t >= callbackRetry and action and type(getconnections) == "function" then
    local ok, list = pcall(getconnections, action.Pressed)
    if ok and type(list) == "table" then
      for _, c in ipairs(list) do
        local good, fn = pcall(function() return c.Function end)
        if good and type(fn) == "function" then
          backendAction = action
          backend = function()
            if not ctx.Parent or not ctx.Enabled then return false end
            fn()
            return true
          end
          D.matchTransport = "Native Block callback"
          return backend
        end
      end
    end
  end
  if virtual then
    backend = function()
      local key = getBlockKey()
      if not key or UIS:IsKeyDown(key) then return false end
      virtual:SendKeyEvent(true, key, false, game)
      task.defer(function() pcall(virtual.SendKeyEvent, virtual, false, key, false, game) end)
      return true
    end
    D.matchTransport = "Native keyboard"
    return backend
  end
  D.matchTransport = "Unavailable"
end
local function press(t, gap, mode)
  if t - lastPress < gap or t < (player:GetAttribute("BlockMissCooldownEndsAt") or 0) or UIS:GetFocusedTextBox() or player:GetAttribute("CapturingCombatKey") then return false end
  local fn = resolveBackend(t)
  if not fn then return false end
  local ok, sent = pcall(fn)
  if not ok or not sent then
    if not ok then
      if backendAction then callbackRetry = t + 5 end
      backend, backendAt = nil, t
      D.lastError = tostring(sent)
    end
    return false
  end
  lastPress = t
  S.calls += 1
  D.status = mode
  return true
end
function AP:padding() return ping * 2 + jitter * 2 + max(Game.frameBudget() * 2, 0.035) end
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
local function readAim(s, me, other)
  local camera = workspace.CurrentCamera
  if not camera then return nil end
  local look = Rules.lookVector(camera.CFrame.LookVector)
  if not look then return nil end
  local origin = Rules.cameraOrigin(camera.CFrame.Position, me.Position)
  local candidates = {}
  for _, id in ipairs(s.players or {}) do
    if id ~= uid then
      local r = root(id)
      if r then candidates[id] = r.Position end
    end
  end
  if other and not candidates[other] then
    local r = root(other)
    if r then candidates[other] = r.Position end
  end
  if next(candidates) == nil then return nil end
  return Rules.chooseTarget(me.Position, look, candidates, other, origin, candidates[0] ~= nil)
end
local function inClash(s, me)
  if not finite(s.clash) or s.clash <= 0 then return false end
  if s.target ~= uid and s.other ~= uid then return false end
  if s.clashTrailing == uid then return false end
  local id = s.target == uid and s.other or s.target
  if id == nil or id == uid then return false end
  local opp = root(id)
  if not opp then return false end
  -- Native range and next target from the LOCAL camera. Other cameras are not replicated in this dump.
  if not Rules.inClashRange(me.Position, opp.Position) then return false end
  local target = readAim(s, me, id)
  D.aimTarget = target
  return target == nil or target == id
end
-- One prediction per decision, native flight/curve/capture rules, no visual ball polling.
local function predict(s, me, t, horizon)
  if not vector(s.p) or not vector(s.d) or not finite(s.s) or not vector(s.aim) then return false end
  if s.serveAt then return false end
  local kind = s.ability and s.ability.Kind
  if kind then return false end
  local pos, direction, speed, sim = s.p, s.d, s.s, s.t
  local center = me.Position
  local movement = AP:apMovement({position = s.p}, me.Position, me.AssemblyLinearVelocity)
  local velocity = Vector3.new(movement.X, me.AssemblyLinearVelocity.Y, movement.Z)
  local isClash = (s.clash or 0) > 0
  local other = root(s.other)
  local otherAim = other and other.Position or s.otherAim
  local reach, contactRadius
  if isClash and vector(otherAim) then
    local separation = (center - otherAim).Magnitude
    reach = Rules.clashReach(separation)
    contactRadius = Rules.clashContactRadius(separation)
  end
  local contact = s.contact
  if finite(contact) then return t >= contact and t - contact <= T.LateWindow end
  if isClash and s.clashTrailing == uid then return false end
  local finish = math.min(t + horizon, s.t + 0.3)
  local duration = math.max(0, finish - s.t)
  local maxTravel = (math.max(speed, 0) + T.CurveBackBoost + T.Acceleration * duration) * duration
  local maxReach = math.max(T.BodyRadius + T.BallRadius + T.DeflectReach, contactRadius or 0)
  if (pos - center).Magnitude > maxReach + maxTravel + velocity.Magnitude * (duration + 0.1) then return false end
  local previousAim = s.aim
  local bend = vector(s.bend) and s.bend or Vector3.zero
  local release = s.abilityRelease or 0
  local fastCatchUsed, tornadoApproach = s.fastCatchUsed, s.tornadoApproach
  local launched = s.launched or s.t
  while sim < finish do
    local dt = math.min(T.Step, finish - sim)
    if dt <= 0 then break end
    local when = sim + dt
    local aim = center + velocity * math.clamp(when - t, -0.1, horizon)
    local age = when - launched
    local steer = Rules.steerPoint(aim, bend, age, (aim - pos).Magnitude)
    local turn, boost = Rules.launchMotion(age, s.cameraLaunch, s.backBoost)
    local newPos, newDir, newSpeed = Flight.step(pos, direction, speed, steer, dt, s.speedLimit, aim, turn, boost)
    if contactRadius then newPos = Flight.clashTravel(pos, newPos, aim, contactRadius, age, dt) end
    local entry
    if tornadoApproach or (not fastCatchUsed and not isClash and newSpeed >= T.FastReturnDeflectSpeed) then
      entry = AbilityFlight.deflectEntry(pos, newPos, previousAim, aim)
      if entry then
        newPos = entry
        release = math.max(release, when + (tornadoApproach and T.TornadoDeflectGrace or T.FastReturnDeflectGrace))
        tornadoApproach, fastCatchUsed = false, true
      end
    end
    if not entry and when < release then
      newPos = AbilityFlight.limitApproach(pos, newPos, aim, T.BodyRadius + T.BallRadius, release - sim, dt)
    end
    local f
    if when >= release then f = Flight.legContactFraction(pos, newPos, previousAim, aim, contactRadius, age, dt) end
    if f ~= nil then
      local hitAt = sim + f * dt
      return hitAt >= t - T.LateWindow
    end
    pos, direction, speed, sim, previousAim = newPos, newDir, newSpeed, when, aim
    if when >= t and Flight.canDeflect(pos, direction, speed, aim, when, nil, reach) then return true end
  end
  return false
end

function Game.targetConfirmed()
  local s = match.sample and match.sample.native
  return s and s.active and s.target == uid and s.clashTrailing ~= uid and now() - s.t <= CONFIG.matchAge
end
function AP:targetConfirmed() return Game.targetConfirmed() end
function AP:reserve(at, stamp)
  local shot = reserve(match, at, stamp)
  shot.flightId = match.sample.flightId
  return shot
end
function AP:rearm()
  local shot = match.shot
  if shot and shot.confirmed then return end
  if shot then release(match, shot) end
  match.spent, match.blockedFlight, match.forecast = false, nil, nil
  D.rearmedFlight = match.sample and match.sample.flightId
end
function AP:window() return T.DeflectDuration end
function Game.deflect(origin)
  local s = match.sample and match.sample.native
  if not s or not s.active then return false end
  local clash = (s.clash or 0) > 0 and (s.target == uid or s.other == uid)
  local gap = clash and T.ClashTapGap or T.InputMinGap
  if now() - lastPress < gap then
    Runtime.schedule(clock() + max(0, gap - (now() - lastPress)))
    return false
  end
  return press(now(), gap, origin)
end
function Spam.click() return Game.deflect("spam") end
function AS.reset(reason)
  Runtime.cancel()
  spamEpoch = spamEpoch + 1
  table.clear(AS.state)
  D.spamming, D.inClash, D.spamStopReason = false, false, reason
end
function AS.stop(reason)
  if not AS.state.ability then return false end
  AS.reset(reason)
  S.spamStops += 1
  D.status = "spam encerrado: " .. reason
  return true
end
function AS.checkStop()
  if not AS.state.ability then return false end
  local s = match.sample and match.sample.native
  local me = living()
  if not CONFIG.autoSpamEnabled or not settings.AutoSpam then return AS.stop("disabled") end
  if not me or not s or not s.active or now() - s.t > CONFIG.matchAge then return AS.stop("owner-or-match-unavailable") end
  if not inClash(s, me) or s.ability then return AS.stop("clash-exit") end
  return false
end
function AS.tick()
  if not AS.state.ability or AS.checkStop() then return end
  if Spam.click() then S.spamCalls += 1 end
end
function AS.update(s, me)
  if not CONFIG.autoSpamEnabled or not settings.AutoSpam or s.ability or not inClash(s, me) then
    AS.stop("clash-exit")
    return false
  end
  AS.state.ability, D.inClash, D.spamming = true, true, true
  AS.tick()
  return true
end
function AP.dispatch(f)
  if f.spent or f.red ~= true or not AP:targetConfirmed() then return end
  local shot = AP:reserve(clock(), Game.server())
  if not Game.deflect("AP") then release(f, shot); return end
  f.blockedFlight = shot.flightId
  D.status = "defesa solicitada"
end
function AP.evaluate()
  S.evaluations += 1
  local s = match.sample and match.sample.native
  local me, t = living(), now()
  local char = player.Character
  humanoid = char and char:FindFirstChildOfClass("Humanoid")
  D.matchReady = not not (me and s and s.active and table.find(s.players or {}, uid) and t - s.t <= CONFIG.matchAge)
  if not D.matchReady then AS.stop("match-unavailable"); return end
  if s.serveAt and t < s.serveAt then return end
  if settings.Spam then
    AS.stop("manual")
    if Spam.click() then S.spamCalls += 1 end
    return
  end
  if AS.update(s, me) then return end
  if not settings.AP or not AP:targetConfirmed() then return end
  if match.spent then
    if not match.shot or clock() - match.shot.at < AP:window() + AP:padding() then return end
    AP:rearm()
    if match.spent then return end
  end
  if t + T.DeflectInputBuffer < max(nextReady, s.targetReady or 0, player:GetAttribute("BlockMissCooldownEndsAt") or 0) then return end
  if (s.clash or 0) == 0 and (t < (player:GetAttribute("BlitzReturnUntil") or 0) or t < (player:GetAttribute("BlitzDrumArmedUntil") or 0)) then return end
  if t >= pingAt then
    pingAt = t + 0.5
    local ok, value = pcall(player.GetNetworkPing, player)
    if ok and finite(value) then jitter = jitter * 0.8 + abs(value - ping) * 0.2; ping = value end
  end
  local lead = clamp(ping + jitter + CONFIG.naturalLead, CONFIG.naturalLead, CONFIG.speedLead + CONFIG.naturalLead)
  if predict(s, me, t, lead) then AP.dispatch(match) end
end
function Runtime.updateError(detail)
  detail = tostring(detail)
  if detail ~= D.lastUpdateError then warn("[Auto Parry] Atualizacao: " .. detail) end
  D.lastUpdateError, D.updateStatus = detail, "retry"
end

function Runtime.applyUpdate()
  local update = Runtime.pendingUpdate
  if not running or not update or Runtime.applying or (match.sample and match.sample.native.active) then return end
  Runtime.applying, Runtime.pendingUpdate, D.updateStatus = true, nil, "applying"
  local ok, result = pcall(update.chunk, LOADER_MARKER, update.date, update.revision, update.source)
  if ok and env.AutoParryLabAltStop ~= Runtime.stop and type(env.AutoParryLabAltStop) == "function" then
    env.AutoParryLabAltFailedUpdate = nil
    return
  end
  Runtime.applying = false
  local detail = ok and "A nova versao nao iniciou" or tostring(result)
  env.AutoParryLabAltFailedUpdate = { revision = update.revision, error = detail }
  Runtime.updateError(detail)
  if not running and type(loadedSource) == "string" then
    if type(env.AutoParryLabAltStop) == "function" then pcall(env.AutoParryLabAltStop) end
    local previous, compileError = loadstring(loadedSource)
    if not previous then
      Runtime.updateError(compileError)
      return
    end
    local restored, err = pcall(previous, LOADER_MARKER, loadedCommitDate, loadedRevision, loadedSource)
    if not restored then Runtime.updateError(err) end
  end
end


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

if type(env.BlitzAPLabStop) == "function" then pcall(env.BlitzAPLabStop) end
if type(env.AutoParryLabAltStop) == "function" then pcall(env.AutoParryLabAltStop) end
env.AutoParryLabAltStop = Runtime.stop
env.AutoParryLabAltStats = function()
  local out = table.clone(S)
  out.active, out.spamming, out.matchReady = AS.state.ability ~= nil, D.spamming, D.matchReady
  out.lastError, out.rearmedFlight = D.lastError, D.rearmedFlight
  return out
end
env.AutoParryLabAltDiagnostics = function() return table.clone(D) end
Runtime.track(Motion.OnClientEvent:Connect(function(s)
  if Game.acceptMatch(s) then Runtime.wake() end
end))
Runtime.track(Control.OnClientEvent:Connect(function(kind, a, b, c, d)
  if kind == "state" then Game.acceptMatch(a)
  elseif kind == "result" and valid(c) then
    local current = match.sample and match.sample.native
    if current and (c.r < current.r or c.r == current.r and c.l < current.l) then return end
    Game.acceptMatch(c)
    if finite(d) then nextReady = d end
    if b == "Too early" or b == "Window missed" or b == "Too late" or b == "Cooldown" then
      if b ~= "Cooldown" then S.misses += 1 end
      AP:rearm()
      AS.stop("miss")
    end
  end
  Runtime.wake()
  if Runtime.pendingUpdate then task.defer(Runtime.applyUpdate) end
end))
Runtime.track(player.CharacterAdded:Connect(function()
  reset(match, "character")
  nextReady, lastPress = 0, -INF
  settings.Spam = false
  AS.stop("character")
end))
Runtime.track(Run.Heartbeat:Connect(Runtime.wake))
Control:FireServer("sync")
D.ready, D.phase = true, "running"
do
  local stamp = "horario indisponivel"
  if loadedMarker == "AutoParryLabAltLoader:v2" and type(loadedCommitDate) == "string" then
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
    if not running or env.AutoParryLabAltStop ~= Runtime.stop then return end
    D.lastUpdateCheck = clock()
    local staged = Runtime.pendingUpdate
    local knownRevision = staged and staged.revision or D.currentRevision
    local knownSource = staged and staged.source or loadedSource
    local ok, chunk, revision, date, source = pcall(downloadLatest, knownRevision, knownSource, env.AutoParryLabAltFailedUpdate)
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
      local rejected = env.AutoParryLabAltFailedUpdate
      D.currentRevision = revision
      D.updateStatus = type(rejected) == "table" and rejected.revision == revision and "rejected" or "current"
      D.lastUpdateError = nil
    end
  end
end)

return Runtime.stop
end)()

