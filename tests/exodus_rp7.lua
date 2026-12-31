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
  s.previousPosition = vec(32, 0)
  local function delayed(age, verified)
    return ap.matchRadius(s, s.position, 30, 9, 0.6, 0.03, 0.01, age, verified)
  end
  check(math.abs(delayed(0.01) - 19) < 1e-6, "account for packet residence")
  check(math.abs(delayed(0.01, true) - 20) < 1e-6, "verified return adds one frame")
  check(delayed(1) == delayed(0.03), "bounded packet residence")
  s.previousPosition = vec(28, 0)
  check(delayed(0.01, true) == 9, "no outbound bonus")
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
      gameInfo.returnSignal(k == "F")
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
  local delayedFlight = resetCase()
  world.GameBallTarget = 7
  assert(packet(1, 9.94, 7))
  delayedFlight.sample.flightId = 42
  gameInfo.returnSignal(true)
  check(presses == 0, "unmatched flight stays blocked")
  world.GameBallFlight = 42
  gameInfo.returnSignal(true)
  check(presses == 1, "flight signal wakes aligned target immediately")
  local function prepare()
    local feed = resetCase()
    assert(packet(1, 9.94, 8))
    ap.watch = { id = 8, flight = 41, part = { Parent = true, Position = vec(7) }, who = { GetAttribute = noop } }
    gameInfo.getData = function() return { kind = "CFrame", Position = vec(7), LookVector = vec(-1) } end
    gameInfo.aim = { FindClosestPlayerToCameraFromArray = function() return player end }
    gameInfo.rp7BlockButtons = function() return {} end
    ap.blockHint({ Name = "BlockStart" })
    return feed
  end
  local current = prepare()
  ap.hint, ap.watch.armed = nil, false
  ap.watch.animator = { Parent = true }
  ap.watch.part.Position = vec(200)
  local track = { Name = "BlockStart", IsPlaying = true }
  ap.blockHint(track)
  check(not ap.hint and ap.watch.track == track, "retain early block")
  ap.watch.part.Position = vec(7)
  assert(packet(2, 9.96, 8))
  ap.watchOpponent(ap.watch.checked)
  check(not ap.hint, "same snapshot skips retry")
  track.IsPlaying = false
  ap.watchOpponent(current.sample)
  check(not ap.hint and not ap.watch.track, "cancelled block discarded")
  track.IsPlaying = true
  ap.watch.track = track
  ap.watchOpponent(current.sample)
  check(ap.hint and presses == 0, "retry active block on next packet")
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
  local roster={me,them,third}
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
    child=function(obj,key) return obj[key] end,match=f,root=own,player=me,uid=1,mode="match",running=true,workspace=world,
    CONFIG={nativeClickGap=0.008,apPrecision=100,apWindowFactorMax=0.4,clickMethod="Nativo"},ping=0.05,jitter=0,
    min=math.min,max=math.max,sqrt=math.sqrt,floor=math.floor,finite=function(x) return type(x)=="number" and math.abs(x)<math.huge end,
    clock=function() return now end,typeof=function(x) return x and "CFrame" end,
    Run={Heartbeat={Wait=function() return coroutine.yield() end}},task={spawn=function(fn) worker=coroutine.create(fn) end},
    vector=function(x) return getmetatable(x)==mt end},{__index=_G})
  s.direction=vec(-1)
  env.clamp=function(x,lo,hi) return math.max(lo,math.min(hi,x)) end
  local radiusSource=read(root.."modules/auto_parry.luau"):match("(function AP.matchRadius.-)function AP.evaluate")
  assert(load(radiusSource,"match-radius","t",env))()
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
  s.previousPosition,s.unaligned,s.bounced=vec(4),true,true
  expect(false,"no unverified press: ball oscillation cannot interrupt active exchange")
  check(env.Spam.opponentId==2,"ball oscillation cannot interrupt active exchange")
  s.previousPosition,s.unaligned,s.bounced=vec(8),false,false
  world.CurrentCamera=nil
  expect(false,"no unverified press: missing camera is not a different target")
  check(env.Spam.opponentId==2,"missing camera is not a different target")
  world.CurrentCamera={CFrame=camera}
  camera.LookVector=vec(-1)
  expect(false,"local aim selects third player")
  camera.LookVector=vec(1)
  expect(false,"restored camera cannot rearm same parry")
  world.LastParryAt,s.serverTime=9.95,9.96
  expect(true,"new exchange")
  remote.LookVector=vec(1)
  expect(false,"remote aim selects third player")
  remote.LookVector=vec(-1)
  expect(false,"remote aim cannot rearm same parry")
  world.LastParryAt,s.serverTime=9.96,9.97
  expect(true,"fresh pair before redirect")
  world.GameBallTarget=3
  expect(false,"third target immediately ends exchange")
  world.GameBallTarget=1
  expect(false,"same parry cannot restart")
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
  expect(true,"shorter predicted window does not end exchange")
  world.ClashHits=0
  expect(true,"counter alone cannot end exchange")
  them.DarkSealed=true
  expect(false,"opponent Dark Seal ends exchange")
  check(env.D.spamGateReason=="dark-seal","confirmed Dark Seal")
  them.DarkSealed=false
  world.ClashHits=1
  other.Position=vec(10)
  expect(false,"closing gap cannot restart old parry")
  world.LastParryAt,s.serverTime=9.99,10
  s.previousPosition,s.direction,s.contact=nil,nil,true
  env.ping=0.18
  expect(true,"confirmed contact without direction")
  now=10.07
  expect(true,"fast exchange still within interval")
  ap.missed=function() return true end
  expect(false,"confirmed miss ends exchange")
  ap.missed=no
  check(env.D.spamGateReason=="inactive","miss receipt")
  world.LastParryAt,s.serverTime,s.receivedAt=10.04,10.05,10.07
  s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,2,1,2
  s.direction,s.contact=vec(1),false
  expect(true,"outbound reach")
  s.position,other.Position=vec(10),vec(15)
  expect(true,"outbound ball can leave own radius")
  world.GameBallTarget=0
  expect(false,"cleared target ends exchange")
  world.GameBallTarget=2
  s.position=vec(8)
  expect(false,"outbound cannot rearm on same stamp")
  world.LastParryAt,s.serverTime=10.055,10.06
  expect(true,"fresh shared contact")
  other.AssemblyLinearVelocity=vec(40)
  expect(true,"projected separation alone cannot stop exchange")
  other.AssemblyLinearVelocity=vec(0)
  own.Position=vec(-13)
  expect(true,"fast ball still covers the gap")
  s.speed=40
  expect(true,"high latency keeps a reachable return active")
  me.DarkSealed=true
  expect(false,"local Dark Seal ends exchange")
  me.DarkSealed=false
  expect(false,"same parry stays stopped after Dark Seal")
  own.Position,s.speed=vec(0),300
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
  expect(true,"same pair reversal stays active")
  f.blockedFlight=4
  env.CONFIG.apPrecision=10
  expect(true,"direct contact even with low AP anticipation")
  g.inputBusy=true
  expect(false,"AP owns input")
  g.inputBusy=false
  expect(true,"transient input conflict does not cancel exchange")
  f.sample=nil
  expect(false,"no unverified press: packet gap does not break pair")
  check(env.Spam.opponentId==2,"packet gap does not break pair")
  world.LastParryAt,world.LastParryBy=10.09,3
  expect(false,"new attacker ends pair immediately")
  f.sample=s
  world.LastParryAt,world.LastParryBy,s.serverTime,s.receivedAt,now=10.1,2,10.11,10.11,10.11
  world.ClashHits=0
  expect(true,"original entry does not require clash counter")
  world.ClashHits=2
  now=10.21
  expect(true,"replication delay is not a stalled exchange")
  world.LastParryAt,s.serverTime,s.receivedAt,now=10.22,10.23,10.23,10.23
  expect(true,"120ms return keeps active pair")
  s.speed=110
  expect(true,"close pair survives borderline travel time")
  s.speed=300
  now=10.43
  expect(true,"parry age alone cannot stop exchange")
  world.LastParryAt,s.serverTime,s.receivedAt=10.42,10.43,10.43
  expect(true,"late reversal stays active")
  s.speed=0
  expect(false,"no unverified press: zero speed sample cannot end exchange")
  check(env.Spam.opponentId==2,"zero speed sample cannot end exchange")
  g.frozenUntil=function() return 11 end
  expect(false,"confirmed illusion freeze ends exchange")
  g.frozenUntil=no
  expect(false,"same parry stays stopped after freeze")
  -- Use the real worker: the exit must happen before the first click in a batch.
  local function exchange()
    now=now+1
    env.ping,env.jitter,g.apPing=0.05,0,nil
    g.game={GetSpeedOnDeflect=function() return 12 end}
    g.frameBudget=function() return 0.016 end
    g.deflectWindow=function() return 0.4 end
    g.range=function() return 9 end
    s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,2,1,2
    world.LastParryAt,s.serverTime,s.receivedAt,s.receivedAtServer=now-0.04,now-0.03,now,now
    s.flightId,world.GameBallFlight=5,5
    s.position,s.direction,s.contact,s.previousPosition=vec(6),vec(1),false,nil
    s.sampleInterval,s.speed,s.accel,s.maxSpeed=nil,40,7,600
    s.bounced,s.unaligned,s.pendingFrom=false,false,nil
    own.Position,other.Position=vec(0),vec(10)
    own.AssemblyLinearVelocity,other.AssemblyLinearVelocity=vec(0),vec(0)
    expect(true,"unchanged shared-contact entry")
  end
  exchange()
  own.Position=vec(-18)
  expect(false,"walking away from slow ball yields to AP before another press")
  check(env.D.spamGateReason=="ap-handoff","distinct handoff reason")
  own.Position=vec(0)
  expect(false,"handoff cannot restart without new parry")
  exchange()
  own.Position,s.speed=vec(-18),300
  expect(true,"same separation keeps fast exchange")
  s.speed,env.ping=40,0.18
  expect(true,"high round-trip cost keeps reachable exchange")
  g.apPing=0.05
  own.AssemblyLinearVelocity=vec(35)
  expect(true,"closing players can still meet in time")
  own.AssemblyLinearVelocity=vec(0)
  g.range=function() return 14 end
  expect(true,"overlapping effective ranges prevent handoff")
  g.range=function() return 9 end
  s.bounced=true
  expect(false,"no unverified press: bounce cannot prove separation")
  check(env.Spam.opponentId==2,"bounce cannot prove separation")
  s.bounced,s.unaligned=false,true
  expect(false,"no unverified press: unaligned flight cannot prove separation")
  check(env.Spam.opponentId==2,"unaligned flight cannot prove separation")
  s.unaligned,s.pendingFrom=false,2
  expect(false,"no unverified press: pending redirect cannot prove separation")
  check(env.Spam.opponentId==2,"pending redirect cannot prove separation")
  s.pendingFrom=nil
  s.serverTime=world.LastParryAt-0.01
  expect(false,"no unverified press: previous flight speed cannot force handoff")
  check(env.Spam.opponentId==2,"previous flight speed cannot force handoff")
  s.serverTime=now-0.03
  f.sample=nil
  expect(false,"no unverified press: missing packet retains exchange")
  check(env.Spam.opponentId==2,"missing packet retains exchange")
  f.sample=s
  expect(false,"confirmed separation requires no additional frame")
  exchange()
  other.Position=vec(24)
  s.position=vec(999)
  expect(false,"no unverified press: single position spike is not evidence of separation")
  check(env.Spam.opponentId==2,"single position spike is not evidence of separation")
  s.position=vec(6)
  s.speed=40
  g.game.GetSpeedOnDeflect=function() return 0 end
  expect(false,"return impulse matters at the boundary")
  exchange()
  other.Position=vec(28)
  env.ping=0.18
  g.deflectWindow=function() return 0.12 end
  expect(false,"defense window limits the benefit of network latency")
  exchange()
  other.Position=vec(28)
  s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=1,1,2,1
  world.LastParryAt,s.serverTime=now-0.02,now-0.01
  f.blockedFlight,ap.simpleLatched=nil,false
  expect(true,"never abandon imminent incoming contact before AP")
  s.position=vec(25)
  expect(false,"new incoming flight with room for AP")
  expect(false,"handoff latches the newest parry")
  check(env.D.lastSpamExit=="ap-handoff" and env.D.spamHandoffGap>env.D.spamHandoffReach,"exit evidence survives await-parry")
  exchange()
  other.Position=vec(24)
  s.position=vec(10)
  s.maxSpeed=40
  g.maxSpeed=600
  expect(true,"current flight cap does not erase next deflect bonus")
  g.maxSpeed=nil
  other.Position=vec(28)
  world.GameBallFlight=6
  g.targetConfirmed=function(_,id)
    return world.GameBallTarget==id and f.sample==s and s.flightId==world.GameBallFlight
  end
  expect(false,"no unverified press: flight replicated before motion cannot cause handoff")
  check(env.Spam.opponentId==2,"flight replicated before motion cannot cause handoff")
  world.GameBallFlight=5
  s.accel,s.maxSpeed=600,600
  expect(true,"accelerating return can bridge gap")
  s.maxSpeed=45
  expect(false,"acceleration stops at speed cap")
  exchange()
  other.Position=vec(28)
  s.position=vec(15.5)
  g.frameBudget=function() return 0.05 end
  expect(false,"slow frame cannot extend a premature click")
  exchange()
  other.Position,s.position=vec(28),vec(15.5)
  g.frameBudget=function() return 0.016 end
  expect(false,"same gap can be handled by AP at faster frame rate")

  -- Same players and speed, different time to the next local deflection.
  exchange()
  other.Position,s.position,s.speed,s.accel=vec(30),vec(10),80,0
  env.CONFIG.apPrecision=100
  expect(false,"outgoing 10/30 must count travel to opponent plus return")
  check(math.abs(env.D.spamOutboundMs-1000*11/80)<0.001,"earliest opponent range contact")
  check(math.abs(env.D.spamReturnMs-1000*12/92)<0.001,"boost applies only after turn")
  check(math.abs(env.D.spamEarlyMs-1000*(11/80+12/92-0.03-0.05))<0.001,"age and input transit counted once")
  check(math.abs(env.D.spamFullRadius-(9+92*(0.05+0.03+0.016*2)))<0.001,"projected full radius includes ping once")
  expect(false,"early stop stays latched")
  exchange()
  other.Position,s.position,s.speed,s.accel=vec(30),vec(10),300,0
  expect(true,"fast ball still covers both legs")
  s.speed,s.position=80,vec(20)
  expect(true,"same separation with imminent opponent contact")
  s.position=vec(10)
  s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=1,1,2,1
  expect(true,"do not add an outbound leg to incoming flight")
  s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,2,1,2
  other.Position,s.position=vec(19),vec(8)
  expect(true,"small separation after overlap does not stop spam")
  other.Position,s.position=vec(30),vec(10)
  other.AssemblyLinearVelocity=vec(-24)
  expect(true,"approaching opponent shortens both legs")
  other.AssemblyLinearVelocity=vec(0)
  s.accel=350
  expect(true,"acceleration can make return timely")
  s.accel,s.maxSpeed=0,600
  s.position=vec(-500)
  expect(false,"no unverified press: impossible single sample cannot justify a stop")
  check(env.Spam.opponentId==2,"impossible single sample cannot justify a stop")
  s.position=vec(10)
  g.deflectWindow=function() return 0.8 end
  expect(true,"same path is safe in a wider defense window")
  g.deflectWindow=function() return 0.25 end
  s.previousPosition,s.sampleInterval=vec(13),0.01
  expect(false,"no unverified press: inconsistent outward snapshot cannot force an exit")
  check(env.Spam.opponentId==2,"inconsistent outward snapshot cannot force an exit")
  s.previousPosition,s.sampleInterval=nil,nil
  expect(false,"shortened defense window rejects premature input")
  exchange()
  other.Position,s.position,s.speed,s.accel=vec(30),vec(10),80,0
  local ranges=read(root.."modules/gameinfo.luau"):match("(function Game.rawRange.-)function Game.deflectWindow")
  env.T,env.CONFIG.maxRadius={DeflectDistance=8.5},16
  assert(load(ranges,"effective-ranges","t",env))()
  me.DeflectRange,them.DeflectRange=13,12
  g.deflectModule={IsCloseRally=function() return false end}
  expect(true,"published Resilience range shortens the return")
  other.Position,s.speed=vec(22),25
  me.DeflectRange,them.DeflectRange=16,16
  g.deflectModule.IsCloseRally=function(_,radius) return other.Position.Magnitude<=math.max(20,radius+8) end
  expect(false,"native close rally base range takes precedence")
  check(math.abs(env.D.spamOutboundMs-1000*3.5/25)<0.001,"close rally uses 8.5 base reach")
  me.DeflectRange,them.DeflectRange=nil,nil
  g.deflectModule=nil
  local dash = read(root.."modules/runtime.luau"):match("(function Spam.dashMotion.-)Runtime.track%(Run.PostSimulation")
  local miss = read(root.."modules/gameinfo.luau"):match("(function Game.matchMiss.-)function Game.bindRemote")
  assert(load(dash..miss,"dash and miss","t",env))()
  own.GetAttribute,other.GetAttribute=attr,attr
  env.Runtime={queue=function() end}
  env.S.misses=0
  env.INF=math.huge
  world.MatchStatus=6
  g.oldFlight=function(id) return id and id<world.GameBallFlight end
  exchange()
  other.AssemblyLinearVelocity=vec(-120)
  env.Spam.checkDash()
  expect(true,"inward dash keeps clash")
  other.AssemblyLinearVelocity=vec(120)
  own.AssemblyLinearVelocity=vec(120)
  env.Spam.checkDash()
  expect(true,"parallel dash keeps clash")
  own.AssemblyLinearVelocity=vec(0)
  s.speed=400
  env.Spam.checkDash()
  expect(true,"fast return covers dash")
  s.speed=40
  env.Spam.checkDash()
  expect(false,"opponent dash stops before next batch")
  check(env.D.lastSpamExit=="dash-separation","dash reason")
  exchange()
  g.client={Abilities={{DashRoot=own,MoveDir=vec(-1)}}}
  env.Spam.checkDash()
  expect(false,"local dash before velocity replication")
  g.client=nil
  exchange()
  g.matchMiss(true,2,4)
  expect(true,"old flight miss ignored")
  g.matchMiss(true,2)
  check(not env.Spam.opponentId and env.D.lastSpamExit=="confirmed-miss","BallMiss stops synchronously")
  ap.missReceipt=nil
  expect(false,"clearing receipt cannot restart same parry")
  local lock = read(root.."modules/gameinfo.luau"):match("(function Spam.observeDefense.-)Runtime.track")
  assert(load(lock,"spam lockout","t",env))()
  exchange()
  g.observedAbility=a
  function a:IsAvailable() return self.Cooldown<=0 end
  a.Cooldown,a.PendingPredictUntil=0.6,now+0.3
  env.Spam.observeDefense(a)
  env.Spam.checkLockout()
  expect(true,"normal cooldown during defense window")
  now=now+0.31
  a.Cooldown,a.PendingPredictUntil=0,nil
  env.Spam.checkLockout()
  expect(true,"successful parry releases defense")
  a.Cooldown,a.PendingPredictUntil=0.5,now+0.2
  env.Spam.observeDefense(a)
  now=now+0.21
  a.PendingPredictUntil=nil
  env.Spam.checkLockout()
  check(env.D.lastSpamExit=="miss-lockout","expired window and cooldown without BallMiss")
  expect(false,"no spam on surviving miss")
  a.Cooldown=0
  expect(false,"unlock cannot restart old parry")
  exchange()
  a.Cooldown,a.PendingPredictUntil=0.5,now+0.2
  env.Spam.observeDefense(a)
  now=now+0.21
  a.PendingPredictUntil,a.PredictedResetUntil=nil,now+0.1
  env.Spam.checkLockout()
  expect(true,"predicted reset still being resolved")
  a.Cooldown,a.PredictedResetUntil=0,nil
  env.Spam.checkLockout()
  -- The client subtracts dt in OnClientTick; os.clock can cross the deadline first.
  for _,duration in ipairs({0.32,0.08}) do
    a.Cooldown,a.PendingPredictUntil=duration,now+duration
    env.Spam.observeDefense(a)
    now=now+duration+0.001
    a.Cooldown=0.006
    env.Spam.checkLockout()
    expect(false,"no unverified press: native tick still pending at clash deadline")
  check(env.Spam.opponentId==2,"native tick still pending at clash deadline")
    a.PendingPredictUntil=nil
    env.Spam.checkLockout()
    expect(false,"no unverified press: sub-frame residual is not a miss")
  check(env.Spam.opponentId==2,"sub-frame residual is not a miss")
    a.Cooldown=0
    env.Spam.checkLockout()
  end
  local confirmSource=read(root.."modules/click_method.luau"):match("(function Game.parryConfirm.-)function Game.clashHit")
  env.confirm=function() return true end
  env.S.serverParryEvents,env.S.spamServerParryEvents,env.S.confirmations=0,0,0
  assert(load(confirmSource,"parry-confirm","t",env))()
  a.Cooldown,a.PendingPredictUntil=0.4,now+0.08
  env.Spam.observeDefense(a)
  g.parryConfirm()
  now=now+0.09
  a.PendingPredictUntil=nil
  env.Spam.checkLockout()
  expect(false,"positive lockout blocks presses even without an observed window")
  a.Cooldown=0
  exchange()
  local buttonSource=read(root.."modules/click_method.luau"):match("(function Game.rp7Click.-)function Game.inputAttempt")
  assert(load(buttonSource,"button","t",env))()
  g.rp7BlockButtons=function() return {},nil end
  g.rp7FireConnections=function() return true end
  local function tick()
    now=now+0.017
    local ok,err=coroutine.resume(worker,0.017)
    assert(ok,err)
  end
  local beforeToken=a.token
  tick()
  tick()
  check(a.token~=beforeToken,"silent button event must not starve AS")
  local function pressing(_,signal)
    if signal=="MouseButton1Down" then a:Deflect() end
    return true
  end
  g.rp7FireConnections=pressing
  tick()
  beforeToken=a.token
  tick()
  check(a.token~=beforeToken,"working button still drives AS")
  g.rp7Click=function() return false end
  -- No overlap: 10 studs of free travel after both players' 9-stud ranges.
  world.GameBallTarget=3
  expect(false,"finish previous test pair")
  now=now+1
  world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,1,2
  world.LastParryAt,s.serverTime,s.receivedAt,s.receivedAtServer=now-0.04,now-0.03,now,now
  f.latestParry={stamp=world.LastParryAt,by=1,target=2}
  f.previousParry={stamp=now-0.12,by=3,target=1}
  s.speed,s.direction,s.position,s.previousPosition=300,vec(1),vec(7),nil
  own.Position,other.Position=vec(0),vec(28)
  other.AssemblyLinearVelocity=vec(5)
  env.CONFIG.apPrecision=10
  expect(false,"different opponent cannot confirm a ranged exchange")
  f.previousParry.by=2
  s.speed=40
  expect(false,"ranged return too slow")
  s.speed=300
  remote.LookVector=vec(1)
  expect(false,"remote targeting still required at range")
  remote.LookVector=vec(-1)
  expect(false,"original entry rejects outbound without overlap")
  expect(false,"pair history cannot bypass overlap")
  world.GameBallTarget=3
  expect(false,"redirect ends ranged clash")
  now=now+0.06
  world.GameBallTarget,world.LastParryBy,world.LastParryTarget=1,2,1
  world.LastParryAt,s.serverTime,s.receivedAt,s.receivedAtServer=now-0.04,now-0.03,now,now
  s.targetId,s.direction,s.position=1,vec(-1),vec(11)
  f.blockedFlight,ap.simpleLatched=nil,false
  expect(false,"ranged incoming still waits for AP")
  f.blockedFlight,ap.simpleLatched=s.flightId,true
  expect(false,"original entry rejects opening pair")
  env.CONFIG.apPrecision=100
  other.AssemblyLinearVelocity=vec(0)
  f.latestParry.stamp=world.LastParryAt-0.03
  s.position=vec(8)
  expect(true,"original entry accepts confirmed inbound return")
  world.GameBallTarget=3
  expect(false,"clear ranged exchange before raid")
  -- Repeated pressure cycles with alternating targets and real heartbeat batches.
  env.CONFIG.clickMethod="Nativo"
  g.deflectWindow=function() return 0.08 end
  other.Position,other.AssemblyLinearVelocity=vec(14),vec(0)
  s.speed=420
  local continuous=true
  for i=1,24 do
    if i==2 then other.Position=vec(22) end
    local incoming=i%2==0
    now=now+0.05
    f.previousParry=f.latestParry
    local target,by=incoming and 1 or 2,incoming and 2 or 1
    s.flightId,s.targetId,s.serverTime,s.receivedAt,s.receivedAtServer=10+i,target,now-0.02,now,now
    s.direction,s.position=vec(incoming and -1 or 1),vec(incoming and 12 or 8)
    world.GameBallFlight,world.GameBallTarget=s.flightId,target
    world.LastParryBy,world.LastParryTarget,world.LastParryAt=by,target,now-0.025
    f.latestParry={by=by,target=target,stamp=world.LastParryAt}
    if i==1 then f.previousParry={by=target,target=by,stamp=world.LastParryAt-0.05} end
    f.blockedFlight,ap.simpleLatched=s.flightId,incoming
    if not incoming then g.parryConfirm() end
    local previous=a.token
    local ok,err=coroutine.resume(worker,0.01)
    assert(ok,err)
    if a.token==previous then continuous=false end
    a.Cooldown,a.PendingPredictUntil=0.08,now+0.08
    env.Spam.observeDefense(a)
    env.Spam.checkLockout()
  end
  check(continuous,"24 successive close returns across changing flights")
  a.Cooldown,a.PendingPredictUntil=0,nil
  env.Spam.checkLockout()
  world.GameBallTarget=3
  expect(false,"end simulated rally")
  -- Change state synchronously during a batch, before the next worker heartbeat.
  env.CONFIG.clickMethod="Nativo"
  local normalDeflect=a.Deflect
  local function interrupt(change,label)
    exchange()
    local n=0
    function a:Deflect()
      n=n+1
      normalDeflect(self)
      if n==1 then change() end
    end
    now=now+0.02
    assert(coroutine.resume(worker,0.01))
    check(n==1,label.." / "..n.." calls")
    a.Deflect=normalDeflect
  end
  interrupt(function() camera.LookVector=vec(-1) end,"local turn blocks second request")
  camera.LookVector=vec(1)
  expect(false,"local turn latches same stamp")
  interrupt(function() remote.LookVector=vec(1) end,"opponent turn blocks second request")
  remote.LookVector=vec(-1)
  interrupt(function() a.Cooldown=0.8 end,"unobserved lockout blocks second request")
  world.LastParryAt,s.serverTime=now,now
  expect(false,"new stamp cannot bypass active lockout")
  a.Cooldown=0
  interrupt(function() world.GameBallTarget=3 end,"third player blocks second request")
  interrupt(function() me.DarkSealed=true end,"Dark Seal blocks second request")
  me.DarkSealed=false
  interrupt(function() g.frozenUntil=function() return now+1 end end,"freeze blocks second request")
  g.frozenUntil=no
  interrupt(function() f.sample=nil end,"missing flight blocks second request")
  f.sample=s
  world.GameBallTarget=3
  expect(false,"clear missing flight")
  interrupt(function() cap=1 end,"reserve checked for each request")
  cap=50
  world.GameBallTarget=3
  expect(false,"close interrupted exchange")
  interrupt(function() g.matchMiss(true,2) end,"BallMiss during batch")
  ap.missReceipt=nil
  exchange()
  env.CONFIG.clickMethod="Button"
  local prev=a.token
  g.rp7Click=function() camera.LookVector=vec(-1) return false end
  now=now+0.02
  assert(coroutine.resume(worker,0.01))
  check(prev==a.token,"button fallback checks camera again")
  camera.LookVector=vec(1)
  g.rp7Click=function() return false end
  env.CONFIG.clickMethod="Nativo"
  exchange()
  local oldAim=g.aim.FindClosestPlayerToCameraFromArray
  g.aim.FindClosestPlayerToCameraFromArray=function(_,owner) return owner==me and them or me end
  camera.LookVector=vec(-1)
  expect(false,"sole remaining candidate behind camera is not a valid aim")
  camera.LookVector=vec(1)
  g.aim.FindClosestPlayerToCameraFromArray=oldAim
  exchange()
  a.PendingPredictUntil,a.Cooldown=now-0.001,0.6
  env.Spam.defense=nil
  expect(false,"expired native window cannot wait for next tick")
  a.PendingPredictUntil,a.Cooldown=nil,0
  local signals={}
  env.Runtime.bind=function(key,obj,sig,fn) signals[key]=fn end
  world.CurrentCamera.GetPropertyChangedSignal=function() return {} end
  them.GetAttributeChangedSignal=function() return {} end
  exchange()
  camera.LookVector=vec(-1)
  signals["as-view"]()
  check(not env.Spam.opponentId and not env.D.spamming,"camera change ends spam without a heartbeat")
  camera.LookVector=vec(1)
  exchange()
  remote.LookVector=vec(1)
  signals["as-opponent-view"]()
  check(not env.Spam.opponentId and not signals["as-view"],"remote change ends spam and removes listeners")
  remote.LookVector=vec(-1)
  do
    now=now+1
    env.CONFIG.targetPredictionMaxAge=0.1
    s.sampleInterval=0.02
    g.nativePressGate=no
    world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,1,2
    world.LastParryAt,s.serverTime,s.receivedAt=now-0.04,now-0.03,now
    s.targetId,s.position,s.previousPosition,s.direction,s.speed=2,vec(10),vec(8),vec(1),100
    own.Position,other.Position=vec(0),vec(20)
    own.AssemblyLinearVelocity,other.AssemblyLinearVelocity=vec(0),vec(0)
    local hint={by=2,target=1,flight=s.flightId,at=now,track={IsPlaying=true}}
    ap.hint=hint
    local before=calls
    local function preview(label)
      env.Spam.tryBlock(hint)
      check(calls==before,label)
    end
    remote.LookVector=vec(1)
    preview("block with remote turn")
    remote.LookVector=vec(-1)
    camera.LookVector=vec(-1)
    preview("block with local turn")
    camera.LookVector=vec(1)
    hint.track.IsPlaying=false
    preview("cancelled block")
    hint.track.IsPlaying=true
    hint.flight=s.flightId+1
    preview("different flight")
    hint.flight=s.flightId
    hint.at=now-0.11
    preview("expired block")
    hint.at=now
    s.previousPosition=vec(12)
    preview("departing ball")
    s.previousPosition=vec(8)
    world.GameBallTarget=3
    preview("third target")
    world.GameBallTarget=2
    other.Position=vec(40)
    preview("long return")
    other.Position=vec(20)
    env.Spam.tryBlock(hint)
    check(calls==before+1 and hint.sent and not env.Spam.opponentId,"one early input before target change / "..tostring(env.D.spamGateReason))
    before=calls
    preview("no duplicate animation press")
    expect(false,"no burst on predicted flight")
    now=now+0.05
    s.flightId=s.flightId+1
    world.GameBallFlight=s.flightId
    world.LastParryAt,s.serverTime,s.receivedAt=now-0.04,now-0.03,now
    hint={by=2,target=1,flight=s.flightId,at=now,track={IsPlaying=true}}
    ap.hint=hint
    env.CONFIG.clickMethod="Button"
    local clicks=0
    g.rp7Click=function(_,_,prepared)
      if prepared==hint then clicks=clicks+1 end
      env.Spam.state.pendingButton={at=now}
      return nil
    end
    env.Spam.tryBlock(hint)
    env.Spam.tryBlock(hint)
    check(clicks==1 and hint.sent and calls==before,"async button pending counts once without native fallback")
    env.Spam.state.pendingButton=nil
    env.CONFIG.clickMethod="Nativo"
    ap.hint=nil
  end
  world.BossRaidState={GetAttribute=attr,Active=true}
  env.mode,f.sample,world.LastParryAt=nil,nil,nil
  expect(false,"raid waits for boss hook")
  local distance=10000
  g.bossHook={Speed=50,BallDistance=function(owner) assert(owner==me) return distance end}
  expect(false,"no ball for local slot")
  distance=30
  expect(false,"distant boss ball")
  distance=11
  expect(true,"boss ball without PvP parry or target")
  me.BossDowned=true
  expect(false,"downed")
  me.BossDowned=false
  expect(true,"respawn")
  distance=10000
  expect(false,"ball returned to boss")
  distance=8
  world.BossRaidState.Active=false
  expect(false,"raid ended")

end

print(("Exodus RP7: %d checks passed"):format(count))



