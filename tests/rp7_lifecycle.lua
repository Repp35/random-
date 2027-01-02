local function signal()
  local s={live=0}
  function s:Connect(fn)
    self.live=self.live+1
    return {Disconnect=function() self.live=self.live-1 end}
  end
  return s
end
local restored=false
local e=setmetatable({Game={},Runtime={},S={errors=0},D={},connections={},bindings={},hooks={},
  running=true,CONFIG={},Spam={state={},stopExchange=function() error('cleanup failure') end},
  AP={observePress=function(self,a) self.attempt={call=a.LastDeflectCallAt} end},
  player={GetAttribute=function() end},env={},workspace={CurrentCamera={CFrame='camera'}},
  table=setmetatable({clear=function(t) for k in pairs(t) do t[k]=nil end end},{__index=table}),
  warn=function() end,clock=os.clock,max=math.max,INF=math.huge,
},{__index=_G})
assert(loadfile('scripts/exodus_rp7/modules/scheduler.luau','t',e))()
local first,second,object=signal(),signal(),{}
e.Runtime.bind('test',object,first,function() end)
e.Runtime.bind('test',object,second,function() end)
assert(first.live==0 and second.live==1,'replacement signal on same owner reconnects')
e.Runtime.bind('test',object,second,function() end)
assert(second.live==1,'unchanged signal does not duplicate subscriptions')
assert(loadfile('scripts/exodus_rp7/modules/press_observer.luau','t',e))()
e.Game.lastClientClick=function() end
local a={LastDeflectCallAt=1,IsAvailable=function() return true end,
  Deflect=function() end,SendPress=function() return 1,nil,'done',nil end}
local original=a.SendPress
e.Game.bindPressObserver(a)
local function returns(...) assert(select('#',...)==4); local x,y,z,w=...; assert(x==1 and y==nil and z=='done' and w==nil) end
returns(a:SendPress(1))
assert(e.AP.attempt.camera=='camera','observer preserves camera and all return slots')
e.Game.restoreCosmeticVFX=function() restored=true end
e.Runtime.setRecording=function(enabled) assert(not enabled) end
e.Runtime.track({Disconnect=function() error('disconnect failure') end})
e.Runtime.stop()
assert(not e.running and second.live==0 and restored and a.SendPress==original)
assert(next(e.connections)==nil and next(e.bindings)==nil and next(e.hooks)==nil)
assert(e.S.errors==2,'cleanup failures are reported without aborting remaining cleanup')
e.Runtime.stop()
assert(e.S.errors==2,'stop is idempotent')
print('RP7 lifecycle and observer OK')
