-- Exercise the recorder with controlled signals, time, JSON output and disk failures.
local now,lives,files,queue,warnings=0,3,{}, {},0
local bindings, history = {}, {}
local function signal()
  local s={}
  function s:Connect(fn)
    self.fire=fn
    return {Disconnect=function() if self.fire==fn then self.fire=nil end end}
  end
  return s
end
local life,heartbeat,death=signal(),signal(),signal()
local h={IsA=function() return true end,Died=death}
local function json(x)
  if type(x)=='string' then return string.format('%q',x) end
  if type(x)~='table' then return tostring(x) end
  local out={}
  if x[1] then
    for i,v in ipairs(x) do out[i]=json(v) end
    return '['..table.concat(out,',')..']'
  end
  for k,v in pairs(x) do out[#out+1]=json(k)..':'..json(v) end
  return '{'..table.concat(out,',')..'}'
end
local http={GenerateGUID=function() return 'session1' end,JSONEncode=function(_,x)
  if x[1] then for _,row in ipairs(x) do history[#history+1]=row end end
  return json(x)
end}
local runtime={}
function runtime.bind(key,object,s,fn)
  if bindings[key] then bindings[key]:Disconnect(); bindings[key]=nil end
  if object and s then bindings[key]=s:Connect(fn) end
end
local e=setmetatable({
  Runtime=runtime,Run={Heartbeat=heartbeat},clock=function() return now end,running=true,mode='match',
  env={writefile=function(name,data) files[#files+1]={name,data} end},
  game={GetService=function() return http end},Game={server=function() return now end},
  task={delay=function(delay,fn) assert(delay==0.21); queue[#queue+1]=fn end,wait=function() end},
  warn=function() warnings=warnings+1 end,
  player={CharacterAdded=signal(),Character={ChildAdded=signal(),FindFirstChildOfClass=function() return h end},
    GetAttribute=function() return lives end,GetAttributeChangedSignal=function() return life end},
  workspace={GetAttribute=function(_,k) if k=='GameBallTarget' then return 7 end end},
  finite=function(n) return type(n)=='number' and n==n and math.abs(n)<math.huge end,
  typeof=type,uid=7,match={},Spam={},AP={},S={},D={},ping=.04,jitter=0
},{__index=_G})
assert(loadfile('scripts/exodus_rp7/modules/recorder.luau','t',e))()
assert(not heartbeat.fire and not runtime.capture,'recording defaults to off')
assert(runtime.setRecording(true))
for i=1,3600 do now=i/20; heartbeat.fire(.05) end
runtime.mark('exit','separation')
runtime.capture('BallMiss',42,false)
lives=2; life.fire(); lives=0; life.fire(); death.fire()
assert(#queue==1 and #files==0,'related events coalesce')
for i=1,350 do now=now+.06; heartbeat.fire(.06) end
queue[1]()
assert(warnings==0 and #files==1)
local data=files[1][2]
for _,kind in ipairs({'BallMiss','LifeLost','LivesZero','Died'}) do assert(data:find(kind,1,true)) end
assert(data:find('"flight":42',1,true) and data:find('"nonfatal":false',1,true))
assert(#history>=100 and history[1].t>=175 and history[1].t<175.1)
for i=2,#history do assert(history[i].t>=history[i-1].t) end
assert(history[#history-1].reason=='separation' and history[#history].target=='me')
runtime.capture('Died'); local stale=runtime.capture
runtime.setRecording(false)
assert(not heartbeat.fire and not death.fire and not runtime.capture and not runtime.mark)
queue[2](); stale('Died'); assert(#files==1 and #queue==2,'disabled session cannot write')
e.env.writefile=function() error('disk') end
assert(runtime.setRecording(true))
runtime.capture('Died'); queue[3](); runtime.capture('Died'); queue[4]()
assert(warnings==1,'disk errors reported once per session')
runtime.setRecording(false)
assert(runtime.setRecording(true))
local queuedBefore=#queue
for _=1,20 do runtime.capture('Died') end
assert(#queue-queuedBefore==8 and e.D.recordingDropped==12,'pending snapshots stay bounded')
runtime.setRecording(false)
e.env.writefile=nil
assert(runtime.setRecording(true)==false and not runtime.capture,'writer unavailable')
print('RP7 recorder OK')
