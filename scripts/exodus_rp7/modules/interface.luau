--!strict
-- [[ interface ]]

task.spawn(function()
  local ok, err = pcall(function()
    local source = httpGet("https://raw.githubusercontent.com/Repp35/ExodusUI/main/dist/main.luau")
    local chunk, compileError = loadstring(source)
    assert(chunk, compileError)
    local ui = chunk()
    if not running then return end
    ui:SetConfigFolder("ExodusRP7")
    local window = ui:CreateWindow({ Title = "Exodus RP7 remake", Logo = true })
    Game.uiWindow = window
    local combat = window:AddTab({ Title = "Combate" })
    local parrySection = combat:AddSection("Auto Parry")
    local autoParry = parrySection:AddToggle("AutoParry", {
      Title = "Auto Parry",
      Default = true,
      Callback = function(value)
        AP.enabled = value == true
        Runtime.queue()
      end,
    })
    autoParry:AddChildren():AddSlider("APPrecision", {
      Title = "Precisão do AP",
      Default = 100,
      Min = 1,
      Max = 100,
      Step = 1,
      Suffix = "%",
      Callback = function(value)
        if finite(value) then CONFIG.apPrecision = clamp(value, 1, 100) end
      end,
    })
    local spamSection = combat:AddSection("Spam")
    spamSection:AddToggle("AutoSpam", {
      Title = "Auto Spam",
      Default = false,
      Callback = function(value) Spam.enabled = value == true end,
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
      Default = 17,
      Min = 1,
      Step = 1,
      Callback = function(value)
        if finite(value) and value >= 1 then CONFIG.spamCpf = floor(value) end
      end,
    })
    local ms = spamSection:AddNumber("SpamMS", {
      Default = 1,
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
      Title = "Modo de spam",
      Default = "CPS",
      Modes = {
        { Value = "CPS", Option = "SpamCPS", Min = 1 },
        { Value = "CPF", Option = "SpamCPF", Min = 1 },
        { Value = "MS", Option = "SpamMS", Min = 0.000001 },
        { Value = "Automático", ReadOnly = true },
      },
      Callback = function(value) CONFIG.spamMode = value end,
    })
    spamSection:AddDropdown("ClickMethod", {
      Title = "Método de clique",
      Values = { "Button", "Nativo" },
      Default = "Button",
      Callback = function(value) CONFIG.clickMethod = value end,
    })
    local manualSpam = spamSection:AddToggle("ManualSpam", { Title = "Manual Spam", Default = false })
    local manualOptions = manualSpam:AddChildren()
    local mini = window:AddMini("ManualSpamMini", {
      Title = "Spam",
      Shape = "panel",
      VisibleWhen = "ManualSpam",
      Default = false,
      Config = false,
      Callback = function(value) Spam.manualEnabled = value == true end,
    })
    local miniWidth, miniHeight = mini.Instance.Size.X.Offset, mini.Instance.Size.Y.Offset
    manualOptions:AddSlider("ManualSpamMini.Scale", {
      Title = "Tamanho",
      Default = 100,
      Min = 50,
      Max = 200,
      Step = 1,
      Suffix = "%",
      Callback = function(value) mini:SetScale(value / 100) end,
    })
    manualOptions:AddSlider("ManualSpamMini.Width", {
      Title = "Largura",
      Default = miniWidth,
      Min = 28,
      Max = 512,
      Step = 1,
      Suffix = "px",
      Callback = function(value)
        miniWidth = value
        mini:SetDimensions(miniWidth, miniHeight)
      end,
    })
    manualOptions:AddSlider("ManualSpamMini.Height", {
      Title = "Altura",
      Default = miniHeight,
      Min = 28,
      Max = 384,
      Step = 1,
      Suffix = "px",
      Callback = function(value)
        miniHeight = value
        mini:SetDimensions(miniWidth, miniHeight)
      end,
    })
    manualOptions:AddToggle("ManualSpamMini.Invisible", {
      Title = "Invisível (segue clicável)",
      Default = false,
      Callback = function(value) mini:SetInvisible(value) end,
    })
    manualOptions:AddToggle("ManualSpamMini.Locked", {
      Title = "Travar posição",
      Default = false,
      Callback = function(value) mini:SetLocked(value) end,
    })
    pcall(ui.LoadConfig, ui, "settings")
    local settingsSavePending = false
    Game.saveUiSettings = function()
      local ok, result = pcall(ui.SaveConfig, ui, "settings")
      D.uiSettingsError = ok and result and nil or "config-write-unavailable"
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
  end)
  if not ok then
    D.uiError = tostring(err)
    Runtime.report(err)
  end
end)
