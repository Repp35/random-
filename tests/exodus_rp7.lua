-- Run from the repository root with Lua 5.3+ / texlua.
local root = "scripts/exodus_rp7/"
local function read(path)
  local file = assert(io.open(path, "rb"))
  local value = file:read("*a")
  file:close()
  return value
end
local count = 0
local function check(value, message)
  count = count + 1
  assert(value, message)
end
local names = {}
for name in read(root .. "modules_order.txt"):gmatch("[^\r\n]+") do
  names[#names + 1] = name
  check(load(read(root .. "modules/" .. name), name) ~= nil, "invalid module: " .. name)
end
local dist = read(root .. "dist.luau")
check(load(dist, "dist") ~= nil, "distribution syntax")
check(not dist:find('function Game.rp7RemoteClick', 1, true), "unexpected direct remote transport")
check(dist:find('local ceiling = window * CONFIG.apWindowFactorMax * (CONFIG.apPrecision / 100)', 1, true) ~= nil, "AP precision range")
check(dist:find('if AP.simpleLatched then', 1, true) ~= nil, "AP target latch")
check(dist:find("AutoSpam", 1, true) and dist:find("Spam.authorize", 1, true), "auto spam included")
check(dist:find('apWindowFactorMax = 0.4', 1, true) ~= nil, "0.4 window default")
check(dist:find('spamCps = 1000', 1, true) ~= nil and dist:find('spamMode = "CPS"', 1, true) ~= nil, "CPS defaults")
check(dist:find('spamSection:AddRateSelector("SpamMode"', 1, true) ~= nil, "mini settings")
check(dist:find('spamSection:AddNumber("SpamCPS"', 1, true) ~= nil, "CPS numeric option")
check(dist:find('{ Value = "CPS", Option = "SpamCPS", Min = 1 }', 1, true) ~= nil, "no CPS selector maximum")
check(dist:find('{ Value = "CPF", Option = "SpamCPF", Min = 1 }', 1, true) ~= nil, "no CPF selector maximum")
check(dist:find('Game.saveUiSettings', 1, true) ~= nil, "save mini and controls")

local entryUrl
local entryEnv = setmetatable({
  game = { HttpGet = function(_, url) entryUrl = url return "entry" end },
  loadstring = function(source) assert(source == "entry") return function() return "loaded" end end,
}, { __index = _G })
local runLoader = assert(load(read(root .. "loader.luau"), "loader", "t", entryEnv))
check(runLoader() == "loaded" and entryUrl:find("/exodus_rp7/dist.luau", 1, true) ~= nil, "loader uses the distribution")
local runLegacy = assert(load(read("scripts/ap_lab_block.luau"), "legacy", "t", entryEnv))
check(runLegacy() == "loaded" and entryUrl:find("/exodus_rp7/loader.luau", 1, true) ~= nil, "old entry uses the new loader")

-- Exercise the real updater without accessing the network or Roblox.
local updater = read(root .. "updater.luau")
local sha = string.rep("a", 40)
local urls, feed, actualDist = {}, "Grit::Commit/" .. sha .. "<updated>2026-01-01</updated>", dist
local http = { GenerateGUID = function() return "test-guid" end }
local fakeGame = {
  GetService = function(_, name) assert(name == "HttpService") return http end,
  HttpGet = function(_, url)
    urls[#urls + 1] = url
    if url:find("commits/main.atom", 1, true) then return feed end
    if url:find(sha .. "/scripts/exodus_rp7/dist.luau", 1, true) then return actualDist end
    error("unexpected URL: " .. url)
  end,
}
local updaterEnv = setmetatable({ game = fakeGame, loadstring = load }, { __index = _G })
local loadUpdater = assert(load(updater .. "\nreturn downloadLatest\n", "updater-test", "t", updaterEnv))
local downloadLatest = loadUpdater("AutoParryLabBlockLoader:v2")
local compiled, revision, date, fetched = downloadLatest()
check(type(compiled) == "function" and revision == sha and date == "2026-01-01" and fetched == dist, "revision-pinned update")
check(#urls == 2 and urls[2]:find(sha, 1, true) ~= nil, "one pinned distribution fetch")
urls = {}
check(downloadLatest(sha) == nil and #urls == 1, "skip current revision")
urls = {}
check(downloadLatest(nil, nil, { revision = sha }) == nil and #urls == 1, "skip rejected revision")
urls = {}
check(downloadLatest(nil, dist) == nil and #urls == 2, "skip unchanged source")
actualDist = "invalid lua !"
check(not pcall(downloadLatest), "do not stage invalid distribution")
feed = "invalid"
check(not pcall(downloadLatest), "reject invalid revision")

-- Exercise the actual manual spam worker with a simulated heartbeat.
local t, sent, worker = 0, 0
local config = { clickMethod = "Button", spamMode = "CPS", spamCps = 1000, spamCpf = 17, spamMs = 1 }
local spam, diag = { manualEnabled = true }, {}
local ability = { LastDeflectCallAt = 0 }
local gameAdapter = {
  rp7Click = function() sent = sent + 1 return true end,
  blockAbility = function() return ability end,
  clickLimit = function() return 10 end,
  nativePressGate = function() return nil end,
  lastClientClick = function() return nil end,
}
local env = setmetatable({
  CONFIG = config, Spam = spam, D = diag, Game = gameAdapter,
  running = true, max = math.max, min = math.min, floor = math.floor,
  clock = function() return t end,
  Run = { Heartbeat = { Wait = function() return coroutine.yield() end } },
  task = { spawn = function(fn) worker = coroutine.create(fn) end },
}, { __index = _G })
assert(load(read(root .. "modules/manual_spam.luau"), "manual-spam", "t", env))()
assert(coroutine.resume(worker))
local function frame(dt)
  t = t + dt
  local ok, err = coroutine.resume(worker, dt)
  assert(ok, err)
end
for _ = 1, 60 do frame(1 / 60) end
check(sent >= 999 and sent <= 1000, "1000 CPS distributed over frames")
local before = sent
config.spamMode = "CPF"
frame(1 / 60)
check(sent - before == 17, "clicks per frame")
before = sent
config.spamMode = "MS"
frame(0.01)
check(sent - before == 10, "millisecond interval")
before = sent
config.spamMode = "CPF"
config.spamCpf = 130
frame(1 / 60)
check(sent - before == 130, "CPF is not capped at 100")
before = sent
config.spamMode = "CPS"
config.spamCps = 12000
frame(0.02)
check(sent - before == 240, "CPS is not capped at 100 per frame")
before = sent
config.spamMode = "MS"
config.spamMs = 0.1
frame(0.02)
check(sent - before == 200, "submillisecond intervals are not capped at one millisecond")
before = sent
config.spamMode = "Automático"
for _ = 1, 30 do frame(0.01) end
check(sent - before == 10, "automatic mode observes the game's one-second limit")
before = sent
spam.manualEnabled = false
frame(0.1)
check(sent == before, "disabled spam sends no clicks")
env.running = false
frame(0.1)
check(coroutine.status(worker) == "dead", "spam worker stops")
-- Run the production packet filter and final AP gate against a simulated match.
do
  local function section(first, after)
    local start = assert(dist:find(first, 1, true))
    return dist:sub(start, assert(dist:find(after, start, true)) - 1)
  end
  local v = { X = 1, Y = 2, Z = 3 }
  local world = { GameBallFlight = 5, GameBallTarget = 7, GameBall = { IsA = function() return true end } }
  function world:GetAttribute(k) return self[k] end
  world.FindFirstChild = world.GetAttribute
  world.BallData = { GetAttribute = world.GetAttribute }
  local env = setmetatable({
    workspace = world, uid = 7, mode = "match", running = true,
    Vector3 = { zero = v, new = function() return v end },
    typeof = function(x) return x == v and "Vector3" or type(x) end,
    table = setmetatable({ clear = function(t) for k in pairs(t) do t[k] = nil end end }, { __index = table }),
    Game = { server = function() return 10 end, frameBudget = function() return 0.016 end, ageLimit = function() return 0.5 end },
    AP = {}, S = { packets = 0, rejectedPackets = 0, duplicatePackets = 0, newFlights = 0 },
    Runtime = { cancel = function() end, log = function() end }, D = {}, Spam = { state = {} },
  }, { __index = _G })
  local f = assert(load(table.concat({
    read(root .. "modules/helpers.luau"), read(root .. "modules/flights.luau"),
    "local match, ball = feed(), workspace.GameBall",
    section("function Game.oldFlight", "\nend\n") .. " end",
    section("function Game.restartFlight", "function Game.trainingState"),
    section("function Game.currentBall", "function Game.readMatch"),
    section("function Game.fresh", "function Game.rootVelocity"),
    section("function Game.targetConfirmed", "function AP:targetConfirmed"),
    "return match",
  }, "\n"), "match-test", "t", env))()
  local function send(seq, stamp, changes)
    local s = { seq = seq, serverTime = stamp, position = v, direction = v, speed = 40,
      targetId = 7, flightId = 5, accel = 0, maxSpeed = 50, curveTime = 0, curveTimeMax = 1, returnTime = 0 }
    for k, value in pairs(changes or {}) do s[k] = value end
    return env.Game.acceptMatch(s, "test")
  end
  local function ready() return env.Game.targetConfirmed(f, 7) end
  check(send(65534, 9.8) and ready(), "live ball")
  env.AP.simpleLatched = true
  check(not send(65535, 9.81, { locked = true }) and not f.sample and not env.AP.simpleLatched, "locked with speed")
  check(not send(65534, 9.8) and not ready(), "pre-reset replay")
  check(send(0, 9.82) and ready(), "resume across sequence wrap")
  check(not send(65535, 9.81, { locked = true }) and ready(), "delayed reset")
  check(not send(1, 9.83, { teleported = true }) and not ready(), "teleport")
  check(not send(2, 9.84, { targetId = -99999, speed = 0 }) and not ready(), "reset sentinel")
  check(send(3, 9.85) and ready(), "same target resumes")
  world.GameBallFlight = 6
  check(not ready(), "flight changed before click")
  world.GameBallFlight, world.BallData.Frozen = 5, true
  check(not ready(), "frozen ball")
  world.BallData.Frozen = false
  f.sample.receivedAt = -1
  check(not ready(), "expired sample")
  check(send(4, 9.86, { targetId = 8 }) and not ready(), "target disagreement")
  check(send(5, 9.87) and not send(6, 9.88, { speed = 0 }) and not ready(), "stationary")
  check(send(7, 9.89) and not send(8, 9.9, { speed = 0/0 }) and not ready(), "NaN cannot reuse old sample")
end

-- Timing tests use the actual admission radius and scheduler with a controlled clock.
do
  local function section(first, after)
    local start = assert(dist:find(first, 1, true))
    return dist:sub(start, assert(dist:find(after, start, true)) - 1)
  end
  local ap, gameInfo, runtime = { enabled = true }, {}, {}
  local passes, deferred = 0, nil
  local config = { apPrecision = 100, apWindowFactorMax = 0.4 }
  local env = setmetatable({
    AP = ap, Game = gameInfo, Runtime = runtime, CONFIG = config,
    uid = 7, running = true, mode = "match", min = math.min, max = math.max,
    finite = function(x) return x == x and math.abs(x) < math.huge end,
    clamp = function(x, lo, hi) return math.min(hi, math.max(lo, x)) end,
    task = { defer = function(fn) deferred = fn end },
  }, { __index = _G })
  runtime.wake = function() env.queued = false passes = passes + 1 end
  assert(load(table.concat({
    section("function AP.matchRadius", "function AP.evaluate"),
    section("function Game.filterPing", "function Game.maintenance"),
    section("function Runtime.flushWake", "function Runtime.cancel"),
  }, "\n"), "timing-test", "t", env))()
  local mt = {}
  local function vec(x, y) return setmetatable({ x = x, y = y }, mt) end
  mt.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y) end
  mt.__index = { Dot = function(a, b) return a.x * b.x + a.y * b.y end }
  local s = { targetId = 7, speed = 100, position = vec(30, 0), sampleInterval = 0.02,
    serverTime = 1, receivedAtServer = 1.03 }
  local function measure(previous, window)
    s.previousPosition = previous
    return ap.matchRadius(s, s.position, 30, 9, window or 0.6, 0.03, 0.01)
  end
  local radius, lead, closing = measure(vec(32, 0))
  check(math.abs(radius - 18) < 1e-6 and closing == 100, "inbound radius with measured transit")
  check(radius < 30 and 9 + 100 * (0.6 * 0.4 + 0.03) > 30, "suppress early press at 30 studs")
  check(measure(vec(30, 2)) == 9 and measure(vec(28, 0)) == 9, "no lateral or outbound extension")
  check(math.abs(measure(vec(31, 2)) - 13.5) < 1e-6, "curved approach")
  check(measure(vec(45, 0)) == radius, "cap measured speed")
  check(measure(nil) == radius, "first packet does not wait for history")
  check(measure(vec(32, 0), 0.1) < radius, "short window cap")
  config.apPrecision = 10
  check(measure(vec(32, 0)) < radius, "slider limits lead")
  check(gameInfo.filterPing(0.03) == 0.03 and gameInfo.filterPing(0.4) == 0.03, "single ping spike")
  check(gameInfo.filterPing(0.4) == 0.4, "sustained change")
  runtime.queue()
  runtime.ballChanged(s)
  check(passes == 1, "target packet runs immediately")
  deferred()
  check(passes == 1, "queued heartbeat does not repeat immediate pass")
  ap.simpleLatched = true
  runtime.ballChanged(s)
  check(passes == 1 and env.queued, "latched flight stays deferred")
end

do
  local start = assert(dist:find("function Game.inputAttempt", 1, true))
  local stop = assert(dist:find("function Game.resolveTransport", start, true))
  local calls, button = 0, false
  local a = { IsOwnerAlive = function() return true end, Deflect = function(self)
    calls = calls + 1
    self.LastDeflectCallAt = calls
  end }
  local g = { chatInput = {}, blockAbility = function() return a end,
    frozenUntil = function() end, lastClientClick = function() end,
    nativePressGate = function() end, rp7Click = function() return button end }
  local env = setmetatable({ Game = g, AP = { inputTargetReady = function() return true end,
    pressReady = function() return true end }, running = true, mode = "match", D = {},
    UIS = { GetFocusedTextBox = function() end }, CONFIG = { clickMethod = "Button" }, clock = os.clock }, { __index = _G })
  assert(load(dist:sub(start, stop - 1), "input-test", "t", env))()
  check(g.inputFallbacks(a) and calls == 1, "no button uses native method once")
  button = true
  local ok, why = g.inputFallbacks(a)
  check(not ok and why == "button-input-unobserved" and calls == 1, "pending button never double fires")
  button = false
  g.nativePressGate = function() return "native-spacing" end
  check(not g.inputFallbacks(a) and calls == 1, "fallback respects native timing")
end

-- Replay server event orderings through the production packet, radius and dispatch logic.
do
  local function section(first, after)
    local start = assert(dist:find(first, 1, true))
    return dist:sub(start, assert(dist:find(after, start, true)) - 1)
  end
  local mt = {}
  local function vec(x) return setmetatable({ X = x, Y = 0, Z = 0, Magnitude = math.abs(x) }, mt) end
  mt.__sub = function(a, b) return vec(a.X - b.X) end
  mt.__index = { Dot = function(a, b) return a.X * b.X end }
  local now, presses, prepared, world, player, stats, ap, gameInfo, rt
  local env = setmetatable({
    uid = 7, running = true, mode = "match", ping = 0.03, root = { Position = vec(0) },
    os = { clock = function() return now end }, Vector3 = { zero = vec(0), new = vec },
    typeof = function(x) return getmetatable(x) == mt and "Vector3" or type(x) == "table" and x.kind or type(x) end,
    math = setmetatable({ clamp = function(x, a, b) return math.min(b, math.max(a, x)) end }, { __index = math }),
    table = setmetatable({ clear = function(t) for k in pairs(t) do t[k] = nil end end }, { __index = table }),
    CONFIG = { maxRadius = 16, serverClickGap = 0.03, targetPredictionMaxAge = 0.1, clickMethod = "Button" },
    Spam = { state = {} }, budgets = { match = { last = -1 } },
  }, { __index = _G })
  local init = assert(load(table.concat({
    read(root .. "modules/helpers.luau"), read(root .. "modules/flights.luau"),
    "local match, ball, lastTarget, lastAbility = feed(), workspace.GameBall, 8, nil",
    section("function Game.oldFlight", "\nend\n") .. " end",
    section("function Game.restartFlight", "function Game.trainingState"),
    section("function Game.observeMatch", "function Game.opponent"),
    section("function Game.fresh", "function Game.rootVelocity"),
    section("function Game.clashHit", "--!strict"),
    section("function Game.observeParry", "function Game.frameBudget"),
    read(root .. "modules/returns.luau"), read(root .. "modules/auto_parry.luau"),
    "return match",
  }, "\n"), "return-replay", "t", env))
  local function noop() end
  local function yes() return true end
  local ability = { IsOwnerAlive = yes, IsAvailable = yes }
  local function resetCase()
    now, presses, prepared = 10, 0, false
    world = { GameBallTarget = 8, GameBallFlight = 41, GameBall = { IsA = yes }, BallData = {} }
    function world:GetAttribute(k) return self[k] end
    world.FindFirstChild, world.BallData.GetAttribute = world.GetAttribute, world.GetAttribute
    player = { UserId = 7 }
    ap = { enabled = true, clickReadyAt = function() return 0 end, roster = function() return { player } end }
    stats = { calls = 0, newFlights = 0, packets = 0, rejectedPackets = 0, evaluations = 0 }
    rt = { cancel = noop, log = noop, bind = noop, queue = noop, report = error }
    gameInfo = {
      info = { BallRespawnToCenter = false }, server = function() return now end,
      ageLimit = function() return 0.5 end, frameBudget = function() return 1/60 end,
      choose = function() return "match" end, blockAbility = function() return ability end,
      frozenUntil = noop, lastClientClick = noop, liveOpponent = noop, range = function() return 9 end,
      deflectWindow = function() return 0.6 end, deflect = function(a)
        assert(ap:pressReady(a))
        presses, prepared = presses + 1, ap.prepared ~= nil
        return true
      end,
    }
    env.workspace, env.player, env.AP, env.S, env.Runtime, env.Game, env.D = world, player, ap, stats, rt, gameInfo, {}
    local f = init()
    rt.wake = ap.evaluate
    return f
  end
  local function packet(seq, t, target, locked)
    return gameInfo.acceptMatch({ seq = seq, serverTime = t, position = vec(8), direction = vec(1), speed = 100,
      flightId = world.GameBallFlight, targetId = target, accel = 0, maxSpeed = 500, curveTime = 0,
      curveTimeMax = 1, returnTime = 0, locked = locked }, "decoded-buffer")
  end
  local function markers()
    world.GameBallFlight, world.GameBallTarget = 42, 7
    world.LastParryAt, world.LastParryBy, world.LastParryTarget = 9.97, 8, 7
  end
  local function hit(x) gameInfo.clashHit(vec(x or 8), 8, 100) end
  local permutations = 0
  local function replay(prefix, remaining, bufferFirst)
    if #remaining > 0 then
      for i = 1, #remaining do replay(prefix .. remaining:sub(i,i), remaining:sub(1,i-1) .. remaining:sub(i+1), bufferFirst) end
      return
    end
    resetCase()
    assert(packet(1, 9.94, 8))
    for i = 1, #prefix do
      local k = prefix:sub(i,i)
      if k == "H" and bufferFirst then
        assert(packet(2, 9.99, 7))
        ap.evaluate()
      elseif k == "H" then hit()
      elseif k == "F" then world.GameBallFlight = 42
      elseif k == "T" then world.GameBallTarget = 7
      elseif k == "A" then world.LastParryAt = 9.97
      elseif k == "B" then world.LastParryBy = 8
      else world.LastParryTarget = 7 end
      gameInfo.returnSignal()
      if bufferFirst and k == "T" then ap.evaluate() end
      if not bufferFirst or i == 6 then
        assert(presses == (i == 6 and 1 or 0), prefix .. " step " .. i)
      else
        assert(presses == 0 or (presses == 1 and world.GameBallTarget == 7 and world.GameBallFlight == 42))
      end
    end
    assert(packet(3, 9.995, 7))
    ap.evaluate()
    assert(presses == 1, "duplicate after hit " .. prefix)
    permutations = permutations + 1
  end
  replay("", "HFTABR")
  check(permutations == 720, "all hit and attribute orders")
  replay("", "HFTABR", true)
  check(permutations == 1440, "all buffer and attribute orders")
  local f = resetCase()
  assert(packet(1, 9.94, 8) and packet(2, 9.99, 7))
  world.GameBallTarget = 7
  ap.evaluate()
  check(presses == 0, "new buffer cannot click on previous flight")
  assert(packet(3, 9.995, 7))
  ap.evaluate()
  check(presses == 0, "repeated packets wait for flight confirmation")
  markers()
  gameInfo.returnSignal()
  check(presses == 1 and stats.reconciled == 1, "buffer before flight needs no extra packet")
  for _, failure in ipairs({ "bounce", "expired", "wrong-player", "reset", "center", "frozen", "outside", "impossible" }) do
    resetCase()
    assert(packet(1, 9.94, 8))
    hit(failure == "outside" and 11 or failure == "impossible" and -8 or 8)
    markers()
    if failure == "bounce" then world.LastParryAt = 9.90
    elseif failure == "expired" then now = 10.08
    elseif failure == "wrong-player" then world.LastParryBy = 13
    elseif failure == "reset" then packet(2, 9.98, 7, true)
    elseif failure == "center" then gameInfo.info.BallRespawnToCenter = true
    elseif failure == "frozen" then world.BallData.Frozen = true end
    ap.evaluate()
    check(presses == 0, "no speculative press: " .. failure)
  end
  local function prepare()
    resetCase()
    assert(packet(1, 9.94, 8))
    ap.watch = { id = 8, flight = 41, part = { Parent = true, Position = vec(7) }, who = { GetAttribute = noop } }
    gameInfo.getData = function() return { kind = "CFrame", Position = vec(7), LookVector = vec(-1) } end
    gameInfo.aim = { FindClosestPlayerToCameraFromArray = function() return player end }
    gameInfo.rp7BlockButtons = function() return {} end
    ap.blockHint({ Name = "BlockStart" })
  end
  prepare()
  markers()
  world.LastParryTarget, world.GameBallTarget = 12, 12
  assert(packet(2, 9.99, 12))
  ap.evaluate()
  check(presses == 0 and stats.predictionRejections == 1, "wrong camera selection cannot fire")
  prepare()
  now = 10.11
  markers()
  assert(packet(2, 9.99, 7))
  ap.evaluate()
  check(presses == 1 and not prepared, "expired preparation does not delay real packet")
  prepare()
  check(ap.hint and ap.hint.first and presses == 0, "camera prepares without firing")
  hit()
  markers()
  ap.evaluate()
  check(presses == 1 and prepared and stats.predictionConfirmations == 1, "prepared return fires once")
end

-- Run the production AS scheduler and geometry against controlled camera and network events.
do
  local mt = {}
  local function vec(x,y) return setmetatable({x=x,y=y or 0},mt) end
  mt.__add = function(a,b) return vec(a.x+b.x,a.y+b.y) end
  mt.__sub = function(a,b) return vec(a.x-b.x,a.y-b.y) end
  mt.__mul = function(a,k) return vec(a.x*k,a.y*k) end
  mt.__index = function(a,k)
    if k=="Magnitude" then return math.sqrt(a.x*a.x+a.y*a.y) end
    if k=="Unit" then return a*(1/a.Magnitude) end
    if k=="Dot" then return function(v,w) return v.x*w.x+v.y*w.y end end
  end
  local function attr(t,k) return t[k] end
  local function actor(id,x)
    local part = {Position=vec(x),AssemblyLinearVelocity=vec(0)}
    return {UserId=id, GetAttribute=attr, Character={HumanoidRootPart=part}},part
  end
  local me, own = actor(1,0)
  local them, other = actor(2,10)
  local third, cross = actor(3,6)
  cross.Position=vec(6,3)
  local roster={me,them}
  local camera={Position=vec(0), LookVector=vec(1)}
  local remote={Position=vec(10), LookVector=vec(-1)}
  local world={GetAttribute=attr, CurrentCamera={CFrame=camera}, LastParryBy=2, LastParryTarget=1,
    LastParryAt=9.94, ClashHits=2, GameBallTarget=1}
  local s={targetId=1,flightId=3,position=vec(6),previousPosition=vec(8),sampleInterval=0.02,
    speed=100,serverTime=9.95,receivedAt=10}
  local f={sample=s,red=true,blockedFlight=3}
  local now,calls,ready,cap=10,0,10,50
  local function no() return false end
  local a={IsOwnerAlive=function() return true end}
  local ap={enabled=true,simpleLatched=true,missed=no,pendingPull=no,roster=function() return roster end}
  local g={aim={FindClosestPlayerToCameraFromArray=function(_,owner,origin,look)
      if owner==me then return look.x>0 and them or third end
      return look.x<0 and me or third
    end},getData=function() return remote end,server=function() return now end,frameBudget=function() return 0.016 end,
    clickQueue=function() return {} end,clickLimit=function() return cap end,blockAbility=function() return a end,
    targetConfirmed=function(_,id) return world.GameBallTarget==id and f.sample==s end,
    liveOpponent=function(id) if id==2 then return them,other end end,
    deflectWindow=function() return 0.4 end,frozenUntil=no,range=function() return 9 end,
    lastClientClick=function() return a.token end}
  local worker
  local env=setmetatable({Spam={state={},manualEnabled=false},Game=g,AP=ap,D={},S={spamCalls=0,spamAttempts=0,calls=0},
    match=f,root=own,player=me,uid=1,mode="match",running=true,workspace=world,
    CONFIG={nativeClickGap=0.008,apPrecision=100,apWindowFactorMax=0.4,clickMethod="Nativo"},ping=0.05,jitter=0,
    min=math.min,max=math.max,sqrt=math.sqrt,floor=math.floor,finite=function(x) return type(x)=="number" and math.abs(x)<math.huge end,
    clock=function() return now end,typeof=function(x) return x and "CFrame" end,
    Run={Heartbeat={Wait=function() return coroutine.yield() end}},task={spawn=function(fn) worker=coroutine.create(fn) end},
    vector=function(x) return getmetatable(x)==mt end},{__index=_G})
  s.direction=vec(-1)
  local geom=read(root.."modules/trajectory.luau"):match("(local function contact.-)local function copyMotion")
  assert(load(geom.."\n"..read(root.."modules/auto_spam.luau").."\n"..read(root.."modules/manual_spam.luau"),"clash","t",env))()
  function a:Deflect()
    calls=calls+1
    if now>=ready then self.token,self.LastDeflectCallAt,ready={},now,now+0.008 end
  end
  assert(coroutine.resume(worker))
  local function expect(send,label)
    local before=calls
    local ok,err=coroutine.resume(worker,0.01)
    assert(ok,err)
    check(calls-before==(send and 10 or 0),label.." / "..tostring(env.D.spamGateReason))
  end
  expect(false,"off")
  env.Spam.enabled=true
  expect(true,"close pair")
  check(env.S.spamAttempts==10 and env.S.spamCalls==1,"native debounce vs attempts")
  now=10.01
  camera.LookVector=vec(-1)
  expect(false,"local aim")
  camera.LookVector=vec(1)
  expect(false,"same parry stays stopped after aim returns")
  check(env.D.spamGateReason=="await-parry","exit latch")
  world.LastParryAt,s.serverTime=9.97,9.98
  remote.LookVector=vec(1)
  expect(false,"remote aim")
  remote.LookVector=vec(-1)
  other.AssemblyLinearVelocity=vec(500)
  expect(false,"dash")
  other.AssemblyLinearVelocity=vec(0)
  s.previousPosition=vec(4)
  expect(false,"moving away")
  s.previousPosition=vec(8)
  ap.pendingPull=function() return true end
  expect(false,"pull")
  ap.pendingPull=no
  world.GameBallTarget=3
  expect(false,"third target")
  world.GameBallTarget=1
  cap=1
  expect(false,"reserve AP")
  cap=50
  f.blockedFlight=nil
  expect(false,"AP first")
  f.blockedFlight=3
  s.speed,other.Position=300,vec(44)
  world.ClashHits=12
  expect(false,"old native hits cannot restart a distant exchange")
  other.Position=vec(28)
  expect(false,"old native hits cannot replace pair history")
  world.ClashHits=1
  expect(false,"unproven pair")
  f.latestParry={by=1,target=2,stamp=9.85}
  other.Position=vec(44)
  expect(false,"return too far for round trip")
  other.Position=vec(28)
  expect(true,"recent reversal within round trip budget")
  g.deflectWindow=function(_,_,_,p) return p==them and 0.15 or 0.4 end
  expect(false,"short opponent window")
  other.Position=vec(10)
  expect(false,"closing gap cannot restart old parry")
  world.LastParryAt,s.serverTime=9.99,10
  s.previousPosition,s.direction,s.contact=nil,nil,true
  env.ping=0.18
  expect(true,"confirmed contact without direction")
  now=10.07
  expect(false,"high ping cannot extend a stale exchange")
  check(env.D.spamGateReason=="late","flight timeout")
  world.LastParryAt,s.serverTime,s.receivedAt=10.04,10.05,10.07
  s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,2,1,2
  s.direction,s.contact=vec(1),false
  expect(true,"outbound reach")
  s.position,other.Position=vec(10),vec(15)
  expect(false,"stop as ball leaves own radius")
  s.position=vec(8)
  expect(false,"outbound cannot rearm on same stamp")
  world.LastParryAt,s.serverTime=10.055,10.06
  expect(true,"fresh shared contact")
  other.AssemblyLinearVelocity=vec(40)
  expect(false,"projected separation")
  other.AssemblyLinearVelocity=vec(0)
  world.LastParryAt,s.serverTime=10.065,10.07
  s.nativeFlight={bufferSnapshot=true,direction=s.direction}
  expect(true,"first decoded outgoing packet has direction without dir")
  env.CONFIG.clickMethod="Button"
  g.rp7Click=function() return false end
  now=10.08
  expect(true,"missing button uses native input")
  s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=1,1,2,1
  world.LastParryAt,s.serverTime,s.receivedAt=10.07,10.08,10.08
  s.direction,s.flightId=vec(-1),4
  f.blockedFlight=nil
  expect(false,"new flight waits for AP")
  f.blockedFlight=4
  env.CONFIG.apPrecision=10
  expect(true,"direct contact even with low AP anticipation")
  g.inputBusy=true
  expect(false,"AP owns input")
  g.inputBusy=false
  expect(true,"transient input conflict does not cancel exchange")
  f.sample=nil
  expect(false,"reset")
end

print(("Exodus RP7: %d checks passed"):format(count))



