--!strict
-- [[ helpers ]]

-- helpers
local abs, min, max, clamp, floor, sqrt = math.abs, math.min, math.max, math.clamp, math.floor, math.sqrt
local clock, INF, ZERO, FORWARD = os.clock, math.huge, Vector3.zero, Vector3.new(0, 0, 1)
local function finite(n) return type(n) == "number" and n == n and abs(n) < INF end
local function vector(v) return typeof(v) == "Vector3" and finite(v.X) and finite(v.Y) and finite(v.Z) end
local function child(p, name) return p and p:FindFirstChild(name) end
local pathSegments = {}
local function path(p, names)
  local segments = pathSegments[names]
  if not segments then
    segments = {}
    for name in names:gmatch("[^/]+") do
      segments[#segments + 1] = name
    end
    pathSegments[names] = segments
  end
  for i = 1, #segments do
    p = child(p, segments[i])
    if not p then return end
  end
  return p
end
local function remote(r) return r and r.Parent and (r:IsA("RemoteEvent") or r:IsA("UnreliableRemoteEvent")) end
