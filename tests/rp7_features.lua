local function signal()
  return {Connect=function(self,callback) self.fire=callback end}
end
local heartbeat,lives,focus=signal(),signal(),signal()
local state,game,ap,config={},{},{},{}
local pending,received={},{}
local now=5
local cleanup={}
local net={CSendFunction=function() coroutine.yield(); return true end,
  CSendEvent=function(_,_,crate) received[#received+1]=crate end}
local function resume(thread)
  local ok,err=coroutine.resume(thread)
  assert(ok,err)
end
local life=2
local e=setmetatable({
  Spam=state,Game=game,AP=ap,CONFIG=config,uid=1,mode="match",running=true,clock=function() return now end,
  player={GetAttribute=function() return life end,GetAttributeChangedSignal=function() return lives end},
  Runtime={track=function(c) cleanup[#cleanup+1]=c end,bind=function() end,report=error},
  Run={Heartbeat=heartbeat},UIS={WindowFocusReleased=focus,InputEnded=signal()},
  task={spawn=function(fn) local t=coroutine.create(fn); pending[#pending+1]=t; resume(t) end,wait=coroutine.yield},
  match={},humanoid={Health=100},workspace={GetAttribute=function(_,k) return k=="LastParryBy" and 1 or 2 end,CurrentCamera={}},
  finite=function(x) return type(x)=="number" end,path=function() end,child=function() end,
  typeof=type,Vector3={new=function(x,y,z) return {X=x,Y=y,Z=z} end}
},{__index=_G})
assert(loadfile("scripts/exodus_rp7/modules/features.luau","t",e))()
local a={}
game.blockAbility=function() return a end
game.rp7BlockButtons=function() end
game.loadModule=function() return {new=function() return net end} end
game.currentBall=function() return 1 end
state.observeClash=function() state.clash={stamp=4.9} end
local checks=0
state.checkActive=function() checks=checks+1 end
state.stopExchange=function() state.dynamicWatching,state.opponentId=false,nil end
state.dynamicEnabled=true
state.dynamicInput(true,1)
state.dynamicInput(false,2)
assert(state.manualEnabled)
state.dynamicInput(false,1)
assert(not state.manualEnabled)
state.dynamicMode="Toggle"
state.dynamicInput(true,1); state.dynamicInput(false,1); state.dynamicGate()
assert(state.manualEnabled and checks==0)
state.dynamicInput(true,1)
assert(not state.manualEnabled)
state.dynamicDeact=true
state.dynamicInput(true,1); state.dynamicGate()
assert(checks==1 and state.dynamicWatching)
focus.fire()
assert(not state.dynamicActive and not state.manualEnabled)
do
  local labels={}
  local button={Parent=true,ZIndex=1}
  e.Instance={new=function(kind)
    assert(kind=="TextLabel")
    local label={Destroy=function(self) self.destroyed=true end}
    labels[#labels+1]=label
    return label
  end}
  e.Vector2={new=function(x,y) return {X=x,Y=y} end}
  e.UDim2={fromScale=function(x,y) return {X=x,Y=y} end}
  e.Color3={fromRGB=function(r,g,b) return {r,g,b} end}
  e.Enum={Font={GothamBold="bold"}}
  game.rp7BlockButtons=function() return button,button end
  state.dynamicEnabled=true
  state.refreshDynamicUI()
  assert(#labels==1 and labels[1].Parent==button and labels[1].Text=="DYNAMIC · TOGGLE")
  state.dynamicInput(true,1)
  assert(labels[1].Text=="DYNAMIC · ON")
  state.endDynamic()
  state.dynamicEnabled=false
  state.refreshDynamicUI()
  assert(labels[1].destroyed,"disable removes the HUD decoration")
  state.dynamicEnabled=true
  state.refreshDynamicUI()
  cleanup[1].Disconnect()
  assert(labels[2].destroyed,"session stop removes the HUD decoration")
  game.rp7BlockButtons=function() end
end
local restored=false
game.apToggle={SetValue=function(_,v) restored=v end}
ap.onDeath=true
life=1; lives.fire(); assert(not restored)
life=0; lives.fire(); assert(restored)
local function option(name)
  local o={}
  function o:SetValue(v) self.value=v; game.rotate(self,name,v) end
  return o
end
local first,second=option("SwordCrate"),option("EmoteCrate")
first:SetValue(true); second:SetValue(true)
assert(not first.value and second.value)
resume(pending[1]); assert(#received==0)
resume(pending[2]); assert(received[1]=="EmoteCrate")
second:SetValue(false); resume(pending[2]); assert(#received==1)
local dash={IsOwnerAlive=function() return true end,IsAvailable=function() return true end,Dash=function(self) self.DashRoot={}; self.MoveDir={Y=0} end}
game.client={Abilities={[2]=dash}}
assert(game.upDash() and dash.MoveDir.Y==1)
assert(not game.upDash(),"do not repeat an active dash")
print("RP7 features OK")
local part={Position=0,AssemblyLinearVelocity={X=120,Y=0,Z=0}}
e.root={Position=setmetatable({},{__sub=function() return {Magnitude=12} end})}
game.liveOpponent=function() return {},part end
game.getData=function() return false end
game.rp7BlockButtons=function() end
ap.enabled=true
config.dashDuration=0.2
state.opponentId=2
config.autoDash=true
dash.DashRoot=nil
heartbeat.fire()
assert(not dash.DashRoot)
part.AssemblyLinearVelocity={X=118,Y=2,Z=0}
heartbeat.fire()
assert(not dash.DashRoot,"a mostly horizontal movement is not an upward dash")
part.AssemblyLinearVelocity={X=0,Y=120,Z=0}
heartbeat.fire()
assert(not dash.DashRoot,"velocity alone cannot prove a dash")
game.getData=function() return true end
part.AssemblyLinearVelocity={X=118,Y=2,Z=0}
heartbeat.fire()
assert(not dash.DashRoot,"a real sideways dash is ignored")
part.AssemblyLinearVelocity={X=2,Y=115,Z=1}
heartbeat.fire()
assert(dash.DashRoot and dash.MoveDir.Y==1,"confirmed near-vertical dash is answered")
dash.DashRoot=nil
heartbeat.fire()
assert(not dash.DashRoot,"one response per opponent dash")
now=now+0.3
heartbeat.fire()
assert(not dash.DashRoot,"stale dashing status cannot repeatedly fire")
local sent=0
e.ping,e.jitter=0.05,0
local sealed=true
local enemy={Parent=true,GetAttribute=function() return sealed end,GetAttributeChangedSignal=signal}
e.Players={GetPlayers=function() return {enemy} end}
game.client.Abilities[20]={IsOwnerAlive=function() return true end,IsAvailable=function() return true end,
  SendEvent=function(_,id) assert(id==2.4141700243704228e76);sent=sent+1 end}
config.autoDark=true
heartbeat.fire()
assert(sent==0)
sealed=false
heartbeat.fire();heartbeat.fire()
assert(sent==1)
print("Dash and Dark OK")

do
  local reads, checks, worker = 0, 0, nil
  local sandbox = setmetatable({
    CONFIG = {}, running = true, uid = 1, mode = "match", AP = { enabled = true }, D = {}, S = {},
    Spam = {
      enabled = true, state = {}, cancelAutomatic = function() end,
      authorize = function() checks = checks + 1 return false, "pair" end,
    },
    workspace = { GetAttribute = function() return 3 end }, match = { sample = { targetId = 2 } },
    Game = {
      blockAbility = function() reads = reads + 1 return true end,
      clickLimit = function() return 10 end,
      clickQueue = function() return {} end,
    },
    Run = { Heartbeat = { Wait = coroutine.yield } },
    task = { spawn = function(fn) worker = coroutine.create(fn) end },
    child = function() end,
  }, { __index = _G })
  assert(loadfile("scripts/exodus_rp7/modules/manual_spam.luau", "t", sandbox))()
  assert(coroutine.resume(worker))
  for i = 1, 3600 do assert(coroutine.resume(worker, 1/60)) end
  assert(reads == 0 and checks == 0, "unrelated exchanges must skip ability and authorization checks")
  sandbox.match.sample.targetId = 1
  assert(coroutine.resume(worker, 1/60))
  assert(reads == 1 and checks == 1, "resume checks on the first targeted frame")
end
