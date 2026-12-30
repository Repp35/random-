--!strict
-- [[ flights ]]

-- flights
local function feed() return { epoch = 0, floor = -INF, spent = false, shots = {} } end
local function reset(f, reason)
  if reason ~= "target-left" then
    f.previousParry, f.latestParry = nil, nil
  end
  if f.sample then f.floor = max(f.floor, f.sample.serverTime) end
  f.sample, f.seq, f.red, f.shot, f.spent, f.departureFloor, f.cache, f.forecast = nil, nil, nil, nil, false, nil, nil, nil
  table.clear(f.shots)
  f.incomingAt, f.blockedFlight, f.redirectFlight = nil, nil, nil
  f.fierceFlight, f.fierceUsedFlight = nil, nil
  f.epoch, f.rally, f.rallyAt, f.departed, f.reason = f.epoch + 1, nil, nil, nil, reason
end
local function color(f, red, now)
  if type(red) ~= "boolean" or f.red == red then return false end
  local old = f.red
  f.red = red
  if not red then
    if old and f.shot then f.departed = now end
    return false
  end
  local elapsed = f.departed and f.shot and now - f.shot.at
  f.rally = elapsed and elapsed > 0 and elapsed <= CONFIG.rallyAge and elapsed or nil
  f.rallyAt = f.rally and now or nil
  f.epoch, f.spent, f.shot, f.departed = f.epoch + 1, false, nil, nil
  f.incomingAt = now
  return true
end
local function accept(f, s, now, serverTime, maxAge)
  if
    type(s) ~= "table"
    or not finite(s.serverTime)
    or not vector(s.position)
    or not vector(s.direction)
    or not finite(s.speed)
    or s.speed < 0
    or not finite(s.targetId)
    or s.targetId % 1 ~= 0
  then
    return false, "invalid"
  end
  if s.training and not vector(s.velocity) then return false, "velocity" end
  local age, old = serverTime - s.serverTime, f.sample
  if age < -0.02 or age > maxAge or s.serverTime <= f.floor then return false, "age" end
  if old and s.serverTime < old.serverTime then return false, "order" end
  if s.seq ~= nil then
    if not finite(s.seq) or s.seq % 1 ~= 0 or s.seq < 0 or s.seq > 65535 then return false, "seq" end
    if f.seq ~= nil then
      local delta = (s.seq - f.seq) % 65536
      if delta == 0 or delta > 32768 then return false, "order" end
    end
  elseif old and s.serverTime == old.serverTime then
    return false, "order"
  end
  s.receivedAt, f.seq, f.sample = now, s.seq or f.seq, s
  return true
end
local function reserve(f, now, stamp)
  local shot, q = { at = now, stamp = stamp, epoch = f.epoch }, f.shots
  local expired = 0
  while q[expired + 1] and now - q[expired + 1].at > 2 do
    expired = expired + 1
  end
  if expired > 0 then
    local count = #q
    if expired == count then
      table.clear(q)
    else
      table.move(q, expired + 1, count, 1, q)
      for i = count - expired + 1, count do
        q[i] = nil
      end
    end
  end
  q[#q + 1], f.shot, f.spent = shot, shot, true
  return shot
end
local function release(f, shot)
  if f.shot == shot then
    f.shot, f.spent = nil, false
  end
  for i = #f.shots, 1, -1 do
    if f.shots[i] == shot then
      table.remove(f.shots, i)
      break
    end
  end
end
local function confirm(f, now, stamp)
  local selected
  for i = #f.shots, 1, -1 do
    local shot = f.shots[i]
    if not shot.confirmed and now - shot.at <= 2 and (stamp and shot.stamp <= stamp + 0.02 or not stamp) then
      selected = shot
      if stamp then break end
    end
  end
  if not selected or selected.confirmed then return false end
  selected.confirmed = true
  return true
end

-- cooldown
local function returnFlight(f, old, s, id)
  if old and (s.flightId ~= old.flightId or s.targetId ~= old.targetId) then return true end
  if
    not old
    or old.targetId ~= id
    or s.targetId ~= id
    or s.serverTime <= old.serverTime
    or not finite(old.flightTime)
    or not finite(s.flightTime)
    or s.flightTime >= old.flightTime - 0.0001
  then
    return false
  end
  return true
end
