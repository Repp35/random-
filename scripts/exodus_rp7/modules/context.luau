--!strict
-- [[ context ]]

-- services
local Players, RS, Run, Tags =
  game:GetService("Players"), game:GetService("ReplicatedStorage"), game:GetService("RunService"), game:GetService("CollectionService")
local player = Players.LocalPlayer
while not player do
  Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
  player = Players.LocalPlayer
end
local uid, env = player.UserId, _G
if type(getgenv) == "function" then
  local ok, value = pcall(getgenv)
  if ok and type(value) == "table" then env = value end
end

-- access
local accessState = { mode = "open", binding = "none" }
do
  local blockedUsers = {
    samuelffmif = true,
    michel_mlk1 = true,
    ltz_netin7777 = true,
  }
  if blockedUsers[player.Name:lower()] then return end
end

-- runtime
do
  local playerGui = player:FindFirstChildOfClass("PlayerGui")
  local obsolete = playerGui and playerGui:FindFirstChild("AutoParryLabManualSpam")
  if obsolete then obsolete:Destroy() end
end
local running, busy, pending, queued = true, false, false, false
local connections, bindings, hooks = {}, {}, {}
local Runtime = {}
local D = {
  spamMotorReady = true,
  version = "10.3.0-Returns",
  phase = "loading",
  modules = {},
  matchReady = false,
  trainingReady = false,
  access = accessState,
}
local S = {}
for _, key in ipairs({
  "packets",
  "rejectedPackets",
  "duplicatePackets",
  "calls",
  "spamCalls",
  "spamAttempts",
  "nativeFakePresses",
  "serverParryEvents",
  "spamServerParryEvents",
  "spamStops",
  "manualCalls",
  "confirmations",
  "misses",
  "errors",
  "newFlights",
  "flightResets",
  "lockouts",
  "transportErrors",
  "evaluations",
}) do
  S[key] = 0
end
local match, feeds, areas, Game = feed(), setmetatable({}, { __mode = "k" }), {}, {}
local H, mode, area, active, root, humanoid, character, ball, block, tap
local T = {
  Tag = "TrainingArea",
  DeflectDistance = 8.5,
  MissCooldown = 1.45,
  BaseSpeed = 16,
  MaxSpeed = 600,
  WindowSlow = 0.85,
  WindowFast = 0.2,
}
local ping, jitter, frame, lastPing, lastMaintenance, nextLoad = 0, 0, 1 / 60, -INF, -INF, 0
local loading, lockout, trainPending, timer, timerAt = false, 0, 0, nil, INF
local lastManual, lastAbility, lastManualClick, lastTarget
local Spam, AP = { state = {} }, {}
AP.enabled = true
Spam.manualEnabled = false
local spamEpoch = 0
local cosmeticWatches = {}
local savedSwordSounds, savedWeaponVFX, savedShowAuras
local mutedVisuals = setmetatable({}, { __mode = "k" })
local specs = {
  { "bossHook", "Gameplay/BossRaid/BossHook", false },
  { "info", "GameInfo", "GameInfo" },
  { "aim", "Utils", "Utils", "FindClosestPlayerToCameraFromArray" },
  { "roster", "Gameplay/BGameMatch", "BGameMatch", "CGetAlivePlayers" },
  { "rep", "BallReplicator/BallReplicator", "BallReplicator", "Decode" },
  { "sim", "BallReplicator/BallSim", false, "Step" },
  { "physics", "BallReplicator/ParryPhysics", false, "step", "launch", "speedAt" },
  { "parryConfig", "BallReplicator/ParryConfig" },
  { "client", "ClientAbilities" },
  { "keybinds", "KeybindObject", "KeybindObject", "Get" },
  { "input", "Input", "Input" },
  { "clientFeel", "BallReplicator/BallFeel", false, "TryPredictParry" },
  { "illusions", "Gameplay/IllusionBalls", false, "Step" },
  { "practice", "Gameplay/PracticeBot", false, "Find" },
  { "game", "Gameplay/GameBall", "GameBall", "GetKillDistance", "GetBaseSpeed", "GetMaxSpeed", "IsInClash", "GetClashMinWindow", "ApplyClashPressure" },
  { "data", "GameData", "GameData", "GetFallback" },
  { "deflectModule", "Abilities/DeflectAbility", false, "IsCloseRally" },
  { "bounds", "BallReplicator/BallBounds", false, "Clamp" },
  { "bounce", "BallReplicator/BallBounce", false, "Move" },
  { "enum", "Enums/MatchStatus", "MatchStatus" },
}
local function budget() return { last = -INF } end
local budgets = { match = budget(), training = budget() }
