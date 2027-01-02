--!strict
-- [[ interface ]]

task.spawn(function()
  local ok, err = pcall(function()
    local fetched, source = pcall(httpGet, "https://raw.githubusercontent.com/Repp35/ExodusUI/main/dist/main.luau")
    if not fetched then source = httpGet("https://cdn.jsdelivr.net/gh/Repp35/ExodusUI@main/dist/main.luau") end
    local chunk, compileError = loadstring(source)
    assert(chunk, compileError)
    local ui = chunk()
    if not running then return end
    ui:SetConfigFolder("ExodusRP7")
    ui:SetTheme("Dark")
    local title = "Exodus Hub [ RP7 remake ] - v" .. D.version
    local window = ui:CreateWindow({ Title = title, SubTitle = "By deltapolinha_2915", Theme = "Dark", Logo = true })
    Game.uiWindow = window
    local combat = window:AddTab({ Title = "Combat", Icon = "exodus.catalog.swords" })
    local restarting = false
    Game.restartUi = function()
      if not running or restarting then return false end
      restarting = true
      local ready, restart, revision, date, source = pcall(downloadLatest)
      if not ready then
        restarting = false
        Runtime.report(restart)
        ui:Notify({ Title = "Restart", Content = "Download failed. Try again.", Channel = "toast" })
        return false
      end
      Runtime.stop()
      local started, reason = pcall(restart, LOADER_MARKER, date, revision, source)
      if not started then Runtime.report(reason) end
      return started
    end
    window:AddFooterButton({ Id = "restart", Title = "Restart", Icon = "exodus.restart", Callback = Game.restartUi })
    local parrySection = combat:AddSection("Auto Parry")
    local autoParry = parrySection:AddToggle("AutoParry", {
      Title = "Auto Parry",
      Default = true,
      Callback = function(value)
        AP.enabled = value == true
        Runtime.queue()
      end,
    })
    Game.apToggle = autoParry
    autoParry:AddChildren({ AlwaysVisible = true }):AddToggle("ParryOnDeath", {
      Title = "Re-enable on Death",
      Default = false,
      Callback = function(value) AP.onDeath = value end,
    })
    local apMethods = { ["Deflect()"] = "Nativo", ["optimizedNativeClick()"] = "Nativo otimizado", ["MouseButton1Down"] = "Button" }
    autoParry:AddChildren():AddDropdown("APClickMethod", {
      Title = "AP Click Method",
      Values = { "Same as Spam", "Deflect()", "optimizedNativeClick()", "MouseButton1Down" },
      Default = "Same as Spam",
      Callback = function(value) CONFIG.apClickMethod = apMethods[value] end,
    })
    autoParry:AddChildren():AddSlider("APPrecision", {
      Title = "AP Precision",
      Default = 100,
      Min = 1,
      Max = 100,
      Step = 1,
      Suffix = "%",
      Callback = function(value)
        if finite(value) then CONFIG.apPrecision = clamp(value, 1, 100) end
      end,
    })
    local dynamic = parrySection:AddToggle("DynamicParry", {
      Title = "Dynamic Parry",
      Description = "Ativa o spam ao tocar no botão de defesa.",
      Default = false,
      Callback = function(value)
        Spam.dynamicEnabled = value
        if not value then Spam.endDynamic() end
        if Spam.refreshDynamicUI then Spam.refreshDynamicUI() end
      end,
    })
    local options = dynamic:AddChildren()
    local function activation(parent, id, default, change)
      parent:AddSegmented(id, {
        Title = "Activation Mode",
        Values = { "Hold", "Toggle" },
        Default = default,
        Callback = change,
      })
    end
    activation(options, "DynamicParryMode", "Hold", function(value)
      Spam.endDynamic()
      Spam.dynamicMode = value
    end)
    options:AddToggle("DynamicParryDeactivation", {
      Title = "Auto Deactivation",
      Description = "Usa os mesmos critérios do Auto Spam para parar.",
      Default = false,
      Callback = function(value)
        if Spam.dynamicDeact ~= value then Spam.endDynamic() end
        Spam.dynamicDeact = value
      end,
    })
    local spamSection = combat:AddSection("Spam")
    local autoSpam = spamSection:AddToggle("AutoSpam", {
      Title = "Auto Spam",
      Default = true,
      Callback = function(value)
        Spam.enabled = value == true
        if not Spam.enabled and not Spam.dynamicWatching then Spam.stopExchange("disabled") end
      end,
    })
    local cps = spamSection:AddNumber("SpamCPS", {
      Default = CONFIG.spamCps,
      Min = 1,
      Step = 1,
      Callback = function(value)
        if finite(value) and value >= 1 then CONFIG.spamCps = floor(value) end
      end,
    })
    local cpf = spamSection:AddNumber("SpamCPF", {
      Default = CONFIG.spamCpf,
      Min = 1,
      Step = 1,
      Callback = function(value)
        if finite(value) and value >= 1 then CONFIG.spamCpf = floor(value) end
      end,
    })
    local ms = spamSection:AddNumber("SpamMS", {
      Default = CONFIG.spamMs,
      Min = 0.000001,
      Step = 0.000001,
      Callback = function(value)
        if finite(value) and value > 0 then CONFIG.spamMs = value end
      end,
    })
    cps:SetVisible(false)
    cpf:SetVisible(false)
    ms:SetVisible(false)
    spamSection:AddRateSelector("SpamMode", {
      Title = "Spam Mode",
      Default = CONFIG.spamMode,
      Modes = {
        { Value = "CPS", Option = "SpamCPS", Min = 1 },
        { Value = "CPF", Option = "SpamCPF", Min = 1 },
        { Value = "MS", Option = "SpamMS", Min = 0.000001 },
        { Value = "Automático", Label = "Auto", ReadOnly = true },
      },
      Callback = function(value) CONFIG.spamMode = value end,
    })
    local methods = apMethods
    local method = spamSection:AddDropdown("ClickMethod", {
      Title = "Click Method",
      Values = { "Deflect()", "optimizedNativeClick()", "MouseButton1Down" },
      Default = "Deflect()",
      Callback = function(value) CONFIG.clickMethod = methods[value] or CONFIG.clickMethod end,
    })
    local setMethod = method.SetValue
    function method:SetValue(value)
      for label, legacy in pairs(methods) do
        if legacy == value then
          value = label
          break
        end
      end
      return setMethod(self, value)
    end
    local rgb = Color3.fromRGB
    local miniPalette = {
      AutoParryMini = { rgb(52, 203, 108), rgb(29, 98, 66) },
      AutoSpamMini = { rgb(36, 164, 207), rgb(34, 80, 111) },
      ManualSpamMini = { rgb(250, 130, 193), rgb(112, 48, 83) },
      AutoDarkMini = { rgb(163, 84, 227), rgb(60, 42, 93) },
      UpDashMini = { rgb(232, 148, 57) },
    }
    local function createMini(id, options, settings)
      local palette = miniPalette[id]
      local width, height = 56, 56
      options.Shape, options.Size, options.CornerRadius = "square", width, 12
      options.Width, options.Height = width, height
      options.Config = false
      if options.Action then
        options.Color = palette[1]
      else
        options.States = {
          { Value = false, Text = "OFF", Color = palette[2] },
          { Value = true, Text = "ON", Color = palette[1] },
        }
      end
      local button = window:AddMini(id, options)
      button:SetScale(1.2)
      local dimensions = id == "ManualSpamMini" and "ManualSpamButton" or id
      local function slider(key, default, low, high, suffix, callback)
        settings:AddSlider((key == "Scale" and id or dimensions) .. "." .. key, {
          Title = key,
          Default = default,
          Min = low,
          Max = high,
          Step = 1,
          Suffix = suffix,
          Callback = callback,
        })
      end
      slider("Scale", 100, 50, 200, "%", function(value) button:SetScale(1.2 * value / 100) end)
      slider("Width", width, 28, 512, "px", function(value)
        width = value
        button:SetDimensions(width, height)
      end)
      slider("Height", height, 28, 384, "px", function(value)
        height = value
        button:SetDimensions(width, height)
      end)
      settings:AddToggle(id .. ".Invisible", {
        Title = "Invisible",
        Description = "O botão continua respondendo ao toque.",
        Default = false,
        Callback = function(value) button:SetInvisible(value) end,
      })
      settings:AddToggle(id .. ".Locked", {
        Title = "Lock Position",
        Default = false,
        Callback = function(value) button:SetLocked(value) end,
      })
      return button
    end
    local manualSection = combat:AddSection("Manual Spam")
    local mini, manualSpam, duel
    local function manual(value)
      if value then Spam.endDynamic() end
      if not Spam.dynamicActive and Spam.manualEnabled ~= value then
        Spam.manualEnabled = value
        if not value and AP.enabled then Runtime.queue() end
      end
      if mini then mini:SetState(value) end
    end
    local visible = false
    function Spam.refreshPanel()
      if not mini then return end
      local show = manualSpam.Value
        or (duel and duel.Value and mode == "match" and humanoid and humanoid.Health > 0 and Game.getData(player, "Lives", 0) > 0 and #AP.roster() == 2)
        or false
      if show == visible then return end
      visible = show
      if not show then manual(false) end
      mini:SetVisible(show)
    end
    manualSpam = manualSection:AddToggle("ManualSpam", {
      Title = "Manual Spam",
      Default = false,
      Callback = function() Spam.refreshPanel() end,
    })
    local manualOptions = manualSpam:AddChildren()
    activation(manualOptions, "ManualSpamMode", "Toggle", function(value)
      manual(false)
      Spam.manualMode = value
    end)
    duel = manualSpam:AddChildren({ AlwaysVisible = true }):AddToggle("ManualSpamUIOnDuel", {
      Title = "Show Mini UI in 1v1",
      Description = "Exibe o botão sem iniciar o spam.",
      Default = false,
      Callback = function() Spam.refreshPanel() end,
    })
    mini = createMini("ManualSpamMini", {
      Title = "Manual Spam",
      Position = UDim2.fromOffset(104, 160),
      Visible = false,
      Default = false,
      OnPress = function()
        if Spam.manualMode == "Hold" then manual(true) end
      end,
      OnRelease = function()
        if Spam.manualMode == "Hold" then manual(false) end
      end,
      Callback = function(value) manual(Spam.manualMode == "Toggle" and value == true) end,
    }, manualOptions)
    Spam.refreshPanel()
    local audio = combat:AddSection("Audio")
    audio:AddToggle("MuteSwordSounds", {
      Title = "Mute Sword Sounds",
      Default = CONFIG.muteSwordSounds,
      Callback = Game.setMuteSwordSounds,
    })
    local quickMinis = {}
    local function addShortcut(parent, bind, title, y)
      local id = bind .. "Mini"
      local visible = "Mini." .. id .. ".Visible"
      local control = parent:AddChildren({ AlwaysVisible = true }):AddToggle(visible, { Title = "Mini UI", Default = false })
      quickMinis[id] = createMini(id, {
        Title = title,
        Bind = bind,
        VisibleWhen = visible,
        Position = UDim2.fromOffset(24, y),
      }, control:AddChildren())
    end
    addShortcut(autoParry, "AutoParry", "Auto Parry", 160)
    addShortcut(autoSpam, "AutoSpam", "Auto Spam", 260)
    local abilities = window:AddTab({ Title = "Abilities", Icon = "exodus.catalog.sparkles" })
    local automatic = abilities:AddSection("Automatic")
    local function ability(id, title, key, description)
      local toggle = automatic:AddToggle(id, {
        Title = title,
        Description = description,
        Default = CONFIG[key] == true,
        Callback = function(value)
          CONFIG[key] = value
          if key == "autoDark" and value and Game.darkReady then Game.darkReady() end
        end,
      })
      return toggle
    end
    local dark = ability("AutoDark", "Auto Dark", "autoDark", "Ativa automaticamente a habilidade Força Negra.")
    addShortcut(dark, "AutoDark", "Auto Dark", 60)
    ability("AutoFierce", "Auto Fierce Deflect", "autoFierce", "Após um miss, usa o Deflexo Feroz quando a bola entra no raio de defesa.")
    ability("AutoDash", "Auto Dash in Clash", "autoDash", "Repete o dash para cima do oponente durante o clash.")
    local actions = abilities:AddSection("Quick Actions")
    local upDash = actions:AddToggle("UpDashBallVisible", {
      Title = "Up Dash Mini UI",
      Description = "Toque no botão flutuante para dar um dash para cima.",
      Default = false,
    })
    quickMinis.UpDashMini = createMini("UpDashMini", {
      Title = "Up Dash",
      Action = true,
      VisibleWhen = "UpDashBallVisible",
      Position = UDim2.fromOffset(184, 60),
      Callback = Game.upDash,
    }, upDash:AddChildren())
    local spins = window:AddTab({ Title = "Crates", Icon = "exodus.catalog.gift" }):AddSection("Auto Spin")
    local function rotation(id, title, crate)
      local handle
      handle = spins:AddToggle(id, {
        Title = title,
        Default = false,
        IgnoreConfig = true,
        Callback = function(value)
          if handle then Game.rotate(handle, crate, value) end
        end,
      })
    end
    rotation("SpinSword", "Swords", "SwordCrate")
    rotation("SpinEmote", "Emotes", "EmoteCrate")
    rotation("SpinExplosion", "Explosions", "FinisherCrate")
    window:AddConfigTab({
      Icon = "exodus.settings",
      Title = "Settings",
      FileName = "settings",
      Description = "",
      SectionTitle = "Settings",
      AppearanceTitle = "Appearance",
      SaveTitle = "Save Settings",
      LoadTitle = "Load Settings",
      SaveDescription = "",
      LoadDescription = "",
      OnSave = function(ok)
        if ok then
          D.uiSettingsError = nil
        else
          D.uiSettingsError = "config-write-unavailable"
        end
        if ok and Game.saveUiPositions then Game.saveUiPositions() end
      end,
      Extra = function(tab)
        local controls = tab:AddSection("Script")
        local recording
        recording = controls:AddToggle("RecordMatchData", {
          Title = "Auto Save Match Data",
          Description = "Salva os últimos 5 segundos antes de um miss ou morte.",
          Default = false,
          Callback = function(value)
            if not value and not Runtime.setRecording then return end
            if Runtime.setRecording(value) == false then
              if recording then recording:SetValue(false) end
              ui:Notify({ Title = "Auto Save Match Data", Content = "writefile indisponível.", Channel = "toast" })
            end
          end,
        })
        controls:AddButton({
          Title = "Restore Defaults",
          Callback = function() ui:ResetConfig() end,
        })
        controls:AddButton({ Title = "Stop Script", Callback = Runtime.stop })
      end,
    })
    window:AddInfoTab({
      Icon = "exodus.information",
      Description = "",
      SectionTitle = "About",
      Name = title,
      Version = D.version,
      AboutTitle = "Platform",
      About = "Mobile",
      Extra = function(tab) tab:AddSection("Credits"):AddDisplay({ Title = "Author", Content = "deltapolinha_2915" }) end,
    })
    local autoload = ui:GetAutoloadConfig()
    pcall(ui.LoadConfig, ui, autoload or "settings")
    Spam.refreshPanel()
    local settingsSavePending = false
    Game.saveUiSettings = function()
      local ok, result = pcall(ui.SaveConfig, ui, "settings")
      if ok and result then
        D.uiSettingsError = nil
      else
        D.uiSettingsError = "config-write-unavailable"
      end
    end
    for _, option in pairs(ui.Options) do
      if type(option.OnChanged) == "function" then
        option:OnChanged(function()
          if settingsSavePending then return end
          settingsSavePending = true
          task.delay(0.5, function()
            settingsSavePending = false
            if running then Game.saveUiSettings() end
          end)
        end)
      end
    end
    local filename = "APLabBlockPositions.json"
    local reader, writer = env.readfile or readfile, env.writefile or writefile
    local http = game:GetService("HttpService")
    local launcher = window.Gui:FindFirstChild("Launcher", true)
    local items = { window = window.Instance, mini = mini.Instance, launcher = launcher }
    for id, quick in pairs(quickMinis) do
      items[id] = quick.Instance
    end
    local function packPosition(position) return { position.X.Scale, position.X.Offset, position.Y.Scale, position.Y.Offset } end
    local function unpackPosition(value)
      if type(value) ~= "table" then return nil end
      for i = 1, 4 do
        if not finite(value[i]) or math.abs(value[i]) > 100000 then return nil end
      end
      return UDim2.new(value[1], value[2], value[3], value[4])
    end
    if type(reader) == "function" then
      local readOk, data = pcall(reader, filename)
      if readOk and type(data) == "string" then
        local decodeOk, saved = pcall(http.JSONDecode, http, data)
        if decodeOk and type(saved) == "table" then
          for name, object in pairs(items) do
            local position = unpackPosition(saved[name])
            if object and position then object.Position = position end
          end
        end
      end
    end
    local scheduled = false
    Game.saveUiPositions = function()
      if type(writer) ~= "function" then return end
      local values = {}
      for name, object in pairs(items) do
        if object and object.Parent then values[name] = packPosition(object.Position) end
      end
      local ok, encoded = pcall(http.JSONEncode, http, values)
      if ok then
        local written, reason = pcall(writer, filename, encoded)
        D.uiPositionError = written and nil or tostring(reason)
      end
    end
    for _, object in pairs(items) do
      if object then
        Runtime.track(object:GetPropertyChangedSignal("Position"):Connect(function()
          if scheduled then return end
          scheduled = true
          task.delay(0.5, function()
            scheduled = false
            if running then Game.saveUiPositions() end
          end)
        end))
      end
    end
    if running then Game.showWelcome(ui) end
  end)
  if not ok then
    D.uiError = tostring(err)
    Runtime.report(err)
  end
end)
