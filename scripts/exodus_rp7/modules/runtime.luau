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
