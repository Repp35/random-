--!strict
-- [[ startup ]]

-- startup
env.AutoParryLabDiagnostics = function()
  return {
    version = D.version,
    evidencePlaceId = CONFIG.buildEvidence.placeId,
    evidencePlaceVersion = CONFIG.buildEvidence.placeVersion,
    runtimePlaceId = game.PlaceId,
    runtimePlaceVersion = game.PlaceVersion,
    phase = D.phase,
    matchPhase = D.matchPhase,
    matchReady = D.matchReady,
    modules = table.clone(D.modules),
    missing = D.missing and table.clone(D.missing) or {},
    abilityStatus = D.abilityStatus,
    transportReady = D.transportReady,
    transport = D.matchTransport,
    pressObservation = D.pressObservation,
    hookError = D.hookError,
    lastError = D.lastError,
    desktopKey = D.desktopKey,
    keyboardBackend = D.keyboardBackend,
    keyboardError = D.keyboardError,
    inputRoute = D.inputRoute,
    inputRouteError = D.inputRouteError,
    mode = D.mode,
    abilitySource = D.abilitySource,
    abilityQueryStatus = D.abilityQueryStatus,
    targetGate = D.targetGate,
    officialTarget = workspace:GetAttribute("GameBallTarget"),
    effectiveTarget = D.effectiveTarget,
    predictedTarget = D.predictedTarget,
    predictionStatus = D.predictionStatus,
    predictionEvidence = D.predictionEvidence,
    hintLeadMs = D.hintLeadMs,
    predictionResolution = D.predictionResolution,
    predictionError = D.predictionError,
    predictionCalls = S.predictionCalls or 0,
    predictionConfirmations = S.predictionConfirmations or 0,
    predictionRejections = S.predictionRejections or 0,
    matchStatus = workspace:GetAttribute("MatchStatus"),
    lives = player:GetAttribute("Lives"),
    nativeRepState = Game.rep and Game.rep.hasState,
    status = D.status,
    lastPressGateReason = D.lastPressGateReason,
    packetRejection = D.lastPacketRejection,
    decisionSource = D.decisionSource,
    reconciledBuffers = S.reconciled or 0,
    confirmedHits = S.confirmedHits or 0,
    targetToEvaluationMs = D.signalToEvaluationMs,
    apBaseRadius = D.apBaseRadius,
    apFullRadius = D.apFullRadius,
    apDistance = D.apDistance,
    windowMs = D.windowMs,
    leadMs = D.leadMs,
    closingSpeed = D.closingSpeed,
    packetToDecisionMs = D.packetToDecisionMs,
    inputDelayMs = D.inputDelayMs,
    apPingMs = (Game.apPing or ping) * 1000,
    pingMs = ping * 1000,
    targetLatched = AP.targetLatched,
    flightResetReason = D.flightResetReason,
    flightResetAt = D.flightResetAt,
    packets = S.packets,
    calls = S.calls,
    evaluationPasses = S.runtimePasses or 0,
    lastEvaluationMs = D.lastEvaluationMs,
    maxEvaluationMs = D.maxEvaluationMs,
    frameStalls = S.frameStalls or 0,
    frameEvaluationMs = D.frameEvaluationMs,
    framePasses = D.framePasses,
    stallFrameMs = D.stallFrameMs,
    stallEvaluationMs = D.stallEvaluationMs,
    stallPasses = D.stallPasses,
    recordingDropped = D.recordingDropped or 0,
    updateStatus = D.updateStatus,
  }
end
env.AutoParryLabStats = function()
  return {
    active = Spam.enabled,
    spamming = D.spamming == true,
    reason = D.spamGateReason,
    spamMarginMs = D.spamMarginMs,
    lastSpamExit = D.lastSpamExit,
    lastHandoffGap = D.spamHandoffGap,
    lastHandoffReach = D.spamHandoffReach,
    lastOutboundMs = D.spamOutboundMs,
    lastReturnMs = D.spamReturnMs,
    lastEarlyMs = D.spamEarlyMs,
    lastEarlyLimitMs = D.spamLimitMs,
    lastReturnFullRadius = D.spamFullRadius,
    lastUntilAPMs = D.spamUntilAP,
    attempts = S.spamAttempts,
    matchReady = D.matchReady,
    abilityStatus = D.abilityStatus,
    transportReady = D.transportReady,
    hookError = D.hookError,
    nativeCpsLimit = Game.clickLimit(),
    clickMethod = CONFIG.clickMethod,
    apClickMethod = CONFIG.apClickMethod or CONFIG.clickMethod,
    apTargetSource = D.apTargetSource,
    automaticTargetCps = D.automaticTargetCps,
    automaticNextAt = D.automaticNextAt,
    requests = S.spamCalls,
    lastError = D.lastError,
    rearmedFlight = D.rearmedFlight,
    lastFierceReason = D.lastFierceReason,
    lastFierceFlight = D.lastFierceFlight,
    fierceWindowMs = D.fierceWindowMs,
  }
end
env.AutoParryLabStop = Runtime.stop
D.ready, D.phase = true, "running"
Game.bindTraining()
Game.resolveTransport()
Game.requestModules()
D.currentRevision, D.autoUpdateInterval = loadedRevision, CONFIG.autoUpdateInterval
D.updateStatus = "waiting"
Runtime.updater = task.spawn(function()
  while running do
    task.wait(CONFIG.autoUpdateInterval)
    if not running or env.AutoParryLabStop ~= Runtime.stop then return end
    D.lastUpdateCheck = clock()
    local staged = Runtime.pendingUpdate
    local knownRevision = staged and staged.revision or D.currentRevision
    local knownSource = staged and staged.source or loadedSource
    local ok, chunk, revision, date, source = pcall(downloadLatest, knownRevision, knownSource, env.AutoParryLabBlockFailedUpdate)
    if not running then return end
    if not ok then
      Runtime.updateError(chunk)
    elseif chunk then
      Runtime.pendingUpdate = { chunk = chunk, revision = revision, date = date, source = source }
      D.updateStatus = "staged"
      Runtime.applyUpdate()
    elseif Runtime.pendingUpdate then
      Runtime.applyUpdate()
    else
      local rejected = env.AutoParryLabBlockFailedUpdate
      D.currentRevision = revision
      D.updateStatus = type(rejected) == "table" and rejected.revision == revision and "rejected" or "current"
      D.lastUpdateError = nil
    end
  end
end)

return Runtime.stop
