-- [[ SERVICES ]]
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
if not player then return end

local guiParent = player:WaitForChild("PlayerGui")
local env = _G

if type(env.FreeCamCleanup) == "function" then
    pcall(env.FreeCamCleanup)
end

-- [[ STATE ]]
local connections = {}
local rowConnections = {}
local rows = {}
local tweens = {}
local keys = {}
local heldInputs = {}

local destroyed = false
local closing = false
local enabled = false
local screenFrozen = false
local frozenFieldOfView
local frozenCFrame
local frozenFocus
local minimized = false
local target = nil
local spectateFreeze = nil
local page = "main"

local speed = 32
-- Match Roblox PlayerModule CameraInput rotation scales.
local mouseSensitivity = math.rad(0.5)
local touchSensitivity = math.rad(1)
local function cameraYInversion()
    local ok, value = pcall(function()
        return UserSettings():GetService("UserGameSettings"):GetCameraYInvertValue()
    end)
    return ok and value or 1
end
local maxPitch = math.rad(85)

local pos = Vector3.zero
local yaw = 0
local pitch = 0

local lookTouch
local lastLook
local rightMouse = false

local freeSaved = {}
local specSaved = {}

local camera = workspace.CurrentCamera
local renderName = "SimpleFreeCam_" .. HttpService:GenerateGUID(false)

local controls

task.spawn(function()
    local playerScripts = player:WaitForChild("PlayerScripts", 15)
    if not playerScripts then return end

    local playerModule = playerScripts:WaitForChild("PlayerModule", 15)

    if not playerModule or not playerModule:IsA("ModuleScript") then
        return
    end

    local ok, module = pcall(require, playerModule)

    if not ok or type(module) ~= "table" then
        return
    end

    if type(module.GetControls) ~= "function" then
        return
    end

    local success, result = pcall(function()
        return module:GetControls()
    end)

    if success and result and not destroyed then
        controls = result
    end
end)

local function connect(signal, fn)
    local connection = signal:Connect(fn)
    table.insert(connections, connection)
    return connection
end

local function create(class, props, parent)
    local object = Instance.new(class)

    for key, value in pairs(props) do
        object[key] = value
    end

    object.Parent = parent
    return object
end

local function round(object, radius)
    create("UICorner", {
        CornerRadius = UDim.new(0, radius)
    }, object)
end

local function tween(object, props, duration, channel)
    channel = channel or "default"

    if not tweens[object] then
        tweens[object] = {}
    end

    local active = tweens[object]

    if active[channel] then
        active[channel]:Cancel()
    end

    local animation = TweenService:Create(
        object,
        TweenInfo.new(
            duration or 0.24,
            Enum.EasingStyle.Quart,
            Enum.EasingDirection.Out
        ),
        props
    )

    active[channel] = animation

    animation.Completed:Once(function()
        if active[channel] == animation then
            active[channel] = nil
        end
    end)

    animation:Play()
    return animation
end

local function cancelTweens(object)
    local active = tweens[object]

    if active then
        tweens[object] = nil

        for _, animation in pairs(active) do
            animation:Cancel()
        end
    end
end

local bg = Color3.fromRGB(24, 24, 27)
local surface = Color3.fromRGB(40, 40, 44)
local selected = Color3.fromRGB(48, 53, 75)
local white = Color3.fromRGB(245, 245, 245)
local gray = Color3.fromRGB(160, 160, 168)
local accent = Color3.fromRGB(105, 130, 235)

local function humanoid(character)
    return character and character:FindFirstChildOfClass("Humanoid")
end

local function root(character)
    return character and character:FindFirstChild("HumanoidRootPart")
end

-- [[ GUI ]]
local old = guiParent:FindFirstChild("SimpleFreeCam")

if old then
    old:Destroy()
end

local gui = create("ScreenGui", {
    Name = "SimpleFreeCam",
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    DisplayOrder = 100,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling
}, guiParent)

local panel = create("Frame", {
    Size = UDim2.fromOffset(230, 38),
    Position = UDim2.new(1, 10, 0, 60),
    BackgroundColor3 = bg,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Active = true
}, gui)

round(panel, 10)

local header = create("Frame", {
    Size = UDim2.new(1, 0, 0, 38),
    BackgroundTransparency = 1,
    Active = true
}, panel)

local back = create("TextButton", {
    Size = UDim2.fromOffset(25, 26),
    Position = UDim2.fromOffset(6, 6),
    BackgroundTransparency = 1,
    Text = "‹",
    TextSize = 24,
    Font = Enum.Font.Gotham,
    TextColor3 = white,
    Visible = false
}, header)

local title = create("TextLabel", {
    Size = UDim2.new(1, -110, 1, 0),
    Position = UDim2.fromOffset(12, 0),
    BackgroundTransparency = 1,
    Text = "Freecam",
    Font = Enum.Font.GothamSemibold,
    TextSize = 14,
    TextColor3 = white,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd
}, header)

local function headerButton(text, offset)
    local button = create("TextButton", {
        Size = UDim2.fromOffset(26, 26),
        Position = UDim2.new(1, offset, 0, 6),
        BackgroundColor3 = surface,
        BorderSizePixel = 0,
        Text = text,
        TextColor3 = white,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
        AutoButtonColor = false
    }, header)

    round(button, 7)
    return button
end

local navigation = headerButton("><", -92)
local minimize = headerButton("−", -62)
local close = headerButton("×", -32)

-- [[ MAIN PAGE ]]
local main = create("Frame", {
    Size = UDim2.new(1, 0, 0, 132),
    Position = UDim2.fromOffset(0, 38),
    BackgroundTransparency = 1
}, panel)

local toggle = create("TextButton", {
    Size = UDim2.new(1, -20, 0, 36),
    Position = UDim2.fromOffset(10, 7),
    BackgroundColor3 = surface,
    BorderSizePixel = 0,
    Text = "Ativar Freecam",
    TextColor3 = white,
    Font = Enum.Font.GothamMedium,
    TextSize = 12,
    AutoButtonColor = false
}, main)

round(toggle, 7)

create("TextLabel", {
    Size = UDim2.fromOffset(100, 25),
    Position = UDim2.fromOffset(12, 51),
    BackgroundTransparency = 1,
    Text = "Velocidade",
    TextColor3 = gray,
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left
}, main)

local minus = create("TextButton", {
    Size = UDim2.fromOffset(27, 25),
    Position = UDim2.fromOffset(132, 51),
    BackgroundColor3 = surface,
    BorderSizePixel = 0,
    Text = "−",
    TextColor3 = white,
    Font = Enum.Font.GothamBold,
    TextSize = 16
}, main)

round(minus, 6)

local speedText = create("TextLabel", {
    Size = UDim2.fromOffset(32, 25),
    Position = UDim2.fromOffset(160, 51),
    BackgroundTransparency = 1,
    Text = tostring(speed),
    TextColor3 = white,
    Font = Enum.Font.GothamMedium,
    TextSize = 12
}, main)

local plus = create("TextButton", {
    Size = UDim2.fromOffset(27, 25),
    Position = UDim2.fromOffset(193, 51),
    BackgroundColor3 = surface,
    BorderSizePixel = 0,
    Text = "+",
    TextColor3 = white,
    Font = Enum.Font.GothamBold,
    TextSize = 15
}, main)

round(plus, 6)

local freezeButton = create("TextButton", {
    Size = UDim2.new(1, -20, 0, 36),
    Position = UDim2.fromOffset(10, 86),
    BackgroundColor3 = surface,
    BorderSizePixel = 0,
    Text = "Congelar tela",
    TextColor3 = white,
    Font = Enum.Font.GothamMedium,
    TextSize = 12,
    AutoButtonColor = false
}, main)

round(freezeButton, 7)

-- [[ PLAYERS PAGE ]]
local playersPage = create("Frame", {
    Size = UDim2.new(1, 0, 0, 286),
    Position = UDim2.fromOffset(0, 38),
    BackgroundTransparency = 1,
    Visible = false
}, panel)

local list = create("ScrollingFrame", {
    Size = UDim2.new(1, -20, 0, 225),
    Position = UDim2.fromOffset(10, 7),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    ScrollBarImageColor3 = gray,
    CanvasSize = UDim2.fromOffset(0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    ScrollingDirection = Enum.ScrollingDirection.Y
}, playersPage)

create("UIListLayout", {
    Padding = UDim.new(0, 5),
    SortOrder = Enum.SortOrder.LayoutOrder
}, list)

local empty = create("TextLabel", {
    Size = UDim2.new(1, -20, 0, 35),
    Position = UDim2.fromOffset(10, 90),
    BackgroundTransparency = 1,
    Text = "Nenhum jogador disponível",
    TextColor3 = gray,
    Font = Enum.Font.Gotham,
    TextSize = 11,
    Visible = false
}, playersPage)

-- Independent from the Freecam's "Congelar tela" action.
local spectateFreezeButton = create("TextButton", {
    Size = UDim2.new(1, -20, 0, 36),
    Position = UDim2.fromOffset(10, 242),
    BackgroundColor3 = surface,
    BorderSizePixel = 0,
    Text = "Congelar espectador",
    TextColor3 = gray,
    Font = Enum.Font.GothamMedium,
    TextSize = 12,
    AutoButtonColor = false,
    Active = false,
    Selectable = false
}, playersPage)

round(spectateFreezeButton, 7)

local function updateSpectateFreezeButton()
    spectateFreezeButton.Text = spectateFreeze
        and "Descongelar espectador" or "Congelar espectador"
    spectateFreezeButton.Active = target ~= nil
    spectateFreezeButton.Selectable = target ~= nil
    spectateFreezeButton.TextColor3 = target and white or gray
    tween(spectateFreezeButton, {
        BackgroundColor3 = spectateFreeze and accent or surface
    })
end

-- [[ MOBILE CONTROLS ]]
local function vertical(text, offset)
    local button = create("TextButton", {
        Size = UDim2.fromOffset(46, 46),
        Position = UDim2.new(1, -65, 1, offset + 12),
        BackgroundColor3 = bg,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Text = text,
        TextTransparency = 1,
        TextColor3 = white,
        Font = Enum.Font.GothamBold,
        TextSize = 22,
        Visible = false,
        AutoButtonColor = false,
        Active = false
    }, gui)

    round(button, 9)
    return button
end

local up = vertical("↑", -165)
local down = vertical("↓", -110)

local function resetInput()
    table.clear(keys)
    table.clear(heldInputs)

    lookTouch = nil
    lastLook = nil
    rightMouse = false
end

local function updateMobile()
    if destroyed then return end

    local show = enabled and not screenFrozen and UIS.TouchEnabled and not closing

    for _, item in ipairs({
        {up, -165},
        {down, -110}
    }) do
        local button = item[1]
        local offset = item[2]

        if show then
            button.Visible = true
        end

        button.Active = show

        local animation = tween(button, {
            Position = UDim2.new(
                1, -65, 1,
                offset + (show and 0 or 12)
            ),
            BackgroundTransparency = show and 0.12 or 1,
            TextTransparency = show and 0 or 1
        }, 0.24)

        if not show then
            animation.Completed:Once(function(state)
                if state == Enum.PlaybackState.Completed
                    and not destroyed
                    and (not enabled or screenFrozen or closing or not UIS.TouchEnabled) then
                    button.Visible = false
                end
            end)
        end
    end
end

local function clampPanel(width, height)
    local currentCamera = workspace.CurrentCamera

    if not currentCamera then return end

    local viewport = currentCamera.ViewportSize
    local position = panel.Position

    width = width or panel.AbsoluteSize.X
    height = height or panel.AbsoluteSize.Y

    local x = position.X.Scale * viewport.X + position.X.Offset
    local y = position.Y.Scale * viewport.Y + position.Y.Offset

    panel.Position = UDim2.fromOffset(
        math.clamp(x, 0, math.max(0, viewport.X - width)),
        math.clamp(y, 0, math.max(0, viewport.Y - height))
    )
end

local function updateSelection()
    if destroyed or closing then return end

    for who, row in pairs(rows) do
        if row.Parent then
            tween(row, {
                BackgroundColor3 = who == target and selected or surface
            }, 0.2)
        end
    end
end

local function updatePanel()
    if destroyed or closing then return end

    updateSpectateFreezeButton()

    back.Visible = page == "players" and not minimized

    title.Text = page == "players"
        and "Navegar"
        or (target and "Espectando" or "Freecam")

    title.Position = UDim2.fromOffset(
        back.Visible and 36 or 12,
        0
    )

    title.Size = UDim2.new(
        1,
        back.Visible and -138 or -110,
        1,
        0
    )

    navigation.Text = page == "players" and "<" or "><"

    main.Visible = page == "main" and not minimized
    playersPage.Visible = page == "players" and not minimized

    minimize.Text = minimized and "+" or "−"

    local width = 230
    local height = minimized and 38
        or (page == "players" and 324 or 170)

    cancelTweens(panel)
    clampPanel(width, height)

    tween(panel, {
        Size = UDim2.fromOffset(width, height)
    }, 0.3, "size")
end

-- [[ CAMERA MODES ]]
local function saveCamera()
    local currentCamera = workspace.CurrentCamera

    if not currentCamera then
        return {}
    end

    return {
        camera = currentCamera,
        cameraType = currentCamera.CameraType,
        cameraSubject = currentCamera.CameraSubject,
        cframe = currentCamera.CFrame,
        focus = currentCamera.Focus,
        fieldOfView = currentCamera.FieldOfView,
        mouseBehavior = UIS.MouseBehavior,
        mouseIcon = UIS.MouseIconEnabled
    }
end

local function restoreCamera(saved)
    local currentCamera = workspace.CurrentCamera

    if currentCamera then
        local subject = saved.cameraSubject

        if not subject or not subject.Parent then
            subject = humanoid(player.Character)
        end

        if subject then
            currentCamera.CameraSubject = subject
        end

        if saved.cframe then
            currentCamera.CFrame = saved.cframe
        end

        if saved.focus then
            currentCamera.Focus = saved.focus
        end

        if saved.fieldOfView then
            currentCamera.FieldOfView = saved.fieldOfView
        end

        currentCamera.CameraType = saved.cameraType
            or Enum.CameraType.Custom
    end

    UIS.MouseBehavior = saved.mouseBehavior
        or Enum.MouseBehavior.Default

    UIS.MouseIconEnabled = saved.mouseIcon ~= false
end

-- Store world-space translation only: the target's rotation never rotates
-- the locked view. Keep the last position while its character is unavailable.
local function renderSpectateFreeze(currentCamera)
    local locked = spectateFreeze
    if not locked then return end

    local targetRoot = target and root(target.Character)
    if targetRoot and targetRoot:IsA("BasePart") then
        locked.position = targetRoot.Position
    end

    local displacement = locked.position - locked.origin
    currentCamera.CameraType = Enum.CameraType.Scriptable
    currentCamera.CFrame = locked.cframe + displacement
    currentCamera.Focus = locked.focus + displacement
    currentCamera.FieldOfView = locked.fieldOfView
end

local function releaseSpectateFreeze()
    local locked = spectateFreeze
    if not locked then return end

    local currentCamera = workspace.CurrentCamera
    if currentCamera then
        renderSpectateFreeze(currentCamera)
        currentCamera.CameraType = Enum.CameraType.Custom
    end

    spectateFreeze = nil
    UIS.MouseBehavior = locked.mouseBehavior
    UIS.MouseIconEnabled = locked.mouseIcon
end

local function toggleSpectateFreeze()
    if destroyed or closing or not target then return end

    local currentCamera = workspace.CurrentCamera
    if not currentCamera then return end

    if spectateFreeze then
        releaseSpectateFreeze()
    else
        local targetRoot = root(target.Character)
        if not targetRoot or not targetRoot:IsA("BasePart") then return end

        spectateFreeze = {
            origin = targetRoot.Position,
            position = targetRoot.Position,
            cframe = currentCamera.CFrame,
            focus = currentCamera.Focus,
            fieldOfView = currentCamera.FieldOfView,
            mouseBehavior = UIS.MouseBehavior,
            mouseIcon = UIS.MouseIconEnabled
        }
        renderSpectateFreeze(currentCamera)
        UIS.MouseBehavior = Enum.MouseBehavior.Default
        UIS.MouseIconEnabled = true
    end

    updateSpectateFreezeButton()
end

local function stopSpectate()
    if not target then return end

    releaseSpectateFreeze()
    target = nil

    restoreCamera(specSaved)
    specSaved = {}

    updateSelection()
    updatePanel()
end

local function setFreecam(value)
    if destroyed or enabled == value then return end
    if value and closing then return end

    camera = workspace.CurrentCamera

    if value and not camera then return end

    if value and target then
        stopSpectate()
    end

    local wasFrozen = screenFrozen
    enabled = value
    screenFrozen = false
    frozenFieldOfView = nil
    frozenCFrame = nil
    frozenFocus = nil
    freezeButton.Text = "Congelar tela"
    freezeButton.BackgroundColor3 = surface
    resetInput()

    if value then
        local h = humanoid(player.Character)
        local r = root(player.Character)

        freeSaved = saveCamera()
        freeSaved.humanoid = h
        freeSaved.root = r

        if h then
            freeSaved.walkSpeed = h.WalkSpeed
            freeSaved.jumpPower = h.JumpPower
            freeSaved.jumpHeight = h.JumpHeight
            freeSaved.autoRotate = h.AutoRotate

            h.WalkSpeed = 0
            h.JumpPower = 0
            h.JumpHeight = 0
            h.AutoRotate = false
        end

        if r and r:IsA("BasePart") then
            freeSaved.anchored = r.Anchored
            r.Anchored = true
        end

        pos = camera.CFrame.Position

        local look = camera.CFrame.LookVector

        yaw = math.atan2(-look.X, -look.Z)

        pitch = math.clamp(
            math.asin(math.clamp(look.Y, -1, 1)),
            -maxPitch,
            maxPitch
        )

        camera.CameraType = Enum.CameraType.Scriptable

        UIS.MouseBehavior = Enum.MouseBehavior.Default
        UIS.MouseIconEnabled = true
    else
        local h = freeSaved.humanoid
        local r = freeSaved.root

        if not wasFrozen and h and h.Parent then
            h.WalkSpeed = freeSaved.walkSpeed or 16
            h.JumpPower = freeSaved.jumpPower or 50
            h.JumpHeight = freeSaved.jumpHeight or 7.2
            h.AutoRotate = freeSaved.autoRotate ~= false
        end

        if not wasFrozen and r and r.Parent and freeSaved.anchored ~= nil then
            r.Anchored = freeSaved.anchored
        end

        restoreCamera(freeSaved)
        freeSaved = {}
    end

    toggle.Text = enabled
        and "Desativar Freecam"
        or "Ativar Freecam"

    if not closing then
        tween(toggle, {
            BackgroundColor3 = enabled and accent or surface
        })

        updateMobile()
        updatePanel()
    end
end

local function spectate(p)
    if destroyed or closing then return end

    if not p or p == player or p.Parent ~= Players then
        return
    end

    if p == target then
        stopSpectate()
        return
    end

    if enabled then
        setFreecam(false)
    end

    camera = workspace.CurrentCamera

    if not camera then return end

    if not target then
        specSaved = saveCamera()
    end

    releaseSpectateFreeze()
    target = p

    local h = humanoid(p.Character)

    if h then
        camera.CameraSubject = h
    end

    camera.CameraType = Enum.CameraType.Custom

    updateSelection()
    updatePanel()
end

-- [[ PLAYER LIST ]]
local function refreshPlayers(excluded)
    if destroyed or closing then return end

    for _, connection in ipairs(rowConnections) do
        connection:Disconnect()
    end

    table.clear(rowConnections)

    for _, row in pairs(rows) do
        cancelTweens(row)
        row:Destroy()
    end

    table.clear(rows)

    local people = {}

    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player and p ~= excluded then
            table.insert(people, p)
        end
    end

    table.sort(people, function(a, b)
        return a.Name:lower() < b.Name:lower()
    end)

    empty.Visible = #people == 0

    for index, p in ipairs(people) do
        local row = create("TextButton", {
            Name = tostring(p.UserId),
            Size = UDim2.new(1, -5, 0, 51),
            BackgroundColor3 = p == target and selected or surface,
            BorderSizePixel = 0,
            Text = "",
            LayoutOrder = index,
            AutoButtonColor = false
        }, list)

        round(row, 7)

        local avatar = create("ImageLabel", {
            Size = UDim2.fromOffset(37, 37),
            Position = UDim2.fromOffset(7, 7),
            BackgroundColor3 = bg,
            BorderSizePixel = 0,
            Image = ""
        }, row)

        round(avatar, 6)

        create("TextLabel", {
            Size = UDim2.new(1, -58, 0, 21),
            Position = UDim2.fromOffset(51, 5),
            BackgroundTransparency = 1,
            Text = p.DisplayName,
            Font = Enum.Font.GothamMedium,
            TextSize = 12,
            TextColor3 = white,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd
        }, row)

        create("TextLabel", {
            Size = UDim2.new(1, -58, 0, 17),
            Position = UDim2.fromOffset(51, 26),
            BackgroundTransparency = 1,
            Text = "@" .. p.Name,
            Font = Enum.Font.Gotham,
            TextSize = 10,
            TextColor3 = gray,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd
        }, row)

        rows[p] = row

        table.insert(
            rowConnections,
            row.Activated:Connect(function()
                if not closing and not destroyed then
                    spectate(p)
                end
            end)
        )

        task.spawn(function()
            local ok, image = pcall(function()
                return Players:GetUserThumbnailAsync(
                    p.UserId,
                    Enum.ThumbnailType.HeadShot,
                    Enum.ThumbnailSize.Size100x100
                )
            end)

            if ok
                and type(image) == "string"
                and not destroyed
                and not closing
                and rows[p] == row
                and avatar.Parent then
                avatar.Image = image
            end
        end)
    end
end

-- [[ RENDER ]]
local function isHeld(key)
    for _, value in pairs(heldInputs) do
        if value == key then
            return true
        end
    end

    return false
end

RunService:BindToRenderStep(
    renderName,
    Enum.RenderPriority.Camera.Value + 1,
    function(dt)
        if destroyed or closing then return end


        camera = workspace.CurrentCamera

        if not camera then return end

        if target then
            if target.Parent ~= Players then
                stopSpectate()
                return
            end

            if spectateFreeze then
                renderSpectateFreeze(camera)
                return
            end

            local h = humanoid(target.Character)

            if camera.CameraType ~= Enum.CameraType.Custom then
                camera.CameraType = Enum.CameraType.Custom
            end

            if h and camera.CameraSubject ~= h then
                camera.CameraSubject = h
            end

            return
        end

        if not enabled then return end

        if screenFrozen then
            camera.CameraType = Enum.CameraType.Scriptable
            camera.CFrame = frozenCFrame
            camera.Focus = frozenFocus
            camera.FieldOfView = frozenFieldOfView
            return
        end

        -- The movement vector remains available to Freecam, but is not applied
        -- to the character by Roblox's default controls.
        player:Move(Vector3.zero, false)
        local freeRoot = freeSaved.root
        if freeRoot and freeRoot.Parent then
            freeRoot.Anchored = true
        end

        if camera.CameraType ~= Enum.CameraType.Scriptable then
            camera.CameraType = Enum.CameraType.Scriptable
        end

        if rightMouse then
            UIS.MouseBehavior = Enum.MouseBehavior.LockCenter
            UIS.MouseIconEnabled = false
        end

        local rotation = CFrame.Angles(0, yaw, 0)
            * CFrame.Angles(pitch, 0, 0)

        local x, y, z = 0, 0, 0

        if not UIS:GetFocusedTextBox() then
            if keys[Enum.KeyCode.W] then z += 1 end
            if keys[Enum.KeyCode.S] then z -= 1 end
            if keys[Enum.KeyCode.A] then x -= 1 end
            if keys[Enum.KeyCode.D] then x += 1 end

            if keys[Enum.KeyCode.E]
                or keys[Enum.KeyCode.Space]
                or isHeld("Up") then
                y += 1
            end

            if keys[Enum.KeyCode.Q]
                or keys[Enum.KeyCode.LeftControl]
                or isHeld("Down") then
                y -= 1
            end

            if UIS.TouchEnabled or UIS.GamepadEnabled then
                local move

                if controls then
                    local ok, value = pcall(function()
                        return controls:GetMoveVector()
                    end)

                    if ok and typeof(value) == "Vector3" then
                        move = value
                    end
                end

                if move then
                    if not (
                        keys[Enum.KeyCode.W]
                        or keys[Enum.KeyCode.A]
                        or keys[Enum.KeyCode.S]
                        or keys[Enum.KeyCode.D]
                    ) then
                        x += move.X
                        z -= move.Z
                    end
                else
                    local h = humanoid(player.Character)

                    if h then
                        local horizontal = CFrame.Angles(0, yaw, 0)

                        x += h.MoveDirection:Dot(horizontal.RightVector)
                        z += h.MoveDirection:Dot(horizontal.LookVector)
                    end
                end
            end
        end

        local direction = rotation.RightVector * x
            + rotation.LookVector * z
            + Vector3.new(0, 1, 0) * y

        if direction.Magnitude > 1 then
            direction = direction.Unit
        end

        local multiplier = (
            keys[Enum.KeyCode.LeftShift]
            or keys[Enum.KeyCode.RightShift]
        ) and 2 or 1

        pos += direction
            * speed
            * multiplier
            * math.clamp(dt, 0, 0.1)

        camera.CFrame = CFrame.new(pos) * rotation
        camera.Focus = camera.CFrame * CFrame.new(0, 0, -10)
        if screenFrozen then
            camera.FieldOfView = frozenFieldOfView
        end
    end
)

-- [[ INPUT ]]
connect(UIS.InputBegan, function(input, processed)
    if screenFrozen then return end
    if not enabled
        or closing
        or processed
        or UIS:GetFocusedTextBox() then
        return
    end

    if input.UserInputType == Enum.UserInputType.Keyboard then
        keys[input.KeyCode] = true

    elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
        rightMouse = true
        UIS.MouseBehavior = Enum.MouseBehavior.LockCenter
        UIS.MouseIconEnabled = false
    end
end)

connect(UIS.InputChanged, function(input)
    if not enabled or closing then return end
    if screenFrozen then return end

    if input.UserInputType == Enum.UserInputType.MouseMovement
        and rightMouse then

        yaw = (yaw - input.Delta.X * mouseSensitivity) % (math.pi * 2)

        pitch = math.clamp(
            pitch - input.Delta.Y * mouseSensitivity * 0.77 * cameraYInversion(),
            -maxPitch,
            maxPitch
        )

    elseif input.UserInputType == Enum.UserInputType.Touch
        and input == lookTouch
        and lastLook then

        local delta = input.Position - lastLook

        lastLook = input.Position

        local pitchScale = 1
        if delta.Y * pitch < 0 then
            local curve = 1 - (2 * math.abs(pitch) / math.pi) ^ 0.75
            pitchScale = curve * 0.75 + 0.25
        end

        yaw = (yaw - delta.X * touchSensitivity) % (math.pi * 2)

        pitch = math.clamp(
            pitch - delta.Y * touchSensitivity * 0.66 * pitchScale * cameraYInversion(),
            -maxPitch,
            maxPitch
        )
    end
end)

local function inside(object, position)
    if not object.Visible then return false end

    local absolute = object.AbsolutePosition
    local size = object.AbsoluteSize

    return position.X >= absolute.X
        and position.X <= absolute.X + size.X
        and position.Y >= absolute.Y
        and position.Y <= absolute.Y + size.Y
end

connect(UIS.TouchStarted, function(input, processed)
    if screenFrozen or inside(freezeButton, input.Position) then return end
    if not enabled
        or closing
        or processed
        or lookTouch then
        return
    end

    if inside(panel, input.Position)
        or inside(up, input.Position)
        or inside(down, input.Position) then
        return
    end

    local currentCamera = workspace.CurrentCamera

    if currentCamera
        and input.Position.X > currentCamera.ViewportSize.X * 0.5 then

        lookTouch = input
        lastLook = input.Position
    end
end)

connect(UIS.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.Keyboard then
        keys[input.KeyCode] = nil

    elseif input.UserInputType == Enum.UserInputType.MouseButton2
        and rightMouse then

        rightMouse = false

        if enabled then
            UIS.MouseBehavior = Enum.MouseBehavior.Default
            UIS.MouseIconEnabled = true
        end
    end

    heldInputs[input] = nil

    if input == lookTouch then
        lookTouch = nil
        lastLook = nil
    end
end)

connect(UIS.WindowFocusReleased, function()
    resetInput()

    if enabled then
        UIS.MouseBehavior = Enum.MouseBehavior.Default
        UIS.MouseIconEnabled = true
    end
end)

connect(UIS.TextBoxFocused, function()
    resetInput()

    if enabled then
        UIS.MouseBehavior = Enum.MouseBehavior.Default
        UIS.MouseIconEnabled = true
    end
end)

local function hold(button, key)
    connect(button.InputBegan, function(input)
        if not enabled or screenFrozen or closing then return end

        if input.UserInputType == Enum.UserInputType.Touch
            or input.UserInputType == Enum.UserInputType.MouseButton1 then

            heldInputs[input] = key
        end
    end)

    connect(button.InputEnded, function(input)
        heldInputs[input] = nil
    end)
end

hold(up, "Up")
hold(down, "Down")

-- [[ ACTIONS ]]
connect(spectateFreezeButton.Activated, toggleSpectateFreeze)

connect(freezeButton.Activated, function()
    if destroyed or closing or not enabled then return end
    local currentCamera = workspace.CurrentCamera
    if not currentCamera then return end

    local h = freeSaved.humanoid
    local r = freeSaved.root
    screenFrozen = not screenFrozen
    resetInput()
    UIS.MouseBehavior = Enum.MouseBehavior.Default
    UIS.MouseIconEnabled = true

    if screenFrozen then
        frozenCFrame = currentCamera.CFrame
        frozenFocus = currentCamera.Focus
        frozenFieldOfView = currentCamera.FieldOfView
        if h and h.Parent then
            h.WalkSpeed = freeSaved.walkSpeed
            h.JumpPower = freeSaved.jumpPower
            h.JumpHeight = freeSaved.jumpHeight
            h.AutoRotate = freeSaved.autoRotate
        end
        if r and r.Parent and freeSaved.anchored ~= nil then
            r.Anchored = freeSaved.anchored
        end
    else
        -- Save the current character settings before Freecam pauses it again.
        if h and h.Parent then
            freeSaved.walkSpeed = h.WalkSpeed
            freeSaved.jumpPower = h.JumpPower
            freeSaved.jumpHeight = h.JumpHeight
            freeSaved.autoRotate = h.AutoRotate
            h.WalkSpeed = 0
            h.JumpPower = 0
            h.JumpHeight = 0
            h.AutoRotate = false
        end
        if r and r.Parent and r:IsA("BasePart") then
            freeSaved.anchored = r.Anchored
            r.Anchored = true
        end
        frozenCFrame = nil
        frozenFocus = nil
        frozenFieldOfView = nil
    end
    updateMobile()
    freezeButton.Text = screenFrozen and "Descongelar tela" or "Congelar tela"
    tween(freezeButton, {BackgroundColor3 = screenFrozen and accent or surface})
end)

connect(toggle.Activated, function()
    if closing then return end

    if target then
        stopSpectate()
    end

    setFreecam(not enabled)
end)

connect(minus.Activated, function()
    if closing then return end

    speed = math.max(4, speed - 4)
    speedText.Text = tostring(speed)
end)

connect(plus.Activated, function()
    if closing then return end

    speed = math.min(150, speed + 4)
    speedText.Text = tostring(speed)
end)

connect(navigation.Activated, function()
    if closing then return end

    page = page == "main" and "players" or "main"
    minimized = false

    if page == "players" then
        refreshPlayers()
    end

    updatePanel()
end)

connect(back.Activated, function()
    if closing then return end

    page = "main"
    updatePanel()
end)

connect(minimize.Activated, function()
    if closing then return end

    minimized = not minimized
    updatePanel()
end)

connect(UIS:GetPropertyChangedSignal("TouchEnabled"), function()
    updateMobile()
end)

-- [[ DRAG ]]
local dragInput
local dragStart
local dragPosition

connect(header.InputBegan, function(input)
    if closing or dragInput then return end

    if input.UserInputType ~= Enum.UserInputType.Touch
        and input.UserInputType ~= Enum.UserInputType.MouseButton1 then
        return
    end

    for _, button in ipairs({
        back,
        navigation,
        minimize,
        close
    }) do
        if inside(button, input.Position) then
            return
        end
    end

    dragInput = input
    dragStart = input.Position
    dragPosition = panel.AbsolutePosition
end)

connect(UIS.InputChanged, function(input)
    if not dragInput or closing then return end

    local mouseDrag = dragInput.UserInputType
        == Enum.UserInputType.MouseButton1

    if mouseDrag then
        if input.UserInputType ~= Enum.UserInputType.MouseMovement then
            return
        end
    elseif input ~= dragInput then
        return
    end

    local currentCamera = workspace.CurrentCamera

    if not currentCamera then return end

    local delta = input.Position - dragStart
    local viewport = currentCamera.ViewportSize

    panel.Position = UDim2.fromOffset(
        math.clamp(
            dragPosition.X + delta.X,
            0,
            math.max(0, viewport.X - panel.AbsoluteSize.X)
        ),
        math.clamp(
            dragPosition.Y + delta.Y,
            0,
            math.max(0, viewport.Y - panel.AbsoluteSize.Y)
        )
    )
end)

connect(UIS.InputEnded, function(input)
    if input == dragInput then
        dragInput = nil
        dragStart = nil
        dragPosition = nil
    end
end)

connect(UIS.WindowFocusReleased, function()
    dragInput = nil
    dragStart = nil
    dragPosition = nil
end)

connect(Players.PlayerAdded, function()
    if page == "players" then
        refreshPlayers()
    end
end)

connect(Players.PlayerRemoving, function(p)
    if target == p then
        stopSpectate()
    end

    if page == "players" then
        refreshPlayers(p)
    end
end)

connect(player.CharacterRemoving, function()
    if enabled then
        setFreecam(false)
    end
end)

connect(player.CharacterAdded, function(character)
    task.spawn(function()
        local h = character:WaitForChild("Humanoid", 10)

        if destroyed
            or closing
            or not h
            or player.Character ~= character then
            return
        end

        if not enabled and not target then
            local currentCamera = workspace.CurrentCamera

            if currentCamera then
                currentCamera.CameraSubject = h
                currentCamera.CameraType = Enum.CameraType.Custom
            end
        end
    end)
end)

local viewportConnection

local function watchCamera()
    if viewportConnection then
        viewportConnection:Disconnect()
        viewportConnection = nil
    end

    camera = workspace.CurrentCamera

    if not camera or destroyed then return end

    viewportConnection = camera:GetPropertyChangedSignal(
        "ViewportSize"
    ):Connect(function()
        if not destroyed and not closing then
            clampPanel()
        end
    end)

    if enabled then
        camera.CameraType = Enum.CameraType.Scriptable

    elseif target then
        local h = humanoid(target.Character)

        if h then
            camera.CameraSubject = h
        end

        if spectateFreeze then
            renderSpectateFreeze(camera)
        else
            camera.CameraType = Enum.CameraType.Custom
        end
    end
end

connect(
    workspace:GetPropertyChangedSignal("CurrentCamera"),
    watchCamera
)

-- [[ CLEANUP ]]
local function cleanup()
    if destroyed then return end

    closing = true

    if enabled then
        setFreecam(false)
    end

    if target then
        stopSpectate()
    end

    destroyed = true

    resetInput()

    RunService:UnbindFromRenderStep(renderName)

    if viewportConnection then
        viewportConnection:Disconnect()
        viewportConnection = nil
    end

    for _, connection in ipairs(connections) do
        connection:Disconnect()
    end

    for _, connection in ipairs(rowConnections) do
        connection:Disconnect()
    end

    table.clear(connections)
    table.clear(rowConnections)

    local activeTweens = tweens
    tweens = {}

    for _, active in pairs(activeTweens) do
        for _, animation in pairs(active) do
            animation:Cancel()
        end
    end

    table.clear(rows)

    if env.FreeCamCleanup == cleanup then
        env.FreeCamCleanup = nil
    end

    if gui.Parent then
        gui:Destroy()
    end
end

env.FreeCamCleanup = cleanup

connect(gui.Destroying, function()
    if not destroyed then
        cleanup()
    end
end)

connect(close.Activated, function()
    if closing or destroyed then return end

    closing = true

    if enabled then
        setFreecam(false)
    end

    if target then
        stopSpectate()
    end

    resetInput()

    dragInput = nil

    cancelTweens(panel)

    local animation = tween(panel, {
        Position = UDim2.new(
            1,
            12,
            0,
            panel.AbsolutePosition.Y
        ),
        BackgroundTransparency = 1
    }, 0.35)

    for _, button in ipairs({up, down}) do
        button.Active = false

        tween(button, {
            BackgroundTransparency = 1,
            TextTransparency = 1
        }, 0.2)
    end

    animation.Completed:Once(function()
        cleanup()
    end)

    task.delay(0.5, function()
        if not destroyed then
            cleanup()
        end
    end)
end)

-- [[ ENTRANCE ]]
watchCamera()

local viewport = camera
    and camera.ViewportSize
    or Vector2.new(800, 600)

tween(panel, {
    Position = UDim2.fromOffset(
        math.max(0, viewport.X - 245),
        math.clamp(60, 0, math.max(0, viewport.Y - 170))
    ),
    Size = UDim2.fromOffset(230, 170)
}, 0.45)

refreshPlayers()