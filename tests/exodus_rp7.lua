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
check(dist:find('spamCpf = 5', 1, true) ~= nil and dist:find('spamMode = "CPF"', 1, true) ~= nil, "5 CPF default")
check(dist:find('CONFIG.clickMethod = "Nativo"', 1, true) ~= nil, "native click default")
check(dist:find('spamSection:AddRateSelector("SpamMode"', 1, true) ~= nil, "mini settings")
check(dist:find('spamSection:AddNumber("SpamCPS"', 1, true) ~= nil, "CPS numeric option")
check(dist:find('{ Value = "CPS", Option = "SpamCPS", Min = 1 }', 1, true) ~= nil, "no CPS selector maximum")
check(dist:find('{ Value = "CPF", Option = "SpamCPF", Min = 1 }', 1, true) ~= nil, "no CPF selector maximum")
check(dist:find('Game.saveUiSettings', 1, true) ~= nil, "save mini and controls")

local entryUrl
local pin=string.rep("c",40)
local offline={}
local entryEnv = setmetatable({
  game = {
    GetService=function() return {GenerateGUID=function() return "nonce" end,JSONDecode=function(_,v) assert(v=="json") return {{sha=pin}} end} end,
    HttpGet=function(_,url)
      entryUrl=url
      for host in pairs(offline) do if url:find("https://"..host.."/",1,true) then error("DNS resolve") end end
      if url:find("api.github.com",1,true) then assert(url:find("path=scripts/exodus_rp7/dist.luau",1,true)) return "json" end
      if url:find("main.atom",1,true) then return "Grit::Commit/"..pin end
      if url:find("loader.luau",1,true) then return "entry" end
      assert(url:find(pin.."/scripts/exodus_rp7/dist.luau",1,true))
      return dist
    end,
  },
  loadstring=function(source)
    return function(marker,_,revision,body)
      if source~="entry" then assert(marker=="AutoParryLabBlockLoader:v2" and revision==pin and body==dist) end
      return "loaded"
    end
  end,
}, {__index=_G})
local runLoader=assert(load(read(root.."loader.luau"),"loader","t",entryEnv))
check(runLoader()=="loaded","loader pinned")
offline["api.github.com"],offline["raw.githubusercontent.com"]=true,true
check(runLoader()=="loaded" and entryUrl:find("cdn.jsdelivr.net",1,true),"DNS fallback")
offline["github.com"]=true
check(not pcall(runLoader),"reject unconfirmed revision")
offline={}
local runLegacy = assert(load(read("scripts/ap_lab_block.luau"), "legacy", "t", entryEnv))
check(runLegacy() == "loaded" and entryUrl:find("/exodus_rp7/loader.luau", 1, true) ~= nil, "old entry uses the new loader")

do
  local first,second,lookups=nil,nil,0
  local t={Game={},CONFIG={blockButtonPath="Interface/HUD/Bottom/Abilities/Deflect/Button",mobileBlockButtonPath="Interface/MobileUI/Buttons/Jump/BLOCK/Button"},spamEpoch=1,player={},child=function() return {} end,
    path=function(_,key)
      lookups=lookups+1
      if key:find("HUD/Bottom",1,true) then return first end
      return second
    end}
  local buttons=dist:match("(function Game.rp7BlockButtons.-)function Game.rp7Click")
  assert(load(buttons,"button-cache","t",t))()
  local function button() return {IsDescendantOf=function(self) return not self.removed end} end
  second=button()
  for i=1,17 do local _,found=t.Game.rp7BlockButtons() assert(found==second) end
  check(lookups==2,"two HUD lookups per batch")
  second.removed=true
  second=button()
  local _,found=t.Game.rp7BlockButtons()
  check(found==second and lookups==4,"replaced button reloaded immediately")
  t.spamEpoch=2
  first=button()
  check(t.Game.rp7BlockButtons()==first,"new HUD takes priority next frame")
  local nativeFirst,nativeSecond=button(),button()
  t.Game.client={Abilities={[1]={Interface={UIAbilityButton=nativeFirst,MobileUIAbilityButton=nativeSecond}}}}
  local one,two=t.Game.rp7BlockButtons()
  check(one==nativeFirst and two==nativeSecond,"native ability interface replaces cached paths immediately")
  nativeFirst.removed=true
  check(t.Game.rp7BlockButtons()==first,"removed native button falls back to the verified HUD path")

end

-- Exercise the real updater without accessing the network or Roblox.
local updater = read(root .. "updater.luau")
local sha = string.rep("a", 40)
local urls, feed, actualDist = {}, "Grit::Commit/" .. sha .. "<updated>2026-01-01</updated>", dist
local http = { GenerateGUID = function() return "test-guid" end, JSONDecode=function() assert(feed~="invalid") return {{sha=sha,commit={committer={date="2026-01-01"}}}} end }
local fakeGame = {
  GetService = function(_, name) assert(name == "HttpService") return http end,
  HttpGet = function(_, url)
    urls[#urls + 1] = url
    if url:find("commits/main.atom", 1, true) or url:find("api.github.com",1,true) then return feed end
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
local t, sent, worker, delays = 0, 0, nil, {}
local config = { nativeClickGap = 0.008, clickMethod = "Button", spamMode = "CPS", spamCps = 1000, spamCpf = 17, spamMs = 1 }
local spam, diag = { manualEnabled = true }, {}
local ability = { LastDeflectCallAt = 0 }
local gameAdapter = {
  rp7Click = function() sent = sent + 1 ability.token = {} ability.LastDeflectCallAt = t return true end,
  blockAbility = function() return ability end,
  clickLimit = function() return 10 end,
  nativePressGate = function() return nil end,
  lastClientClick = function() return ability.token end,
  clickQueue = function() return {} end,
}
local env = setmetatable({
  CONFIG = config, Spam = spam, D = diag, Game = gameAdapter,
  running = true, max = math.max, min = math.min, floor = math.floor,
  finite = function(n) return type(n)=="number" and n==n and math.abs(n)<math.huge end,
  clock = function() return t end,
  Run = { Heartbeat = { Wait = function() return coroutine.yield() end } },
  task = { spawn = function(fn) worker = coroutine.create(fn) end,
    delay = function(wait,fn) local job={at=t+wait,fn=fn}; delays[#delays+1]=job; return job end,
    cancel = function(job) job.cancelled=true end },
}, { __index = _G })
assert(load(read(root .. "modules/automatic_rate.luau") .. "\n" .. read(root .. "modules/manual_spam.luau"), "manual-spam", "t", env))()
check(config.spamMode == "CPF" and config.spamCpf == 5, "manual rate defaults to 5 CPF")
config.spamCps,config.spamMode,config.spamCpf = 1000,"CPS",17
assert(coroutine.resume(worker))
local function frame(dt)
  t = t + dt
  for _=1,100 do
    local found
    for i,job in ipairs(delays) do
      if not job.cancelled and job.at<=t then found=i; break end
    end
    if not found then break end
    local job=table.remove(delays,found); job.fn()
  end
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
config.spamMs = 1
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
config.spamMode,config.spamCpf = "CPF",10000
frame(1 / 60)
check(sent - before == 10000, "selected CPF survives optimization without a hidden batch cap")
before = sent
config.spamMode,config.spamCps = "CPS",20000
frame(0.5)
check(sent - before == 10000, "selected CPS preserves accumulated credit after a frame stall")
before = sent
config.spamMode = "Automático"
for _ = 1, 30 do frame(0.01) end
check(sent - before == 3, "automatic mode spreads the native budget across the second")
config.spamMode,config.spamCpf = "CPF",1
frame(1.1)
config.spamMode = "Automático"
before = sent
frame(0.01)
check(sent - before == 1, "automatic rate resets when another mode is selected")
before = sent
config.clickMethod,config.spamMode,config.spamCpf="Nativo otimizado","CPF",1
gameAdapter.optimizedNativeClick=function(a) assert(a==ability) sent=sent+1 return true end
frame(0.02)
check(sent-before==1,"optimized method uses its native route in manual worker")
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
  check(send(65535, 9.81, { locked = true }) and f.sample.locked and env.AP.simpleLatched, "locked movement still has a valid defensive sample")
  check(not send(65534, 9.8) and not ready(), "locked sample stays cached but cannot consume the defense window")
  check(send(0, 9.82) and ready() and not env.AP.simpleLatched, "unlock rearms across sequence wrap")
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
  env.CONFIG.apClickMethod="Nativo"
  check(g.inputFallbacks(a) and calls==2,"AP route independent from spam button")
  check(not g.inputFallbacks(a,nil,"spam") and calls==2,"spam retains its method")
end

do
  local now,calls,limit=10,0,50
  local a={ClickInstances={}}
  function a:Deflect()
    calls=calls+1
    self.LastDeflectCallAt=now
    self.ClickInstances[#self.ClickInstances+1]={}
  end
  local g={clickLimit=function() return limit end}
  local e=setmetatable({Game=g,CONFIG={nativeClickGap=0.008,serverClickGap=0.03},
    clock=function() return now end,finite=function(x) return type(x)=="number" end},{__index=_G})
  local source=read(root.."modules/click_method.luau"):match("(function Game.clickQueue.-)function AP:clickReadyAt")
  assert(load(source,"optimized-click","t",e))()
  check(g.optimizedNativeClick(a) and calls==1,"optimized native dispatch observed in queue")
  for _=1,100 do assert(not g.optimizedNativeClick(a)) end
  check(calls==1,"same-frame attempts do not invoke native ability again")
  now=now+0.009
  check(not g.nativePressGate(a,now),"AP admission uses the measured eight-millisecond gap rather than ParryConfig debounce")
  check(g.optimizedNativeClick(a) and calls==2,"optimized route respects game's eight-millisecond interval")
  now=now+0.02
  limit=2
  local ok,reason=g.optimizedNativeClick(a)
  check(not ok and reason=="native-capacity" and calls==2,"full queue never dispatches a fake press")
  table.remove(a.ClickInstances,1)
  check(g.optimizedNativeClick(a) and calls==3,"released queue slot resumes native input")
  a.ClickInstances=nil
  now=now+0.02
  check(not g.optimizedNativeClick(a) and calls==3,"missing queue cannot dispatch")
  a.ClickInstances={}
  a.Deflect=function() calls=calls+1 end
  check(not g.optimizedNativeClick(a),"native call without queued input is not counted as a request")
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
    CONFIG = { maxRadius = 16, nativeClickGap = 0.008, targetPredictionMaxAge = 0.1, clickMethod = "Button" },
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
    section("function Spam.aimedAt", "function Spam.checkExchange"),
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
  local function packet(seq, t, target, teleported)
    return gameInfo.acceptMatch({ seq = seq, serverTime = t, position = vec(8), direction = vec(1), speed = 100,
      flightId = world.GameBallFlight, targetId = target, accel = 0, maxSpeed = 500, curveTime = 0,
      curveTimeMax = 1, returnTime = 0, teleported = teleported }, "decoded-buffer")
  end
  local function markers()
    world.GameBallFlight, world.GameBallTarget = 42, 7
    world.LastParryAt, world.LastParryBy, world.LastParryTarget = 9.97, 8, 7
  end
  local function hit(x) gameInfo.clashHit(vec(x or 8), 8, 100) end
  do
    local f=resetCase()
    assert(packet(1,9.94,8))
    markers()
    world.GameBallTarget=8
    ap.hint={flight=41,by=8,target=7,at=9.98,apSent=true}
    ap.predictionAttempt={flight=41,call=9.98}
    ap.attempt={ability=ability,call=9.98,flightId=41,untilAt=10.1}
    assert(packet(2,9.99,7))
    gameInfo.rep={hasState=true,latestTargetId=7,history={{seq=2,serverTime=9.99,targetId=7}}}
    ap.evaluate()
    check(presses==0 and ap.simpleLatched and f.blockedFlight==42,"early return inherits admitted BlockStart")
    world.GameBallTarget=7
    ap.evaluate()
    check(presses==0,"target catchup cannot double press after BlockStart")
  end
  for _,key in ipairs({"opponentId","manualEnabled","dynamicActive"}) do
    local f=resetCase()
    markers()
    env.Spam[key]=true
    if key=="dynamicActive" then env.Spam.manualEnabled=true end
    assert(packet(1,9.99,7))
    ap.evaluate()
    check(presses==0 and f.red and not ap.simpleLatched,key.." tracks without AP clicks")
    env.Spam[key],env.Spam.manualEnabled=nil,false
    ap.evaluate()
    ap.evaluate()
    check(presses==1,key.." hands back one defense")
  end
  do
    for _,late in ipairs({true,false}) do
      local f=resetCase()
      markers()
      assert(packet(1,9.99,7))
      local attempts,token=0,nil
      rt.schedule=function() end
      gameInfo.lastClientClick=function() return token end
      gameInfo.deflect=function(_,route)
        attempts=attempts+1
        if attempts==1 then return false,"button-input-unobserved" end
        assert(route=="button-retry")
        return true
      end
      ap.evaluate()
      ap.evaluate()
      check(attempts==1 and not ap.simpleLatched and not f.blockedFlight,"unobserved button waits without claiming defense")
      now=10.02
      if late then token={} end
      ap.evaluate()
      ap.evaluate()
      check(attempts==(late and 1 or 2) and ap.simpleLatched,"native retry only when button was silent")
    end
    local f=resetCase()
    markers()
    assert(packet(1,9.99,7))
    ap.evaluate()
    ap.missReceipt={ability=ability,flightId=42,nonfatal=true,at=now,flightStamp=9.99}
    ap.evaluate()
    check(presses==1,"miss cannot reuse old sample")
    now=10.03
    assert(packet(2,10.02,7))
    ap.evaluate()
    ap.evaluate()
    check(presses==2,"recovered defense rearms once at confirmed close contact")
  end
  do
    local f=resetCase()
    markers()
    assert(packet(1,9.99,7))
    gameInfo.readMatch()
    ap.simpleLatched,f.blockedFlight=true,41
    ap.evaluate()
    ap.evaluate()
    check(presses==1 and f.blockedFlight==42,"prior flight cannot latch confirmed new contact")
  end
  do
    local f=resetCase()
    markers()
    assert(packet(1,9.99,7))
    env.Spam.enabled=true
    env.Spam.tryStart=function()
      assert(not ap.simpleLatched and not f.blockedFlight and presses==0)
      env.Spam.opponentId=8
    end
    ap.evaluate()
    check(env.Spam.opponentId==8 and presses==0,"spam first on confirmed return, no AP duplicate")
    env.Spam.opponentId,env.Spam.tryStart,env.Spam.enabled=nil,nil,nil
    ap.evaluate()
    check(presses==1,"AP resumes when spam releases")
  end
  local permutations = 0
  local function replay(prefix, remaining, bufferFirst, native)
    if #remaining > 0 then
      for i = 1, #remaining do replay(prefix .. remaining:sub(i,i), remaining:sub(1,i-1) .. remaining:sub(i+1), bufferFirst, native) end
      return
    end
    resetCase()
    assert(packet(1, 9.94, 8))
    for i = 1, #prefix do
      local k = prefix:sub(i,i)
      if k == "H" and bufferFirst then
        assert(packet(2, 9.99, 7))
        if native then gameInfo.rep={hasState=true,latestTargetId=7,history={{seq=2,serverTime=9.99,targetId=7}}} end
        ap.evaluate()
      elseif k == "H" then hit()
      elseif k == "F" then world.GameBallFlight = 42
      elseif k == "T" then world.GameBallTarget = 7
      elseif k == "A" then world.LastParryAt = 9.97
      elseif k == "B" then world.LastParryBy = 8
      else world.LastParryTarget = 7 end
      gameInfo.returnSignal(k == "F")
      if bufferFirst and k == "T" then ap.evaluate() end
      if native and i < 6 and world.GameBallTarget ~= 7 then
        local early = world.GameBallFlight == 42 and world.LastParryAt and world.LastParryBy and world.LastParryTarget and gameInfo.rep
        assert(presses == (early and 1 or 0), "native " .. prefix .. " step "..i.." presses "..presses)
      elseif not bufferFirst or i == 6 then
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
  replay("", "HFTABR", true, true)
  check(permutations == 2160, "native history with all return orders")
  do
    local f=resetCase()
    assert(packet(1,9.94,8))
    markers()
    world.GameBallTarget=8
    assert(packet(2,9.99,7))
    gameInfo.rep={hasState=true,latestTargetId=7,history={{seq=1,serverTime=9.99,targetId=7}}}
    ap.evaluate()
    check(presses==0,"different native packet cannot confirm")
    gameInfo.rep.history[1].seq=2
    world.GameBallTarget=9
    ap.evaluate()
    check(presses==0,"third target vetoes early return")
    world.GameBallTarget=8
    ap.evaluate()
    check(presses==1 and not gameInfo.targetConfirmed(f,7),"fast return only authorizes AP")
    world.GameBallTarget=7
    ap.evaluate()
    check(presses==1,"replicated target does not duplicate early defense")
    gameInfo.rep=nil
  end
  do
    local function defense()
      resetCase()
      markers()
      assert(packet(1,9.99,7))
      gameInfo.lastClientClick=function() return 2 end
      local a={LastDeflectCallAt=now,PendingPredictUntil=now+0.2,Cooldown=1.45,
        IsOwnerAlive=yes,IsAvailable=function(self) return self.Cooldown<=0 end}
      ap.nativePress={ability=a,ready=true,click=1}
      ap:observePress(a,now,true)
      return a
    end
    local a=defense()
    ap:observeWindow(a,10.199)
    check(not ap:missed(a),"no early miss")
    a.PendingPredictUntil=nil
    ap:observeWindow(a,10.2)
    check(not ap:missed(a),"allow time for server confirmation")
    ap:observeWindow(a,10.259)
    check(not ap:missed(a),"wait one round trip")
    ap:observeWindow(a,10.26)
    check(ap:missed(a) and ap.missReceipt.at==10.26,"native deadline plus one RTT without jitter or frame padding")
    a=defense()
    ap:observeWindow(a,10.2)
    a.Cooldown=0
    ap:observeWindow(a,10.24)
    check(not ap.attempt and not ap:missed(a),"late reset cancels suspected miss")
    a=defense()
    a.Cooldown=0
    ap:observeWindow(a,10.2)
    check(not ap:missed(a) and not ap.attempt,"early cooldown end cannot trigger miss")
    a=defense()
    a.PredictedResetUntil=10.3
    ap:observeWindow(a,10.2)
    check(ap.attempt and not ap:missed(a),"pending prediction defers decision")
    a.HeldServerCooldown=1
    ap:observeWindow(a,10.3)
    check(ap.attempt and not ap:missed(a),"wait for held cooldown")
    a.HeldServerCooldown=nil
    ap:observeWindow(a,10.31)
    check(ap:missed(a),"resolved cooldown still active")
    a=defense()
    a.PendingPredictUntil=nil
    a.Cooldown=0
    ap:observeWindow(a,10.2)
    a.Cooldown=1.45
    ap:observeWindow(a,10.4)
    check(not ap:missed(a),"later cooldown cannot reopen expired attempt")
  end
  do
    local f = resetCase()
    markers()
    assert(packet(1,9.99,7))
    gameInfo.lastClientClick=function() return 2 end
    ability.LastDeflectCallAt=now
    ap.nativePress={ability=ability,ready=true,click=1}
    ap:observePress(ability,now)
    ap.evaluate()
    check(presses==0 and ap.simpleLatched and f.blockedFlight==42,"manual parry consumes current arrival")
    ability.LastDeflectCallAt=nil
    world.GameBallTarget,world.GameBallFlight=8,43
    now=10.03
    ap.evaluate()
    assert(packet(2,10.02,8))
    now=10.06
    world.GameBallTarget,world.GameBallFlight=7,44
    world.LastParryAt=10.04
    assert(packet(3,10.05,7))
    ap.evaluate()
    check(presses==1,"AP armed again on next arrival")
    f=resetCase()
    markers()
    assert(packet(1,9.99,7))
    gameInfo.readMatch()
    local saved=env.CONFIG.autoFierce
    env.CONFIG.autoFierce=true
    local uses=0
    local fierce={IsAvailable=yes,IsOwnerAlive=yes,ActivateAndBlock=function() uses=uses+1 end}
    gameInfo.client={Abilities={[19]=fierce}}
    ap.pendingPull=noop
    gameInfo.deflect=function(a,origin,skill)
      assert(origin=="fierce")
      return ap:useFierce(f,a,skill,"miss")
    end
    local s=f.sample
    s.direction=vec(-1)
    check(not ap:tryMissRescue(ability,now),"no fierce without existing miss")
    ap.missReceipt={source="window-expired",ability=ability,flightId=42,nonfatal=true}
    s.position=vec(80)
    check(not ap:tryMissRescue(ability,now),"wait outside AP radius")
    s.position,s.direction=vec(8),vec(1)
    check(not ap:tryMissRescue(ability,now),"outgoing ball cannot trigger fierce")
    s.direction=vec(-1)
    ap.simpleLatched=true
    ability.IsAvailable=function() return false end
    ap.evaluate()
    ap.evaluate()
    check(uses==1 and presses==0,"miss rescue once even while latched")
    ability.IsAvailable=yes
    env.CONFIG.autoFierce=false
    f.fierceUsedFlight=nil
    check(ap:useFierce(f,ability,fierce,"ap-declined") and uses==2,"AP rescue independent of optional fierce")
    env.CONFIG.autoFierce=saved
  end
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
  for _,name in ipairs({"Parry","BlockLoop"}) do
    ap.hint,ap.watch.armed=nil,false
    ap.blockHint({Name=name,IsPlaying=true})
    check(not ap.hint and not ap.watch.armed,name.." cannot predict a block opening")
  end
  ap.blockHint({Name="BlockStart",IsPlaying=true,TimePosition=0.2,Speed=1})
  check(not ap.hint,"already-running BlockStart is not a fresh opening")
  ap.blockHint({Name="BlockStart",IsPlaying=true,TimePosition=0.02,Speed=1})
  check(ap.hint and ap.hint.evidence=="BlockStart" and math.abs(ap.hint.at-9.98)<1e-6,"block prediction retains actual start time")
  ap.hint, ap.watch.armed = nil, false
  ap.watch.animator = { Parent = true }
  ap.watch.part.Position = vec(200)
  local track = { Name = "BlockStart", IsPlaying = true }
  ap.blockHint(track)
  check(not ap.hint and ap.watch.track == track, "retain early block")
  ap.watch.part.Position = vec(7)
  assert(packet(2, 9.96, 8))
  ap.watchOpponent(ap.watch.checked)
  check(ap.hint, "position change retries BlockStart without waiting for another packet")
  ap.hint=nil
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

do
  local now,distance=100,35
  local me,them={UserId=1},{UserId=2}
  local position=setmetatable({},{__sub=function() return {Magnitude=distance} end})
  local part={Position=position}
  local world={LastParryAt=100,LastParryBy=1,LastParryTarget=2,GameBallTarget=2,ClashHits=999}
  function world:GetAttribute(key) return self[key] end
  local sample={serverTime=100,targetId=2}
  local spam={enabled=true,opponentId=2,validMotion=function() return false end}
  local e=setmetatable({Spam=spam,workspace=world,match={sample=sample},player=me,uid=1,root=part,
    max=math.max,finite=function(x) return type(x)=="number" end,
    Game={server=function() return now end,liveOpponent=function(id) if id==2 then return them,part end end,
      game={IsInClash=function() error("native clash must not be queried") end}}},{__index=_G})
  local source=read(root.."modules/auto_spam.luau"):match("(function Spam.resetClash.-)function Spam.aimedAt")
  assert(load(source,"local-clash","t",e))()
  spam.observeClash()
  check(spam.isInClash(),"local clash includes distance exactly 35")
  distance=35.001
  check(not spam.isInClash(),"local clash ends beyond 35")
  distance=35
  now,world.GameBallTarget=101,3
  check(spam.isInClash(),"one second remains valid after target change")
  now=101.0001
  check(not spam.isInClash(),"changed target ends clash beyond one second")
  now,world.GameBallTarget=102.5,2
  check(spam.isInClash(),"matching target extends clash through 2.5 seconds")
  now=102.5001
  check(not spam.isInClash(),"clash ends after 2.5 seconds without another event")
  now=100
  spam.clash.by,spam.clash.target=2,1
  check(spam.isInClash(),"local detector supports either direction of the pair")
  spam.clash.target=3
  check(not spam.isInClash(),"unrelated pair cannot keep local clash alive")
  spam.resetClash()
  spam.observeClash()
  check(not spam.clash and spam.clashFloor==100,"reset rejects prior native parry history")
  world.LastParryAt,sample.serverTime=101,101
  now=101
  spam.observeClash()
  check(spam.isInClash() and spam.clash.stamp==101,"fresh confirmed exchange starts a new local clash")
  world.LastParryAt,sample.serverTime=102,101
  spam.observeClash()
  check(spam.clash.stamp==101,"partial parry attributes do not refresh local clash")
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
      for _,who in ipairs(roster) do if who~=owner and who.DarkSealed then return who end end
      if owner==me then return world.aimOverride or (look.x>0 and them or third) end
      return world.remoteOverride or (look.x<0 and me or third)
    end},getData=function() return remote end,server=function() return now end,frameBudget=function() return 0.016 end,
    clickQueue=function() return {} end,clickLimit=function() return cap end,blockAbility=function() return a end,
    fresh=function(sample,t) return t-sample.receivedAt<=0.12 end,
    targetConfirmed=function(_,id) return world.GameBallTarget==id and f.sample==s end,
    liveOpponent=function(id) if id==2 then return them,other elseif id==3 then return third,cross end end,
    ballWindow=function() return 0.4 end,frozenUntil=no,range=function() return 9 end,
    lastClientClick=function() return a.token end}
  local ball={}
  g.currentBall=function() return ball end
  local worker
  local env=setmetatable({Spam={state={},manualEnabled=false},Game=g,AP=ap,D={},S={spamCalls=0,spamAttempts=0,calls=0},
    child=function(obj,key) return obj[key] end,match=f,root=own,player=me,uid=1,mode="match",running=true,workspace=world,
    CONFIG={nativeClickGap=0.008,spamWindowFactor=0.5,apPrecision=100,apWindowFactorMax=0.4,clickMethod="Nativo"},ping=0.05,jitter=0,
    min=math.min,max=math.max,sqrt=math.sqrt,floor=math.floor,finite=function(x) return type(x)=="number" and math.abs(x)<math.huge end,
    clock=function() return now end,typeof=function(x) return x and "CFrame" end,
    Run={Heartbeat={Wait=function() return coroutine.yield() end}},task={spawn=function(fn) worker=coroutine.create(fn) end},
    vector=function(x) return getmetatable(x)==mt end},{__index=_G})
  s.direction=vec(-1)
  env.clamp=function(x,lo,hi) return math.max(lo,math.min(hi,x)) end
  local radiusSource=read(root.."modules/auto_parry.luau"):match("(function AP.matchRadius.-)function AP.evaluate")
  assert(load(radiusSource,"match-radius","t",env))()
do
  local f=assert(io.open("scripts/exodus_rp7/modules/returns.luau"))
  local code=f:read("*a"):match("(function AP.duel.-)function AP.readBlock")
  f:close()
  assert(load(code,"duel","t",env))()
end
  local geom=read(root.."modules/trajectory.luau")
  assert(load(geom.."\n"..read(root.."modules/auto_spam.luau").."\n"..read(root.."modules/automatic_rate.luau").."\n"..read(root.."modules/manual_spam.luau"),"clash","t",env))()
  env.CONFIG.spamCps,env.CONFIG.spamMode=1000,"CPS"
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
  do
    local selector=g.aim.FindClosestPlayerToCameraFromArray
    g.aim.FindClosestPlayerToCameraFromArray=function(_,owner,origin,look,list)
      local best,score=nil,-math.huge
      for _,candidate in ipairs(list) do
        if candidate~=owner then
          local delta=candidate.Character.HumanoidRootPart.Position-origin
          local dot=look:Dot(delta.Unit)
          if dot>score then best,score=candidate,dot end
        end
      end
      return best
    end
    cross.Position=vec(10,0.1)
    local view={Position=own.Position,LookVector=vec(1,0.004).Unit}
    check(env.Spam.aimedAt(me,own,view,roster)==them,"first person original target")
    view.LookVector=vec(1,0.006).Unit
    check(env.Spam.aimedAt(me,own,view,roster)==third,"small turn changes winning candidate")
    cross.Position=vec(0,0.1)
    view.Position,view.LookVector=other.Position,vec(-1,0.006).Unit
    check(env.Spam.aimedAt(them,other,view,roster)==third,"second candidate wins on remote view")
    cross.Position=vec(6,3)
    g.aim.FindClosestPlayerToCameraFromArray=selector
  end
  check(env.Spam.enabled,"Auto Spam starts enabled")
  env.Spam.enabled=false
  expect(false,"off")
  env.Spam.enabled=true
  if arg and arg[1]=="--bench" then
    if arg[2]=="button" then
      env.CONFIG.clickMethod="Button"
      g.rp7Click=function() a:Deflect() return true end
    end
    for _,fps in ipairs({30,60,120}) do
      local dt=1/fps
      env.Spam.boundCamera,env.Spam.boundWho=world.CurrentCamera,them
      local onView=env.Spam.localViewChanged or env.Spam.recheck
      local start=os.clock()
      local prev,accepted=calls,env.S.spamCalls
      for i=1,6000 do
        now=now+dt
        world.LastParryAt,s.serverTime,s.receivedAt=now-0.04,now-0.03,now
        onView()
        local ok,err=coroutine.resume(worker,dt)
        assert(ok,err)
      end
      print(fps,calls-prev,env.S.spamCalls-accepted,os.clock()-start)
      assert(calls-prev==6000000/fps and env.S.spamCalls-accepted==6000)
    end
    return
  end
  f.blockedFlight,ap.simpleLatched=nil,false
  env.Spam.tryStart()
  check(calls==1 and env.Spam.opponentId==2,"shared contact starts immediately without AP")
  ap.simpleLatched=true
  f.blockedFlight=s.flightId
  env.Spam.tryStart()
  env.Spam.tryStart()
  check(calls==1 and env.Spam.opponentId==2,"confirmed pair activates once before heartbeat")
  assert(coroutine.resume(worker,0.01))
  check(calls==10,"first event replaces one scheduled click")
  check(env.S.spamAttempts==10 and env.S.spamCalls==1,"native debounce vs attempts")
  now=10.01
  s.previousPosition,s.unaligned,s.bounced=vec(4),true,true
  expect(true,"oscillation keeps active exchange")
  s.previousPosition,s.unaligned,s.bounced=vec(8),false,false
  camera.LookVector,remote.LookVector=vec(-1),vec(1)
  expect(false,"both cameras turn")
  camera.LookVector,remote.LookVector=vec(1),vec(-1)
  world.LastParryAt,s.serverTime=9.95,9.96
  expect(false,"late timestamp cannot restart the cancelled flight")
  local oldCalls=calls
  env.Spam.tryStart()
  check(calls==oldCalls,"signal cannot retry cancelled flight")
  s.flightId,f.blockedFlight=4,4
  expect(true,"fresh exchange after turn")
  world.GameBallTarget=3
  world.aimOverride=third
  expect(false,"third player always interrupts the pair")
  check(not env.Spam.opponentId,"never transfer an active exchange")
  remote.LookVector=vec(1)
  env.Spam.recheck()
  check(not env.Spam.opponentId,"new opponent changes aim")
  world.aimOverride=nil
  remote.LookVector=vec(-1)
  world.GameBallTarget,world.LastParryAt,s.serverTime=1,9.955,9.965
  s.flightId,f.blockedFlight=5,5
  expect(true,"new pair after redirect")
  world.GameBallTarget=0
  expect(false,"reset ends exchange")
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
  cap=0
  expect(false,"full queue")
  cap=50
  f.blockedFlight=nil
  check(env.Spam.checkExchange(a,world.LastParryAt),"shared contact independent of blocked flight")
  f.blockedFlight=s.flightId
  s.speed,other.Position=300,vec(44)
  world.ClashHits=12
  expect(false,"old native hits cannot restart a distant exchange")
  other.Position=vec(28)
  expect(false,"old native hits cannot replace pair history")
  world.ClashHits=1
  expect(false,"unproven pair")
  ap.prepared={resolved=true,by=2,target=1,flight=s.flightId-2}
  check(not env.Spam.checkExchange(a,world.LastParryAt),"old block cannot replace history")
  ap.prepared.flight=s.flightId-1
  check(env.Spam.checkExchange(a,world.LastParryAt),"confirmed block and new flight avoid history wait")
  ap.prepared=nil
  f.latestParry={by=1,target=2,stamp=9.85}
  other.Position=vec(44)
  expect(false,"return too far for round trip")
  other.Position=vec(28)
  expect(true,"recent reversal within round trip budget")
  g.deflectWindow=function() error("AS must not consult the native clash-pressure window") end
  expect(true,"native clash pressure cannot change an active AS exchange")
  world.ClashHits=0
  expect(true,"counter alone cannot end exchange")
  them.DarkSealed=true
  expect(true,"seal on current opponent preserves exchange")
  them.DarkSealed=false
  local function exchange()
    now=now+1
    env.ping,env.jitter,g.apPing=0.05,0,nil
    g.game={GetSpeedOnDeflect=function() return 12 end}
    g.frameBudget=function() return 0.016 end
    g.ballWindow=function() return 0.4 end
    g.range=function() return 9 end
    s.targetId,world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,2,1,2
    world.LastParryAt,s.serverTime,s.receivedAt,s.receivedAtServer=now-0.04,now-0.03,now,now
    s.flightId,world.GameBallFlight=s.flightId+2,s.flightId+2
    s.position,s.direction,s.contact,s.previousPosition=vec(6),vec(1),false,nil
    s.sampleInterval,s.speed,s.accel,s.maxSpeed=nil,40,7,600
    s.bounced,s.unaligned,s.pendingFrom=false,false,nil
    own.Position,other.Position=vec(0),vec(10)
    own.AssemblyLinearVelocity,other.AssemblyLinearVelocity=vec(0),vec(0)
    f.latestParry={by=1,target=2,stamp=world.LastParryAt}
    f.previousParry={by=2,target=1,stamp=world.LastParryAt-0.05}
    expect(true,"shared-contact entry with confirmed reversal")
  end
  do
    exchange()
    local stamp=world.LastParryAt
    local source=read(root.."modules/interface.luau")
    local first=assert(source:find('spamSection:AddToggle("AutoSpam"',1,true))
    local callback=assert(source:sub(first):match("Callback = (function%(value%).-\n      end),"))
    local toggle=assert(load("return "..callback,"auto-spam-toggle","t",env))()
    toggle(false)
    check(not env.Spam.enabled and not env.Spam.opponentId and not env.Spam.clash and env.Spam.clashFloor>=stamp,"toggle off immediately resets local clash")
    toggle(true)
    expect(false,"toggle on cannot reuse previous clash")
    exchange()
    local saved=f.sample
    f.sample=nil
    now=env.Spam.clash.stamp+2.5001
    check(not env.Spam.viewGate() and env.D.lastSpamExit=="clash-ended" and not env.Spam.clash,"expired local clash cuts spam without another ball packet")
    f.sample=saved
  end
  do
    local savedRuntime,savedEnum=env.Runtime,env.Enum
    local savedCamera=world.CurrentCamera
    local render,order,replaced,unbound
    local tracked={}
    env.Runtime={track=function(connection) tracked[#tracked+1]=connection return connection end}
    env.Enum={RenderPriority={Camera={Value=200}}}
    function world:GetPropertyChangedSignal(key)
      assert(key=="CurrentCamera")
      return {Connect=function(_,callback) replaced=callback return {Disconnect=function() replaced=nil end} end}
    end
    function env.Run:BindToRenderStep(name,priority,callback) render,order=callback,priority end
    function env.Run:UnbindFromRenderStep(name) render,unbound=nil,true end
    local source=read(root.."modules/runtime.luau")
    local first=assert(source:find('Runtime.track(workspace:GetPropertyChangedSignal("CurrentCamera")',1,true))
    local after=assert(source:find('Runtime.track(Run.PostSimulation',first,true))
    assert(load(source:sub(first,after-1),"live-camera-check","t",env))()
    check(type(render)=="function" and order==201,"camera gate runs immediately after camera update")
    exchange()
    local before=calls
    render()
    check(env.Spam.opponentId==2 and calls==before,"render check preserves unchanged target")
    world.aimOverride=third
    render()
    check(not env.Spam.opponentId and env.D.lastSpamExit=="local-aim" and calls==before,"render cuts local aim without waiting for packets or heartbeat")
    world.aimOverride=nil
    exchange()
    world.remoteOverride=third
    render()
    check(not env.Spam.opponentId and env.D.lastSpamExit=="remote-aim","render cuts newest remote selection")
    world.remoteOverride=nil
    exchange()
    world.CurrentCamera=nil
    replaced()
    check(env.Spam.opponentId==2,"missing camera preserves exchange")
    world.remoteOverride=third
    env.Spam.remoteViewChanged()
    check(not env.Spam.opponentId and env.D.lastSpamExit=="remote-aim","confirmed remote redirect still stops without local camera")
    world.remoteOverride=nil
    world.CurrentCamera=savedCamera
    exchange()
    local selector=g.aim.FindClosestPlayerToCameraFromArray
    g.aim.FindClosestPlayerToCameraFromArray=function(_,owner,...)
      if owner==them then return nil end
      return selector(nil,owner,...)
    end
    env.Spam.remoteViewChanged()
    check(env.Spam.opponentId==2,"empty selection preserves exchange")
    g.aim.GetPositionOfPlayer=function(_,who) return {true,who.Character.HumanoidRootPart.Position} end
    check(env.Spam.aimedAt(them,other,remote,roster,true)==third,"standard ball chooses closest on empty selection")
    them.PlayerTeam,third.PlayerTeam,me.PlayerTeam=1,1,2
    check(env.Spam.aimedAt(them,other,remote,roster,true)==me,"team ball excludes nearer teammate")
    them.PlayerTeam,third.PlayerTeam,me.PlayerTeam=nil,nil,nil
    g.aim.GetPositionOfPlayer=nil
    g.aim.FindClosestPlayerToCameraFromArray=selector
    exchange()
    g.aim.FindClosestPlayerToCameraFromArray=function(_,owner,origin,look,list)
      local best,score=nil,-math.huge
      for _,candidate in ipairs(list) do
        if candidate~=owner then
          local dot=look:Dot((candidate.Character.HumanoidRootPart.Position-origin).Unit)
          if dot>score then best,score=candidate,dot end
        end
      end
      return best
    end
    cross.Position,camera.LookVector=vec(10,0.1),vec(1,0.004).Unit
    check(env.Spam.authorize(a),"native alignment selects current opponent")
    cross.Position=vec(10,0.01)
    check(not env.Spam.authorize(a) and env.D.lastSpamExit=="local-aim","third player winning native alignment invalidates cached authorization")
    cross.Position,camera.LookVector=vec(6,3),vec(1)
    g.aim.FindClosestPlayerToCameraFromArray=selector
    exchange()
    cap,world.aimOverride=0,third
    render()
    check(not env.Spam.opponentId,"full input queue cannot delay camera exit")
    cap,world.aimOverride=50,nil
    for _,connection in ipairs(tracked) do connection:Disconnect() end
    check(unbound and render==nil,"session disconnect removes camera frame callback")
    env.Runtime,env.Enum=savedRuntime,savedEnum
  end
  exchange()
  do
    local spam=env.Spam
    local start, savedWindow = now,g.ballWindow
    local config=env.CONFIG
    local mode,cpf,factor=config.spamMode,config.spamCpf,config.spamWindowFactor
    config.spamMode,config.spamCpf,config.spamWindowFactor="CPF",5,0.7
    for _,window in ipairs({0.2,0.4,0.6}) do
      g.ballWindow=function() return window end
      for _,delay in ipairs({0.01,0.22,0.55,3}) do
        now=start+delay
        s.serverTime,s.receivedAt=now,now
        spam.packetGate(s)
        local before=calls
        assert(coroutine.resume(worker,0.01))
        check(calls-before==5 and spam.opponentId==2,"shared contact keeps 5 CPF regardless of parry delay")
        check(env.D.spamRemainingMs==0 and env.D.spamMarginMs>0,"zero physical travel during overlap")
      end
    end
    config.spamMode,config.spamCpf,config.spamWindowFactor=mode,cpf,factor
    now,g.ballWindow=start,savedWindow
    s.serverTime,s.receivedAt=now-0.03,now
  end
  do
    local prev=f.previousParry
    local function entry() return env.Spam.checkExchange(a,world.LastParryAt) end
    f.previousParry=nil
    check(not entry(),"overlap alone cannot start an outbound burst")
    f.previousParry={by=3,target=1,stamp=world.LastParryAt-0.05}
    check(not entry(),"unrelated return cannot start a burst")
    f.previousParry=prev
    s.pendingFrom=2
    check(not entry(),"pending sample cannot start a burst")
    s.pendingFrom=nil
    local allowed,_,id=entry()
    check(allowed and id==2,"use opponent from confirmed packet")
  end
  do
    local spam=env.Spam
    local saved=g.game
    g.game=nil
    s.speed,s.accel,s.serverTime,s.position=100,0,now,vec(0)
    local function risk() return spam.windowRisk(a,them,other,s.targetId) end
    other.Position=vec(40)
    check(risk() and math.abs(env.D.spamRemainingMs-480)<1e-6,"40 studs cannot produce a zero round trip")
    other.Position=vec(25)
    check(not risk() and math.abs(env.D.spamRemainingMs-180)<1e-6,"short exchange stays active")
    other.AssemblyLinearVelocity=vec(12)
    check(risk(),"receding opponent moves the turn beyond the window")
    other.AssemblyLinearVelocity=vec(0)
    own.AssemblyLinearVelocity=vec(-20)
    check(risk(),"local movement extends return path")
    own.AssemblyLinearVelocity=vec(0)
    other.Position=vec(25.99)
    check(not risk(),"outbound just below 50 percent")
    other.Position=vec(26)
    check(risk(),"outbound exactly 50 percent")
    check(math.abs(env.D.spamOpponentRadius-9)<1e-6,"physical radius only at turn")
    check(math.abs(env.D.spamOutboundMs-170)<1e-6 and math.abs(env.D.spamReturnMs-80)<1e-6,"round trip at radius boundary")
    other.Position=vec(26.01)
    check(risk(),"outbound just above 50 percent")
    s.serverTime=now-0.01
    check(not risk(),"packet age compensated once")
    s.serverTime=now
    g.range=function(who) return who==them and 10 or 9 end
    check(not risk(),"opponent resilience moves turn closer")
    g.range=function() return 9 end
    g.game={GetSpeedOnDeflect=function() return 30 end}
    check(not risk(),"return bonus shortens the return only")
    local window=g.ballWindow
    g.ballWindow=function(speed) return speed>100 and 0.2 or 0.4 end
    check(not risk() and math.abs(env.D.spamLimitMs-200)<1e-6,"future speed bonus cannot shorten current press window")
    g.ballWindow=window
    g.game=nil
    s.position=vec(30)
    check(not risk() and env.D.spamOutboundMs==0,"no repeated outbound leg inside remote radius")
    world.GameBallTarget,s.targetId=1,1
    s.position=vec(33.99)
    check(not risk(),"incoming just below threshold")
    s.position=vec(34)
    check(risk(),"incoming boundary without outbound leg")
    s.position=vec(34.01)
    check(risk(),"incoming above threshold")
    s.accel=100
    check(not risk(),"acceleration keeps fast incoming return")
    check(math.abs(spam.travel(25,10,10,20)-1.5)<1e-6,"acceleration capped mid-flight")
    s.accel=0
    s.pendingFrom=2
    spam.packetGate(s)
    check(spam.opponentId==2,"pending redirect cannot stop spam")
    s.pendingFrom=nil
    spam.packetGate(s)
    check(not spam.opponentId and env.D.lastSpamExit=="return-window","packet stops before heartbeat")
    g.game=saved
  end
  exchange()
  do
    local spam=env.Spam
    local source=read(root.."modules/gameinfo.luau"):match("(function Game.matchMiss.-)function Game.bindRemote")
    local old=read(root.."modules/scheduler.luau"):match("(function Game.oldFlight.-)function Runtime.log")
    assert(load(old..source,"miss","t",env))()
    env.Runtime={queue=function() end}
    env.S.misses,env.INF,world.MatchStatus=0,math.huge,6
    g.matchMiss(false,2,s.flightId-1)
    check(spam.opponentId==2,"ignore delayed BallMiss from previous flight")
    local recorded
    env.Runtime.capture=function(kind,flight,nonfatal)
      assert(kind=="BallMiss" and flight==s.flightId)
      recorded=nonfatal
    end
    g.matchMiss(false,2)
    check(recorded==true and ap.missReceipt.nonfatal and env.D.missNonfatal,"BallMiss false means survived")
    g.matchMiss(true,2)
    check(recorded==false and not ap.missReceipt.nonfatal and not env.D.missNonfatal,"BallMiss true means eliminated")
    env.Runtime.capture=nil
    check(not spam.opponentId and env.D.lastSpamExit=="BallMiss","confirmed BallMiss ends active pair")
    ap.missReceipt=nil
    expect(false,"miss cannot restart same parry")
    exchange()
    a.IsAvailable=function() return a.Cooldown==0 end
    a.PendingPredictUntil,a.Cooldown=now+0.04,0.5
    spam.trackDefense(a,now)
    expect(true,"pending prediction is not a miss")
    now=now+0.05
    a.PendingPredictUntil,a.PredictedResetUntil=nil,now+0.05
    expect(true,"wait for predicted reset")
    now=now+0.06
    a.PredictedResetUntil=nil
    s.receivedAt,s.serverTime=now,now-.003
    expect(true,"expired prediction cannot end confirmed shared contact")
    check(spam.opponentId==2,"active pair survives predicted cooldown")
    a.PendingPredictUntil=now+0.01
    spam.trackDefense(a,now)
    now=now+0.02
    a.PendingPredictUntil=nil
    s.position=vec(12)
    expect(false,"expired defense outside shared contact stops spam")
    check(env.D.lastSpamExit=="window-expired","expiry source")
    a.Cooldown=0
    exchange()
    a.PendingPredictUntil=now+0.02
    spam.trackDefense(a,now)
    a.PendingPredictUntil=nil
    now=now+0.03
    expect(true,"available defense after expiry keeps clash")
    a.PendingPredictUntil=now+0.02
    spam.trackDefense(a,now)
    world.LastParryAt=now
    now=now+0.03
    a.PendingPredictUntil,a.Cooldown=nil,0.5
    expect(true,"confirmed parry cancels old timeout")
    a.Cooldown=0
    world.GameBallTarget=0
    expect(false,"clear timeout fixture")
  end
  exchange()
  do
    local spam=env.Spam
    local start=now
    local hint={at=now-.2,track={IsPlaying=false},by=2,flight=s.flightId,target=1,evidence="BlockStart"}
    spam.openingBlock=hint
    ap.hint=nil
    expect(true,"stopped BlockStart cannot cancel shared contact")
    check(not spam.openingBlock and spam.opponentId==2,"contact retires the opening gate")
    for i=1,60 do
      now=start+i/60
      s.receivedAt,s.serverTime=now,now-.003
      s.previousPosition,s.sampleInterval=vec(7),1/60
      expect(true,"ongoing stationary clash ignores opening trajectory")
    end
    world.GameBallTarget=0
    expect(false,"reset still interrupts contact")
  end
  exchange()
  now=world.LastParryAt+0.199
  f.sample=nil
  expect(true,"active before elapsed deadline")
  now=now+0.001
  expect(true,"packet gap alone does not cut a short exchange")
  f.sample=s
  exchange()
  s.position=vec(-60)
  env.Spam.packetGate(s)
  check(not env.Spam.opponentId and env.D.lastSpamExit=="return-window","overlapping players still stop on an unsafe ball trajectory")
  exchange()
  other.AssemblyLinearVelocity=vec(120)
  s.unaligned=true
  env.Spam.recheck()
  check(env.Spam.opponentId==2,"unaligned dash sample cannot cancel clash")
  s.unaligned=false
  local history=f.latestParry
  expect(false,"remote dash creates unsafe slow return")
  check(f.latestParry==history and not env.Spam.clash,"exit preserves ball history only")
  other.AssemblyLinearVelocity=vec(0)
  expect(false,"same parry cannot restart after dash")
  check(env.D.lastSpamExit=="dash-return","dash reason")
  exchange()
  own.AssemblyLinearVelocity=vec(-120)
  expect(false,"local dash creates unsafe slow return")
  exchange()
  s.speed=600
  other.AssemblyLinearVelocity=vec(120)
  expect(true,"fast return survives identical dash")
  own.AssemblyLinearVelocity=vec(120)
  expect(true,"parallel dashes preserve gap")
  own.AssemblyLinearVelocity,other.AssemblyLinearVelocity=vec(0),vec(0)
  g.client={Abilities={{DashRoot=own,MoveDir=vec(-1)}}}
  s.speed=40
  env.Spam.recheck()
  check(not env.Spam.opponentId,"local dash caught before velocity replication")
  g.client=nil
  exchange()
  own.AssemblyLinearVelocity,other.AssemblyLinearVelocity=vec(0),vec(0)
  camera.LookVector=vec(-1)
  them.DarkSealed=true
  expect(true,"current opponent remains forced selection")
  them.DarkSealed=false
  env.Spam.boundCamera,env.Spam.boundWho=world.CurrentCamera,them
  env.Spam.localViewChanged()
  check(not env.Spam.opponentId and env.D.lastSpamExit=="local-aim","release confirms changed aim")
  camera.LookVector=vec(1)
  now=now+0.01
  s.flightId=s.flightId+1
  world.GameBallFlight=s.flightId
  world.LastParryAt,s.serverTime=now-0.005,now
  local hint={evidence="BlockStart",by=2,target=1,flight=s.flightId,at=now,track={IsPlaying=true}}
  ap.hint=hint
  env.CONFIG.targetPredictionMaxAge=0.1
  g.nativePressGate=no
  local count=calls
  env.Spam.tryBlock(hint)
  check(calls==count,"no preview before a fresh return after turn")
  ap.hint=nil
  expect(false,"own outgoing parry does not unlock old history")
  camera.LookVector=vec(1)
  exchange()
  me.DarkSealed=true
  remote.LookVector=vec(1)
  expect(true,"local Dark retains forced return")
  me.DarkSealed=false
  env.Spam.remoteViewChanged()
  check(not env.Spam.opponentId and env.D.lastSpamExit=="remote-aim","release exposes changed remote aim")
  remote.LookVector=vec(-1)
  exchange()
  third.DarkSealed=true
  expect(true,"near Dark selecting us can inherit")
  check(env.Spam.opponentId==2,"prediction alone never swaps the pair")
  now=now+0.01
  world.GameBallTarget=3
  env.Spam.recheck()
  check(not env.Spam.opponentId and not env.Spam.clash,"partial Dark redirect releases AP")
  world.LastParryAt,world.LastParryTarget=now,3
  expect(false,"Dark cannot resume on stale sample")
  now=now+0.02
  world.LastParryBy,world.LastParryTarget,world.GameBallTarget,world.LastParryAt=3,1,1,now
  s.targetId,s.serverTime,s.receivedAt,s.direction=1,now,now,vec(-1)
  s.flightId,world.GameBallFlight=s.flightId+2,s.flightId+2
  expect(true,"confirmed Dark transfer")
  check(env.Spam.opponentId==3,"Dark pair transferred")
  third.DarkSealed=false
  env.Spam.stopExchange("test-reset")
  exchange()
  third.DarkSealed=true
  remote.LookVector=vec(1)
  expect(false,"near Dark aiming elsewhere stops")
  remote.LookVector=vec(-1)
  third.DarkSealed=false
  exchange()
  third.DarkSealed=true
  cross.Position=vec(12)
  expect(false,"distant Dark stops")
  cross.Position=vec(6,3)
  third.DarkSealed=false
  exchange()
  world.GameBallTarget=3
  remote.LookVector=vec(1)
  expect(false,"near third aiming elsewhere")
  remote.LookVector=vec(-1)
  exchange()
  cross.Position=vec(12)
  world.GameBallTarget=3
  env.Spam.recheck()
  check(not env.Spam.opponentId and env.D.lastSpamExit=="target-changed","distant third stops on signal")
  cross.Position=vec(6,3)
  exchange()
  world.BallData={GetAttribute=attr,Frozen=true}
  env.Spam.recheck()
  check(not env.Spam.opponentId and env.D.lastSpamExit=="ball-frozen","freeze stops on signal")
  expect(false,"frozen cannot restart")
  world.BallData.Frozen=false
  exchange()
  own.Position=vec(-18)
  expect(false,"walk away from slow ball stops spam")
  check(env.D.lastSpamExit=="separation","physical separation exit")
  exchange()
  own.Position=vec(-18)
  f.sample=nil
  expect(false,"separation during packet gap")
  f.sample=s
  own.Position=vec(0)
  expect(false,"walking back cannot rearm same parry")
  exchange()
  world.aimOverride=them
  camera.Position,camera.LookVector=vec(16),vec(-1)
  env.Spam.localViewChanged()
  check(env.Spam.opponentId==2,"third person turn retains native target")
  expect(true,"same target on heartbeat after turn")
  camera.LookVector=vec(1)
  env.Spam.localViewChanged()
  check(env.Spam.opponentId==2,"native local selection remains valid behind camera")
  world.aimOverride=third
  env.Spam.localViewChanged()
  check(not env.Spam.opponentId,"local selector changes with identical camera angle")
  camera.Position,camera.LookVector=vec(0),vec(1)
  world.aimOverride=nil
  exchange()
  world.remoteOverride=me
  remote.LookVector=vec(1)
  env.Spam.remoteViewChanged()
  check(env.Spam.opponentId==2,"native remote selection remains valid behind camera")
  remote.LookVector=vec(-1)
  exchange()
  world.remoteOverride=third
  env.Spam.remoteViewChanged()
  check(not env.Spam.opponentId,"remote selector changes without camera rotation")
  world.remoteOverride=nil
  remote.LookVector=vec(-1)
  exchange()
  world.GameBallTarget=3
  expect(false,"redirect without mutual aim stops")
  exchange()
  world.GameBallTarget=3
  world.aimOverride=third
  now=now+0.01
  world.LastParryAt,world.LastParryBy,world.LastParryTarget=now,1,3
  expect(true,"confirmed local redirect with mutual aim")
  check(env.Spam.opponentId==3,"valid pair transfer")
  env.Spam.boundWho=third
  world.aimOverride=nil
  env.Spam.localViewChanged()
  check(not env.Spam.opponentId,"local turn during redirected flight")
  env.Spam.boundWho=them
  exchange()
  s.speed=600
  own.Position=vec(-18)
  expect(true,"same distance preserves fast rally")
  own.Position=vec(0)
  other.AssemblyLinearVelocity=vec(500)
  expect(true,"unrelated velocity spike is not a dash")
  a.Cooldown=1
  ap.missed=function() return true end
  g.frozenUntil=function() return now+1 end
  expect(true,"cooldown, freeze and miss do not end exchange")
  a.Cooldown,ap.missed,g.frozenUntil=0,no,no
  world.GameBallTarget=nil
  expect(true,"missing target preserves active exchange")
  exchange()
  local savedBall=ball
  ball=nil
  expect(false,"ball removed")
  ball=savedBall
  check(env.Spam.enabled and not env.Spam.opponentId and not env.Spam.clash,"missing ball ends clash without disabling AS")
  expect(false,"restoring the same ball cannot resume the ended clash")
  exchange()
  ball={}
  expect(false,"ball replaced")
  exchange()
  world.GameBallTarget=-1
  expect(false,"ball reset")
  exchange()
  local live=g.liveOpponent
  g.liveOpponent=function() return nil,nil,"player-death" end
  expect(false,"opponent dead or left")
  g.liveOpponent=live
  exchange()
  a.IsOwnerAlive=no
  expect(false,"local death")
  a.IsOwnerAlive=function() return true end
  exchange()
  env.Spam.enabled=false
  expect(false,"toggle off")
  env.Spam.enabled=true
  exchange()
  -- No overlap: 10 studs of free travel after both players' 9-stud ranges.
  world.GameBallTarget=0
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
  world.GameBallTarget=0
  expect(false,"reset ends ranged clash")
  now=now+0.06
  world.GameBallTarget,world.LastParryBy,world.LastParryTarget=1,2,1
  world.LastParryAt,s.serverTime,s.receivedAt,s.receivedAtServer=now-0.04,now-0.03,now,now
  s.targetId,s.direction,s.position=1,vec(-1),vec(11)
  f.blockedFlight,ap.simpleLatched=nil,false
  expect(false,"unconfirmed ranged approach cannot start spam")
  f.blockedFlight,ap.simpleLatched=s.flightId,true
  expect(false,"original entry rejects opening pair")
  env.CONFIG.apPrecision=100
  other.AssemblyLinearVelocity=vec(0)
  f.latestParry.stamp=world.LastParryAt-0.03
  s.position=vec(8)
  expect(true,"original entry accepts confirmed inbound return")
  world.GameBallTarget=0
  expect(false,"clear ranged exchange before raid")
  -- Repeated pressure cycles with alternating targets and real heartbeat batches.
  env.CONFIG.clickMethod="Nativo"
  g.ballWindow=function() return 0.08 end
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
    local previous=a.token
    local ok,err=coroutine.resume(worker,0.01)
    assert(ok,err)
    if a.token==previous then continuous=false end
    a.Cooldown,a.PendingPredictUntil=0.08,now+0.08
  end
  check(continuous,"24 successive close returns across changing flights")
  a.Cooldown,a.PendingPredictUntil=0,nil
  world.GameBallTarget=0
  expect(false,"end simulated rally")
  -- The dump reduces the native defense window to zero after 22 seconds.
  -- AS must retain its ball-speed window, with every spatial/time gate enabled.
  local previousMode, previousCpf = env.CONFIG.spamMode, env.CONFIG.spamCpf
  local oldWindow, oldNative = g.ballWindow, g.deflectWindow
  local source = read(root.."modules/gameinfo.luau"):match("(function Game.ballWindow.-)function Game.deflectWindow")
  env.T={BaseSpeed=16,MaxSpeed=600}
  assert(load(source,"ball-speed-window","t",env))()
  local speedWindow = g.ballWindow
  local nativeReads=0
  for _,span in ipairs({10,22}) do
    g.ballWindow=oldWindow
    exchange()
    env.CONFIG.spamMode,env.CONFIG.spamCpf="CPF",1
    world.GameBallTarget=0
    expect(false,"reset before long rally")
    other.Position=vec(span)
    g.ballWindow=speedWindow
    local start, stable, admitted = now, true, env.S.spamCalls
    g.deflectWindow=function(speed)
      nativeReads=nativeReads+1
      local value=math.max(g.ballWindow(speed),0.32)
      value=value+(0.08-value)*env.clamp((now-start-2)/13,0,1)
      return value*(1-env.clamp((now-start-15)/7,0,1))
    end
    for i=1,3*60*60*60 do
      now=now+1/60
      local incoming=i%2==1
      f.previousParry=f.latestParry
      s.flightId,s.targetId=i+1000,incoming and 1 or 2
      s.serverTime,s.receivedAt,s.receivedAtServer=now-0.003,now,now
      s.position,s.previousPosition,s.direction=vec(incoming and 6 or span-6),nil,vec(incoming and -1 or 1)
      s.speed=60+(i%900)
      world.GameBallFlight,world.GameBallTarget=s.flightId,s.targetId
      world.LastParryAt,world.LastParryBy,world.LastParryTarget=now-0.004,incoming and 2 or 1,s.targetId
      f.latestParry={stamp=world.LastParryAt,by=world.LastParryBy,target=s.targetId}
      if i==1 then f.previousParry={stamp=world.LastParryAt-0.05,by=1,target=2} end
      f.blockedFlight,ap.simpleLatched=s.flightId,incoming
      local ok,err=coroutine.resume(worker,1/60)
      assert(ok,err)
      if env.Spam.opponentId~=2 then stable=false break end
    end
    check(stable and env.S.spamCalls-admitted==3*60*60*60,"three simulated hours with all gates enabled at span "..span)
    check(env.D.spamMarginMs>0,"positive travel margin at span "..span)
    world.GameBallTarget=0
    expect(false,"end long simulated rally")
    env.CONFIG.spamMode,env.CONFIG.spamCpf=previousMode,previousCpf
  end
  check(nativeReads==0,"AS never reads the clash-pressure window")
  g.ballWindow,g.deflectWindow=oldWindow,oldNative
  env.CONFIG.clickMethod="Nativo"
  local normalDeflect=a.Deflect
  local function interrupt(change,label,expected)
    exchange()
    local n=0
    function a:Deflect()
      n=n+1
      normalDeflect(self)
      if n==1 then change() end
    end
    now=now+0.02
    assert(coroutine.resume(worker,0.01))
    check(n==(expected or 1),label.." / "..n.." calls")
    a.Deflect=normalDeflect
  end
  interrupt(function()
    world.LastParryBy,world.LastParryTarget=2,3
  end,"opponent passes to third before target replication")
  interrupt(function()
    world.aimOverride=third
    world.GameBallTarget=3
    world.LastParryBy,world.LastParryTarget=2,3
  end,"both cameras on third cannot inherit opponent pass")
  world.aimOverride=nil
  interrupt(function()
    s.targetId=3
    env.Spam.packetGate(s)
  end,"packet before target attribute interrupts batch")
  interrupt(function()
    world.remoteOverride=me
    remote.LookVector=vec(1)
  end,"native remote selection wins behind camera",10)
  remote.LookVector=vec(-1)
  world.remoteOverride=nil
  interrupt(function() cap=1 end,"spam uses last available slot",10)
  cap=50
  interrupt(function() world.LastParryBy=3 end,"isolated sender cannot cancel",10)
  world.LastParryBy=1
  interrupt(function() world.LastParryTarget=3 end,"new destination ends exchange before sender changes")
  check(not env.Spam.state.allowed and not env.Spam.opponentId and not env.Spam.clash,"partial redirect releases AP immediately")
  world.LastParryBy,world.LastParryAt=2,now
  env.Spam.viewGate()
  check(not env.Spam.opponentId,"third-party pass confirmed after destination")
  do
    exchange()
    local reported=s.flightId+1
    world.GameBallFlight=reported
    world.remoteOverride=third
    env.Spam.remoteViewChanged()
    assert(not env.Spam.opponentId)
    world.remoteOverride=nil
    s.flightId,s.targetId,world.GameBallTarget=reported,1,1
    s.position,s.direction=vec(6),vec(-1)
    now=now+0.01
    world.LastParryBy,world.LastParryTarget,world.LastParryAt=2,1,now-0.004
    s.serverTime,s.receivedAt,s.receivedAtServer=now,now,now
    f.blockedFlight,ap.simpleLatched=reported,true
    local accepted,why=env.Spam.checkExchange(a,world.LastParryAt)
    assert(accepted,tostring(why))
    expect(true,"fresh AP-confirmed return survives early flight replication")
  end
  do
    exchange()
    roster[3]=nil
    world.aimOverride,world.remoteOverride=third,third
    expect(true,"duel ignores both camera selectors")
    roster[3]=third
    expect(false,"third player restores camera checks")
    world.aimOverride,world.remoteOverride=nil,nil
    exchange()
    s.position,s.previousPosition,s.direction,s.sampleInterval=vec(22),vec(21),vec(1),0.02
    s.speed=600
    env.Spam.packetGate(s)
    check(env.Spam.opponentId==2,"outward motion alone must not cancel an active exchange")
  end
  interrupt(function()
    cross.Position=vec(40)
    env.Spam.darkPlayers[third]=true
    env.Spam.recheck()
  end,"distant Dark cuts even before camera selector updates")
  check(not env.Spam.opponentId and env.D.lastSpamExit=="third-range","distance confirmed on Dark callback")
  third.IsCloaked=true
  exchange()
  expect(true,"cloaked Dark does not steal aim")
  third.IsCloaked=nil
  env.Spam.darkPlayers[third]=nil
  interrupt(function() world.aimOverride=third end,"distant camera selection cuts batch")
  world.aimOverride=nil
  interrupt(function() third.DarkSealed=true cross.Position=vec(40) end,"distant Dark cuts the batch")
  third.DarkSealed=false
  cross.Position=vec(6,3)
  expect(false,"Dark release does not rearm")
  interrupt(function() ap.pull={} ap.pendingPull=function() return true end end,"pull cuts the batch")
  ap.pull=nil
  ap.pendingPull=no
  expect(false,"pull release does not rearm")
  interrupt(function() other.AssemblyLinearVelocity=vec(120) end,"remote dash interrupts batch")
  interrupt(function() other.Position=vec(38) end,"separation interrupts batch")
  interrupt(function() world.CurrentCamera.CFrame={Position=vec(16),LookVector=vec(-1)} end,"turn blocks next click before deferred signal")
  world.CurrentCamera.CFrame=camera
  interrupt(function() world.aimOverride=third end,"changed local selector cuts batch even with identical camera and pair positions")
  world.aimOverride=nil
  interrupt(function() world.remoteOverride=third end,"changed remote selector cuts batch even with identical CamCFrame")
  world.remoteOverride=nil
  interrupt(function() remote={Position=vec(10),LookVector=vec(1)} end,"remote target change before deferred signal")
  remote={Position=vec(10),LookVector=vec(-1)}
  interrupt(function() world.GameBallTarget=3 end,"redirect without local aim blocks second click")
  world.GameBallTarget=0
  expect(false,"clear redirected pair")
  cross.Position=vec(40)
  interrupt(function() world.GameBallTarget=3 end,"distant third blocks second request")
  cross.Position=vec(6,3)
  interrupt(function() world.BallData.Frozen=true end,"freeze blocks second request")
  world.BallData.Frozen=false
  savedBall=ball
  interrupt(function() ball=nil end,"ball removal blocks second request")
  ball=savedBall
  interrupt(function() g.liveOpponent=no end,"dead opponent blocks second request")
  g.liveOpponent=live
  interrupt(function() cap=0 end,"capacity checked for each request")
  cap=50
  world.GameBallTarget=0
  expect(false,"clear active exchange")
  exchange()
  env.CONFIG.clickMethod="Button"
  local prev=a.token
  local buttonCalls=0
  g.rp7Click=function()
    buttonCalls=buttonCalls+1
    world.aimOverride=third
    env.Spam.boundWho=them
    env.Spam.localViewChanged()
    return false
  end
  now=now+0.02
  assert(coroutine.resume(worker,0.01))
  check(buttonCalls==1 and prev==a.token and not env.Spam.opponentId,"camera exit cancels fallback and remaining batch")
  world.aimOverride=nil
  env.CONFIG.clickMethod="Nativo"
  exchange()
  env.CONFIG.clickMethod="Button"
  prev=a.token
  g.rp7Click=function() ball=nil return false end
  now=now+0.02
  assert(coroutine.resume(worker,0.01))
  check(prev==a.token,"button fallback checks ball again")
  ball={}
  expect(false,"replacement after missing ball confirms removal")
  env.CONFIG.clickMethod="Nativo"
  do
    now=now+1
    env.CONFIG.targetPredictionMaxAge=0.1
    g.ballWindow=function() return 0.4 end
    s.sampleInterval=0.02
    g.nativePressGate=no
    world.GameBallTarget,world.LastParryBy,world.LastParryTarget=2,1,2
    world.LastParryAt,s.serverTime,s.receivedAt=now-0.04,now-0.03,now
    s.targetId,s.position,s.previousPosition,s.direction,s.speed=2,vec(10),vec(8),vec(1),100
    own.Position,other.Position=vec(0),vec(20)
    own.AssemblyLinearVelocity,other.AssemblyLinearVelocity=vec(0),vec(0)
    local hint={evidence="BlockStart",by=2,target=1,flight=s.flightId,at=now,track={IsPlaying=true}}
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
    check(calls==before+1 and hint.sent and env.Spam.opponentId==2 and env.Spam.openingBlock==hint,"BlockStart plus distance and aim activates before target change / "..tostring(env.D.spamGateReason))
    before=calls
    preview("no duplicate animation press")
    expect(true,"block opening allows burst before parry animation")
    hint.track.IsPlaying=false
    expect(false,"cancelled opening stops burst before another click")
    now=now+0.05
    s.flightId=s.flightId+1
    world.GameBallFlight=s.flightId
    world.LastParryAt,s.serverTime,s.receivedAt=now-0.04,now-0.03,now
    hint={evidence="BlockStart",by=2,target=1,flight=s.flightId,at=now,track={IsPlaying=true}}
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
    check(clicks==1 and hint.sent and calls==before+10,"async button pending counts once without native fallback")
    check(env.Spam.opponentId==2 and env.Spam.openingBlock==hint,"async block also opens tracked exchange")
    now=now+0.02
    s.flightId,s.targetId,s.serverTime,s.receivedAt=s.flightId+1,1,now,now
    world.GameBallFlight,world.GameBallTarget=s.flightId,1
    world.LastParryBy,world.LastParryTarget,world.LastParryAt=2,1,now-0.005
    hint.track.IsPlaying=false
    check(env.Spam.authorize(a) and not env.Spam.openingBlock,"confirmed return continues after BlockStart stops")
    env.Spam.stopExchange("test-end")
    env.Spam.state.pendingButton=nil
    env.CONFIG.clickMethod="Nativo"
    ap.hint=nil
  end
  do
    local grinch,bossPart=actor(-9001,10)
    grinch.IsGrinchBoss,grinch.PlayerTeam=true,"Grinch"
    local live,data=g.liveOpponent,g.getData
    g.liveOpponent=function(id,who)
      if id==grinch.UserId then return grinch,bossPart end
      return live(id,who)
    end
    g.getData=function(who,key,...)
      if who==grinch and key=="CamCFrame" then return nil end
      return data(who,key,...)
    end
    now=now+1
    s.flightId,s.targetId,s.serverTime,s.receivedAt,s.receivedAtServer=200,grinch.UserId,now-0.01,now,now
    world.GameBallFlight,world.GameBallTarget=200,grinch.UserId
    world.LastParryAt,world.LastParryBy,world.LastParryTarget=now-0.02,1,grinch.UserId
    f.previousParry={by=grinch.UserId,target=1,stamp=now-0.07}
    f.latestParry={by=1,target=grinch.UserId,stamp=now-0.02}
    s.position,s.direction,s.speed,s.previousPosition=vec(6),vec(1),100,nil
    own.Position=vec(0)
    expect(true,"Grinch outside client roster without camera")
    check(env.Spam.opponentId==grinch.UserId,"negative boss ID tracked")
    now=now+0.03
    s.flightId,s.targetId,s.direction,s.serverTime,s.receivedAt=201,1,vec(-1),now,now
    world.GameBallFlight,world.GameBallTarget=201,1
    world.LastParryAt,world.LastParryBy,world.LastParryTarget=now-0.01,grinch.UserId,1
    expect(true,"Grinch returns to local player")
    world.GameBallTarget,world.LastParryTarget=3,3
    expect(false,"Grinch redirects to another hero")
    g.liveOpponent,g.getData=live,data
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

count=count+dofile("tests/exodus_rp7_interface.lua")
print(("Exodus RP7: %d checks passed"):format(count))



