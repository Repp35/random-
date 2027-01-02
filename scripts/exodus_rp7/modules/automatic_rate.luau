--!strict
-- [[ automatic rate ]]

do
  local timer, timerAt, nextAt, owner, method, manualMode, intervalUsed
  local generation, busy = 0, false
  function Spam.cancelAutomatic()
    generation = generation + 1
    if timer then pcall(task.cancel, timer) end
    timer, timerAt, nextAt, owner, method, manualMode = nil, nil, nil, nil, nil, nil
    D.automaticNextAt, intervalUsed = nil, nil
  end
  local function capacity() return max(0, Game.clickLimit()) end
  local function remember(a, manual)
    if owner ~= a or method ~= CONFIG.clickMethod or manualMode ~= manual then
      Spam.cancelAutomatic()
      owner, method, manualMode = a, CONFIG.clickMethod, manual
    end
  end
  function Spam.automaticReady(a, manual, now)
    if not a then return false end
    local q = Game.clickQueue(a)
    if not q or #q >= capacity() then return false end
    return not finite(a.LastDeflectCallAt) or now - a.LastDeflectCallAt >= CONFIG.nativeClickGap
  end
  local function cadence(limit)
    local interval = max(CONFIG.nativeClickGap, 1 / limit)
    if intervalUsed and nextAt and intervalUsed ~= interval then nextAt = max(clock(), nextAt + interval - intervalUsed) end
    intervalUsed = interval
    return interval
  end
  function Spam.noteAutomatic(a, manual)
    remember(a, manual)
    local now, limit = clock(), capacity()
    if limit <= 0 then return end
    local interval = cadence(limit)
    nextAt = max((nextAt or now) + interval, now + CONFIG.nativeClickGap)
    D.automaticTargetCps = 1 / interval
    D.automaticNextAt = nextAt
  end
  function Spam.runAutomatic(manual, dispatch)
    if busy then return end
    if not running or CONFIG.spamMode ~= "Automático" or Spam.manualEnabled ~= manual or (not manual and not Spam.enabled) then
      Spam.cancelAutomatic()
      return
    end
    local a = Game.blockAbility()
    remember(a, manual)
    local limit, q, now = capacity(), Game.clickQueue(a), clock()
    if not a or not q or limit <= 0 then
      Spam.cancelAutomatic()
      D.automaticTargetCps = 0
      return
    end
    local interval = cadence(limit)
    D.automaticTargetCps = 1 / interval
    local at = max(nextAt or now, finite(a.LastDeflectCallAt) and a.LastDeflectCallAt + CONFIG.nativeClickGap or now)
    if #q >= limit then
      local first = q[1]
      local remaining = type(first) == "table" and first.Time
      local wait = finite(remaining) and remaining or interval
      at = max(at, now + min(0.05, max(CONFIG.nativeClickGap, wait)))
    end
    if at > now then
      if timer and timerAt <= at then return end
      if timer then pcall(task.cancel, timer) end
      generation = generation + 1
      local token, scheduledOwner, scheduledMethod = generation, a, CONFIG.clickMethod
      timerAt, D.automaticNextAt = at, at
      timer = task.delay(at - now, function()
        if token ~= generation then return end
        timer, timerAt = nil, nil
        if Game.blockAbility() ~= scheduledOwner or CONFIG.clickMethod ~= scheduledMethod then return end
        Spam.runAutomatic(manual, dispatch)
      end)
      return
    end
    if timer then pcall(task.cancel, timer) end
    timer, timerAt = nil, nil
    generation = generation + 1
    local token = generation
    busy = true
    local ok, fired = pcall(dispatch, manual)
    busy = false
    if not ok then Runtime.report(fired) end
    if ok and fired and token == generation then Spam.runAutomatic(manual, dispatch) end
  end
end
