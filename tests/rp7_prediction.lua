-- Exercise the real BlockStart -> prediction gate -> native input path.
local function read(name)
  local f=assert(io.open("scripts/exodus_rp7/modules/"..name..".luau"))
  local source=f:read("*a"); f:close(); return source
end
local mt={}
local function vec(x) return setmetatable({X=x,Y=0,Z=0,Magnitude=math.abs(x)},mt) end
mt.__sub=function(a,b) return vec(a.X-b.X) end
local now=10
local me={UserId=1,Character={}}
local enemy={UserId=2,GetAttribute=function() end}
local root,other={Position=vec(0)},{Position=vec(10),Parent=true}
local a={Owner=me,LastDeflectCallAt=-1,ClickInstances={},IsOwnerAlive=function() return true end,IsAvailable=function() return true end}
local nativeCalls=0
function a:Deflect()
  nativeCalls=nativeCalls+1
  self.LastDeflectCallAt=now
  self.ClickInstances[#self.ClickInstances+1]={}
end
local world={GameBallTarget=2,GameBallFlight=41,CurrentCamera={CFrame={}},LastParryAt=9.98,LastParryBy=1,LastParryTarget=2}
local ball={}
world.BallData={GetAttribute=function() return false end}
function world:GetAttribute(k) return self[k] end
local sample={targetId=2,flightId=41,position=vec(6),speed=100,serverTime=9.99,receivedAt=10}
local localAim,remoteAim,frozen=enemy,me,false
local G={blockAbility=function() return a end,server=function() return now end,
  currentBall=function() return ball end,
  fresh=function() return true end,range=function() return 9 end,deflectWindow=function() return 0.01 end,
  frameBudget=function() return 1/60 end,getData=function() return {kind="CFrame",Position=vec(10),LookVector=vec(-1)} end,
  liveOpponent=function() return enemy,other end,frozenUntil=function() end,
  targetConfirmed=function(_,id) return id==sample.targetId and id==world.GameBallTarget and sample.flightId==world.GameBallFlight end,
  clickLimit=function() return 50 end,
}
local spam={enabled=false,state={},frozen=function() return frozen end,
  aimedAt=function() return remoteAim end,
  mutualAim=function() return localAim==enemy and remoteAim==me end}
local env=setmetatable({Game=G,AP={},Spam=spam,CONFIG={nativeClickGap=0.008,targetPredictionMaxAge=0.1},
  workspace=world,match={sample=sample},root=root,player=me,uid=1,mode="match",running=true,
  ball=ball,child=function(object,key) return object[key] end,
  clock=function() return now end,ping=0.03,jitter=0,INF=math.huge,
  max=math.max,min=math.min,finite=function(x) return type(x)=="number" end,
  vector=function(x) return getmetatable(x)==mt end,
  S={calls=0,spamCalls=0},D={},Runtime={report=error},
  game={GetService=function(_,name)
    if name=="UserInputService" then return {GetFocusedTextBox=function() end} end
    return {FindFirstChild=function() end}
  end},
},{__index=_G})
assert(load(read("auto_parry"),"ap","t",env))()
assert(load(read("click_method"),"input","t",env))()
assert(load(read("returns"),"returns","t",env))()
local gate=read("telemetry"):match("(function AP:inputTargetReady.-)function AP.manifest")
assert(load(gate,"prediction-input-gate","t",env))()
local cameraSignal=read("reactions"):match("(function Game.cameraReceived.-)function AP.releaseReady")
assert(load(cameraSignal,"received-camera-signal","t",env))()
local ap=env.AP
ap.enabled=true
ap.roster=function() return {me,enemy,{UserId=3}} end
ap.pendingPull=function() return false end
local function reset()
  a.ClickInstances,a.LastDeflectCallAt={},-1
  ap.hint,ap.attempt,ap.predictionAttempt=nil,nil,nil
  ap.watch={id=2,flight=41,who=enemy,part=other}
  other.Position,sample.position=vec(10),vec(6)
  localAim,remoteAim,frozen=enemy,me,false
end
local track={Name="BlockStart",IsPlaying=true,TimePosition=0,Speed=1}
reset()
ap.readBlock(track)
assert(nativeCalls==1 and world.GameBallTarget==2 and world.LastParryBy==1,"click before target/parry confirmation")
assert(ap.hint.apSent and ap.predictionAttempt.flight==41 and env.D.decisionSource=="overlap-block-start")
ap.readBlock(track);ap.tryPrediction()
assert(nativeCalls==1,"one AP input per opening")
reset();other.Position=vec(19);ap.readBlock(track)
assert(nativeCalls==1,"separated radii cannot speculate")
reset();sample.position=vec(40);ap.readBlock(track)
assert(nativeCalls==1,"distant ball cannot speculate")
reset();remoteAim={UserId=3};ap.readBlock(track)
assert(nativeCalls==1,"received remote camera chooses someone else")
remoteAim=me;G.cameraReceived(enemy)
assert(nativeCalls==2,"new camera data can update the same active BlockStart")
reset();localAim=nil;ap.readBlock(track)
assert(nativeCalls==2,"missing local camera cannot authorize a prediction")
reset();frozen=true;ap.readBlock(track)
assert(nativeCalls==2,"frozen ball cannot authorize a prediction")
reset();track.IsPlaying=false;ap.readBlock(track)
assert(nativeCalls==2,"stopped block cannot authorize a prediction")
track.IsPlaying=true
for _,name in ipairs({"Parry","BlockLoop"}) do
  reset();ap.readBlock({Name=name,IsPlaying=true})
  assert(nativeCalls==2,"parry animations are not prediction evidence")
end
reset()
ap.roster=function() return {enemy,me} end
localAim,remoteAim=nil,nil
ap.readBlock({Name="Parry",IsPlaying=true})
assert(nativeCalls==2)
ap.readBlock(track)
assert(nativeCalls==3 and env.D.predictionStatus~="camera","duel BlockStart ignores camera")
local restart=read("gameinfo"):match("(function Game.restartFlight.-)function Game.invalidateBall")
assert(load(restart,"confirmed-prediction-flight","t",env))()
env.match.epoch,env.S.newFlights=0,0
sample.targetId,sample.flightId=1,42
world.GameBallTarget,world.GameBallFlight,world.LastParryBy,world.LastParryTarget=1,42,2,1
G.restartFlight(sample,"confirmed-return")
ap.resolveHint(sample,now)
assert(ap.simpleLatched and env.match.blockedFlight==42,"confirmed predicted press latches the matching next flight")
sample.flightId=43;G.restartFlight(sample,"different-flight")
assert(not ap.predictionAttempt and not ap.attempt,"unrelated flight cannot inherit a predicted press")
local exits=0
spam.opponentId=2
spam.remoteViewChanged=function() exits=exits+1 end
G.cameraReceived(enemy)
assert(exits==1,"received opponent camera signal is processed immediately")
print("RP7 BlockStart prediction uses native input before confirmation; invalid evidence rejected")
