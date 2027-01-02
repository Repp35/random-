local tracked, closed = {}, 0
local e=setmetatable({Game={},Runtime={track=function(c) tracked[#tracked+1]=c end}},{__index=_G})
assert(loadfile('scripts/exodus_rp7/modules/welcome.luau','t',e))()
e.Game.showWelcome({Notify=function(_,cfg)
  assert(cfg.Title=='Phantom Ball' and cfg.Content=='Exodus Hub' and cfg.Stacked==true)
  assert(cfg.Channel=='bubble' and cfg.Duration==3)
  return {Close=function() closed=closed+1 end}
end})
assert(#tracked==1)
tracked[1].Disconnect()
assert(closed==1)
e.Game.showWelcome({Notify=function() return nil end})
print('RP7 native stacked welcome and cleanup OK')
