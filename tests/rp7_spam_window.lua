-- Dump 7242: 0821 GameBall.ApplyClashPressure and 0862 estimateWindow.
-- The native per-defense pressure curve must not become AS's rally deadline.
local f=assert(io.open("scripts/exodus_rp7/modules/gameinfo.luau"))
local source=f:read("*a"); f:close()
source=assert(source:match("(function Game.ballWindow.-)function Game.restartFlight"))
local elapsed,pressureCalls=0,0
local function clamp(x,a,b) return math.max(a,math.min(b,x)) end
local native={}
function native:IsInClash() return true end
function native:GetClashMinWindow(speed)
  return 0.22+0.1*clamp((speed-16)/250,0,1)
end
function native:ApplyClashPressure(window)
  pressureCalls=pressureCalls+1
  if window>0.08 then window=window+(0.08-window)*clamp((elapsed-2)/13,0,1) end
  return window*(1-clamp((elapsed-15)/7,0,1))
end
local G={baseSpeed=16,maxSpeed=600,game=native}
local e=setmetatable({Game=G,T={BaseSpeed=16,MaxSpeed=600},player={},clamp=clamp,max=math.max},{__index=_G})
assert(load(source,"speed-and-native-windows","t",e))()
assert(G.ballWindow(16)==0.85 and math.abs(G.ballWindow(600)-0.2)<1e-9)
assert(G.ballWindow(0)==G.ballWindow(16) and G.ballWindow(900)==G.ballWindow(600))
for _,speed in ipairs({16,120,300,600,900}) do
  local expected=G.ballWindow(speed)
  for _,seconds in ipairs({0,2,10,15,18,21,22,60,10800}) do
    elapsed=seconds
    local defense=G.deflectWindow(speed)
    assert(G.ballWindow(speed)==expected,"the same ball speed has the same AS window at any clash age")
    if seconds==15 then assert(math.abs(defense-0.08)<1e-9) end
    if seconds>=22 then assert(defense==0,"native pressure curve stays unchanged") end
  end
end
elapsed=18
local packetAge=0.04
assert(packetAge>G.deflectWindow(600)*0.7,"old AS deadline rejects an ordinary received packet during a long clash")
assert(packetAge<G.ballWindow(600)*0.7,"ball-speed deadline accepts the same packet")
local before=pressureCalls
G.ballWindow(600)
assert(before==pressureCalls,"AS window does not query native pressure")
print("RP7 dump pressure reproduced: 80ms at 15s, zero at 22s; AS uses only ball speed")
