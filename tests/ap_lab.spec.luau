-- Deterministic client/scheduler harness. The Python runner supplies actual source.
local builtinTypeof = typeof
local Vector, VectorMethods = {}, {}
local function vec(x, y, z) return setmetatable({ X = x, Y = y, Z = z, kind = "Vector3" }, Vector) end
Vector.__index = function(v, key)
  if key == "Magnitude" then return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z) end
  if key == "Unit" then return v / v.Magnitude end
  return VectorMethods[key]
end
Vector.__add = function(a, b) return vec(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
Vector.__sub = function(a, b) return vec(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
Vector.__unm = function(a) return vec(-a.X, -a.Y, -a.Z) end
Vector.__mul = function(a, b)
  if type(a) == "number" then a, b = b, a end
  return vec(a.X * b, a.Y * b, a.Z * b)
end
Vector.__div = function(a, b) return a * (1 / b) end
VectorMethods.Dot = function(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
VectorMethods.Cross = function(a, b) return vec(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X) end
VectorMethods.Lerp = function(a, b, t) return a + (b - a) * t end
local Vector3 = { new = vec, zero = vec(0, 0, 0) }
local CFrame = { fromAxisAngle = function(axis, angle)
  return { VectorToWorldSpace = function(_, v)
    return v * math.cos(angle) + axis:Cross(v) * math.sin(angle) + axis * (axis:Dot(v) * (1 - math.cos(angle)))
  end }
end }
local function signal()
  local s = { connections = {} }
  function s:Connect(callback)
    local c = { Connected = true, callback = callback }
    function c:Disconnect() self.Connected = false end
    table.insert(self.connections, c)
    return c
  end
  function s:Fire(...)
    for _, c in ipairs(table.clone(self.connections)) do if c.Connected then c.callback(...) end end
  end
  return s
end
local function node(name, class)
  local n = { Name = name, class = class or "Folder", kind = "Instance", attrs = {}, children = {}, signals = {}, Parent = true }
  function n:FindFirstChild(key) return self.children[key] end
  function n:FindFirstChildOfClass(key)
    for _, c in pairs(self.children) do if c.class == key then return c end end
  end
  function n:IsA(key) return self.class == key end
  function n:GetAttribute(key) return self.attrs[key] end
  function n:GetAttributeChangedSignal(key)
    self.signals[key] = self.signals[key] or signal()
    return self.signals[key]
  end
  function n:GetPropertyChangedSignal(key) return self:GetAttributeChangedSignal(key) end
  function n:GetChildren() local result = {}; for _, c in pairs(self.children) do table.insert(result, c) end; return result end
  function n:SetAttribute(key, value)
    if self.attrs[key] == value then return end
    self.attrs[key] = value
    self:GetAttributeChangedSignal(key):Fire()
  end
  n.CharacterAdded, n.CharacterRemoving, n.ChildAdded, n.Died = signal(), signal(), signal(), signal()
  return n
end
local function add(parent, key, value) parent.children[key] = value; value.Parent = parent; return value end
local tests = 0
local function check(condition, message) assert(condition, message); tests += 1 end
local function loadIn(text, env, name)
  local chunk, err = loadstring(text, name)
  assert(chunk, err)
  setfenv(chunk, env)
  return chunk
end
local function create()
  local t = { now = 10, jobs = {}, nativeCalls = 0, fierceCalls = 0, trainingCalls = 0, warnings = {} }
  local env = setmetatable({}, { __index = getfenv() })
  env._G, env.getgenv = {}, function() return env end
  env.Vector3, env.CFrame = Vector3, CFrame
  env.typeof = function(value) return type(value) == "table" and value.kind or builtinTypeof(value) end
  env.os = setmetatable({ clock = function() return t.now end }, { __index = os })
  env.print = function() end
  env.warn = function(value) table.insert(t.warnings, value) end
  local function enqueue(delay, callback)
    local job = { at = t.now + delay, callback = callback }
    table.insert(t.jobs, job)
    return job
  end
  env.task = {
    spawn = function(callback) callback(); return {} end,
    delay = enqueue,
    defer = function(callback) return enqueue(0, callback) end,
    cancel = function(job) job.cancelled = true end,
  }
  local rs, workspace = node("ReplicatedStorage"), node("Workspace")
  local heartbeat = signal()
  local player = node("Tester", "Player")
  player.UserId, player.Name = 1, "Tester"
  player.attrs.Lives = 3
  function player:GetNetworkPing() return 0.04 end
  local character = node("Character", "Model")
  local root = add(character, "HumanoidRootPart", node("HumanoidRootPart", "BasePart"))
  root.Position, root.AssemblyLinearVelocity = vec(0, 10, 0), Vector3.zero
  local humanoid = add(character, "Humanoid", node("Humanoid", "Humanoid"))
  humanoid.Health = 100
  player.Character = character
  local other = node("Other", "Player")
  other.UserId, other.Character = 2, node("OtherCharacter", "Model")
  other.root = add(other.Character, "HumanoidRootPart", node("HumanoidRootPart", "BasePart"))
  other.root.Position = vec(20, 10, 0)
  other.attrs.DeflectRange, other.attrs.Lives = 8.5, 3
  add(other.Character, "Humanoid", node("Humanoid", "Humanoid")).Health = 100
  local players = { LocalPlayer = player, GetPlayerByUserId = function(_, id) return id == 1 and player or id == 2 and other or nil end }
  players.PlayerAdded, players.PlayerRemoving = signal(), signal()
  function players:GetPlayers() return { player, other } end
  function workspace:GetServerTimeNow() return t.now end
  workspace.attrs.MatchStatus, workspace.attrs.GameBallTarget, workspace.attrs.CPS_LIMIT = 6, 1, 50
  player.Parent, other.Parent = players, players
  local renderedBall = add(workspace, "GameBall", node("GameBall", "BasePart"))
  renderedBall.Position, renderedBall.Transparency = vec(12, 10, 0), 0
  renderedBall.Color = { R = 202 / 255, G = 56 / 255, B = 30 / 255 }
  env.workspace = workspace
  local input = { GetFocusedTextBox = function() return t.focus end }
  local chat = node("TextChatService")
  local chatInput = add(chat, "ChatInputBarConfiguration", node("ChatInputBarConfiguration"))
  chatInput.IsFocused = false
  local tagAdded, tagRemoved = signal(), signal()
  local services = { Players = players, ReplicatedStorage = rs, RunService = { Heartbeat = heartbeat },
    CollectionService = { GetTagged = function() return t.areas or {} end,
      GetInstanceAddedSignal = function() return tagAdded end, GetInstanceRemovedSignal = function() return tagRemoved end }, UserInputService = input,
    TextChatService = chat, Workspace = workspace }
  env.game = { GetService = function(_, name) return assert(services[name], "Unknown service: " .. name) end }
  local modules = {}
  env.require = function(instance) return assert(modules[instance], "Missing module: " .. tostring(instance.Name)) end
  local ts = add(rs, "TS", node("TS"))
  local function module(path, value)
    local parent = ts
    local segments = string.split(path, "/")
    for i = 1, #segments - 1 do
      local key = segments[i]
      parent = parent.children[key] or add(parent, key, node(key))
    end
    modules[add(parent, segments[#segments], node(segments[#segments], "ModuleScript"))] = value
  end
  local vectors = loadIn(SOURCES.vectors, env, "native-vectors")().Vector3Utils
  local feel = loadIn(SOURCES.feel, env, "native-feel")()
  local trainingShared = loadIn(SOURCES.training, env, "native-training")()
  local ball = {
    GetBaseSpeed = function() return 16 end, GetMaxSpeed = function() return 600 end,
    GetKillDistance = function() return 4 end,
    IsInClash = function() return t.clash == true end,
    GetClashMinWindow = function() return 0.32 end,
    ApplyClashPressure = function(_, w) return w end,
  }
  local bounds = { Clamp = function(p) return p end }
  local bounce = {
    CurveTime = function(p, goal, speed) return math.clamp((goal - p).Magnitude / speed * 0.55, 0.12, 0.9) end,
    Move = function(p, direction, distance)
      local nextPosition = p + direction * distance
      if t.wall and nextPosition.X > t.wall and direction.X > 0 then
        return vec(t.wall * 2 - nextPosition.X, nextPosition.Y, nextPosition.Z), vec(-direction.X, direction.Y, direction.Z)
      end
      return nextPosition
    end,
  }
  local ability = { Cooldown = 0, ClickInstances = {} }
  function ability:SendPress(value) self.lastValue = value end
  function ability:SetCooldown(value) self.Cooldown = value end
  function ability:OnClientTick(_) end
  function ability:IsOwnerAlive() return player.attrs.Lives > 0 and humanoid.Health > 0 end
  function ability:IsAvailable(_) return self.Cooldown <= 0 end
  function ability:Deflect()
    if t.focus or chatInput.IsFocused then return end
    if t.now - (self.LastDeflectCallAt or -math.huge) < 0.008 then return end
    self.LastDeflectCallAt = t.now
    assert(self:IsOwnerAlive(), "deflect called while dead")
    assert(#self.ClickInstances < workspace.attrs.CPS_LIMIT, "native CPS overflow")
    table.insert(self.ClickInstances, { at = t.now, Time = 1 })
    self:SendPress(1)
    t.nativeCalls += 1
    self.Cooldown = 0.4
  end
  local fierce = { available = true }
  function fierce:IsAvailable(_) return self.available end
  function fierce:IsOwnerAlive() return ability:IsOwnerAlive() end
  function fierce:ActivateAndBlock()
    self.available = false
    t.fierceCalls += 1
    ability:Deflect()
  end
  local client = { Abilities = { [1] = ability, [19] = fierce } }
  local rep = { history = {}, syncData = { TargetPlayerID = 1 }, Decode = function(_, packet) return packet end }
  module("ClientAbilities", client)
  module("BallReplicator/BallReplicator", { BallReplicator = rep })
  module("Gameplay/GameBall", { GameBall = ball })
  module("GameData", { GameData = { GetFallback = function(_, who, key, fallback) return who:GetAttribute(key) or fallback end } })
  module("Gameplay/PracticeBot", { Find = function() return nil end })
  module("Abilities/DeflectAbility", { IsCloseRally = function() return t.clash == true end })
  module("Vector3Utils", { Vector3Utils = vectors })
  module("BallReplicator/BallSpeedFeel", feel)
  module("BallReplicator/BallBounds", bounds)
  module("BallReplicator/BallBounce", bounce)
  local trainingFolder = add(rs, "Training", node("Training"))
  modules[add(trainingFolder, "TrainingShared", node("TrainingShared", "ModuleScript"))] = trainingShared
  local remotes = add(trainingFolder, "Remotes", node("Remotes"))
  local trainingState = add(remotes, "BallState", node("BallState", "RemoteEvent"))
  local trainingEvent = add(remotes, "Event", node("Event", "RemoteEvent"))
  trainingState.OnClientEvent, trainingEvent.OnClientEvent = signal(), signal()
  local regularRemotes = add(rs, "Remotes", node("Remotes"))
  local miss = add(regularRemotes, "BallMiss", node("BallMiss", "RemoteEvent"))
  miss.OnClientEvent = signal()
  local tap = add(rs, "TouchTap", node("TouchTap", "BindableEvent"))
  function tap:Fire() t.trainingCalls += 1 end
  local blockRemote = add(remotes, "Block", node("Block", "RemoteEvent"))
  env._G.pbq = node("Pbq", "RemoteEvent")
  function t:snapshot(overrides)
    local s = { position = vec(12, 10, 0), direction = vec(-1, 0, 0), speed = 100,
      maxSpeed = 600, accel = 7, curveTime = 1, curveTimeMax = 1, serverTime = self.now,
      flightTime = 0.3, targetId = 1 }
    for k, v in pairs(overrides or {}) do s[k] = v end
    rep.history = { s }
    renderedBall.Position = s.position
    rep.syncData.TargetPlayerID, workspace.attrs.GameBallTarget = s.targetId, s.targetId
    return s
  end
  function t:advance(duration)
    local final = self.now + duration
    local iterations = 0
    while true do
      local selected
      for _, job in ipairs(self.jobs) do
        if not job.cancelled and job.at <= final and (not selected or job.at < selected.at) then selected = job end
      end
      if not selected then break end
      selected.cancelled = true
      self.now = selected.at
      selected.callback()
      iterations += 1
      assert(iterations < 20000, "scheduler did not make progress")
    end
    self.now = final
    ability.Cooldown = math.max(0, ability.Cooldown - duration)
    for i = #ability.ClickInstances, 1, -1 do
      if self.now - ability.ClickInstances[i].at > 1 then table.remove(ability.ClickInstances, i) end
    end
  end
  -- The live test copy bypasses only the updater and the pure-helper return.
  local instrumented = SCRIPT:gsub('if %.%.%. == "__AP_TEST__" then', 'if ... == "__AP_PURE_ONLY__" then', 1)
  instrumented = instrumented:match("(.-)%-%- Check the public commit feed") ..
    "return { Game = Game, AP = AP, AS = AS, Spam = Spam, Runtime = Runtime, flight = function() return match end }\nend)()"
  t.internal = loadIn(instrumented, env, "ap_lab")("__AP_TEST__")
  t.pure = loadIn(SCRIPT, env, "pure-new")("__AP_TEST__")
  t.baseline = loadIn(BASELINE, env, "pure-old")("__AP_TEST__")
  t.env, t.player, t.root, t.humanoid, t.other, t.ability, t.fierce, t.rep = env, player, root, humanoid, other, ability, fierce, rep
  t.workspace, t.heartbeat, t.miss, t.trainingState, t.trainingEvent = workspace, heartbeat, miss, trainingState, trainingEvent
  t.addArea = function(_, area) t.areas = { area }; tagAdded:Fire(area) end
  t.dependencies = { ball = ball, vectors = vectors, feel = feel, bounds = bounds, bounce = bounce }
  function t:tick() self.heartbeat:Fire(1 / 60) end
  function t:clean() self.env.AutoParryLabStop() end
  return t
end

local function run(name, callback)
  callback()
  print("PASS: " .. name)
end

run("AP uses native deflect and keeps one reservation per incoming flight", function()
  local t = create(); t:snapshot(); t:tick(); t:advance(0)
  check(t.env.AutoParryLabStats().errors == 0, tostring(t.env.AutoParryLabStats().lastError))
  check(t.nativeCalls == 1, "AP did not dispatch native Deflect")
  for _ = 1, 10 do t:advance(0.01); t:tick() end
  check(t.nativeCalls == 1, "duplicate request for the same incoming flight")
  t:clean()
end)
local function admissionFixture()
  local t = create()
  t.internal.AP.dispatch = function() end
  t.internal.Spam.update = function() return false end
  t:snapshot({ speed = 400 }); t:tick(); t:advance(0)
  return t
end
local function reciprocal(t)
  t.internal.Game.clashHit(vec(8, 10, 0), 1)
  t:advance(0.05)
  t.internal.Game.clashHit(vec(8, 10, 0), 2)
  t.workspace.attrs.LastParryAt, t.workspace.attrs.LastParryBy, t.workspace.attrs.LastParryTarget = t.now, 2, 1
  t.internal.AS.dirty = true
  t:snapshot({ speed = 400 }); t:tick(); t:advance(0)
end
run("AS preserves reciprocal receipt, contact/cadence and all admission exclusions", function()
  local t = admissionFixture()
  t.clash = true
  check(not t.internal.AS:admit(t.ability, t.now), "native clash alone incorrectly activates spam")
  reciprocal(t)
  check(t.internal.AS:admit(t.ability, t.now) ~= false, "confirmed reciprocal entry lost: " .. tostring(t.env.AutoParryLabStats().spamAdmissionReason) .. " / " .. tostring(t.env.AutoParryLabStats().lastError))
  t:clean()
  for case, mutation in ipairs({
    function(x) x.internal.AS.entry = nil end,
    function(x) x.internal.AS.ownAt = nil end,
    function(x) x.internal.AS.entry.at -= 5 end,
    function(x) x.workspace.attrs.LastParryBy = 3; x.internal.AS.dirty = true end,
    function(x) x.ability.Cooldown = 0.2 end,
    function(x) x.internal.AP:onManifest() end,
    function(x) x.other.root.Position = vec(50, 10, 0) end,
    function(x) x.other.attrs.Lives = 0 end,
  }) do
    local x = admissionFixture(); reciprocal(x); mutation(x)
    check(not x.internal.AS:admit(x.ability, x.now), "required activation criterion was removed: " .. case)
    x:clean()
  end
end)
run("AS close-target path is sampled on the transition, not later approach", function()
  local t = admissionFixture()
  t:advance(0.01); t:snapshot({ targetId = 2, position = vec(4, 10, 0) }); t:tick()
  t.workspace:SetAttribute("GameBallTarget", 1)
  t.workspace:SetAttribute("GameBallTarget", 2)
  t.workspace:SetAttribute("GameBallTarget", 1)
  t:advance(0.01); t:snapshot({ position = vec(4, 10, 0) }); t:tick()
  local entry = t.internal.AS:admit(t.ability, t.now)
  check(type(entry) == "table" and entry.reason == "close-target-transition", "close target transition was removed: " .. tostring(t.env.AutoParryLabStats().spamAdmissionReason) .. "/" .. tostring(t.internal.Game.closeTargetReceipt) .. "/" .. tostring(t.env.AutoParryLabStats().lastError))
  t:advance(0.2); t:snapshot({ position = vec(4, 10, 0) }); t:tick()
  check(not t.internal.AS:admit(t.ability, t.now), "expired close receipt activated spam")
  t:clean()
end)
run("Fierce requires a confirmed nonfatal BallMiss and newer synchronized flight", function()
  local t = create(); t:snapshot(); t:tick(); t:advance(0.02)
  t.ability.Cooldown, t.ability.PendingPredictUntil = 1, t.now - 1
  t:snapshot(); t:tick()
  check(t.fierceCalls == 0, "expired local prediction activated Fierce")
  t.miss.OnClientEvent:Fire(true, 2)
  t:advance(0.02); t:snapshot(); t:tick()
  check(t.fierceCalls == 1, "confirmed miss did not enable Fierce")
  t:advance(0.02); t:snapshot(); t:tick()
  check(t.fierceCalls == 1, "same receipt activated Fierce twice")
  check(t.env.AutoParryLabStats().errors == 0, tostring(t.env.AutoParryLabStats().lastError))
  t:clean()
  local fatal = create(); fatal:snapshot(); fatal:tick(); fatal:advance(0.02)
  fatal.miss.OnClientEvent:Fire(false, 2)
  fatal:advance(0.02); fatal:snapshot(); fatal:tick()
  check(fatal.fierceCalls == 0, "fatal damage receipt triggered a retroactive rescue")
  fatal:clean()
end)
run("shared deflect enforces cooldown, focus and native click budget for AP and spam", function()
  for case, mutation in ipairs({
    function(t) t.focus = true end,
    function(t) t.ability.Cooldown = 1 end,
    function(t) for _ = 1, 50 do table.insert(t.ability.ClickInstances, { at = t.now, Time = 1 }) end end,
  }) do
    local t = admissionFixture(); mutation(t)
    check(not t.internal.Game.deflect(t.ability), "shared input gate bypassed")
    check(t.nativeCalls == 0, "rejected request reached native deflect")
    t:clean()
  end
end)
run("one heartbeat owns AP and spam, and stop restores hooks and settings", function()
  local t = admissionFixture()
  local heartbeatCount = 0
  for _, c in ipairs(t.heartbeat.connections) do if c.Connected then heartbeatCount += 1 end end
  check(heartbeatCount == 1, "multiple click/evaluation heartbeat motors")
  local wrapped = t.ability.SendPress
  t:clean()
  check(t.ability.SendPress ~= wrapped, "native send hook was not restored")
  check(t.player.attrs.Setting_SwordSounds == nil, "native sound setting was not restored")
  check(t.env.AutoParryLabStop == nil, "stop export leaked")
  for _, c in ipairs(t.heartbeat.connections) do check(not c.Connected, "heartbeat listener leaked") end
  local calls = t.nativeCalls
  t:advance(1); t:tick()
  check(t.nativeCalls == calls, "stopped evaluator produced a click")
end)
local function helpers(t)
  local d = t.dependencies
  return { kill = 4, kill2 = 16, feel = d.feel.Multiplier, bounds = d.bounds.Clamp,
    bounce = d.bounce.Move, curve = d.bounce.CurveTime,
    steer = function(...) return d.vectors:SteerDirection(...) end,
    descent = function(...) return d.vectors:LimitDescent(...) end }
end
run("AP prediction and motion cache preserve baseline outputs across 500 trajectories", function()
  local t = create(); local h = helpers(t)
  math.randomseed(721)
  for i = 1, 500 do
    local function random(a, b) return a + math.random() * (b - a) end
    local sample = t:snapshot({ position = vec(random(-100, 100), random(1, 50), random(-100, 100)),
      direction = vec(random(-1, 1), random(-1, 1), random(-1, 1)).Unit,
      speed = random(16, 600), accel = random(0, 20), curveTime = random(0, 1), curveTimeMax = 1,
      grace = i % 7 == 0, oldGrace = i % 14 == 0, possessed = i % 11 == 0,
      noSpeedFeel = i % 13 == 0, bouncesLeft = i % 3, flightTime = random(0, 1) })
    local old, new = t.baseline.feed(), t.pure.feed()
    old.sample, new.sample = sample, sample
    local age, radius, horizon = random(0, 0.5), random(8.5, 16), random(0.1, 0.8)
    local velocity = vec(random(-16, 16), random(-8, 8), random(-16, 16))
    local motion = i % 2 == 0 and vec(velocity.X, 0, velocity.Z) or nil
    for _, stationary in ipairs({ false, true }) do
      local expected = t.baseline.predict(old, age, t.root.Position, velocity, radius, horizon, h, motion, stationary)
      local actual = t.pure.predict(new, age, t.root.Position, velocity, radius, horizon, h, motion, stationary)
      check(expected == actual, "AP trajectory/cache differs from baseline " .. i)
    end
  end
  t:clean()
end)
run("AP physics still matches native simulation including grace, possession and bounces", function()
  local t = create(); local h = helpers(t)
  local nativeEnv = setmetatable({ deps = t.dependencies, Vector3 = Vector3 }, { __index = t.env })
  local reference = loadIn(NATIVE, nativeEnv, "native-simulation")()
  math.randomseed(993)
  for i = 1, 500 do
    local function random(a, b) return a + math.random() * (b - a) end
    local s = t:snapshot({ position = vec(random(-100, 100), random(1, 50), random(-100, 100)),
      direction = vec(random(-1, 1), random(-1, 1), random(-1, 1)).Unit,
      speed = random(16, 600), accel = random(0, 20), curveTime = random(0, 1), curveTimeMax = 1,
      grace = i % 7 == 0, oldGrace = i % 14 == 0, possessed = i % 11 == 0,
      noSpeedFeel = i % 13 == 0, bouncesLeft = i % 3, flightTime = random(0, 1) })
    t.wall = i % 3 == 0 and 40 or nil
    local q = { p = s.position, d = s.direction.Unit, speed = s.speed, accel = s.accel, cap = s.maxSpeed,
      curve = s.curveTime, curveMax = s.curveTimeMax, bounces = s.grace and 0 or s.bouncesLeft,
      flight = s.flightTime, grace = s.grace, oldGrace = s.oldGrace, possessed = s.possessed, feel = not s.noSpeedFeel }
    local duration = random(0.01, 0.5)
    local expected = reference:SimulateFrom(s, duration, t.root.Position, duration)
    local remaining = duration
    while remaining > 0.0001 do
      local dt = math.min(remaining, 1 / 128); remaining -= dt
      t.pure.step(q, dt, t.root.Position, h)
    end
    check((q.p - expected).Magnitude < 1e-7, "native physics mismatch " .. i .. " delta=" .. (q.p - expected).Magnitude .. " grace=" .. tostring(s.grace) .. " possessed=" .. tostring(s.possessed))
  end
  t:clean()
end)
run("spam lifecycle preserves methods, shares deflect and never bypasses cooldown", function()
  local t = create()
  t.internal.AP.dispatch = function() end
  local update = t.internal.Spam.update
  t.internal.Spam.update = function() return false end
  t:snapshot({ speed = 400 }); t:tick(); t:advance(0)
  reciprocal(t)
  t.clash = true
  t.internal.Spam.update = update
  t:tick()
  check(t.nativeCalls == 1, "admitted spam did not call shared deflect")
  check(type(t.internal.Spam.update) == "function", "spam reset destroyed its methods")
  t:advance(0.02); t:snapshot({ speed = 400 }); t:tick()
  check(t.nativeCalls == 1, "spam bypassed native cooldown")
  t.ability.Cooldown = 0
  t:advance(0.02); t:snapshot({ speed = 400 }); t:tick()
  check(t.nativeCalls == 2, "spam did not resume when native cooldown cleared")
  t.miss.OnClientEvent:Fire(true, 2)
  check(t.internal.Spam.state.ability == nil, "confirmed miss did not stop spam")
  t:clean()
end)
run("training keeps native TouchTap, fast-red timing, packet order and despawn reset", function()
  local t = create(); t.player.attrs.Lives = 0
  local area = node("TrainingArea", "Model")
  local areas = add(area, "Areas", node("Areas"))
  local zone = add(areas, "Zone", node("Zone", "BasePart"))
  zone.Size = vec(100, 100, 100)
  zone.CFrame = { PointToObjectSpace = function(_, p) return p - t.root.Position end }
  t:addArea(area)
  t.trainingState.OnClientEvent:Fire(area, vec(10, 10, 0), vec(-600, 0, 0), t.now, 1, nil, 600)
  t:tick()
  check(t.trainingCalls == 1 and t.nativeCalls == 0, "training did not use native input")
  t:advance(0.1)
  t.trainingState.OnClientEvent:Fire(area, vec(1, 10, 0), vec(-600, 0, 0), t.now - 1, 1, nil, 600)
  t:tick(); check(t.trainingCalls == 1, "out-of-order training state rearmed input")
  t.trainingEvent.OnClientEvent:Fire("BallDespawn", area); t:tick()
  check(t.internal.flight().sample == nil, "training despawn did not reset its flight")
  check(t.env.AutoParryLabStats().errors == 0, tostring(t.env.AutoParryLabStats().lastError))
  t:clean()
end)
print("All " .. tests .. " assertions passed.")
