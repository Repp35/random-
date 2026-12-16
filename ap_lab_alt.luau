-- AP Lab ALT | Blitz Ball | Native input and RallyLab prediction.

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

-- Blitz Ball adapter. No Phantom Ball modules or admin AutoParry remote.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Run = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Collection = game:GetService("CollectionService")
local Tween = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local player = Players.LocalPlayer
local lab = RS:WaitForChild("RallyLab", 12)
assert(lab and lab:FindFirstChild("Tuning") and lab:FindFirstChild("Flight") and lab:FindFirstChild("RallyRules"), "Blitz Ball RallyLab unavailable")
local T = require(lab.Tuning)
local Flight = require(lab.Flight)
local Rules = require(lab.RallyRules)
local AbilityFlight = require(lab:WaitForChild("AbilityFlight"))
local Preferences = require(RS:WaitForChild("BlitzPreferences"))
local Motion = lab:WaitForChild("Motion")
local Control = lab:WaitForChild("Control")
local env = getgenv and getgenv() or _G
local uid = player.UserId
local settings = env.BlitzAPLabSettings or { AP = true, AutoSpam = true, Spam = false, UI = true }
if settings.ClickFX == nil then settings.ClickFX = false end
env.BlitzAPLabSettings = settings
local connections, running, gui = {}, true, nil
local snapshot, attempted, armUntil, nextReady, lastPress = nil, nil, 0, 0, -math.huge
local backendAt, backend, backendAction, callbackRetry = 0, nil, nil, 0
local ping, pingAt, jitter = 0, 0, 0
local apVariationKey, apVariation = nil, 0
local rng = Random.new()
local clashTokens, tokenAt = 4, 0
local fxScale, fxBase, fxTween, fxOwned, fxSound, fxButton
local fxAt = -math.huge
local updateThread, pendingUpdate, stepBusy
local now = function() return workspace:GetServerTimeNow() end
local function connect(signal, fn)
  local c = signal:Connect(fn)
  connections[#connections + 1] = c
  return c
end
local function root(id)
  local character
  if id == 0 then character = Collection:GetTagged("RallyTrainingBot")[1]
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
local function finite(x) return type(x) == "number" and x == x and math.abs(x) < math.huge end
local function vec(x) return typeof(x) == "Vector3" end
local function valid(s)
  return type(s) == "table" and finite(s.r) and finite(s.l) and finite(s.t)
end
local function legKey(s)
  return tostring(s.r) .. ":" .. tostring(s.l) .. ":" .. tostring(s.recovery)
end
local function accept(s)
  if not valid(s) then return false end
  local old = snapshot
  if old and (s.r < old.r or (s.r == old.r and (s.l < old.l or (s.l == old.l and s.t < old.t)))) then return false end
  if old and s.r == old.r and s.l == old.l and s.t == old.t and s.recovery == old.recovery and s.target == old.target and s.active == old.active then return false end
  if old and s.r ~= old.r then
    attempted, armUntil, nextReady, lastPress = nil, 0, 0, -math.huge
  elseif old and (s.l ~= old.l or s.recovery ~= old.recovery or s.target ~= old.target) then
    attempted, armUntil = nil, 0
    nextReady = finite(s.targetReady) and s.targetReady or 0
  end
  if not s.active then attempted, armUntil, nextReady = nil, 0, 0 end
  snapshot = s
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
      virtual:SendKeyEvent(false, key, false, game)
      return true
    end
    return backend
  end
end
-- Cosmetic feedback only; never fires an input signal or changes the parry decision.
local function clearFX()
  if fxTween then fxTween:Cancel(); fxTween = nil end
  if fxScale and fxScale.Parent then
    if fxOwned then fxScale:Destroy() else fxScale.Scale = fxBase end
  end
  fxScale, fxBase, fxOwned, fxButton = nil, nil, nil, nil
end
local function findPath(node, ...)
  for _, name in ipairs({...}) do
    node = node and node:FindFirstChild(name)
    if not node then return nil end
  end
  return node
end
local function visibleButton(button)
  if not button or not button:IsA("GuiButton") then return false end
  local node = button
  while node do
    if node:IsA("GuiObject") and not node.Visible then return false end
    if node:IsA("LayerCollector") and not node.Enabled then return false end
    node = node.Parent
  end
  return true
end
local function feedback(t, mode)
  if not settings.ClickFX or not running then return end
  -- Coalesce high-frequency spam effects to keep audio and rendering lightweight.
  if t - fxAt < (mode == "AP" and 0.045 or 0.075) then return end
  fxAt = t
  local ui = findPath(player, "PlayerGui", "Interface")
  local mobile = findPath(ui, "MobileUI", "Buttons", "Jump", "BLOCK", "Button")
  local hud = findPath(ui, "HUD", "Bottom", "Abilities", "Block", "Button")
  local button = visibleButton(mobile) and mobile or (visibleButton(hud) and hud or nil)
  if button ~= fxButton or not fxScale or not fxScale.Parent then
    clearFX()
    if button then
      fxButton = button
      fxScale = button:FindFirstChildOfClass("UIScale")
      fxOwned = not fxScale
      if fxOwned then fxScale = Instance.new("UIScale"); fxScale.Parent = button end
      fxBase = fxScale.Scale
    end
  end
  if fxScale then
    if fxTween then fxTween:Cancel() end
    fxScale.Scale = fxBase * 1.035
    fxTween = Tween:Create(fxScale, TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = fxBase})
    fxTween:Play()
  end
  if not fxSound or not fxSound.Parent then
    fxSound = findPath(SoundService, "Master", "SFX", "UI", "Click")
  end
  if fxSound and fxSound:IsA("Sound") then SoundService:PlayLocalSound(fxSound) end
end
local function press(t, gap, mode, clash)
  local missReady = player:GetAttribute("BlockMissCooldownEndsAt") or 0
  if t - lastPress + 1e-5 < gap or t + T.DeflectInputBuffer < missReady or UIS:GetFocusedTextBox() or player:GetAttribute("CapturingCombatKey") == true then return false end
  if clash then
    -- Mirror the native client token budget: capacity 4, replenishment 40/s.
    clashTokens = math.min(4, clashTokens + math.max(0, t - tokenAt) * 40)
    tokenAt = t
    if clashTokens < 1 then return false end
  end
  local fn = resolveBackend(t)
  if not fn then return false end
  local ok, sent = pcall(fn)
  if not ok or not sent then
    if not ok then
      if backendAction then callbackRetry = t + 5 end
      backend, backendAt = nil, t
    end
    return false
  end
  lastPress = t
  if clash then clashTokens -= 1 end
  if settings.ClickFX then task.defer(function() pcall(feedback, t, mode) end) end
  return true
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
  return target == nil or target == id
end
-- One prediction per decision, native flight/curve/capture rules, no visual ball polling.
local function predict(s, me, t, horizon)
  if not vec(s.p) or not vec(s.d) or not finite(s.s) or not vec(s.aim) then return false end
  if s.serveAt and t < s.serveAt then return false end
  local kind = s.ability and s.ability.Kind
  if kind then return false end -- Native predictDeflect waits for scripted flight release.
  local pos, direction, speed, sim = s.p, s.d, s.s, s.t
  local center = me.Position
  local velocity = me.AssemblyLinearVelocity
  local isClash = (s.clash or 0) > 0
  local other = root(s.other)
  local otherAim = other and other.Position or s.otherAim
  local reach, contactRadius
  if isClash and vec(otherAim) then
    local separation = (center - otherAim).Magnitude
    reach = Rules.clashReach(separation)
    contactRadius = Rules.clashContactRadius(separation)
  end
  local contact = s.contact
  if finite(contact) then return contact <= t + horizon and t - contact <= T.LateWindow end
  if isClash and s.clashTrailing == uid then return false end
  local finish = math.min(t + horizon, s.t + 0.5)
  if finish <= s.t then return false end
  local duration = math.max(0, finish - s.t)
  local maxTravel = (math.max(speed, 0) + (finite(s.backBoost) and math.abs(s.backBoost) or T.CurveBackBoost) + T.Acceleration * duration) * duration
  local maxReach = math.max(T.BodyRadius + T.BallRadius + (reach or T.DeflectReach), contactRadius or 0)
  if (pos - center).Magnitude > maxReach + maxTravel + velocity.Magnitude * (duration + 0.1) then return false end
  local previousAim = s.aim
  -- Do not treat an old snapshot as a current contact before simulating its age.
  local bend = vec(s.bend) and s.bend or Vector3.zero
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
      return hitAt >= t - T.LateWindow and hitAt <= t + horizon
    end
    pos, direction, speed, sim, previousAim = newPos, newDir, newSpeed, when, aim
    if when >= t and when <= finish and Flight.canDeflect(pos, direction, speed, aim, when, nil, reach) then return true end
  end
  return false
end
local function tick()
  local t = now()
  local me = living()
  local s = snapshot
  if not me or not s or not s.active or not table.find(s.players or {}, uid) or t - s.t > 0.45 then return end
  if s.serveAt and t < s.serveAt then return end
  local clash = (s.clash or 0) > 0 and (s.target == uid or s.other == uid)
  local gap = clash and math.max(T.WireInputMinGap, 1 / 40) or T.InputMinGap
  if s.clashTrailing == uid then return end
  if settings.Spam then
    press(t, gap, "Spam", clash)
    return
  end
  if settings.AutoSpam and inClash(s, me) and not s.ability then
    press(t, gap, "Auto Spam", true)
    return
  end
  if not settings.AP or s.target ~= uid or s.clashTrailing == uid then return end
  local key = legKey(s)
  if attempted == key and t < armUntil then return end
  -- Discard an expired reservation; a different leg always has priority.
  if attempted == key then attempted = nil end
  local cooldown = clash and 0 or (player:GetAttribute("BlockCooldownEndsAt") or 0)
  local ready = math.max(nextReady, s.targetReady or 0, cooldown, player:GetAttribute("BlockMissCooldownEndsAt") or 0)
  local buffer = clash and T.ClashInputBuffer or T.DeflectInputBuffer
  if t + buffer < ready then return end
  if not clash and (t < (player:GetAttribute("BlitzReturnUntil") or 0) or t < (player:GetAttribute("BlitzDrumArmedUntil") or 0)) then return end
  if t - lastPress < gap then return end
  if t >= pingAt then
    pingAt = t + 0.5
    local ok, value = pcall(player.GetNetworkPing, player)
    if ok and finite(value) then
      jitter = jitter * 0.75 + math.abs(value - ping) * 0.25
      ping = value
    end
  end
  local speed = finite(s.s) and s.s or 0
  local dynamic = math.clamp(speed / T.ClashMaxSpeed, 0, 1) * 0.09
  local lead = math.clamp(ping * 2 + jitter * 2 + 3 * T.Step + dynamic, 0.065, 0.28)
  -- A small, stable per-leg variation in normal play; never delays a defense.
  -- Do not introduce timing variation into clash or late-contact recovery.
  if not clash and not s.contact then
    if apVariationKey ~= key then
      apVariationKey, apVariation = key, rng:NextNumber(0, 0.008)
    end
    lead = math.min(0.28, lead + apVariation)
  end
  if predict(s, me, t, lead) and press(t, gap, "AP", clash) then
    attempted, armUntil = key, math.max(t, ready) + T.DeflectDuration
  end
end
local function safeTick()
  if not running or stepBusy then return end
  stepBusy = true
  pcall(tick)
  stepBusy = false
end
local function stop()
  if not running then return end
  running = false
  clearFX()
  for _, c in ipairs(connections) do c:Disconnect() end
  if gui then gui:Destroy() end
  if env.BlitzAPLabStop == stop then
    env.BlitzAPLabStop, env.BlitzAPLabStats = nil, nil
  end
end
-- Replace only the previous ALT runtime, not Phantom Ball.
if type(env.BlitzAPLabStop) == "function" then pcall(env.BlitzAPLabStop) end
env.BlitzAPLabStop = stop
env.BlitzAPLabStats = nil
connect(Motion.OnClientEvent, function(s) if accept(s) then safeTick() end end)
connect(Control.OnClientEvent, function(kind, a, b, c, d)
  if kind == "state" then
    accept(a)
  elseif kind == "result" and valid(c) then
    local current = snapshot
    if current and (c.r < current.r or (c.r == current.r and c.l < current.l)) then return end
    accept(c)
    if not snapshot or c.r ~= snapshot.r or c.l ~= snapshot.l then return end
    if finite(d) then nextReady = math.max(nextReady, d) end
    if b == "Too early" or b == "Window missed" or b == "Too late" or b == "Cooldown" then
      if not attempted or attempted == legKey(c) then attempted, armUntil = nil, 0 end
    elseif b == "Returned" then
      -- A response for an older press must not clear a newer AP reservation.
      if attempted and attempted ~= legKey(snapshot) then attempted, armUntil = nil, 0 end
    end
  end
  safeTick()
end)
connect(Run.Heartbeat, safeTick)
connect(Run.RenderStepped, safeTick)
connect(player.CharacterAdded, function()
  snapshot = nil
  attempted, armUntil, nextReady, lastPress = nil, 0, 0, -math.huge
  settings.Spam = false
  apVariationKey, apVariation = nil, 0
  clashTokens, tokenAt = 4, now()
end)
-- Small mobile/desktop interface. Manual Spam overrides AP and Auto Spam.
local buttons = {}
local function refresh()
  for key, b in pairs(buttons) do
    b.Text = (key == "AutoSpam" and "Auto Spam" or key == "ClickFX" and "Click FX" or key) .. (settings[key] and " ON" or " OFF")
    b.BackgroundColor3 = settings[key] and Color3.fromRGB(35, 103, 79) or Color3.fromRGB(44, 46, 55)
  end
end
local function toggle(key)
  settings[key] = not settings[key]
  if key == "ClickFX" and not settings.ClickFX then clearFX() end
  refresh()
end
if settings.UI then
  gui = Instance.new("ScreenGui")
  gui.Name = "BlitzAPLabALT"
  gui.ResetOnSpawn = false
  gui.DisplayOrder = 15
  gui.Parent = player:WaitForChild("PlayerGui")
  local frame = Instance.new("Frame")
  frame.Name = "Controls"
  frame.Size = UDim2.fromOffset(112, 173)
  frame.Position = typeof(settings.UIPosition) == "UDim2" and settings.UIPosition or UDim2.new(0, 10, 0.5, -86)
  frame.BackgroundColor3 = Color3.fromRGB(25, 27, 32)
  frame.Parent = gui
  local corner = Instance.new("UICorner", frame)
  corner.CornerRadius = UDim.new(0, 8)
  local handle = Instance.new("TextLabel")
  handle.Name = "DragHandle"
  handle.Size = UDim2.new(1, 0, 0, 22)
  handle.BackgroundTransparency = 1
  handle.Text = "AP Lab  :: "
  handle.TextColor3 = Color3.fromRGB(180, 184, 195)
  handle.Font = Enum.Font.GothamMedium
  handle.TextSize = 11
  handle.Active = true
  handle.Parent = frame
  local controls = Instance.new("Frame")
  controls.BackgroundTransparency = 1
  controls.Position = UDim2.fromOffset(0, 22)
  controls.Size = UDim2.new(1, 0, 1, -22)
  controls.Parent = frame
  local layout = Instance.new("UIListLayout", controls)
  layout.Padding = UDim.new(0, 3)
  layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
  layout.VerticalAlignment = Enum.VerticalAlignment.Center
  for _, key in ipairs({"AP", "AutoSpam", "Spam", "ClickFX"}) do
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(102, 32)
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamMedium
    b.TextSize = 12
    b.AutoButtonColor = true
    b.Parent = controls
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
    buttons[key] = b
    connect(b.Activated, function() toggle(key) end)
  end
  local dragInput, dragStart, startPosition
  local function moveTo(x, y)
    local bounds = gui.AbsoluteSize
    local size = frame.AbsoluteSize
    frame.Position = UDim2.fromOffset(math.clamp(x, 0, math.max(0, bounds.X - size.X)), math.clamp(y, 0, math.max(0, bounds.Y - size.Y)))
    settings.UIPosition = frame.Position
  end
  connect(handle.InputBegan, function(input)
    if dragInput then return end
    local kind = input.UserInputType
    if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then return end
    dragInput, dragStart, startPosition = input, input.Position, frame.AbsolutePosition - gui.AbsolutePosition
  end)
  connect(UIS.InputChanged, function(input)
    if not dragInput then return end
    if input ~= dragInput and not (dragInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement) then return end
    local delta = input.Position - dragStart
    moveTo(startPosition.X + delta.X, startPosition.Y + delta.Y)
  end)
  connect(UIS.InputEnded, function(input)
    if input == dragInput then dragInput = nil end
  end)
  connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
    local p = frame.AbsolutePosition - gui.AbsolutePosition
    moveTo(p.X, p.Y)
  end)
  refresh()
end
connect(UIS.InputBegan, function(input, processed)
  if processed or UIS:GetFocusedTextBox() then return end
  if input.KeyCode == Enum.KeyCode.F6 then toggle("AP")
  elseif input.KeyCode == Enum.KeyCode.F7 then toggle("AutoSpam")
  elseif input.KeyCode == Enum.KeyCode.F8 then toggle("Spam")
  elseif input.KeyCode == Enum.KeyCode.F9 then toggle("ClickFX") end
end)
Control:FireServer("sync")
-- Stage updates while a rally is active; activate only outside play.
updateThread = task.spawn(function()
  local known = loadedRevision
  while running do
    task.wait(10)
    if not running then break end
    local ok, chunk, revision, date, text = pcall(downloadLatest, known, loadedSource, env.AutoParryLabAltFailedUpdate)
    if ok then
      if chunk then pendingUpdate = { chunk, revision, date, text }; known = revision
      elseif revision then known = revision end
    else
      warn("[AP Lab ALT] Update unavailable: " .. tostring(chunk))
    end
    if pendingUpdate and (not snapshot or not snapshot.active) then
      local u = pendingUpdate
      pendingUpdate = nil
      local success, err = pcall(u[1], LOADER_MARKER, u[3], u[2], u[4])
      if success and env.BlitzAPLabStop ~= stop then
        env.AutoParryLabAltFailedUpdate = nil
        break
      end
      env.AutoParryLabAltFailedUpdate = { revision = u[2], error = tostring(err) }
      warn("[AP Lab ALT] Update failed: " .. tostring(err))
      if not running and type(loadedSource) == "string" then
        local rollback = loadstring(loadedSource)
        if rollback then pcall(rollback, LOADER_MARKER, loadedCommitDate, loadedRevision, loadedSource) end
      end
    end
  end
end)
return stop
