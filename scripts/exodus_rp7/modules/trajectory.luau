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
