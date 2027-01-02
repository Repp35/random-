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
