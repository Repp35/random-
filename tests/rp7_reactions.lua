local mt={}
local function v(x,y) return setmetatable({x=x,y=y or 0},mt) end
mt.__add=function(a,b)return v(a.x+b.x,a.y+b.y)end
mt.__sub=function(a,b)return v(a.x-b.x,a.y-b.y)end
mt.__mul=function(a,k)return v(a.x*k,a.y*k)end
mt.__index=function(a,k)
 if k=='Magnitude' then return math.sqrt(a.x*a.x+a.y*a.y) end
 if k=='Dot' then return function(x,y)return x.x*y.x+x.y*y.y end end
end
local now,server=10,10
local world={Frozen=true,GameBallFlight=41,GameBallTarget=2}
function world:GetAttribute(k)return self[k]end
local ball,me,them={},{UserId=1},{UserId=2}
local a,presses,errors={},0,0
local s={position=v(8),speed=100,maxSpeed=600,accel=7,serverTime=9.98,receivedAt=10,flightId=41,targetId=2,locked=true}
local e=setmetatable({Game={},AP={enabled=true},Spam={},S={calls=0},D={},mode='match',running=true,uid=1,player=me,
 root={Position=v(0),AssemblyLinearVelocity=v(0)},match={sample=s},workspace=world,
 CONFIG={targetPredictionMaxAge=.1,dashDuration=.2},clock=function()return now end,
 finite=function(x)return type(x)=='number' and x==x and math.abs(x)<math.huge end,
 vector=function(x)return getmetatable(x)==mt end,min=math.min,max=math.max,
 clamp=function(x,a,b)return math.max(a,math.min(b,x))end,
 child=function()return world end,Runtime={report=function()errors=errors+1 end},
},{__index=_G})
local g,ap,spam=e.Game,e.AP,e.Spam
local candidate=me
local part={Position=v(10),AssemblyLinearVelocity=v(-120)}
g.server=function()return server end
g.fresh=function(x,t,st)return t-x.receivedAt<=.12 and st-x.serverTime<=.5 end
g.liveOpponent=function(id)if id==2 then return them,part end end
g.getData=function()return {}end
g.blockAbility=function()return a end
g.range=function()return 9 end
g.currentBall=function()return ball end
g.restartFlight=function(_,reason)assert(reason=='freeze-release')end
g.deflect=function(ability,origin)assert(ability==a and origin=='release' and ap.releaseReady());presses=presses+1;return true end
do
  local f=assert(io.open("scripts/exodus_rp7/modules/returns.luau"))
  local code=f:read("*a"):match("(function AP.duel.-)function AP.readBlock")
  f:close()
  assert(load(code,"duel","t",e))()
end
ap.roster=function()return {me,them}end
spam.aimedAt=function()return candidate end
assert(loadfile('scripts/exodus_rp7/modules/reactions.luau','t',e))()
local function hint()
 ap.hint={at=10,evidence='BlockStart',target=1,by=2,flight=41,track={IsPlaying=true}}
end
hint();assert(ap.releaseReady() and ap.tryRelease() and presses==1)
assert(not ap.tryRelease() and presses==1,'one prearm per observed block')
hint();candidate=them;assert(ap.releaseReady())
ap.roster=function()return {me,them,{}}end
assert(not ap.releaseReady(),'aim changes invalidate prearm')
candidate=me;now=10.11;assert(not ap.releaseReady(),'block evidence expires')
now=10;hint();ap.hint.track.IsPlaying=false;assert(not ap.releaseReady(),'cancelled block')
hint();world.Frozen=false;assert(not ap.releaseReady(),'release prediction requires the freeze ability')
world.Frozen=true;ap.observeFrozen();assert(ap.frozenSample==s)
world.Frozen=false;world.GameBallFlight=42;world.GameBallTarget=1
world.LastParryAt=9.99;world.LastParryBy=2;world.LastParryTarget=1
ap.observeFrozen();assert(e.match.sample.contact and e.match.sample.flightId==42 and not ap.simpleLatched)
assert(e.D.matchStateSource=='freeze-release','confirmed release does not wait for another position packet')
e.match.sample=s;ap.frozenSample=s;ap.frozenBall=ball;world.LastParryBy=3
ap.observeFrozen();assert(e.match.sample==s,'random/unmatched release is not reconstructed')
world.LastParryBy=2;now=10.2;ap.observeFrozen();assert(e.match.sample==s and not ap.frozenSample,'expired frozen evidence')
local span,t=spam.approachSpan(v(30),v(-120),.2)
assert(math.abs(span-6)<1e-6 and math.abs(t-.2)<1e-6,'closing enemy dash')
local span2=spam.approachSpan(v(30),v(-120),.2)
assert(span2==span,'own dash uses the same relative geometry')
assert(not spam.approachSpan(v(30),v(120),.2),'departing dash')
assert(not spam.approachSpan(v(30),v(0),.2),'stationary opponent')
assert(not spam.approachSpan(v(30),v(-120),0),'expired horizon')
local f=assert(io.open('scripts/exodus_rp7/modules/auto_parry.luau'));local source=f:read('*a');f:close()
assert(load(source:match('(function AP.matchRadius.-)function AP:tryMissRescue'),'radius','t',e))()
e.CONFIG.apWindowFactorMax=.4;e.CONFIG.apPrecision=100
local sample={speed=100,receivedAtServer=10,serverTime=10}
local normal=ap.matchRadius(sample,v(20),20,9,.5,.03,.016,0,false,v(0))
local dash=ap.matchRadius(sample,v(20),20,9,.5,.03,.016,0,false,v(120))
assert(dash>normal,'own movement contributes to relative impact speed')
sample.locked=true
assert(ap.matchRadius(sample,v(20),20,9,.5,.03,.016,0,false,v(120))==9,'spawn lock receives no speed expansion')
assert(errors==0)
print('RP7 spawn, FreezeAbility and dash reactions OK')

local f2=assert(io.open('scripts/exodus_rp7/modules/auto_spam.luau'));local src=f2:read('*a');f2:close()
e.sqrt=math.sqrt
assert(load(src:match('(function Spam.travel.-)function Spam.validMotion'),'travel','t',e))()
g.game={GetSpeedOnDeflect=function()return 12 end}
spam.dashVelocity=function(_,obj)if obj.AssemblyLinearVelocity.Magnitude>0 then return obj.AssemblyLinearVelocity end end
now=10;part.Position=v(30);part.AssemblyLinearVelocity=v(-120)
local projected=spam.dashApproach(a,them,part,s,.4)
assert(projected and projected<18,'enemy dash reaches overlapping ranges within the roundtrip horizon')
part.AssemblyLinearVelocity=v(0);e.root.AssemblyLinearVelocity=v(120)
assert(spam.dashApproach(a,them,part,s,.4)==projected,'symmetric own dash projection')
part.Position=v(100)
assert(not spam.dashApproach(a,them,part,s,.4),'distant dash does not invent a clash')
part.Position=v(30)
assert(not spam.dashApproach(a,them,part,s,.05),'not enough time for approach and return')
print('RP7 dash approach and accelerated return OK')
