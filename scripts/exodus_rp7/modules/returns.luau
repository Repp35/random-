--!strict
-- [[ returns ]]

function AP.readBlock(track)
  local s, watch = match.sample, AP.watch
  if
    not running
    or not AP.enabled
    or mode ~= "match"
    or not s
    or not watch
    or not root
    or s.targetId ~= watch.id
    or s.flightId ~= watch.flight
    or watch.armed
    or workspace:GetAttribute("GameBallTarget") ~= watch.id
  then
    return
  end
  local animation = track.Animation
  local name = animation and animation.Name or track.Name
  if name ~= "BlockStart" and name ~= "BlockLoop" and name ~= "Parry" then return end
  if not Game.fresh(s, clock(), Game.server()) or not watch.part.Parent then return end
  if track.IsPlaying == false then return end
  watch.track, watch.checked = track, s
  local who, pos = watch.who, watch.part.Position
  local window = Game.deflectWindow(s.speed, false, nil, who)
  local reach = Game.range(who) + s.speed * (window * 0.8 + (Game.apPing or ping))
  if not finite(reach) or (s.position - pos).Magnitude > reach then return end
  local camera = Game.getData(who, "CamCFrame", nil)
  if typeof(camera) ~= "CFrame" or not vector(camera.Position) or not vector(camera.LookVector) or not Game.aim then return end
  local origin = (camera.Position - pos).Magnitude > 64 and pos or camera.Position
  local team = who:GetAttribute("PlayerTeam")
  local candidate = Game.aim:FindClosestPlayerToCameraFromArray(who, origin, camera.LookVector, AP.roster(), team ~= nil)
  if not candidate then return end
  watch.armed, watch.track = true, nil
  D.predictedTarget, D.predictionEvidence = candidate.UserId, name
  D.predictionStatus, D.predictionResolution, D.predictionError = "camera", nil, nil
  S.predictionCalls = (S.predictionCalls or 0) + 1
  AP.hint = { track = track, by = watch.id, flight = s.flightId, target = D.predictedTarget, at = clock() }
  if candidate == player and CONFIG.clickMethod == "Button" then
    local first, second = Game.rp7BlockButtons()
    AP.hint.first, AP.hint.second = first, second
  end
  if Spam.opponentId then Spam.recheck() end
  if candidate == player and Spam.enabled and Spam.tryBlock then Spam.tryBlock(AP.hint) end
end
function AP.blockHint(track)
  local ok, err = pcall(AP.readBlock, track)
  if not ok then D.predictionError = tostring(err) end
end
function AP.resolveHint(s, now)
  local hint = AP.hint
  if not hint then return end
  if now - hint.at > CONFIG.targetPredictionMaxAge then
    AP.hint = nil
    if not hint.resolved then D.predictionStatus = "expired" end
    return
  end
  if
    not s
    or s.pendingFrom
    or s.flightId ~= workspace:GetAttribute("GameBallFlight")
    or s.flightId ~= (hint.flight + 1) % 4294967296
    or s.targetId ~= workspace:GetAttribute("GameBallTarget")
    or hint.by ~= workspace:GetAttribute("LastParryBy")
    or s.targetId ~= workspace:GetAttribute("LastParryTarget")
  then
    return
  end
  if not hint.resolved then
    hint.resolved = true
    local correct = hint.target == s.targetId
    local counter = correct and "predictionConfirmations" or "predictionRejections"
    S[counter] = (S[counter] or 0) + 1
    D.predictionStatus = correct and "confirmed" or "rejected"
    D.predictionResolution = s.targetId
    D.hintLeadMs = (now - hint.at) * 1000
  end
  if hint.target == uid and s.targetId == uid then AP.prepared = hint end
end
function AP.watchOpponent(s)
  if not s or s.targetId == uid or not root or not Game.fresh(s, clock(), Game.server()) then
    AP.clearWatch()
    return
  end
  local watch = AP.watch
  if watch and watch.id == s.targetId and watch.flight == s.flightId and watch.part.Parent and watch.animator.Parent then
    if watch.track and watch.checked ~= s then
      if watch.track.IsPlaying then
        AP.blockHint(watch.track)
      else
        watch.track = nil
      end
    end
    return
  end
  AP.clearWatch()
  local who, part = Game.liveOpponent(s.targetId)
  if not who or not Game.opponentInfo then return end
  local animator = Game.opponentInfo.humanoid:FindFirstChildOfClass("Animator")
  if not animator then return end
  AP.watch = { id = s.targetId, flight = s.flightId, who = who, part = part, animator = animator }
  Runtime.bind("ap-block", animator, animator.AnimationPlayed, AP.blockHint)
  for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
    if track.IsPlaying then AP.blockHint(track) end
  end
end
function AP.clearWatch()
  if AP.watch then
    Runtime.bind("ap-block", nil)
    AP.watch = nil
  end
end
function Game.resolveReturn(now)
  local s = match.sample
  if not s or not (match.hit or s.pendingFrom) then return end
  local flight = workspace:GetAttribute("GameBallFlight")
  local stamp = workspace:GetAttribute("LastParryAt")
  local by = workspace:GetAttribute("LastParryBy")
  if
    not finite(flight)
    or not finite(stamp)
    or not finite(by)
    or by == uid
    or workspace:GetAttribute("GameBallTarget") ~= uid
    or workspace:GetAttribute("LastParryTarget") ~= uid
    or not Game.fresh(s, now, Game.server())
  then
    return
  end
  if s.pendingFrom then
    if s.pendingFrom == by and flight == (s.flightId + 1) % 4294967296 and stamp >= s.pendingAfter and stamp <= s.serverTime then
      s.flightId, s.pendingFrom, s.pendingAfter = flight, nil, nil
      AP.simpleLatched, match.hit = false, nil
      D.flightId, D.matchStateSource = flight, "buffer-reconciled"
      S.reconciled = (S.reconciled or 0) + 1
    end
    return
  end
  local hit = match.hit
  if not hit or now - hit.at > 0.075 then
    match.hit = nil
    return
  end
  if
    s.targetId ~= by
    or hit.by ~= by
    or hit.flight ~= s.flightId
    or flight ~= (s.flightId + 1) % 4294967296
    or stamp <= s.serverTime
    or stamp - s.serverTime > 0.12
    or stamp == AP.observedStamp
    or not Game.info
    or Game.info.BallRespawnToCenter ~= false
  then
    return
  end
  local server = Game.server()
  if stamp > server + 0.02 or server - stamp > min(Game.ageLimit("match"), (Game.apPing or ping) + 0.075) then return end
  if not root or (hit.position - root.Position).Magnitude > CONFIG.maxRadius then return end
  local travel = math.max(s.speed, hit.speed) * (stamp - s.serverTime) + 2
  if (hit.position - s.position).Magnitude > travel then return end
  local contact = {
    contact = true,
    targetId = uid,
    flightId = flight,
    position = hit.position,
    speed = hit.speed,
    receivedAt = hit.at,
    serverTime = stamp,
    receivedAtServer = server,
  }
  match.hit, match.sample = nil, contact
  Game.restartFlight(contact, "confirmed-hit")
  AP.simpleLatched = false
  D.matchStateSource, D.flightId = "confirmed-hit", flight
  S.confirmedHits = (S.confirmedHits or 0) + 1
end
function Game.returnSignal(flightChanged)
  local s = match.sample
  if
    running
    and mode == "match"
    and AP.enabled
    and not AP.simpleLatched
    and s
    and s.targetId == uid
    and not s.pendingFrom
    and not s.contact
    and s.flightId == workspace:GetAttribute("GameBallFlight")
    and workspace:GetAttribute("GameBallTarget") == uid
    and flightChanged == true
  then
    Runtime.wake()
    return
  end
  local by = s and (s.pendingFrom or (match.hit and match.hit.by))
  if
    by
    and running
    and mode == "match"
    and AP.enabled
    and workspace:GetAttribute("GameBallTarget") == uid
    and workspace:GetAttribute("GameBallFlight") == (s.flightId + 1) % 4294967296
    and workspace:GetAttribute("LastParryBy") == by
    and workspace:GetAttribute("LastParryTarget") == uid
  then
    Runtime.wake()
  else
    Runtime.queue()
  end
end
