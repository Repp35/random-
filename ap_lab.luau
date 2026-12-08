-- [[ Auto Parry Lab ]]

-- tuning
local CONFIG = {
  clickCps = 500,
  matchGap = 1 / 500,
  trainGap = 0.03,
  matchAge = 0.5,
  trainAge = 0.6,
  step = 1 / 128,
  radius = 8.5,
  maxRadius = 16,
  rallyAge = 2,
  apWindowFactor = 0.4,
  spamCooldownSlow = 0.450,
  spamCooldownFast = 0.2,
  clashRecent = 0.7,
  clashTargetAge = 1.75,
  clashPlayerDistance = 35,
}

-- helpers
local abs, min, max, clamp, floor, sqrt = math.abs, math.min, math.max, math.clamp, math.floor, math.sqrt
local clock, INF, ZERO = os.clock, math.huge, Vector3.zero
local function finite(n) return type(n) == "number" and n == n and abs(n) < INF end
local function vector(v) return typeof(v) == "Vector3" and finite(v.X) and finite(v.Y) and finite(v.Z) end
local function child(p, n) return p and p:FindFirstChild(n) end
local function path(p, s)
  for n in s:gmatch("[^/]+") do
    p = child(p, n)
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
  f.epoch, f.shots, f.rally, f.rallyAt, f.departed = f.epoch + 1, {}, nil, nil, nil
  f.reason = reason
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
  local t = f.departed and f.shot and now - f.shot.at
  f.rally = t and t > 0 and t <= CONFIG.rallyAge and t or nil
  f.rallyAt = f.rally and now or nil
  f.epoch, f.spent, f.shot, f.departed = f.epoch + 1, false, nil, nil
  return true
end
local function accept(f, s, now, server, maxAge)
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
  local age = server - s.serverTime
  local old = f.sample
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
      local d = (s.seq - f.seq) % 65536
      if d == 0 or d > 32768 then
        return false, "order"
      end
    end
  elseif old and s.serverTime == old.serverTime then
    return false, "order"
  end
  s = table.clone(s)
  s.receivedAt = now
  f.sample, f.seq = s, s.seq or f.seq
  f.cache = nil
  return true
end
local function reserve(f, now, stamp)
  local shot = { at = now, stamp = stamp, epoch = f.epoch }
  f.shot, f.spent = shot, true
  local q = f.shots
  while q[1] and now - q[1].at > 2 do
    table.remove(q, 1)
  end
  q[#q + 1] = shot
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
  local q = f.shots
  local selected
  for i = #q, 1, -1 do
    local s = q[i]
    if now - s.at <= 2 and (stamp and s.stamp <= stamp + 0.02 or not stamp and not s.confirmed) then
      selected = s
      if stamp then
        break
      end
    end
  end
  if selected and not selected.confirmed then
    selected.confirmed = true
    return true
  end
  return false
end

-- A positive local cooldown is still cancellable during the parry window.
local function localCooldown(a, now)
  local remaining = finite(a.Cooldown) and max(0, a.Cooldown) or 0
  if finite(a.HeldServerCooldown) and finite(a.HeldServerCooldownAt) then
    remaining = max(remaining, a.HeldServerCooldown - max(0, now - a.HeldServerCooldownAt))
  end
  return remaining
end
local function cooldownInterval(state, remaining, now)
  if not finite(remaining) then
    return
  end
  if remaining > 0 then
    state.cooldownAt = state.cooldownAt or now
  else
    state.cooldownAt = nil
  end
  return remaining > 0
end
local function returnFlight(f, old, s, id)
  -- A complete close rally can fit between two snapshots/attribute updates.
  if not old or old.targetId ~= id or s.targetId ~= id
    or s.serverTime <= old.serverTime or not finite(old.flightTime) or not finite(s.flightTime)
    or s.flightTime >= old.flightTime - 0.0001 then
    return false
  end
  f.epoch, f.spent, f.shot, f.cache = f.epoch + 1, false, nil, nil
  return true
end
local function pressDecision(cooldown, fresh, incoming, usable, impact, lead)
  if not fresh then
    return "wait", "snapshot-gap"
  end
  if not usable then
    return "wait", "ball-unavailable"
  end
  -- Deflect queues presses during cooldown. Only a ready ability opens a
  -- new window; check that window before allowing the next native call.
  if cooldown > 0 then
    return "queue"
  end
  if incoming and impact ~= nil and impact <= lead then
    return "press"
  end
  return "stop", "unsafe-new-window"
end
local function recover(f, g, a, now, w, padding)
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
      local shot = f.shot
      g.started = press > -INF and press <= now and max(press, now - 2) or (shot and shot.at or now)
      -- The server can add 150 ms for a new player. Allow the round trip
      -- and any native prediction hold to settle before declaring a miss.
      g.deadline = g.started + w + 0.15 + padding
    end
    g.deadline = max(g.deadline, pending + padding, predicted)
  end
  local missed = cd > 0 and now >= (g.deadline or INF) and not g.miss
  if missed then
    g.miss = true
  end
  local blocked = g.miss == true and (cd > 0 or max(pending, predicted) > now)
  local shot = f.shot
  local rearmed = false
  local nextAt
  if f.spent and shot and not shot.confirmed then
    local expires = max(shot.expires or (shot.at + w + 0.15 + padding), pending + padding, predicted)
    if now >= expires and cd <= 0 then
      release(f, shot)
      f.epoch, f.cache = f.epoch + 1, nil
      rearmed = true
    else
      nextAt = expires > now and expires or now + cd
    end
  end
  if cd <= 0 and not blocked then
    g.started, g.deadline, g.miss = nil, nil, nil
    g.rescueAttempted = nil
  elseif g.deadline and g.deadline > now then
    nextAt = min(nextAt or INF, g.deadline)
  end
  if blocked then
    nextAt = max(now + cd, pending + padding, predicted)
  end
  return blocked, nextAt, missed, rearmed
end

-- prediction
local function contact(a, b, r2)
  local c = a:Dot(a) - r2
  if c <= 0 then
    return 0
  end
  local d = b - a
  local aa, ab = d:Dot(d), a:Dot(d)
  if aa < 1e-12 or ab >= 0 then
    return
  end
  local disc = ab * ab - aa * c
  if disc < 0 then
    return
  end
  local t = (-ab - sqrt(disc)) / aa
  if t >= 0 and t <= 1 then
    return t
  end
end
local function motion(s)
  return {
    p = s.position,
    d = s.direction.Magnitude > 0.01 and s.direction.Unit or Vector3.new(0, 0, 1),
    speed = s.speed,
    accel = s.accel,
    cap = max(s.maxSpeed, s.speed),
    curve = s.curveTime,
    curveMax = s.curveTimeMax,
    axis = s.curveAxis,
    flight = s.flightTime or INF,
    bounces = s.grace and 0 or s.bouncesLeft or 0,
    grace = s.grace,
    oldGrace = s.oldGrace,
    possessed = s.possessed,
    feel = not s.noSpeedFeel,
  }
end
local function step(q, dt, goal, h)
  local old = q.p
  local offset = goal - old
  local distance = offset.Magnitude
  local toward = distance > 0.01 and offset / distance or q.d
  local free = q.possessed and not q.grace
  local feelDistance = distance
  if free then
    feelDistance = nil
  end
  local travel = q.speed * h.feel(feelDistance, h.kill, q.flight, q.speed, q.feel) * dt
  local p
  if free then
    p = old + q.d * travel
  elseif q.grace then
    p = q.oldGrace and old:Lerp(goal, min(dt * 6, 1)) or (distance <= travel and goal or old + toward * travel)
  else
    local d, axis = h.steer(q.d, toward, q.curveMax > 0 and clamp(q.curve / q.curveMax, 0, 1) or 1, q.axis)
    q.axis = axis
    d = h.descent(d, toward)
    if q.bounces > 0 then
      local bounced
      p, bounced = h.bounce(old, d, travel, goal, h.kill)
      if bounced then
        q.bounces, q.d, q.axis, q.curve = q.bounces - 1, bounced, nil, 0
        q.curveMax = h.curve(p, goal, q.speed)
      end
    else
      p = old + d * travel
    end
  end
  if p.Y < 0 then
    p = Vector3.new(p.X, 0, p.Z)
  end
  p = h.bounds(p, goal)
  if not q.grace then
    local d = p - old
    local n = d:Dot(d)
    local nearest = n > 1e-12 and old + d * clamp((goal - old):Dot(d) / n, 0, 1) or old
    local v = nearest - goal
    if v:Dot(v) <= h.kill2 then
      p = nearest
    end
  end
  q.p, q.speed, q.curve, q.flight = p, clamp(q.speed + q.accel * dt, 0, q.cap), min(q.curve + dt, q.curveMax), q.flight + dt
  return old, p
end
local function predict(f, age, own, vel, radius, horizon, h)
  local s = f.sample
  age, horizon = clamp(age, 0, 1), clamp(horizon, 0, 1)
  local r2 = radius * radius
  if s.training then
    local p = s.position + s.velocity * age - own
    local d = (s.velocity - vel) * horizon
    local hit = contact(p, p + d, r2)
    return hit and hit * horizon
  end
  local count = floor(age / CONFIG.step)
  local c = f.cache
  local q, i
  if c and c.root == own and c.helpers == h and c.count <= count then
    q, i = table.clone(c.state), c.count
  else
    q, i = motion(s), 0
  end
  while i < count do
    step(q, CONFIG.step, own, h)
    i = i + 1
  end
  if count > 0 and (not c or c.root ~= own or c.helpers ~= h or c.count ~= count) then
    f.cache = { root = own, helpers = h, count = count, state = table.clone(q) }
  end
  local remainder = age - count * CONFIG.step
  if remainder > 0.0001 then
    step(q, remainder, own, h)
  end
  local delta = q.p - own
  if delta:Dot(delta) <= r2 then
    return 0
  end
  local t, startRoot = 0, own
  while t < horizon - 0.000001 do
    local dt = min(CONFIG.step, horizon - t)
    local endRoot = own + vel * min(t + dt, 0.12)
    local a, b = step(q, dt, endRoot, h)
    local hit = contact(a - startRoot, b - endRoot, r2)
    if hit then
      return t + dt * hit
    end
    t, startRoot = t + dt, endRoot
  end
end

-- tests
if ... == "__AP_TEST__" then
  return { feed = feed, reset = reset, color = color, accept = accept, contact = contact, predict = predict, step = step,
    reserve = reserve, confirm = confirm, recover = recover, localCooldown = localCooldown,
    cooldownInterval = cooldownInterval, returnFlight = returnFlight, pressDecision = pressDecision }
end

-- state
local Players, RS, Run, UIS, Chat, Tags =
  game:GetService("Players"),
  game:GetService("ReplicatedStorage"),
  game:GetService("RunService"),
  game:GetService("UserInputService"),
  game:GetService("TextChatService"),
  game:GetService("CollectionService")
local player = assert(Players.LocalPlayer, "Execute no cliente")
local uid = player.UserId
local env = _G
local executorEnvironment = false
if type(getgenv) == "function" then
  local ok, value = pcall(getgenv)
  if ok and type(value) == "table" then
    env, executorEnvironment = value, true
  end
end

-- access
local accessState = { mode = "checking", binding = "none" }
do
  local USERS = {
    "Renannnhh",
    "Charlin_alemanha",
    "Nixon1_l",
    "Naosonixo1_l",
    "xXdemesquitaXx",
    "KGie2tn236h00ZN",
  }
  local FILE = "AutoParryLab_access.json"
  local IP_URL = "https://api.ipify.org?format=json"
  local Http = game:GetService("HttpService")
  local readLocal = env.readfile or readfile
  local writeLocal = env.writefile or writefile
  local requestHttp = env.request or env.http_request or request or http_request
  if type(requestHttp) ~= "function" then
    local provider = env.syn or syn
    requestHttp = type(provider) == "table" and provider.request or nil
  end
  local identify = env.identifyexecutor or env.getexecutorname or identifyexecutor or getexecutorname
  local identified, executorName = false, nil
  if type(identify) == "function" then
    identified, executorName = pcall(identify)
  end
  local httpCapable = type(requestHttp) == "function"
  if not httpCapable then
    local ok, method = pcall(function() return game.HttpGet end)
    httpCapable = ok and type(method) == "function"
  end
  if not executorEnvironment or not identified or type(executorName) ~= "string" or not executorName:find("%S") or type(readLocal) ~= "function" or type(writeLocal) ~= "function" or not httpCapable then
    warn("[Auto Parry] Execucao encerrada: ambiente incompativel.")
    return
  end
  local function ipv4(value)
    if type(value) ~= "string" then
      return
    end
    local a, b, c, d = value:match("^%s*(%d+)%.(%d+)%.(%d+)%.(%d+)%s*$")
    if not a then
      return
    end
    a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
    if a > 255 or b > 255 or c > 255 or d > 255 then
      return
    end
    return string.format("%d.%d.%d.%d", a, b, c, d)
  end
  local function publicIP()
    local body
    if type(requestHttp) == "function" then
      local ok, response = pcall(requestHttp, { Url = IP_URL, Method = "GET" })
      if ok and type(response) == "table" then
        local status = response.StatusCode or response.Status
        if type(status) == "number" and status >= 200 and status < 300 then
          body = response.Body
        end
      end
    end
    if type(body) ~= "string" then
      local ok, response = pcall(function() return game:HttpGet(IP_URL) end)
      if ok then
        body = response
      end
    end
    if type(body) ~= "string" or #body > 4096 then
      return
    end
    local ok, data = pcall(Http.JSONDecode, Http, body)
    return ipv4(ok and type(data) == "table" and data.ip or body)
  end
  local function readBinding()
    if type(readLocal) ~= "function" then
      return
    end
    local ok, raw = pcall(readLocal, FILE)
    if not ok or type(raw) ~= "string" or #raw > 4096 then
      return
    end
    local decoded, record = pcall(Http.JSONDecode, Http, raw)
    if not decoded or type(record) ~= "table" or record.version ~= 1 then
      return
    end
    local index, owner = record.allowedIndex, record.ownerUserId
    if not finite(index) or index % 1 ~= 0 or not USERS[index] or not finite(owner) or owner % 1 ~= 0 or owner <= 0 then
      return
    end
    record.ip = ipv4(record.ip)
    return record.ip and record or nil
  end
  local index
  for i, name in ipairs(USERS) do
    if string.lower(player.Name) == string.lower(name) then
      index = i
      break
    end
  end
  if index then
    accessState.mode, accessState.binding = "account", "pending"
    task.spawn(function()
      local ok, saved = pcall(function()
        local ip = publicIP()
        if not ip then
          return false
        end
        local record = { version = 1, allowedIndex = index, ownerUserId = uid, ip = ip }
        writeLocal(FILE, Http:JSONEncode(record))
        local verified = readBinding()
        return verified ~= nil and verified.allowedIndex == index and verified.ownerUserId == uid and verified.ip == ip
      end)
      accessState.binding = ok and saved and "saved" or "unavailable"
    end)
  else
    local record = readBinding()
    if not record then
      warn("[Auto Parry] Acesso negado: execute primeiro uma conta liberada neste aparelho.")
      return
    end
    local ok, owner = pcall(Players.GetUserIdFromNameAsync, Players, USERS[record.allowedIndex])
    if not ok or owner ~= record.ownerUserId then
      warn("[Auto Parry] Acesso negado: vinculo local invalido.")
      return
    end
    local ip = publicIP()
    if not ip or ip ~= record.ip then
      warn("[Auto Parry] Acesso negado: a rede nao corresponde ao vinculo local.")
      return
    end
    accessState.mode, accessState.binding = "local-ip", "verified"
  end
end

-- runtime
if type(env.AutoParryLabStop) == "function" then
  pcall(env.AutoParryLabStop)
end
local running, busy, pending = true, false, false
local connections, bindings = {}, {}
local wake, bindReaders, statsFunction, stop
local queuedWake = false
local D = { version = "7.12-HookedDeflect-500cps", phase = "loading", modules = {}, matchReady = false, trainingReady = false }
D.access = accessState
env.AutoParryLabDiagnostics = D
local S = {
  packets = 0,
  rejectedPackets = 0,
  duplicatePackets = 0,
  calls = 0,
  spamCalls = 0,
  spamStops = 0,
  manualCalls = 0,
  confirmations = 0,
  misses = 0,
  errors = 0,
  newFlights = 0,
  flightResets = 0,
  lockouts = 0,
  transportErrors = 0,
  evaluations = 0,
  maxCps = 0,
  lastIntervalMs = 0,
}

local sources, accepted = {}, {}
local match = feed()
local feeds = setmetatable({}, { __mode = "k" })
local areas = {}
local M, H, mode, area, active, root = {}, nil, nil, nil, nil, nil
local T = {
  Tag = "TrainingArea",
  DeflectDistance = 8.5,
  DefaultCpsLimit = 16,
  MissCooldown = 1.45,
  BaseSpeed = 16,
  MaxSpeed = 600,
  WindowSlow = 0.85,
  WindowFast = 0.2,
}
local ping, jitter, frame = 0, 0, 1 / 60
local lastPing, lastMaintenance, nextLoad = -INF, -INF, 0
local loading = false
local lockout, trainPending = 0, 0
local ball, lastHistory, lastManual, lastAbility, lastParry, lastManualClick
local timer, timerAt = nil, INF
local lastEval, lastSample, lastEpoch = -INF, nil, nil
local lastTarget
local minInterval, totalInterval, intervals = INF, 0, 0
local spam = { ability = nil, cooldownAt = nil, blocked = false }
local clash = { dirty = true, parryClock = -INF, nextResolve = 0 }
local guard = { recovery = {}, active = {}, hooks = {} }
local deflectHooks, deflectFunctionHooks = {}, {}
local hookDeflectFunction = env.hookfunction or env.hookfunc or hookfunction or hookfunc
local pressure = {}

-- diagnostics
local function server() return workspace:GetServerTimeNow() end
local trace, traceIndex = {}, 0
local function log(kind, detail)
  traceIndex = traceIndex + 1
  trace[(traceIndex - 1) % 160 + 1] = { at = clock(), kind = kind, detail = detail }
end
local lastErrorAt = -INF
local function report(e)
  S.errors = S.errors + 1
  local detail = tostring(e)
  local now = clock()
  if detail ~= D.lastError or now - lastErrorAt >= 1 then
    log("error", detail)
    lastErrorAt = now
  end
  D.lastError = detail
end
local function track(c)
  connections[c] = true
  return c
end
local function untrack(c)
  if c then
    connections[c] = nil
    c:Disconnect()
  end
end
local function bind(key, object, signal, callback)
  local old = bindings[key]
  if old and old.object == object then
    return
  end
  if old then
    untrack(old.connection)
    bindings[key] = nil
  end
  if object and signal then
    bindings[key] = { object = object, connection = track(signal:Connect(callback)) }
  end
end

local function queueWake()
  if not running or queuedWake then
    return
  end
  queuedWake = true
  task.defer(function()
    if queuedWake and running then
      queuedWake = false
      wake()
    end
  end)
end
local function invalidateClash()
  clash.dirty = true
  wake()
end

-- scheduling
local function cancel()
  if timer then
    pcall(task.cancel, timer)
  end
  timer, timerAt = nil, INF
end
local function schedule(at)
  if not running or not finite(at) or (timer and timerAt <= at + 0.0005) then
    return
  end
  cancel()
  timerAt = at
  timer = task.delay(max(0, at - clock()), function()
    timer, timerAt = nil, INF
    if running then
      lastEval = -INF
      wake()
    end
  end)
end
stop = function()
  if not running then
    return
  end
  running, queuedWake = false, false
  D.spamming = false
  cancel()
  for a, hook in pairs(guard.hooks) do
    if a[hook.method] == hook.wrapper then
      a[hook.method] = hook.original
    end
    if hook.tickWrapper and a.OnClientTick == hook.tickWrapper then
      a.OnClientTick = hook.tickOriginal
    end
  end
  table.clear(guard.hooks)
  for a, hook in pairs(deflectHooks) do
    if a.Deflect == hook.replacement then
      a.Deflect = hook.original
    end
  end
  table.clear(deflectHooks)
  for target, hook in pairs(deflectFunctionHooks) do
    hook.active = false
    local ok, err = pcall(hookDeflectFunction, target, hook.original)
    if not ok then
      D.deflectHookRestoreError = tostring(err)
    end
  end
  table.clear(deflectFunctionHooks)
  for c in pairs(connections) do
    c:Disconnect()
  end
  table.clear(connections)
  table.clear(bindings)
  D.ready, D.phase = false, "stopped"
  if env.AutoParryLabStop == stop then
    env.AutoParryLabStop = nil
  end
  if env.AutoParryLabStats == statsFunction then
    env.AutoParryLabStats = nil
  end
end

-- limits
local function budget() return { q = {}, head = 1, tail = 0, last = -INF } end
local budgets = { match = budget(), training = budget() }
local function prune(b, now)
  while b.head <= b.tail and now - b.q[b.head] > 1.000001 do
    b.q[b.head] = nil
    b.head = b.head + 1
  end
  if b.head > b.tail then
    b.head, b.tail = 1, 0
  elseif b.head > 128 then
    local n = b.tail - b.head + 1
    table.move(b.q, b.head, b.tail, 1, b.q)
    for i = n + 1, b.tail do
      b.q[i] = nil
    end
    b.head, b.tail = 1, n
  end
  return b.tail - b.head + 1
end
local function ready(b, now, limit, gap)
  local n = prune(b, now)
  if limit <= 0 then
    return INF
  end
  return max(now, b.last + gap, n >= limit and b.q[b.tail - limit + 1] + 1.000002 or -INF)
end
local function record(b, now, manual)
  if now < b.last then
    return
  end
  if not manual and b.last > -INF then
    local dt = now - b.last
    S.lastIntervalMs = dt * 1000
    minInterval, totalInterval, intervals = min(minInterval, dt), totalInterval + dt, intervals + 1
  end
  prune(b, now)
  b.tail = b.tail + 1
  b.q[b.tail] = now
  b.last = now
  S.maxCps = max(S.maxCps, b.tail - b.head + 1)
end

-- training
local function ageLimit(m) return min(1, max(m == "training" and CONFIG.trainAge or CONFIG.matchAge, ping + jitter * 2 + 0.25)) end
local function trainingFeed(a)
  local f = feeds[a]
  if not f then
    f = feed()
    feeds[a] = f
  end
  return f
end
local function trainReset(f, reason, a)
  reset(f, reason)
  f.awaitSpawn = true
  S.flightResets = S.flightResets + 1
  if a == area then
    trainPending = 0
    lastEval = -INF
    cancel()
  end
end
local function expire(f, now, a)
  if f.sample and now - f.sample.receivedAt > ageLimit("training") then
    trainReset(f, "timeout", a)
  end
end

-- modules
local specs = {
  { "rep", "BallReplicator/BallReplicator", "BallReplicator", "Decode" },
  { "client", "ClientAbilities" },
  { "practice", "Gameplay/PracticeBot", false, "Find" },
  { "game", "Gameplay/GameBall", "GameBall", "GetKillDistance", "GetBaseSpeed", "GetMaxSpeed", "IsInClash", "GetClashMinWindow", "ApplyClashPressure" },
  { "data", "GameData", "GameData", "GetFallback" },
  { "deflect", "Abilities/DeflectAbility", false, "IsCloseRally" },
  { "vectors", "Vector3Utils", "Vector3Utils", "SteerDirection", "LimitDescent" },
  { "feel", "BallReplicator/BallSpeedFeel", false, "Multiplier" },
  { "bounds", "BallReplicator/BallBounds", false, "Clamp" },
  { "bounce", "BallReplicator/BallBounce", false, "Move", "CurveTime" },
  { "enum", "Enums/MatchStatus", "MatchStatus" },
  { "ballFeel", "BallReplicator/BallFeel", false, "TryPredictParry" },
  { "animation", "CAnimationManager", "CAnimationManager", "SendStatus" },
  { "bindables", "BindableManager", "BindableManager", "GetEvent" },
}

local function load(instance, s)
  if not instance or not instance:IsA("ModuleScript") then
    return nil, "missing"
  end
  local ok, v = pcall(require, instance)
  if not ok or type(v) ~= "table" then
    return nil, tostring(v)
  end
  if s[3] and type(v[s[3]]) == "table" then
    v = v[s[3]]
  end
  for i = 4, #s do
    if type(v[s[i]]) ~= "function" then
      return nil, "missing " .. s[i]
    end
  end
  return v
end
local function loadModules()
  local tr, e = load(path(RS, "Training/TrainingShared"), { "training", "", false, "InBox", "GetBlockWindow" })
  if tr then
    for k, v in pairs(tr) do
      T[k] = v
    end
  end
  D.modules.training = tr and "ready" or e
  local ts, shared = child(RS, "TS"), child(RS, "Shared")
  for _, s in ipairs(specs) do
    if not running then
      return
    end
    if not M[s[1]] then
      local v, why = load(path(ts, s[2]), s)
      if not v then
        v, why = load(path(shared, s[2]), s)
      end
      M[s[1]] = v
      D.modules[s[1]] = v and "ready" or why
    end
  end
  local missing = {}
  for _, k in ipairs({ "rep", "client", "game", "vectors", "feel", "bounds", "bounce", "ballFeel", "animation", "bindables", "deflect" }) do
    if not M[k] then
      missing[#missing + 1] = k
    end
  end
  if M.rep and type(M.rep.history) ~= "table" then
    missing[#missing + 1] = "history"
  end
  if M.client and type(M.client.Abilities) ~= "table" then
    missing[#missing + 1] = "Abilities"
  end
  D.missing = missing
  if #missing > 0 then
    D.matchPhase = "load-failed"
    return
  end
  M.baseSpeed, M.maxSpeed = M.game:GetBaseSpeed(), M.game:GetMaxSpeed()
  local k = M.game:GetKillDistance()
  H = {
    kill = k,
    kill2 = k * k,
    feel = M.feel.Multiplier,
    steer = function(...) return M.vectors:SteerDirection(...) end,
    descent = function(...) return M.vectors:LimitDescent(...) end,
    bounds = M.bounds.Clamp,
    bounce = M.bounce.Move,
    curve = M.bounce.CurveTime,
  }

  D.matchReady, D.matchPhase = true, "running"
end
local function requestModules()
  if not running or loading or D.matchReady or clock() < nextLoad then
    return
  end
  loading = true
  task.spawn(function()
    local ok, e = xpcall(loadModules, debug.traceback)
    loading = false
    nextLoad = clock() + 2
    if not running then
      return
    end
    if not ok then
      report(e)
    end
    if D.matchReady then
      bindReaders()
    end
    wake()
  end)
end

-- packets
local function data(obj, key, default)
  if M.data then
    return M.data:GetFallback(obj, key, default)
  end
  local v = obj:GetAttribute(key)
  if v == nil then
    return default
  end
  return v
end
local function acceptMatch(s, source)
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
  local stamp = server()
  local ok, why = accept(match, s, clock(), stamp, ageLimit("match"))
  if not ok then
    S.rejectedPackets = S.rejectedPackets + 1
    D.lastPacketRejection = why
    return false
  end
  D.packetAgeMs = (stamp - s.serverTime) * 1000
  S.packets = S.packets + 1
  accepted[source] = (accepted[source] or 0) + 1
  D.matchStateSource = source
  pressure:sample(match.sample, old)
  if returnFlight(match, old, match.sample, uid) then
    S.newFlights = S.newFlights + 1
    lastEval = -INF
    log("match-return", "snapshot flight reset")
  end
  return true
end
bindReaders = function()
  if not M.rep then
    return
  end
  guard:bind()
  local folder = child(RS, "Remotes")
  for _, name in ipairs({ "BallSyncData", "BallSnapshot" }) do
    local r = child(folder, name) or (name == "BallSyncData" and M.rep.remote or name == "BallSnapshot" and M.rep.snapshotRemote)
    if not remote(r) then
      r = nil
    end
    bind(name, r, r and r.OnClientEvent, function(packet)
      if not running then
        return
      end
      local ok, s = pcall(M.rep.Decode, M.rep, packet)
      if ok then
        if acceptMatch(s, name) then
          wake()
        end
      else
        report(s)
      end
    end)
  end
  local hits = path(RS, "TS/GeneratedNetworkRemotes/RE_" .. tostring(1.1338355046430509e76))
  hits = remote(hits) and hits or nil
  bind("clashEntryHits", hits, hits and hits.OnClientEvent, function(position, by)
    if running then
      pressure:hit(by)
      clash:hit(position, by, clock())
      queueWake()
    end
  end)
end

-- training-events
local function trainingState(a, pos, vel, stamp, target, goal, speed)
  if typeof(a) ~= "Instance" or not areas[a] or not vector(pos) or not vector(vel) then
    return
  end
  local f = trainingFeed(a)
  local now = clock()
  expire(f, now, a)
  local mag = vel.Magnitude
  S.trainingPacketsSeen = (S.trainingPacketsSeen or 0) + 1
  local ok, why = accept(f, {
    training = true,
    position = pos,
    velocity = vel,
    direction = mag > 0.001 and vel / mag or ZERO,
    serverTime = stamp,
    targetId = target or 0,
    speed = finite(speed) and speed or mag,
  }, now, server(), ageLimit("training"))
  if ok then
    S.packets = S.packets + 1
    if color(f, target == uid, now) then
      S.newFlights = S.newFlights + 1
      if a == area then
        trainPending = 0
        lastEval = -INF
      end
    end
  else
    S.rejectedPackets = S.rejectedPackets + 1
    D.lastPacketRejection = why
  end
  if a == area and ok then
    wake()
  end
end
local function trainingEvent(kind, a, owner)
  if kind == "Lockout" then
    lockout = clock() + (finite(a) and max(0, a) or T.MissCooldown)
    S.lockouts = S.lockouts + 1
  elseif kind == "Teleport" then
    lastEval = -INF
    cancel()
  elseif typeof(a) == "Instance" and areas[a] then
    local f = trainingFeed(a)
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
      trainReset(f, kind, a)
      log("training-reset", kind)
    elseif kind == "BallSpawn" then
      if not f.awaitSpawn then
        trainReset(f, kind, a)
      end
      f.awaitSpawn = false
      if a == area then
        trainPending = 0
        lastEval = -INF
        cancel()
      end
      log("training-spawn", f.epoch)
    end
  end
  wake()
end
local block, tap
local function bindTraining()
  local folder = path(RS, "Training/Remotes")
  local state, event = child(folder, "BallState"), child(folder, "Event")
  block = child(folder, "Block")
  tap = child(RS, "TouchTap")
  if not remote(state) then
    state = nil
  end
  if not remote(event) then
    event = nil
  end
  if bindings.trainState and bindings.trainState.object ~= state then
    feeds = setmetatable({}, { __mode = "k" })
    trainPending = 0
    active = nil
    lastEval = -INF
    cancel()
  end
  bind("trainState", state, state and state.OnClientEvent, trainingState)
  bind("trainEvent", event, event and event.OnClientEvent, trainingEvent)
  D.trainingReady = not not (state and event and remote(block))
  local miss = path(RS, "Remotes/BallMiss")
  if not remote(miss) then
    miss = nil
  end
  bind("miss", miss, miss and miss.OnClientEvent, function()
    if mode == "match" then
      S.misses = S.misses + 1
      match.spent = true
      wake()
    end
  end)
end

-- targeting
local function choose()
  local char = player.Character
  root = child(char, "HumanoidRootPart")
  local hum = char and char:FindFirstChildOfClass("Humanoid")
  if not root or not hum or hum.Health <= 0 then
    return
  end
  local lives = data(player, "Lives", 0)
  if finite(lives) and lives > 0 then
    if D.matchReady and workspace:GetAttribute("MatchStatus") == (M.enum and M.enum.InGame or 6) then
      return "match"
    end
    return
  end
  if not remote(block) then
    return
  end
  local p = root.Position
  for a in pairs(areas) do
    local z = path(a, "Areas/Zone")
    if z and z:IsA("BasePart") then
      local v = z.CFrame:PointToObjectSpace(p)
      local h = z.Size * 0.5
      if abs(v.X) <= h.X and abs(v.Y) <= h.Y and abs(v.Z) <= h.Z then
        return "training", a
      end
    end
  end
end
local function redColor(c) return abs(c.R - 202 / 255) <= 1 / 255 and abs(c.G - 56 / 255) <= 1 / 255 and abs(c.B - 30 / 255) <= 1 / 255 end
local function observeMatch()
  local target = workspace:GetAttribute("GameBallTarget")
  local red, visible
  local now = clock()
  local s = match.sample
  if target ~= lastTarget then
    lastTarget = target
    lastEval = -INF
    cancel()
  end
  if ball and ball.Parent and ball.Transparency < 1 then
    visible = redColor(ball.Color)
  end
  D.matchColor = visible == nil and "unavailable" or visible and "red" or "non-red"
  if finite(target) then
    red = target == uid
    D.matchTargetSource = "GameBallTarget"
  elseif visible ~= nil then
    red = visible
    D.matchTargetSource = "GameBall.Color"
  elseif s and now - s.receivedAt <= ageLimit("match") then
    red = s.targetId == uid
    D.matchTargetSource = "snapshot"
  end
  if red == false and match.red == true then
    local stamp = workspace:GetAttribute("LastParryAt")
    if not finite(stamp) or workspace:GetAttribute("LastParryBy") ~= uid then
      stamp = s and s.targetId == uid and s.serverTime or -INF
    end
    match.departureFloor = max(match.departureFloor or -INF, stamp)
  end
  if color(match, red, now) then
    S.newFlights = S.newFlights + 1
    lastEval = -INF
  end
  return red
end
local function readMatch()
  local b = child(workspace, "GameBall") or child(workspace.CurrentCamera, "GameBall")
  if b and not b:IsA("BasePart") then
    b = nil
  end
  if b ~= ball then
    if ball and not finite(workspace:GetAttribute("GameBallTarget")) then
      match = feed()
      lastHistory = nil
    end
    ball = b
    for _, k in ipairs({ "Color", "Transparency" }) do
      bind("ball" .. k, b, b and b:GetPropertyChangedSignal(k), function()
        if running then
          observeMatch()
          queueWake()
        end
      end)
    end
  end
  return observeMatch()
end

-- window
local function ability()
  local a = M.client and M.client.Abilities and M.client.Abilities[1]
  if type(a) == "table" and type(a.Deflect) == "function" then
    return a
  end
end
local function range()
  local r = player:GetAttribute("DeflectRange")
  r = finite(r) and clamp(r, CONFIG.radius, CONFIG.maxRadius) or CONFIG.radius
  if r > CONFIG.radius and M.deflect and M.deflect.IsCloseRally(player, r) then
    return CONFIG.radius
  end
  return r
end
local function window(s)
  if s.training then
    if type(T.GetBlockWindow) == "function" then
      return T.GetBlockWindow(s.speed)
    end
    return T.WindowSlow + (T.WindowFast - T.WindowSlow) * clamp((s.speed - T.BaseSpeed) / max(1, T.MaxSpeed - T.BaseSpeed), 0, 1)
  end
  local g = M.game
  local lo, hi = g:GetBaseSpeed(), g:GetMaxSpeed()
  local w = 0.85 - 0.65 * clamp((s.speed - lo) / max(hi - lo, 1), 0, 1)
  if g:IsInClash(player) then
    w = g:ApplyClashPressure(max(w, g:GetClashMinWindow(s.speed)), player)
  end
  return max(0, w)
end

function guard:padding()
  return ping * 2 + jitter * 2 + max(frame * 2, 0.035)
end
function guard:window()
  local speed = M.rep and M.rep.syncData and M.rep.syncData.Speed
  return window({ speed = finite(speed) and speed or (match.sample and match.sample.speed or M.baseSpeed or 16) })
end
function guard:reserve(at, stamp)
  local shot = reserve(match, at, stamp)
  shot.expires = at + self:window() + 0.15 + self:padding()
  return shot
end
function guard:blocked(now)
  local reason, nextAt
  if data(player, "AutoParry", false) == true then
    reason = "AutoParry"
  end
  for id, state in pairs(self.active) do
    if now >= state.untilAt then
      self.active[id] = nil
    else
      reason = reason or (id == 4 and "imune" or id == 19 and "deflexo feroz" or "deflexo calmo")
      nextAt = min(nextAt or INF, state.untilAt)
    end
  end
  D.abilityPause = reason
  return reason ~= nil, nextAt
end
function guard:bind()
  local abilities = M.client and M.client.Abilities
  if not abilities then
    return
  end
  for _, id in ipairs({ 4, 19, 25 }) do
    local a = abilities[id]
    local method = id == 4 and "ClientImmunity" or "ActivateAndBlock"
    if type(a) == "table" and type(a[method]) == "function" and not self.hooks[a] then
      local original = a[method]
      local wrapper = function(object, ...)
        if running and object:IsOwnerAlive() and object:IsAvailable(false) then
          -- Cover the native click and network transit before server acknowledgement.
          self.active[id] = { untilAt = clock() + self:padding() + 0.25, pending = true }
          cancel()
        end
        local result = table.pack(original(object, ...))
        if running then
          queueWake()
        end
        return table.unpack(result, 1, result.n)
      end
      self.hooks[a] = { method = method, original = original, wrapper = wrapper }
      a[method] = wrapper
    end
  end
  local folder = path(RS, "TS/GeneratedNetworkRemotes")
  local function listen(key, id, callback)
    local r = child(folder, "RE_" .. tostring(id))
    r = remote(r) and r or nil
    bind(key, r, r and r.OnClientEvent, callback)
  end
  listen("abilityGuard", 5.520474058077904e76, function(id, event, remaining)
    if id ~= 4 and id ~= 19 and id ~= 25 then
      return
    end
    if event == 5.93848805167512e76 and finite(remaining) then
      if remaining > 0 then
        -- CalmDeflect supplies one native click, but unlike FierceDeflect
        -- the ball code does not grant it five seconds of automatic parries.
        local duration = id == 19 and 5 or id == 25 and self:window() or 0.25
        if id ~= 4 or not (self.active[4] and self.active[4].confirmed) then
          self.active[id] = { untilAt = clock() + duration, pending = id == 4 }
        end
      else
        self.active[id] = nil
      end
    elseif event == 1.853637948345756e76 then
      self.active[id] = nil
    end
    lastEval = -INF
    queueWake()
  end)
  listen("immunityStart", 5.2881199306010444e76, function(owner)
    if owner == uid then
      self.active[4] = { untilAt = clock() + 15, confirmed = true }
      self.seededRoot = root
      lastEval = -INF
      queueWake()
    end
  end)
  listen("immunityEnd", 3.5970522122095045e76, function(owner)
    if owner == uid then
      self.active[4] = nil
      self.seededRoot = root
      lastEval = -INF
      queueWake()
    end
  end)
  listen("parryConfirm", 9.611859444202098e76, function()
    if confirm(match, clock()) then
      S.confirmations = S.confirmations + 1
    end
    table.clear(self.recovery)
    spam.cooldownAt = nil
    wake()
  end)
  -- Also recognize immunity when the AP starts after activation.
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

-- local clash
function pressure:input()
  local a = ability()
  local q = a and a.ClickInstances
  local key
  if type(q) == "table" then
    key = q[#q]
  else
    key = a and a.LastDeflectCallAt
  end
  if key ~= nil and key ~= self.key then
    self.key, self.ownHits, self.departed, self.returned = key, 0, nil, nil
  end
end
function pressure:reset()
  self.key, self.ownHits, self.departed, self.returned, self.ownAt, self.ownStamp = nil, 0, nil, nil, nil, nil
  self.hitFloor = workspace:GetAttribute("LastParryAt")
  self:input()
end
function pressure:hit(by)
  self:input()
  if by == uid then
    local a = ability()
    local now, hit = clock(), workspace:GetAttribute("LastParryAt")
    local press = a and finite(a.LastDeflectCallAt) and server() - max(0, now - a.LastDeflectCallAt) or -INF
    if workspace:GetAttribute("LastParryBy") == uid and finite(hit) and hit > press
      and hit > (self.hitFloor or -INF) and hit ~= self.ownStamp then
      self.ownHits, self.ownAt, self.ownStamp = (self.ownHits or 0) + 1, now, hit
    end
  end
end
function pressure:sample(s, old)
  self:input()
  if not old or s.serverTime <= old.serverTime then
    return
  end
  if old.targetId == uid and s.targetId ~= uid then
    self.departed = { stamp = s.serverTime, key = self.key }
  elseif s.targetId == uid then
    local hidden = old.targetId == uid and finite(old.flightTime) and finite(s.flightTime)
      and s.flightTime < old.flightTime - 0.0001
    local departed = self.departed
    if hidden or (old.targetId ~= uid and departed and departed.key == self.key) then
      self.returned = { stamp = s.serverTime, key = self.key }
      self.departed = nil
    end
  end
end
function clash:forget()
  self.entryFloor = max(self.entryFloor or -INF, finite(self.stamp) and self.stamp or -INF)
  self.lastHit, self.entry = nil, nil
  pressure:reset()
end
function clash:hit(position, by, now)
  if not finite(by) or not vector(position) then
    return
  end
  local previous = self.lastHit
  local lifetime = min(CONFIG.clashRecent, max(0.2, ping * 2 + frame * 2 + jitter * 2))
  -- These are actual server parries, not predicted clicks or a lingering
  -- IsInClash flag. The second reciprocal hit qualifies immediately.
  if previous and previous.by ~= by and (previous.by == uid or by == uid)
    and now - previous.at <= lifetime then
    local partner = by == uid and previous.by or by
    self.entry = partner ~= 0 and { partner = partner, at = now, lifetime = lifetime } or nil
  else
    self.entry = nil
  end
  self.lastHit = { by = by, at = now, lifetime = lifetime }
end
local function readClash(now)
  if not clash.dirty then
    return
  end
  clash.dirty = false
  local stamp = workspace:GetAttribute("LastParryAt")
  clash.by = workspace:GetAttribute("LastParryBy")
  clash.target = workspace:GetAttribute("LastParryTarget")
  clash.ballTarget = workspace:GetAttribute("GameBallTarget")
  if stamp ~= clash.stamp then
    clash.stamp = stamp
    if clash.by == uid then
      spam.cooldownAt = nil
    end
    clash.parryClock = finite(stamp) and now - (server() - stamp) or -INF
  end
end
local function localClash(now)
  readClash(now)
  local entry = clash.entry or clash.lastHit
  if not entry or now - entry.at > entry.lifetime or not finite(clash.stamp)
    or clash.stamp <= (clash.entryFloor or -INF) then
    return false
  end
  local age = now - clash.parryClock
  if age < -0.02 or age > entry.lifetime + ping or clash.ballTarget ~= clash.target then
    return false
  end
  local s = match.sample
  local stamp = server()
  if clash.by == uid or clash.target ~= uid or clash.ballTarget ~= uid or not s or s.targetId ~= uid
    or s.locked or (s.possessed and not s.grace) or (s.speed <= 0 and not s.grace)
    or s.serverTime < clash.stamp or stamp - s.serverTime < -0.02
    or stamp - s.serverTime > ageLimit("match") or now - s.receivedAt > max(0.12, min(frame * 3, 0.3)) then
    return false
  end
  local id = clash.by
  if id == uid then
    id = clash.target
  elseif clash.target ~= uid then
    return false
  end
  if not finite(id) or id == uid or id ~= (entry.partner or entry.by) or not root then
    return false
  end
  if id ~= clash.opponentId then
    clash.opponentId, clash.opponent, clash.character, clash.root = id, nil, nil, nil
    clash.nextResolve = 0
  end
  if not clash.opponent then
    clash.opponent = Players:GetPlayerByUserId(id) or (M.practice and M.practice.Find(id))
  end
  local who = clash.opponent
  local char = who and who.Character
  if char ~= clash.character or not clash.root or not clash.root.Parent then
    clash.character, clash.root = char, child(char, "HumanoidRootPart")
  end
  local other = clash.root
  if not other then
    return false
  end
  local ownRange = range()
  local otherRange = who:GetAttribute("DeflectRange")
  otherRange = finite(otherRange) and clamp(otherRange, CONFIG.radius, CONFIG.maxRadius) or CONFIG.radius
  if otherRange > CONFIG.radius and M.deflect and M.deflect.IsCloseRally(who, otherRange) then
    otherRange = CONFIG.radius
  end
  -- Activation has a physical bound; speed never turns it into 100+ studs.
  local reach = ownRange + otherRange + H.kill
  local delta = root.Position - other.Position
  if delta:Dot(delta) > reach * reach then
    return false
  end
  -- Use the server snapshot and its actual curved path, not a locally
  -- predicted ball image that may already have been moved beside us.
  local velocity = root.AssemblyLinearVelocity
  velocity = vector(velocity) and velocity or ZERO
  local lead = ping + min(frame, 0.025) + min(jitter, 0.02)
  local hit = predict(match, stamp - s.serverTime, root.Position, velocity, ownRange, min(1, lead + CONFIG.step), H)
  D.spamEntryReach = reach
  return hit ~= nil and hit <= lead
end

-- match transport
-- Native Deflect behavior with its interval and CPS rejection branches removed.
local ClickInstance = {}
ClickInstance.__index = ClickInstance
function ClickInstance:Update(dt)
  self.Time = max(0, self.Time - dt)
end
function ClickInstance:IsExpired()
  return self.Time <= 0
end
local function uncappedDeflect(a)
  local chat = child(Chat, "ChatInputBarConfiguration")
  if UIS:GetFocusedTextBox() or (chat and chat.IsFocused) or not a:IsOwnerAlive() then
    return
  end
  a.LastDeflectCallAt = clock()
  table.insert(a.ClickInstances, setmetatable({ Time = 1 }, ClickInstance))
  if a:IsAvailable(true) then
    a:SetCooldown(a:GetBlockCooldown(), true)
    M.animation:SendStatus("BlockStatus", 1)
    local radius = a.Owner:GetAttribute("DeflectRange") or a.DeflectDistance
    if a.BaseDistance < radius and M.deflect.IsCloseRally(a.Owner, radius) then
      radius = a.BaseDistance
    end
    local predicted = M.ballFeel.TryPredictParry(radius)
    if predicted then
      a:SetCooldown(0, true)
      a.PredictedResetUntil = clock() + clamp(player:GetNetworkPing() * 2, 0, 1) + 0.25
      a.PendingPredictUntil = nil
    else
      a.PendingPredictUntil = clock() + guard:window()
      a.PendingPredictRange = radius
      a.PendingPressAt = clock()
    end
    local feedback = not predicted
    if feedback then
      local speed = M.rep.syncData.Speed
      local duration = guard:window()
      local distance = a:GetBallDistance() - radius
      feedback = distance > 0 and (speed <= 0.0001 or distance / speed > duration * 0.3)
    end
    local remaining = a.PendingPredictUntil and max(a.PendingPredictUntil - clock(), 0) or 0
    M.bindables:GetEvent("LocalBlockFeedback"):Fire(feedback, not predicted, remaining)
  end
  -- Delegate packet construction and sequencing to the game's sender.
  a:SendPress(1)
end
local function clientLimit()
  return CONFIG.clickCps
end
local function lastClientClick(a)
  local clicks = a and a.ClickInstances
  return type(clicks) == "table" and clicks[#clicks] or nil
end
local function clientReadyAt(a, now, limit)
  -- Pace the requested CPS independently of native click history.
  return max(now, budgets.match.cadenceAt or now)
end
local function advanceMatchCadence(at, limit, scheduledAt)
  -- Retain the scheduled deadline when emitting clicks due between frames.
  budgets.match.cadenceAt = (scheduledAt or at) + 1 / limit
end
local function resolveTransport()
  local a = ability()
  local ready = a ~= nil and type(a.SendPress) == "function"
    and M.ballFeel and M.animation and M.bindables and M.deflect
  if ready and a.Deflect ~= uncappedDeflect then
    local target = a.Deflect
    local functionHook = deflectFunctionHooks[target]
    if type(hookDeflectFunction) == "function" and not functionHook then
      local hook = { active = true }
      hook.wrapper = function(object, ...)
        if hook.active and running and object.Owner == player then
          return uncappedDeflect(object)
        end
        return hook.original(object, ...)
      end
      local ok, original = pcall(hookDeflectFunction, target, hook.wrapper)
      if ok and type(original) == "function" then
        hook.original = original
        deflectFunctionHooks[target] = hook
        functionHook = hook
        D.deflectHookError = nil
      else
        D.deflectHookError = tostring(original)
      end
    end
    deflectHooks[a] = {
      original = rawget(a, "Deflect"),
      replacement = uncappedDeflect,
      functionHook = functionHook,
    }
    a.Deflect = uncappedDeflect
  end
  D.matchTransport = "Deflect"
  local hook = a and deflectHooks[a]
  D.deflectHookMode = hook and hook.functionHook and "hookfunction" or "method"
  D.localClickLimitRemoved = ready and a.Deflect == uncappedDeflect or false
  D.transportReady = D.localClickLimitRemoved
  D.requestedCps = CONFIG.clickCps
  D.clientCpsLimit = workspace:GetAttribute("CPS_LIMIT")
  D.localCpsCap = nil
  return D.transportReady
end
local function sendMatch(a)
  a = a or ability()
  if not a or not resolveTransport() then
    error("Funcao Deflect indisponivel", 0)
  end
  local now = clock()
  if guard:blocked(now) or (not spam.ability and guard.recovery.miss and localCooldown(a, now) > 0) then
    D.lastPressResult = "defense-paused"
    return false
  end
  -- Deflect returns nil; a new history entry records local admission.
  local previousClick = lastClientClick(a)
  a:Deflect()
  local click = lastClientClick(a)
  local accepted = click ~= nil and click ~= previousClick
  lastManual, lastAbility, lastManualClick = a.LastDeflectCallAt, a, click
  D.lastPressResult = accepted and "client-accepted" or "client-rejected"
  return accepted
end

-- auto spam
local function resetSpam()
  clash:forget()
  bind("spamCooldown", nil)
  spam.ability, spam.cooldownAt, spam.blocked, spam.stopStamp = nil, nil, false, nil
  spam.nextAt, spam.ui, spam.uiActive, spam.uiDirty = nil, nil, nil, false
  spam.targetId, spam.targetPlayer, spam.targetCharacter, spam.targetRoot = nil, nil, nil, nil
  spam.partnerId = nil
  spam.nextTargetResolve = 0
  D.spamming, D.inClash, D.spamCooldownMs, D.spamStopReason = false, false, nil, nil
  D.spamDistanceSq, D.spamRadius, D.spamTargetReach = nil, nil, nil
end
local function cooldownNode(a)
  local face = a.Interface
  if not face and type(a.GetInterface) == "function" then
    face = a:GetInterface()
  end
  if not face then
    return
  end
  local node = face.UIAbilityCooldown
  if node and node.Parent and node:IsA("GuiObject") then
    return node
  end
  node = face.MobileUIAbilityCooldown
  if node and node.Parent and node:IsA("GuiObject") then
    return node
  end
end
local function observeCooldown(node, now, a)
  -- The UI renders Cooldown / LastCooldown once per frame. Observe the
  -- same value directly as well so a reset between UI frames is not lost.
  local remaining = a and a.Cooldown
  if not finite(remaining) then
    remaining = node and node.Size.Y.Scale
  end
  local active = cooldownInterval(spam, remaining, now)
  spam.uiActive = active
  D.spamCooldownMs = spam.cooldownAt and (now - spam.cooldownAt) * 1000 or 0
  return active
end
local function readCooldownUI(a, now)
  local node = cooldownNode(a)
  if node ~= spam.ui then
    spam.ui, spam.uiActive = node, nil
    bind("spamCooldown", node, node and node:GetPropertyChangedSignal("Size"), function()
      if running and spam.ability == a and spam.ui == node then
        observeCooldown(node, clock(), a)
        wake()
      end
    end)
  end
  return observeCooldown(node, now, a)
end
local function bindDeflectCooldown(a)
  if guard.hooks[a] or type(a.SetCooldown) ~= "function" then
    return
  end
  local original = a.SetCooldown
  local wrapper = function(object, ...)
    local result = table.pack(original(object, ...))
    if running and spam.ability == object then
      observeCooldown(spam.ui, clock(), object)
      wake()
    end
    return table.unpack(result, 1, result.n)
  end
  local hook = { method = "SetCooldown", original = original, wrapper = wrapper }
  guard.hooks[a] = hook
  a.SetCooldown = wrapper
  if type(a.OnClientTick) == "function" then
    hook.tickOriginal = a.OnClientTick
    hook.tickWrapper = function(object, ...)
      local result = table.pack(hook.tickOriginal(object, ...))
      if running and spam.ability == object then
        observeCooldown(spam.ui, clock(), object)
        wake()
      end
      return table.unpack(result, 1, result.n)
    end
    a.OnClientTick = hook.tickWrapper
  end
end
local function stopSpam(reason)
  local at = spam.cooldownAt
  clash:forget()
  bind("spamCooldown", nil)
  spam.stopStamp = finite(clash.stamp) and clash.stamp or server()
  spam.ability, spam.blocked, spam.nextAt, spam.ui, spam.uiDirty = nil, true, nil, nil, false
  S.spamStops = S.spamStops + 1
  D.spamming, D.inClash, D.spamStopReason = false, false, reason
  D.spamCooldownMs = at and (clock() - at) * 1000 or 0
  D.status = "spam encerrado: " .. reason
  log("spam-stop", reason)
  cancel()
end
local function playerDied(who)
  if mode ~= "match" then
    return
  end
  readClash(clock())
  stopSpam("player-death")
  -- Delayed packets from before this death cannot reactivate either detector.
  spam.stopStamp = max(spam.stopStamp or -INF, server())
  D.spamDeathUserId = who.UserId
end
local function spamPreflight(a, now, timeout)
  readClash(now)
  readCooldownUI(a, now)
  if spam.cooldownAt and now >= spam.cooldownAt + timeout then
    return "stop", "cooldown"
  end
  local partner = clash.by == uid and clash.target or clash.target == uid and clash.by or nil
  if finite(partner) and partner ~= 0 and partner ~= uid then
    spam.partnerId = partner
  end
  if spam.targetId ~= spam.partnerId or not spam.targetPlayer then
    spam.targetId = spam.partnerId
    spam.targetPlayer = spam.partnerId and (Players:GetPlayerByUserId(spam.partnerId)
      or (M.practice and M.practice.Find(spam.partnerId))) or nil
  end
  local char = spam.targetPlayer and spam.targetPlayer.Character
  local other = child(char, "HumanoidRootPart")
  if root and other then
    local delta = root.Position - other.Position
    D.spamDistanceSq = delta:Dot(delta)
    D.spamTargetReach = CONFIG.clashPlayerDistance
    if D.spamDistanceSq > CONFIG.clashPlayerDistance ^ 2 then
      return "stop", "player-far"
    end
  end
  local s, stamp = match.sample, server()
  local target = workspace:GetAttribute("GameBallTarget")
  local age = s and stamp - s.serverTime
  local fresh = s and age >= -0.02 and age <= ageLimit("match")
    and now - s.receivedAt <= max(0.12, min(frame * 3, 0.3)) and s.targetId == target
  local incoming = target == uid
  if incoming and s and s.serverTime <= (match.departureFloor or -INF) then
    fresh = false
  end
  local ballData = child(workspace, "BallData")
  local usable = root and s and not s.locked and not (s.possessed and not s.grace)
    and (s.speed > 0 or s.grace) and not (ballData and ballData:GetAttribute("Frozen") == true)
  local cooldown = finite(a.Cooldown) and max(0, a.Cooldown) or 0
  local impact, lead
  if fresh and usable and incoming and cooldown <= 0 then
    local uncertainty = min(frame * 0.5, 0.025) + min(jitter * 2, 0.05)
    lead = ping + max(0, window(s) - uncertainty)
    local velocity = root.AssemblyLinearVelocity
    velocity = vector(velocity) and velocity or ZERO
    impact = predict(match, age, root.Position, velocity, range(), min(1, lead + CONFIG.step), H)
  end
  local action, reason = pressDecision(cooldown, fresh, incoming, usable, impact, lead)
  D.spamGate, D.spamGateReason = action, reason
  D.spamGateImpactMs = impact and impact * 1000 or nil
  return action, reason
end
local function pressureEntry(a, now)
  pressure:input()
  local f, s = match, match.sample
  if not s or not root or f.red ~= true or s.targetId ~= uid or s.locked
    or guard.recovery.miss or guard:blocked(now) or s.serverTime <= (f.departureFloor or -INF) then
    return
  end
  local ballData = child(workspace, "BallData")
  if ballData and ballData:GetAttribute("Frozen") == true then
    return
  end
  local stamp = server()
  if stamp - s.serverTime < -0.02 or stamp - s.serverTime > ageLimit("match")
    or now - s.receivedAt > max(0.12, min(frame * 3, 0.3)) then
    return
  end
  local pressStamp = finite(a.LastDeflectCallAt) and stamp - max(0, now - a.LastDeflectCallAt) or -INF
  if not s.grace or s.serverTime <= pressStamp then
    return
  end
  local reason = "server-grace"
  local partner = clash.by == uid and clash.target or clash.by
  return { reason = reason, partner = finite(partner) and partner ~= uid and partner ~= 0 and partner or nil }
end
local function autoSpam(a, now)
  if not a then
    resetSpam()
    return false
  end
  readClash(now)
  local speed = M.rep.syncData and M.rep.syncData.Speed
  if not finite(speed) then
    speed = match.sample and match.sample.speed
  end
  local lo, hi = M.baseSpeed or 16, M.maxSpeed or 600
  speed = finite(speed) and speed or lo
  if spam.ability ~= a then
    local allowed = not spam.blocked or (finite(clash.stamp) and clash.stamp > (spam.stopStamp or INF))
    if not allowed then
      return false
    end
    local standard = localClash(now)
    local demand = not standard and pressureEntry(a, now)
    if not standard and not demand then
      return false
    end
    local partnerId = clash.opponentId
    if demand then
      partnerId = demand.partner
    end
    resetSpam()
    spam.ability = a
    budgets.match.cadenceAt = max(now, budgets.match.cadenceAt or now)
    spam.partnerId = partnerId
    bindDeflectCooldown(a)
    D.clashDetector = demand and ("pressure:" .. demand.reason) or "confirmed-reciprocal-contact"
    if demand then
      log("spam-pressure", demand.reason)
    end
  end
  D.inClash, D.spamming = true, false
  D.spamTargetReach = CONFIG.clashPlayerDistance
  local weight = clamp((speed - lo) / max(1, hi - lo), 0, 1)
  local timeout = CONFIG.spamCooldownSlow + (CONFIG.spamCooldownFast - CONFIG.spamCooldownSlow) * weight
  D.spamTimeoutMs = timeout * 1000
  local action, reason = spamPreflight(a, now, timeout)
  if action == "stop" then
    stopSpam(reason)
    return false
  elseif action == "wait" then
    D.spamming, D.status = false, "clash aguardando estado valido"
    spam.nextAt = nil
    cancel()
    if spam.cooldownAt then
      schedule(spam.cooldownAt + timeout)
    end
    return true
  end
  local chat = child(Chat, "ChatInputBarConfiguration")
  if UIS:GetFocusedTextBox() or (chat and chat.IsFocused) or not a:IsOwnerAlive() then
    spam.nextAt = nil
    D.status = "spam pausado"
    cancel()
    return true
  end
  if not D.transportReady and not resolveTransport() then
    spam.nextAt = nil
    D.status = "transporte de defesa indisponivel"
    cancel()
    return true
  end
  local limit = clientLimit()
  D.clientCpsLimit, D.requestedCps = workspace:GetAttribute("CPS_LIMIT"), limit
  if limit == 0 then
    spam.nextAt = nil
    cancel()
    return true
  end
  -- Leave one native click slot for an incoming ball or manual defense
  -- while the ball is directed elsewhere.
  local spare = match.red == true and 0 or 1
  local at = clientReadyAt(a, now, limit, spare)
  local deadline = spam.cooldownAt and spam.cooldownAt + timeout or INF
  if deadline <= now then
    deadline = INF
  end
  if at > now then
    spam.nextAt = min(at, deadline)
    D.status = "spam aguardando limite do cliente"
    schedule(spam.nextAt)
    return true
  end
  local shot
  if match.red == true and not match.spent then
    shot = guard:reserve(now, server())
  end
  -- Emit the clicks due since the previous frame while the existing gate is open.
  -- Bound backlog after a stall, retaining fractional intervals in normal frames.
  local dueAt = max(budgets.match.cadenceAt or now, now - 0.05)
  local due = floor((now - dueAt) * limit + 0.000001) + 1
  for index = 1, due do
    local ok, accepted = pcall(sendMatch, a)
    if not ok or not accepted then
      if shot then
        release(match, shot)
      end
      if not ok then
        S.transportErrors = S.transportErrors + 1
        report(accepted)
      end
      spam.nextAt = clock() + (ok and CONFIG.matchGap or 0.1)
      budgets.match.cadenceAt = spam.nextAt
      D.status = ok and "entrada recusada pelo cliente" or "erro na defesa"
      schedule(spam.nextAt)
      return true
    end
    shot = nil -- A later rejected click must keep the first accepted reservation.
    local sentAt = finite(a.LastDeflectCallAt) and a.LastDeflectCallAt or clock()
    record(budgets.match, sentAt, false)
    advanceMatchCadence(sentAt, limit, dueAt + (index - 1) / limit)
    S.calls, S.spamCalls = S.calls + 1, S.spamCalls + 1
  end
  D.spamming, D.status = true, "spam de clash local"
  local current = clock()
  deadline = spam.cooldownAt and spam.cooldownAt + timeout or INF
  spam.nextAt = min(clientReadyAt(a, current, limit, spare), deadline > current and deadline or INF)
  schedule(spam.nextAt)
  return true
end

-- dispatch
local function dispatch(f, a)
  if f.spent or f.red ~= true or not running or UIS:GetFocusedTextBox() then
    return
  end
  local chat = child(Chat, "ChatInputBarConfiguration")
  if chat and chat.IsFocused then
    return
  end
  local now = clock()
  local training = mode == "training"
  local b = budgets[mode]
  local gap = training and CONFIG.trainGap or CONFIG.matchGap
  local limit = workspace:GetAttribute("CPS_LIMIT")
  limit = training and max(0, floor(finite(limit) and limit or T.DefaultCpsLimit)) or clientLimit()
  if limit == 0 then
    return
  end
  local at = now
  if training then
    at = ready(b, now, limit, gap)
    if not tap or not tap.Parent or not tap:IsA("BindableEvent") then
      return
    end
    at = max(at, lockout, trainPending)
  else
    if match ~= f or observeMatch() ~= true or not a or (type(a.IsOwnerAlive) == "function" and not a:IsOwnerAlive()) then
      return
    end
    at = max(at, clientReadyAt(a, now, limit))
  end
  if at > now then
    schedule(at)
    return
  end
  local shot = training and reserve(f, now, server()) or guard:reserve(now, server())
  local ok, e
  if training then
    ok, e = pcall(tap.Fire, tap)
    D.trainingTransport = "TouchTap"
    if ok then
      trainPending = now + T.MissCooldown
    end
  else
    ok, e = pcall(sendMatch, a)
    if ok and not e then
      release(f, shot)
      D.status = "entrada recusada pelo cliente"
      schedule(clock() + max(gap, 0.008))
      return
    end
  end
  if ok then
    local sentAt = training and now or (finite(a.LastDeflectCallAt) and a.LastDeflectCallAt or now)
    record(b, sentAt, false)
    if not training then
      advanceMatchCadence(sentAt, limit)
    end
  end
  if not ok then
    release(f, shot)
    S.transportErrors = S.transportErrors + 1
    report(e)
    return
  end
  S.calls = S.calls + 1
  D.status = "defesa acionada"
  log("press", mode)
  cancel()
  if not training then
    queueWake() -- Re-evaluate admission immediately after the real AP click.
  end
end

-- evaluation
local function evaluate()
  local now = clock()
  local m, a = choose()
  if m ~= mode or a ~= area then
    mode, area = m, a
    active = nil
    lastEval = -INF
    resetSpam()
    cancel()
    log("mode", m or "idle")
  end
  if not mode then
    D.status = "idle"
    return
  end
  local f, ab
  if mode == "match" then
    local h = M.rep.history
    local s = h[#h]
    if s and s ~= lastHistory then
      lastHistory = s
      S.matchPacketsSeen = (S.matchPacketsSeen or 0) + 1
      acceptMatch(s, "history")
    end
    local red = readMatch()
    f = match
    ab = ability()
    if ab ~= lastAbility then
      lastAbility, lastManual, lastManualClick = ab, ab and ab.LastDeflectCallAt, lastClientClick(ab)
    end
    if ab and finite(ab.LastDeflectCallAt) and ab.LastDeflectCallAt ~= lastManual then
      local t = ab.LastDeflectCallAt
      local click = lastClientClick(ab)
      local accepted = type(ab.ClickInstances) ~= "table" or (click ~= nil and click ~= lastManualClick)
      lastManual, lastManualClick = t, click
      if accepted and t >= budgets.match.last and now - t <= 1 then
        S.manualCalls = S.manualCalls + 1
        record(budgets.match, t, true)
        advanceMatchCadence(t, clientLimit())
        if red and not f.spent and f.sample and f.sample.targetId == uid then
          guard:reserve(t, server() - max(0, now - t))
        end
      end
    end
    local recoveryAt
    if ab then
      local blocked, at, missed, rearmed = recover(f, guard.recovery, ab, now, guard:window(), guard:padding())
      recoveryAt = at
      D.missLockout = blocked
      if missed then
        S.misses = S.misses + 1
        log("match-miss", "janela encerrada com cooldown ativo")
      end
      if rearmed then
        lastEval = -INF
        log("match-rearm", "cooldown encerrado")
      end
      if blocked and not spam.ability then
        local fierce = M.client.Abilities[19]
        local chat = child(Chat, "ChatInputBarConfiguration")
        if red and f.sample and f.sample.targetId == uid and not f.sample.locked
          and localCooldown(ab, now) > 0 and not guard.recovery.rescueAttempted
          and not guard:blocked(now) and not UIS:GetFocusedTextBox() and not (chat and chat.IsFocused)
          and type(fierce) == "table" and type(fierce.ActivateAndBlock) == "function"
          and fierce:IsOwnerAlive() and fierce:IsAvailable(false) then
          guard:bind()
          guard.recovery.rescueAttempted = true
          local ok, e = pcall(fierce.ActivateAndBlock, fierce)
          if not ok then
            report(e)
          end
        end
        D.spamming, D.status = false, "miss confirmado; aguardando cooldown"
        cancel()
        schedule(at)
        active = f
        return
      end
    end
    local protected, untilAt = guard:blocked(now)
    if protected then
      D.spamming, D.status = false, "aguardando habilidade: " .. D.abilityPause
      cancel()
      if untilAt then
        schedule(untilAt)
      end
      active = f
      return
    end
    if autoSpam(ab, now) then
      active = f
      return
    end
    if f.spent then
      active = f
      D.status = "aguardando resultado da defesa"
      cancel()
      if recoveryAt then
        schedule(recoveryAt)
      end
      return
    end
    if red ~= true then
      active = f
      D.status = "aguardando alvo"
      cancel()
      return
    end
  else
    f = trainingFeed(area)
    expire(f, now, area)
    D.trainingStateSource = "BallState"
    D.trainingColor = f.red == nil and "unavailable" or f.red and "red" or "non-red"
  end
  active = f
  local s = f.sample
  if f.red ~= true or f.spent or not s or s.locked then
    D.status = "aguardando passagem"
    cancel()
    return
  end
  if not s.training and ((s.speed <= 0 and not s.grace) or s.targetId ~= uid or s.serverTime <= (f.departureFloor or -INF)) then
    D.status = "aguardando snapshot"
    cancel()
    return
  end
  local stamp = server()
  local predictionEpoch = clock()
  local age = stamp - s.serverTime
  local limit = ageLimit(mode)
  if age < -0.02 or age > limit or now - s.receivedAt > limit then
    D.status = "estado antigo"
    cancel()
    return
  end
  if now - lastEval < 0.001 and s == lastSample and f.epoch == lastEpoch then
    return
  end
  lastEval, lastSample, lastEpoch = now, s, f.epoch
  local r = s.training and T.DeflectDistance or range()
  local w = window(s)
  local uncertainty = (s.training and min(frame, 0.05) or min(frame * 0.5, 0.025)) + min(jitter * 2, 0.05)
  local safe = max(0, w - uncertainty)
  local early = safe
  if not s.training then
    local round = f.rallyAt and now - f.rallyAt <= CONFIG.rallyAge and f.rally
    early = min(safe, max(0, w * CONFIG.apWindowFactor))
    D.roundTripMs = round and round * 1000 or nil
    D.earlyMs = early * 1000
    D.rallyWeight = 0
    D.windowMs = w * 1000
    D.syncTarget = M.rep.syncData and M.rep.syncData.TargetPlayerID
    D.snapshotTarget = s.targetId
  end
  local lead = ping + early
  local velocity = root.AssemblyLinearVelocity
  if not vector(velocity) then
    velocity = ZERO
  end
  local start = clock()
  S.evaluations = S.evaluations + 1
  local own = root.Position
  local tti = predict(f, age, own, velocity, r, max(0.06, lead + (s.training and frame * 2 or max(frame * 2, 0.035))), H)
  D.predictionMs = (clock() - start) * 1000
  D.timeToImpactMs = tti and tti * 1000
  D.leadMs = lead * 1000
  if s.training then
    D.trainingDistance = (s.position + s.velocity * max(0, age) - own).Magnitude
  else
    D.snapshotDistance = (s.position - own).Magnitude
    D.renderDistance = ball and ball.Parent and (ball.Position - own).Magnitude or nil
  end
  if not tti then
    D.status = "prevendo alcance"
    cancel()
    return
  end
  local deadline = predictionEpoch + tti - lead
  if deadline <= clock() + 0.000001 then
    dispatch(f, ab)
  else
    D.status = "defesa agendada"
    schedule(deadline)
  end
end

-- maintenance
wake = function()
  queuedWake = false
  if not running then
    return
  end
  if busy then
    pending = true
    return
  end
  busy = true
  local ok, e = xpcall(evaluate, debug.traceback)
  busy = false
  if not ok then
    cancel()
    report(e)
  end
  if pending then
    pending = false
    queueWake()
  end
end
local function observeParry()
  local t = workspace:GetAttribute("LastParryAt")
  if finite(t) and t ~= lastParry and workspace:GetAttribute("LastParryBy") == uid then
    lastParry = t
    if confirm(match, clock(), t) then
      S.confirmations = S.confirmations + 1
    end
    match.departureFloor = max(match.departureFloor or -INF, t)
    table.clear(guard.recovery)
  end
end
local function maintenance()
  local now = clock()
  if now - lastPing >= 0.1 then
    lastPing = now
    local ok, n = pcall(player.GetNetworkPing, player)
    if ok and finite(n) and n >= 0 then
      jitter, ping = jitter * 0.8 + abs(n - ping) * 0.2, n
    end
  end
  if now - lastMaintenance >= 0.2 then
    lastMaintenance = now
    bindTraining()
    resolveTransport()
    requestModules()
    if D.matchReady then
      bindReaders()
    end
  end
  observeParry()
end

-- statistics
statsFunction = function(includeTrace)
  local now = clock()
  local out = table.clone(S)
  out.version, out.running, out.mode = D.version, running, mode or "idle"
  out.pingMs, out.jitterMs, out.frameMs = ping * 1000, jitter * 1000, frame * 1000
  out.matchCps, out.trainingCps = prune(budgets.match, now), prune(budgets.training, now)
  out.meanIntervalMs = intervals > 0 and totalInterval * 1000 / intervals or nil
  out.minIntervalMs = minInterval < INF and minInterval * 1000 or nil
  out.phase, out.spent = active and active.epoch, active and active.spent or false
  out.matchSources, out.matchAcceptedSources = table.clone(sources), table.clone(accepted)
  out.status, out.lastError, out.moduleDiagnostics = D.status, D.lastError, D
  out.timeToImpactMs, out.leadMs, out.predictionMs = D.timeToImpactMs, D.leadMs, D.predictionMs
  out.snapshotTarget = active and active.sample and active.sample.targetId
  out.target = active and active.red and uid or nil
  out.ballColor, out.roundTripMs, out.earlyMs = D.matchColor, D.roundTripMs, D.earlyMs
  out.trainingColor, out.trainingDistance, out.trainingStateSource, out.trainingTransport =
    D.trainingColor, D.trainingDistance, D.trainingStateSource, D.trainingTransport
  out.matchTargetSource, out.matchStateSource = D.matchTargetSource, D.matchStateSource
  out.transportReady = mode == "match" and D.transportReady and ability() ~= nil or mode == "training" and remote(block) or false
  out.fastTransportReady = D.transportReady == true
  out.requestedCps, out.matchTransport = clientLimit(), D.matchTransport
  out.spamTargetReach, out.clashRecent, out.clashTargetAge = D.spamTargetReach, CONFIG.clashRecent, CONFIG.clashTargetAge
  if includeTrace then
    out.trace = {}
    for i = max(1, traceIndex - 159), traceIndex do
      out.trace[#out.trace + 1] = table.clone(trace[(i - 1) % 160 + 1])
    end
  end
  return out
end

-- events
local function resetMatch()
  resetSpam()
  table.clear(guard.recovery)
  table.clear(guard.active)
  guard.seededRoot = nil
  D.missLockout, D.abilityPause = false, nil
  clash.dirty, clash.stamp, clash.parryClock = true, nil, -INF
  clash.opponentId, clash.opponent, clash.character, clash.root = nil, nil, nil, nil
  match = feed()
  lastHistory, lastManual, lastAbility, lastTarget, lastManualClick = nil, nil, nil, nil, nil
  budgets.match.cadenceAt = nil
  lastEval = -INF
  cancel()
end
for _, a in ipairs(Tags:GetTagged(T.Tag)) do
  areas[a] = true
end
track(Tags:GetInstanceAddedSignal(T.Tag):Connect(function(a)
  areas[a] = true
  wake()
end))
track(Tags:GetInstanceRemovedSignal(T.Tag):Connect(function(a)
  areas[a], feeds[a] = nil, nil
  wake()
end))
track(player.CharacterAdded:Connect(function()
  resetMatch()
  local stamp = server()
  match.floor = stamp
  lockout, trainPending = 0, 0
  for a, f in pairs(feeds) do
    trainReset(f, "character", a)
    f.floor = max(f.floor, stamp)
  end
  wake()
end))
track(workspace:GetAttributeChangedSignal("MatchStatus"):Connect(function()
  resetMatch()
  wake()
end))
for _, k in ipairs({ "LastParryAt", "LastParryBy", "LastParryTarget", "GameBallTarget" }) do
  track(workspace:GetAttributeChangedSignal(k):Connect(invalidateClash))
end
for _, k in ipairs({ "CPS_LIMIT", "ClashHits", "ClashStartedAt" }) do
  track(workspace:GetAttributeChangedSignal(k):Connect(queueWake))
end
for _, k in ipairs({ "Lives", "DeflectRange", "AutoParry" }) do
  track(player:GetAttributeChangedSignal(k):Connect(invalidateClash))
end
track(Run.Heartbeat:Connect(function(dt)
  frame = frame * 0.8 + clamp(dt, 0.001, 0.1) * 0.2
  local ok, e = pcall(maintenance)
  if not ok then
    report(e)
  end
  wake()
end))
-- KillPlayer reduces Lives even when the humanoid survives that hit.
-- Watch every player, plus Humanoid.Died for deaths outside the ball handler.
local deathWatches = {}
local function watchDeaths(who)
  if deathWatches[who] then
    return
  end
  local prefix = "death:" .. tostring(who.UserId) .. ":"
  local state = { lives = who:GetAttribute("Lives"), prefix = prefix }
  deathWatches[who] = state
  local function humanoid(char)
    if who.Character ~= char then
      return
    end
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    bind(prefix .. "died", hum, hum and hum.Died, function()
      playerDied(who)
    end)
  end
  local function character(char)
    bind(prefix .. "died", nil)
    bind(prefix .. "child", char, char and char.ChildAdded, function()
      humanoid(char)
    end)
    humanoid(char)
  end
  bind(prefix .. "character", who, who.CharacterAdded, character)
  bind(prefix .. "lives", who, who:GetAttributeChangedSignal("Lives"), function()
    local lives, old = who:GetAttribute("Lives"), state.lives
    state.lives = lives
    if finite(lives) and finite(old) and old > 0 and lives < old then
      playerDied(who)
    end
  end)
  character(who.Character)
end
track(Players.PlayerAdded:Connect(watchDeaths))
track(Players.PlayerRemoving:Connect(function(who)
  local state = deathWatches[who]
  if state then
    for _, suffix in ipairs({ "character", "child", "died", "lives" }) do
      bind(state.prefix .. suffix, nil)
    end
    deathWatches[who] = nil
  end
end))
for _, who in ipairs(Players:GetPlayers()) do
  watchDeaths(who)
end
-- startup
env.AutoParryLabStop, env.AutoParryLabStats = stop, statsFunction
D.ready, D.phase = true, "running"
lastParry = workspace:GetAttribute("LastParryAt")
bindTraining()
resolveTransport()
requestModules()
print("[Auto Parry] Iniciado.")

return stop

