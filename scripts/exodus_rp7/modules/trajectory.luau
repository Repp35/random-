--!strict
-- [[ trajectory ]]

-- prediction
local function contact(a, b, radiusSq)
  local c = a:Dot(a) - radiusSq
  if c <= 0 then return 0 end
  local delta = b - a
  local aa, ab = delta:Dot(delta), a:Dot(delta)
  if aa < 1e-12 or ab >= 0 then return end
  local discriminant = ab * ab - aa * c
  if discriminant < 0 then return end
  local t = (-ab - sqrt(discriminant)) / aa
  if t >= 0 and t <= 1 then return t end
end
local function copyMotion(to, from)
  to.p = from.p
  to.native = table.clone(from.native)
end
local function step(q, dt, goal, h)
  local old, flight = q.p, q.native
  if flight.bufferSnapshot then
    flight.position = old
    h.sim.Step(flight, goal, dt, h.kill, false)
    q.p = flight.position
    return old, q.p
  end
  local speed = flight.speed
  local nextSpeed = min(flight.speedLimit or speed, speed + (flight.speedRate or 0) * dt)
  nextSpeed = max(0, nextSpeed)
  flight.speed = (speed + nextSpeed) * 0.5
  local p
  if flight.possessed then
    local direction = flight.dir
    p = vector(direction) and direction.Magnitude > 0.001 and old + direction.Unit * (flight.speed * dt) or old
    p = Vector3.new(p.X, max(p.Y, h.config.MinHeight), p.Z)
  else
    p = h.physics.step(dt, old, goal, flight)
    local delta = p - old
    if (flight.bouncesLeft or 0) > 0 and delta.Magnitude > 0.0001 then
      local position, direction = h.bounce(old, delta.Unit, delta.Magnitude, goal, h.kill)
      if direction then
        local nextFlight = h.physics.launch(position, goal, direction, nextSpeed, h.config.CurveScale, false)
        nextFlight.id, nextFlight.speedRate, nextFlight.speedLimit = flight.id, flight.speedRate, flight.speedLimit
        nextFlight.bouncesLeft = flight.bouncesLeft - 1
        q.native, flight, p = nextFlight, nextFlight, position
      end
    end
  end
  q.p, flight.speed = p, nextSpeed
  return old, p
end
local function predict(f, age, own, velocity, radius, horizon, h, apMotion, stationaryFuture, pathPlan)
  local s = f.sample
  age, horizon = clamp(age, 0, 1), clamp(horizon, 0, 1)
  local radiusSq = radius * radius
  if s.training then
    local elapsed = min(age, 0.25)
    local previous = s.position - (own - velocity * elapsed)
    local p = s.position + s.velocity * elapsed - own
    if s.targetId ~= 0 and contact(previous, p, radiusSq) ~= nil then return 0 end
    local hit = contact(p, p + (s.velocity - velocity) * horizon, radiusSq)
    return hit and hit * horizon
  end
  local cache = f.cache
  if not cache then
    cache = { state = {}, work = {} }
    f.cache = cache
  end
  local q, count, index = cache.work, floor(age / CONFIG.step), 0
  local movingHistory = (apMotion ~= nil or pathPlan ~= nil) and velocity.Magnitude > 0.01
  local reusable = not movingHistory and cache.sample == s and cache.root == own and cache.helpers == h and cache.count <= count
  local sameHistory = cache.historySample == s
    and cache.historyRoot == own
    and cache.historyHelpers == h
    and cache.historyAge == age
    and cache.historyVelocity == (movingHistory and velocity or ZERO)
  if sameHistory then
    copyMotion(q, cache.historyState)
  else
    if reusable then
      copyMotion(q, cache.state)
      index = cache.count
    else
      q.p, q.native = s.position, table.clone(s.nativeFlight)
    end
    while index < count do
      local goal = own
      if movingHistory then goal = own - velocity * max(0, age - (index + 1) * CONFIG.step) end
      step(q, CONFIG.step, goal, h)
      index = index + 1
    end
    if not movingHistory and (not reusable or cache.count ~= count) then
      copyMotion(cache.state, q)
      cache.sample, cache.root, cache.helpers, cache.count = s, own, h, count
    end
    local remainder = age - count * CONFIG.step
    if remainder > 0.0001 then step(q, remainder, own, h) end
    cache.historyState = cache.historyState or {}
    copyMotion(cache.historyState, q)
    cache.historySample, cache.historyRoot, cache.historyHelpers, cache.historyAge = s, own, h, age
    cache.historyVelocity = movingHistory and velocity or ZERO
  end
  local delta = q.p - own
  local earliest = pathPlan and pathPlan.earliest or 0
  local release = pathPlan and pathPlan.release or 0
  local buffered = earliest <= 0 and delta:Dot(delta) <= radiusSq
  if buffered and release <= 0 then
    if pathPlan then pathPlan.contact = q.p end
    return 0
  end
  local t, startRoot = 0, own
  while t < horizon - 0.000001 do
    local dt = min(CONFIG.step, horizon - t)
    local elapsed = t + dt
    local endRoot
    if pathPlan then
      endRoot = own + pathPlan.velocity * min(elapsed, pathPlan.duration)
    elseif stationaryFuture then
      endRoot = own
    elseif apMotion then
      endRoot = own + apMotion * elapsed + Vector3.new(0, velocity.Y * min(elapsed, 0.12), 0)
    else
      endRoot = own + velocity * min(elapsed, 0.12)
    end
    local a, b = step(q, dt, endRoot, h)
    if not buffered and elapsed >= earliest then
      local first = max(t, earliest)
      local rel, finish = a - startRoot, b - endRoot
      if first > t then rel = rel:Lerp(finish, (first - t) / dt) end
      local hit = contact(rel, finish, radiusSq)
      if hit then
        local at = first + (elapsed - first) * hit
        if at >= release then
          if pathPlan then pathPlan.contact = a:Lerp(b, clamp((at - t) / dt, 0, 1)) end
          return at
        end
        buffered = true
      end
    end
    if buffered and elapsed >= release then
      pathPlan.contact = a:Lerp(b, clamp((release - t) / dt, 0, 1))
      return release
    end
    t, startRoot = t + dt, endRoot
  end
end
