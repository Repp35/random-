-- Native admission model derived from dump 7242: Deflect gap, ClickInstance lifetime and CPS_LIMIT.
local function run(method, rateMode, fps, limit, duration, legacy)
  local now, jobs, worker, calls, fake, admitted = 0, {}, nil, 0, 0, {}
  local a={ClickInstances={}}
  local current=a
  local function deflect(self)
    calls=calls+1
    if self.LastDeflectCallAt and now-self.LastDeflectCallAt<0.008 then return end
    self.LastDeflectCallAt=now
    if #self.ClickInstances>=limit then fake=fake+1; return end
    self.ClickInstances[#self.ClickInstances+1]={Time=1}
    admitted[#admitted+1]=now
  end
  a.Deflect=deflect
  local g={blockAbility=function() return current end,clickLimit=function() return limit end,
    clickQueue=function(ability) return ability and ability.ClickInstances end,
    lastClientClick=function(ability) return ability.ClickInstances[#ability.ClickInstances] end,
    nativePressGate=function(ability,t)
      if ability.LastDeflectCallAt and t-ability.LastDeflectCallAt<0.03 then return 'spacing' end
      if #ability.ClickInstances>=limit then return 'capacity' end
    end,
    rp7Click=function() deflect(a); return true end,
    optimizedNativeClick=function(ability)
      if ability.LastDeflectCallAt and now-ability.LastDeflectCallAt<0.008 then return false end
      if #ability.ClickInstances>=limit then return false end
      local before=ability.ClickInstances[#ability.ClickInstances]
      deflect(ability)
      return before~=ability.ClickInstances[#ability.ClickInstances]
    end}
  local e=setmetatable({Game=g,Spam={manualEnabled=true,state={}},AP={},D={},S={},running=true,
    CONFIG={nativeClickGap=0.008,clickMethod=method},clock=function() return now end,
    finite=function(n) return type(n)=='number' and n==n and math.abs(n)<math.huge end,
    min=math.min,max=math.max,floor=math.floor,
    Runtime={report=error},
    task={spawn=function(fn) worker=coroutine.create(fn) end,
      delay=function(wait,fn) local job={at=now+wait,fn=fn}; jobs[#jobs+1]=job; return job end,
      cancel=function(job) job.cancelled=true end},
    Run={Heartbeat={Wait=function() return coroutine.yield() end}},
  },{__index=_G})
  assert(loadfile('scripts/exodus_rp7/modules/automatic_rate.luau','t',e))()
  assert(loadfile('scripts/exodus_rp7/modules/manual_spam.luau','t',e))()
  e.CONFIG.spamMode,e.CONFIG.spamCpf=rateMode,1000
  assert(coroutine.resume(worker))
  local dt=1/fps
  for frame=1,math.floor(duration*fps) do
    now=frame*dt
    for i=#a.ClickInstances,1,-1 do
      local click=a.ClickInstances[i]
      click.Time=click.Time-dt
      if click.Time<=0 then table.remove(a.ClickInstances,i) end
    end
    if legacy then
      if not g.nativePressGate(a,now) then deflect(a) end
    else
      for _,job in ipairs(jobs) do
        if not job.cancelled and job.at<=now then job.cancelled=true; job.fn() end
      end
      local ok,err=coroutine.resume(worker,dt); assert(ok,err)
    end
  end
  e.running=false
  e.Spam.cancelAutomatic()
  local before=calls
  for _,job in ipairs(jobs) do if not job.cancelled then job.fn() end end
  assert(calls==before,'stop invalidates all delayed input')
  return #admitted,calls,fake,e
end
local old=run('Nativo','Automático',60,50,10,true)
for _,method in ipairs({'Nativo','Nativo otimizado','Button'}) do
  local accepted,calls,fake=run(method,'Automático',60,50,10)
  assert(accepted>=480 and accepted<=500,method..' tracks the 50 CPS budget')
  assert(accepted>old and fake==0,method..' increases simulated admissions without fake presses')
  print(string.format('Automatic %s: %d admissions / 10s; legacy %d; fake %d',method,accepted,old,fake))
end
local _,attempts=run('Nativo','CPF',60,50,1)
assert(attempts==60000,'selected CPF has no additional automatic throttle')
local accepted,_,fake=run('Button','Automático',240,200,2)
assert(accepted>=230 and accepted<=250 and fake==0,'native gap bounds high-limit methods')
local zero,calls=run('Nativo','Automático',60,0,1)
assert(zero==0 and calls==0,'zero capacity does not invoke native fake-deflect')
print('RP7 automatic rate OK')

do
  local now,limit,calls,jobs=0,50,0,{}
  local a={ClickInstances={}}
  local current=a
  local e=setmetatable({Spam={manualEnabled=true},Game={clickLimit=function() return limit end,
    blockAbility=function() return current end,clickQueue=function(x) return x and x.ClickInstances end},
    CONFIG={spamMode='Automático',clickMethod='Nativo',nativeClickGap=.008},running=true,D={},
    clock=function() return now end,finite=function(x) return type(x)=='number' end,
    min=math.min,max=math.max,Runtime={report=error},
    task={delay=function(wait,fn) local j={at=now+wait,fn=fn};jobs[#jobs+1]=j;return j end,cancel=function(j) j.cancelled=true end},
  },{__index=_G})
  assert(loadfile('scripts/exodus_rp7/modules/automatic_rate.luau','t',e))()
  local function send(manual)
    calls=calls+1;current.LastDeflectCallAt=now
    e.Spam.noteAutomatic(current,manual)
    return true
  end
  e.Spam.runAutomatic(true,send)
  assert(calls==1 and #jobs==1)
  local stale=jobs[1]
  e.CONFIG.spamMode='CPF';now=1;stale.fn()
  assert(calls==1,'queued automatic work cannot throttle or send in CPF')
  e.CONFIG.spamMode='Automático';e.Spam.runAutomatic(true,send)
  local old=jobs[#jobs];current={ClickInstances={}};now=2;old.fn()
  assert(calls==2,'queued work cannot use a replacement ability')
  e.Spam.runAutomatic(true,send)
  old=jobs[#jobs];e.CONFIG.clickMethod='Button';now=3;old.fn()
  assert(calls==3,'method changes invalidate a pending transport call')
  e.Spam.runAutomatic(true,send)
  assert(calls==4)
  limit=1;now=3.01;e.Spam.runAutomatic(true,send)
  assert(math.abs(e.D.automaticTargetCps-1)<1e-6,'live native limit changes update the rate')
  limit=50;e.Spam.runAutomatic(true,send)
  assert(e.D.automaticNextAt<3.05,'raising the limit removes the old long wait')
  e.Spam.manualEnabled=false;now=4;old=jobs[#jobs];old.fn()
  assert(calls==4,'manual ownership changes stop delayed input')
  e.Spam.runAutomatic(false,send)
  assert(calls==4,'disabled auto spam does not send')
  e.Spam.enabled=true
  for i=1,49 do current.ClickInstances[i]={Time=.5} end
  e.Spam.runAutomatic(false,send)
  assert(calls==5 and math.abs(e.D.automaticTargetCps-50)<1e-6,'auto spam owns the final slot')
  current.ClickInstances={};now=4.1;e.Spam.runAutomatic(false,send)
  assert(calls==6,'a released queue slot resumes the automatic sender')
  e.Spam.cancelAutomatic()
end
print('RP7 automatic cancellation and live limits OK')
