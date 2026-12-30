-- Run from the repository root with Lua 5.3+ or texlua.
-- Exercise the actual self-contained predictor in scripts/ap_lab_block.luau.
local file = assert(io.open("scripts/ap_lab_block.luau", "r") or io.open("ap_lab_block.luau", "r"))
local source = file:read("*a")
file:close()
local function section(first, last)
  local startAt = assert(source:find(first, 1, true)) + #first
  local endAt = assert(source:find(last, startAt, true))
  return source:sub(startAt, endAt - 1)
end

local Vector = {}
local vectorMeta = {}
local function vec(x, y, z) return setmetatable({ X = x, Y = y, Z = z, __type = "Vector3" }, vectorMeta) end
function Vector:Dot(other) return self.X * other.X + self.Y * other.Y + self.Z * other.Z end
function vectorMeta.__index(v, key)
  if key == "Magnitude" then return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z) end
  if key == "Unit" then return v * (1 / v.Magnitude) end
  return Vector[key]
end
function vectorMeta.__add(a, b) return vec(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
function vectorMeta.__sub(a, b) return vec(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
function vectorMeta.__mul(a, b)
  if type(a) == "number" then a, b = b, a end
  return vec(a.X * b, a.Y * b, a.Z * b)
end
local function vector(v)
  return type(v) == "table" and v.__type == "Vector3" and v.X == v.X and v.Y == v.Y and v.Z == v.Z
end
local function finite(n) return type(n) == "number" and n == n and math.abs(n) < math.huge end
local function clamp(n, low, high) return math.max(low, math.min(high, n)) end
local function camera(pos, dir) return { __type = "CFrame", Position = pos, LookVector = dir } end
local function participant(id, position, options)
  options = options or {}
  return { id = id, position = position, sealed = options.sealed, cloaked = options.cloaked, team = options.team }
end

table.clone = table.clone or function(t) local r = {} for k, v in pairs(t) do r[k] = v end return r end
table.clear = table.clear or function(t) for k in pairs(t) do t[k] = nil end end
local now = 100
local env = {
  CONFIG = { targetPredictionMaxAge = 0.10, targetPredictionAngleGap = 0.06, targetPredictionDistanceGap = 2, step = 1 / 120 },
  vector = vector, finite = finite, INF = math.huge,
  abs = math.abs, min = math.min, max = math.max, clamp = clamp,
  clock = function() return now end,
  typeof = function(v) return type(v) == "table" and v.__type or type(v) end,
  Game = {}, AP = {}, D = {}, S = { calls = 0 }, Runtime = {},
  uid = 1, ping = 0.03, jitter = 0, mode = "match", H = {},
  RS = {},
}
setmetatable(env, { __index = _G })
env.path = function() return nil end
env.child = function(parent, name) return parent and parent:FindFirstChild(name) end
env.step = function(state, dt)
  state.p = state.p + state.native.direction * (state.native.speed * dt)
end
env.reserve = function(feed, at, stamp)
  local shot = { at = at, stamp = stamp }
  feed.shot, feed.spent = shot, true
  return shot
end
env.Runtime.report = function(err) error(err) end
env.Runtime.schedule = function() end
local chunk = table.concat({
  section("-- target-prediction-core: begin", "-- target-prediction-core: end"),
  section("-- target-prediction-integration: begin", "-- target-prediction-integration: end"),
  section("  function AP.dispatchPredicted(candidate, a)", "  function AP.dispatch(f, a, impactAt)"),
  "return selectPredictedTarget, predictionTransition",
}, "\n")
-- The extracted dispatch section needs its declaration restored.
chunk = chunk:gsub("\n    if not candidate or candidate.direction", "\n  function AP.dispatchPredicted(candidate, a)\n    if not candidate or candidate.direction", 1)
local selectTarget, transition = assert(load(chunk, "predictor", "t", env))()
local tests = 0
local function check(condition, message)
  tests = tests + 1
  assert(condition, message)
end
local function selectFrom(roster, team, pos, dir)
  return selectTarget(2, roster, team or false, pos or vec(20, 0, 0), dir or vec(-1, 0, 0))
end

local one, caster = participant(1, vec(0, 0, 0)), participant(2, vec(20, 0, 0))
check(selectFrom({ one, caster }) == 1, "single eligible target")
local third = participant(3, vec(19, 0, 5))
check(selectFrom({ one, caster, third }) == nil, "nearest and camera disagree")
local sealed = participant(1, vec(0, 0, 0), { sealed = true })
check(selectFrom({ sealed, caster, third }) == 1, "dark seal outranks ordinary candidates")
local twoSeals = participant(3, vec(19, 0, 5), { sealed = true })
check(selectFrom({ sealed, caster, twoSeals }) == nil, "multiple seals are ambiguous")
local cloaked = participant(3, vec(19, 0, 0), { cloaked = true })
check(selectFrom({ one, caster, cloaked }) == nil, "cloaked nearest differs from camera target")
local teammate = participant(3, vec(19, 0, 0), { team = 7 })
local opposing = participant(1, vec(0, 0, 0), { team = 8 })
local teamCaster = participant(2, vec(20, 0, 0), { team = 7 })
check(selectFrom({ opposing, teamCaster, teammate }, true) == 1, "ignore same-team players")
check(selectFrom({ opposing, caster, teammate }, true) == nil, "missing team is uncertain")
check(selectFrom({ one, caster }, false, nil, vec(0, 0, 0)) == nil, "invalid camera")
local pending = { sourceTarget = 2, target = 1, sourceStamp = 50, expires = 60 }
check(transition(pending, 51, 2, { targetId = 2, serverTime = 51, flightId = 99 }) == "pending", "flight alone does not resolve")
check(transition(pending, 51, 1, { targetId = 2, serverTime = 51 }) == "pending", "wait for matching snapshot")
check(transition(pending, 51, 1, { targetId = 1, serverTime = 51 }) == "confirmed", "official target confirms")
check(transition(pending, 51, 3, nil) == "contradicted", "other official target rejects")
check(transition(pending, 61, 2, nil) == "expired", "prediction expires")

local function entity(id, position, attrs, tracks)
  attrs = attrs or {}
  local part = { Position = position, AssemblyLinearVelocity = vec(0, 0, 0) }
  local animator = { GetPlayingAnimationTracks = function() return tracks or {} end }
  local humanoid = { FindFirstChildOfClass = function(_, class) if class == "Animator" then return animator end end }
  local char = {
    FindFirstChild = function(_, name) if name == "HumanoidRootPart" then return part end end,
    FindFirstChildOfClass = function(_, class) if class == "Humanoid" then return humanoid end end,
  }
  return { UserId = id, Character = char, GetAttribute = function(_, name) return attrs[name] end }, part, attrs, animator
end
local block = { Animation = { Name = "BlockStart", AnimationId = "block" }, Speed = 1, TimePosition = 0.05 }
local localPlayer, ownRoot, localAttrs = entity(1, vec(0, 0, 0))
local opponent, otherRoot, opponentAttrs, animator = entity(2, vec(20, 0, 0), { CamCFrame = camera(vec(20, 0, 0), vec(-1, 0, 0)) }, { block })
local attrs = { MatchStatus = 6, GameBallTarget = 2, GameBallFlight = 3, CurGamemode = 0 }
local ballAttrs = { Frozen = false }
local ballData = { GetAttribute = function(_, name) return ballAttrs[name] end }
env.workspace = {
  CurrentCamera = { CFrame = camera(vec(0, 0, 0), vec(1, 0, 0)) },
  GetAttribute = function(_, name) return attrs[name] end,
  FindFirstChild = function(_, name) if name == "BallData" then return ballData end end,
}
env.player, env.root = localPlayer, ownRoot
env.match = { sample = { targetId = 2, flightId = 3, serverTime = 100, receivedAt = 100, position = vec(12, 0, 0), direction = vec(1, 0, 0), speed = 100, nativeFlight = { direction = vec(1, 0, 0), speed = 100 }, nativeSeq = 3 } }
env.Game.roster = { CGetAlivePlayers = function() return { localPlayer, opponent } end }
env.Game.enum = { InGame = 6 }
env.Game.illusionShots = {}
env.Game.server = function() return now end
env.Game.frozenUntil = function() return false end
env.Game.fresh = function() return true end
env.Game.opponent = function(id) if id == 2 then return opponent end end
env.Game.range = function() return 8.5 end
env.Game.deflectWindow = function() return 0.2 end
env.Game.frameBudget = function() return 1 / 60 end
env.Game.targetConfirmed = function() return false end
env.AP.pendingPull = function() return false end
env.AP.pressReady = function() return true end
env.AP.clickReadyAt = function() return 0 end
env.Game.deflect = function(a) a.LastDeflectCallAt = now return true end
env.Game.lastClientClick = function() return 1 end

local candidate = env.AP.refreshPrediction(now)
check(candidate and candidate.direction == "incoming" and candidate.target == 1, "incoming prediction")
check(env.AP:predictionValid(), "incoming prediction remains valid")
ballAttrs.Frozen = true
check(env.AP.refreshPrediction(now) == nil and env.D.predictedTarget == nil, "freeze clears prediction")
ballAttrs.Frozen = false
env.match.sample.locked = true
check(env.AP.refreshPrediction(now) == nil, "locked ball rejects prediction")
env.match.sample.locked = false
env.match.sample.serverTime = 99
check(env.AP.refreshPrediction(now) == nil, "stale snapshot rejects prediction")
env.match.sample.serverTime = 100
env.match.sample.position = vec(10, 0, 0)
check(env.AP.refreshPrediction(now) == nil, "ball outside opponent range")
env.match.sample.position = vec(12, 0, 0)
animator.GetPlayingAnimationTracks = function() return {} end
check(env.AP.refreshPrediction(now) == nil, "missing block evidence")
animator.GetPlayingAnimationTracks = function() return { block } end
env.match.sample.direction = vec(-1, 0, 0)
check(env.AP.refreshPrediction(now) == nil, "ball moving away from caster")
env.match.sample.direction = vec(1, 0, 0)
env.Game.rep = { hasState = true, lastSeq = 4, syncData = { TargetPlayerID = 1 } }
check(env.AP.refreshPrediction(now) == nil, "newer native target conflict")
env.Game.rep = nil
opponentAttrs.CamCFrame = nil
check(env.AP.refreshPrediction(now) == nil, "missing opponent camera")
opponentAttrs.CamCFrame = camera(vec(20, 0, 0), vec(-1, 0, 0))
candidate = env.AP.refreshPrediction(now)
local ability = { LastDeflectCallAt = 0 }
check(env.AP.dispatchPredicted(candidate, ability), "send one predicted click")
check(not env.AP.dispatchPredicted(candidate, ability) and env.S.predictionCalls == 1, "do not send duplicate predicted click")
env.AP.attempt = { call = 100, flightId = 3 }
attrs.GameBallTarget, attrs.GameBallFlight = 1, 4
env.match.sample = { targetId = 1, serverTime = 100.01, flightId = 4 }
env.AP.reconcilePrediction(now + 0.01)
check(env.match.spent and env.match.blockedFlight == 4 and env.AP.targetLatched, "confirmed prediction reserves new flight")
check(env.match.shot.predicted and env.AP.attempt.flightId == 4, "transfer attempt to new flight")
check(env.AP.predictionAttempt == nil and env.S.predictionConfirmations == 1, "resolve prediction once")
env.AP.reconcilePrediction(now + 0.02)
check(env.S.predictionConfirmations == 1, "confirmation is idempotent")

attrs.GameBallTarget, attrs.GameBallFlight = 1, 5
env.match = { sample = { targetId = 1, flightId = 5, serverTime = 100, receivedAt = 100, position = vec(8, 0, 0), direction = vec(-1, 0, 0), speed = 100, nativeFlight = { direction = vec(-1, 0, 0), speed = 100 }, nativeSeq = 5 } }
env.AP.attempt = { call = now, untilAt = now + 0.2, flightId = 5, camera = env.workspace.CurrentCamera.CFrame }
local outgoing = env.AP.refreshPrediction(now)
check(outgoing and outgoing.direction == "outgoing" and outgoing.target == 2, "predict local outgoing target")
check(not env.AP:predictionValid(), "outgoing prediction cannot authorize an incoming click")
print(("target prediction: %d checks passed"):format(tests))
