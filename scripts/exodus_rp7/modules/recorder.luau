--!strict
-- [[ recorder ]]

do
  local active
  function Runtime.setRecording(enabled)
    if not enabled then
      if not active then return end
      active, Runtime.mark, Runtime.capture = nil, nil, nil
      for _, key in ipairs({ "rp7-death", "rp7-humanoid", "rp7-character", "rp7-lives", "rp7-sample" }) do
        Runtime.bind(key, nil)
      end
      return
    end
    if active then return end
    local writer = env.writefile or writefile
    if type(writer) ~= "function" then return false end
    local token = {}
    local http = game:GetService("HttpService")
    local session = tostring(os.time()) .. "_" .. http:GenerateGUID(false):sub(1, 8)
    active = token
    local writes = 0
    local rows, head, count, sequence, last = {}, 0, 0, 0, -math.huge
    local capacity, started = 256, clock()
    local ids, nextId = {}, 0
    local function alias(id)
      if not finite(id) or id <= 0 or id == uid then return id == uid and "me" or nil end
      if not ids[id] then
        nextId = nextId + 1
        ids[id] = "p" .. nextId
      end
      return ids[id]
    end
    local function num(n)
      if finite(n) then return math.floor(n * 1000 + 0.5) / 1000 end
    end
    local function xyz(v)
      if v and vector(v) then return { num(v.X), num(v.Y), num(v.Z) } end
    end
    local function insert(row)
      head = head % capacity + 1
      rows[head], count = row, math.min(capacity, count + 1)
    end
    function Runtime.mark(kind, reason) insert({ t = num(clock() - started), event = kind, reason = reason, flight = workspace:GetAttribute("GameBallFlight") }) end
    local function sample(now, dt)
      local s, cam = match.sample, workspace.CurrentCamera
      local part = Spam.dashPart
      local remote = Spam.dashWho and Game.getData(Spam.dashWho, "CamCFrame", nil)
      insert({
        t = num(now - started),
        frameMs = dt and num(dt * 1000),
        pingMs = num(ping * 1000),
        jitterMs = num(jitter * 1000),
        lives = player:GetAttribute("Lives"),
        hp = humanoid and num(humanoid.Health),
        pos = root and xyz(root.Position),
        velocity = root and xyz(root.AssemblyLinearVelocity),
        look = cam and xyz(cam.CFrame.LookVector),
        opponent = alias(Spam.opponentId),
        otherPos = part and xyz(part.Position),
        otherVelocity = part and xyz(part.AssemblyLinearVelocity),
        otherLook = typeof(remote) == "CFrame" and xyz(remote.LookVector) or nil,
        flight = workspace:GetAttribute("GameBallFlight"),
        target = alias(workspace:GetAttribute("GameBallTarget")),
        parryAt = num(workspace:GetAttribute("LastParryAt")),
        parryBy = alias(workspace:GetAttribute("LastParryBy")),
        parryTo = alias(workspace:GetAttribute("LastParryTarget")),
        serverTime = num(Game.server()),
        ball = s and xyz(s.position),
        speed = s and num(s.speed),
        direction = s and xyz(s.direction),
        packetTarget = s and alias(s.targetId),
        packetFlight = s and s.flightId,
        packetAgeMs = s and s.receivedAt and num((now - s.receivedAt) * 1000),
        unaligned = s and s.unaligned == true,
        pending = s and s.pendingFrom ~= nil,
        ap = AP.enabled,
        spam = Spam.enabled,
        active = Spam.opponentId ~= nil,
        status = D.status,
        lastGate = D.spamGateReason,
        lastExit = D.lastSpamExit,
        lastPress = D.lastPressGateReason,
        lastDistance = num(D.apDistance),
        lastRadius = num(D.apFullRadius),
        lastImpactMs = num(D.timeToImpactMs),
        lastReturnMs = num(D.spamRemainingMs),
        lastLimitMs = num(D.spamLimitMs),
        lastMarginMs = num(D.spamMarginMs),
        calls = S.calls,
        spamCalls = S.spamCalls,
        attempts = S.spamAttempts,
        rejected = S.rejectedPackets,
      })
    end
    local warned = false
    local function report(err)
      if not warned then
        warned = true
        warn("[RP7] Gravador: " .. tostring(err))
      end
    end
    local pending
    local function capture(kind, flight, nonfatal)
      if active ~= token then return end
      local now = clock()
      if pending and now - pending.at <= 0.2 and not pending.seen[kind] then
        pending.seen[kind] = true
        local data = pending.data
        data.events[#data.events + 1] = { event = kind, t = num(now - started) }
        if kind == "BallMiss" then
          data.event, data.flight, data.nonfatal = kind, num(flight), nonfatal
        end
        return
      end
      if writes >= 8 then
        D.recordingDropped = (D.recordingDropped or 0) + 1
        return
      end
      local history = {}
      local ok, err = pcall(sample, now)
      if not ok then report(err) end
      local n = 0
      while n < count and rows[(head - n - 1) % capacity + 1].t >= now - started - 5 do
        n = n + 1
      end
      for i = n - 1, 0, -1 do
        history[n - i] = rows[(head - i - 1) % capacity + 1]
      end
      sequence = sequence + 1
      local prefix = "RP7_" .. session .. "_" .. sequence .. "_"
      local data = {
        schema = 1,
        session = session,
        revision = loadedRevision,
        event = kind,
        t = num(now - started),
        flight = num(flight),
        nonfatal = nonfatal,
        events = { { event = kind, t = num(now - started) } },
      }
      pending = { at = now, data = data, seen = { [kind] = true } }
      writes = writes + 1
      task.delay(0.21, function()
        if active ~= token or not running then
          writes = writes - 1
          return
        end
        if pending and pending.data == data then pending = nil end
        local name = prefix .. data.event .. ".json"
        local saved, problem = pcall(function()
          local chunks = {}
          for first = 1, #history, 12 do
            if active ~= token or not running then return end
            local batch = {}
            for i = first, math.min(first + 11, #history) do
              batch[#batch + 1] = history[i]
            end
            chunks[#chunks + 1] = http:JSONEncode(batch):sub(2, -2)
            if first + 11 < #history then task.wait() end
          end
          if active == token and running then writer(name, http:JSONEncode(data):sub(1, -2) .. ",\"history\":[" .. table.concat(chunks, ",") .. "]}") end
        end)
        writes = writes - 1
        if not saved then report(problem) end
      end)
    end
    function Runtime.capture(...)
      local ok, err = pcall(capture, ...)
      if not ok then report(err) end
    end
    local function bindDeath(char)
      if active ~= token then return end
      local function attach(h)
        if h and h:IsA("Humanoid") then
          Runtime.bind("rp7-death", h, h.Died, function()
            if active == token then Runtime.capture("Died") end
          end)
        end
      end
      Runtime.bind("rp7-death", nil)
      Runtime.bind("rp7-humanoid", char, char and char.ChildAdded, attach)
      if char then attach(char:FindFirstChildOfClass("Humanoid")) end
    end
    Runtime.bind("rp7-character", player, player.CharacterAdded, bindDeath)
    bindDeath(player.Character)
    local lives = player:GetAttribute("Lives")
    Runtime.bind("rp7-lives", player, player:GetAttributeChangedSignal("Lives"), function()
      if active ~= token then return end
      local value = player:GetAttribute("Lives")
      if finite(value) and finite(lives) and value < lives and lives > 0 then Runtime.capture(value <= 0 and "LivesZero" or "LifeLost") end
      lives = value
    end)
    Runtime.bind("rp7-sample", Run, Run.Heartbeat, function(dt)
      if mode ~= "match" or active ~= token then return end
      local now = clock()
      if now - last < 0.049 then return end
      last = now
      local ok, err = pcall(sample, now, dt)
      if not ok then report(err) end
    end)
    return true
  end
end
