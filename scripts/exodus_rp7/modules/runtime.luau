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
function Spam.bindViews(who, camera)
  if who == Spam.boundWho and camera == Spam.boundCamera then return end
  Spam.boundWho, Spam.boundCamera = who, camera
  Runtime.bind("as-view", camera, camera and camera:GetPropertyChangedSignal("CFrame"), Spam.localViewChanged)
  Runtime.bind("as-remote", who, who and who:GetAttributeChangedSignal("CamCFrame"), Spam.remoteViewChanged)
  Runtime.bind("as-dash", who, who and who:GetAttributeChangedSignal("IsDashing"), Spam.recheck)
  Runtime.bind("as-dark", who, who and who:GetAttributeChangedSignal("DarkSealed"), Spam.recheck)
end
Runtime.track(player:GetAttributeChangedSignal("IsDashing"):Connect(Spam.recheck))
Runtime.track(player:GetAttributeChangedSignal("DarkSealed"):Connect(Spam.recheck))
Runtime.track(workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(Spam.recheck))
Runtime.track(Run.PostSimulation:Connect(function()
  if Spam.opponentId and root and Spam.dashPart then
    local a = Game.blockAbility()
    if a and Spam.dashRisk(a, Spam.dashWho, Spam.dashPart, workspace:GetAttribute("GameBallTarget")) then
      Spam.stopExchange("dash-return")
    end
  end
end))
function Game.bindSpamExitSignals()
  local data = child(workspace, "BallData")
  Runtime.bind("spam-frozen", data, data and data:GetAttributeChangedSignal("Frozen"), function()
    Spam.recheck()
    Game.queueEvaluation()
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
  D.maxFrameMs = max(D.maxFrameMs or 0, dt * 1000)
  if dt >= 0.05 then S.frameStalls = (S.frameStalls or 0) + 1 end
  Game.lastFrame = clamp(dt, 0.001, 0.25)
  frame = frame * 0.8 + Game.lastFrame * 0.2
  if clock() - lastPing >= 0.1 then
    local ok, e = pcall(Game.maintenance)
    if not ok then Runtime.report(e) end
  end
  if AP.enabled then Runtime.queue() end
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
