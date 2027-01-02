-- Exercise the interface callbacks with the documented ExodusUI handles.
local count=0
local function check(value,message) count=count+1 assert(value,message) end
local function read(path)
  local file=assert(io.open(path,"rb"))
  local value=file:read("*a") file:close() return value
end
local function position(x,y)
  return {X={Scale=0,Offset=x},Y={Scale=0,Offset=y}}
end
local function object()
  return {Parent=true,Position=position(0,0),Size=position(84,50),
    GetPropertyChangedSignal=function() return {Connect=function() return {Disconnect=function() end} end} end}
end
local ui={Options={},minis={},buttons={},tabs={},theme=nil,saves=0,canSave=true}
local container,option
option=function(id,cfg)
  assert(not ui.Options[id],"duplicate option "..id)
  local h={cfg=cfg,Value=cfg.Default,default=cfg.Default,listeners={}}
  function h:SetValue(value)
    if self.Value==value then return end
    self.Value=value
    if cfg.Callback then cfg.Callback(value) end
    for _,fn in ipairs(self.listeners) do fn(value) end
  end
  function h:OnChanged(fn) self.listeners[#self.listeners+1]=fn end
  function h:SetVisible(value) self.visible=value end
  function h:AddChildren(opts) self.inline=opts and opts.AlwaysVisible; return container() end
  function h:Reset() self:SetValue(self.default) end
  ui.Options[id]=h
  if cfg.Mode==nil and cfg.Callback and cfg.Default~=nil then cfg.Callback(cfg.Default) end
  return h
end
container=function()
  local c={}
  function c:AddSection() return container() end
  for _,method in ipairs({"AddToggle","AddSlider","AddNumber","AddDropdown","AddRateSelector","AddSegmented","AddKeybind"}) do
    c[method]=function(_,id,cfg) return option(id,cfg) end
  end
  function c:AddButton(cfg) ui.buttons[cfg.Title]=cfg.Callback return {} end
  function c:AddDisplay(cfg) ui.author=cfg.Content return {} end
  return c
end
local win={Instance=object()}
local launcher=object()
win.Gui={FindFirstChild=function() return launcher end}
function win:AddTab(cfg) ui.tabs[#ui.tabs+1]=cfg.Title ui.tabConfigs=ui.tabConfigs or {} ui.tabConfigs[#ui.tabConfigs+1]=cfg return container() end
function win:AddFooterButton(cfg) ui.footer=cfg end
function win:AddMini(id,cfg)
  assert(not ui.minis[id],"duplicate mini "..id)
  local m={Instance=object(),config=cfg}
  if cfg.Position then m.Instance.Position=cfg.Position end
  function m:SetState(value) self.state=value end
  function m:SetVisible(value) self.visible=value end
  function m:SetScale(value) self.scale=value end
  function m:SetDimensions(w,h) self.Instance.Size=position(w,h) end
  function m:SetInvisible(value) self.invisible=value end
  function m:SetLocked(value) self.locked=value end
  function m:Press()
    if cfg.Bind then
      local bound=assert(ui.Options[cfg.Bind])
      bound:SetValue(not bound.Value)
    elseif cfg.Callback then cfg.Callback(not self.state) self.state=not self.state end
  end
  function m:GetState() return cfg.Bind and ui.Options[cfg.Bind].Value or self.state end
  ui.minis[id]=m
  return m
end
function win:AddConfigTab(cfg)
  ui.config=cfg
  local tab=container()
  tab:AddDropdown("Config.Theme",{Default=ui.theme,Callback=function(value) ui:SetTheme(value) end})
  cfg.Extra(tab)
  return tab
end
function win:AddInfoTab(cfg) ui.info=cfg cfg.Extra(container()) return container() end
function ui:SetConfigFolder(folder) self.folder=folder end
function ui:SetTheme(theme) self.theme=theme end
function ui:CreateWindow(cfg) self.window=cfg return win end
function ui:GetAutoloadConfig() return nil end
function ui:LoadConfig(name) self.loaded=name return 0 end
function ui:SaveConfig(name) self.saves=self.saves+1 self.saved=name return self.canSave end
function ui:ResetConfig() for _,h in pairs(self.Options) do h:Reset() end end
function ui:Notify(cfg) self.notification=cfg self.notifications=(self.notifications or 0)+1 end

local config={clickMethod="Nativo",spamMode="CPF",autoDash=true,autoFierce=true,spamCpf=5,spamCps=300,spamMs=1000/300,muteSwordSounds=false}
local player={Setting_SwordSounds=true}
local g,ap,spam,diag={},{},{},{version="test-version"}
function player:GetAttribute(key) return self[key] end
function player:SetAttribute(key,value)
  self[key]=value
  if key=="Setting_SwordSounds" then g.muteSwordAudio() end
end
local sword={stopped=0,GetAttribute=function() return "SwordSounds" end,Stop=function(self) self.stopped=self.stopped+1 end}
local other={stopped=0,GetAttribute=function() return "Other" end,Stop=sword.Stop}
local function soundPart(sound) return {IsA=function() return true end,FindFirstChildOfClass=function() return sound end} end
local world={GetChildren=function() return {soundPart(sword),soundPart(other)} end}
local delayed,writes,positions={},0,nil
local outer={writefile=function() writes=writes+1 end}
local http={JSONEncode=function(_,values) positions=values return "positions" end}
local e=setmetatable({Enum={KeyCode={F="F",U="U"}},CONFIG=config,Game=g,AP=ap,Spam=spam,D=diag,env=outer,player=player,workspace=world,
  running=true,savedSwordSounds=true,floor=math.floor,clamp=function(x,a,b) return math.max(a,math.min(b,x)) end,
  finite=function(x) return type(x)=="number" and math.abs(x)<math.huge end,
  Color3={fromRGB=function(r,g,b) return r*65536+g*256+b end},
  UDim2={fromOffset=position,new=function(xs,x,ys,y) return {X={Scale=xs,Offset=x},Y={Scale=ys,Offset=y}} end},
  Runtime={queue=function() end,track=function(c) return c end,report=error,stop=function() spam.stopped=true end},
  task={spawn=function(fn) fn() end,delay=function(_,fn) delayed[#delayed+1]=fn end},
  httpGet=function() return "ui-source" end,loadstring=function() return function() return ui end end,
  game={GetService=function(_,name) assert(name=="HttpService") return http end}},{__index=_G})
function spam.endDynamic() end
function spam.stopExchange(reason) spam.opponentId,spam.reason=nil,reason end
local audio=read("scripts/exodus_rp7/modules/cosmetics.luau"):match("(function Game.muteSwordAudio.-)function Game.muteWeaponVFX")
assert(load(audio,"sword-audio","t",e))()
assert(load(read("scripts/exodus_rp7/modules/welcome.luau"),"welcome","t",e))()
assert(load(read("scripts/exodus_rp7/modules/interface.luau"),"interface","t",e))()
check(not diag.uiError,"interface built successfully")
check(ui.notifications==1 and ui.notification.Title=="Phantom Ball" and ui.notification.Content=="Exodus Hub" and ui.notification.Stacked==true and ui.notification.Channel=="bubble","one ExodusUI welcome bubble per initialization")
check(ui.notification.Duration==3 and ui.info.Name==ui.window.Title and ui.info.Version==diag.version,"welcome duration and versioned window/info titles")
check(#ui.tabConfigs==3 and ui.tabs[2]=="Abilities" and ui.tabs[3]=="Crates" and ui.tabs[1]=="Combat","no mini tab")
check(ui.Options.AutoParry.inline and ui.Options.AutoSpam.inline,"always visible shortcut children")
for _,id in ipairs({"AutoParryMini","AutoSpamMini"}) do
  local cfg=ui.minis[id].config
  check(cfg.Config==false and cfg.VisibleWhen=="Mini."..id..".Visible" and ui.Options[cfg.VisibleWhen],"independent shortcut visibility")
end
check(not ui.minis.SwordSoundsMini,"no audio mini")
check(ui.footer.Id=="restart" and ui.footer.Icon=="exodus.restart","restart action is available in button bar")
check(ui.theme=="Dark" and ui.window.Theme=="Dark" and ui.window.Title=="Exodus Hub [ RP7 remake ] - v"..diag.version,"dark theme and hub title are fresh defaults")
check(ui.window.SubTitle:find("deltapolinha_2915",1,true) and ui.author=="deltapolinha_2915","requested author is visible")
check(ui.config.FileName=="settings" and ui.loaded=="settings","standard config page loads preferences")
check(ui.Options.SpamMode.Value=="CPF" and ui.Options.SpamCPF.Value==5 and ui.Options.ClickMethod.Value=="Deflect()","interface shows native 5 CPF defaults")
check(ui.minis.ManualSpamMini and not ui.minis.ManualSpamMini.config.Bind,"existing manual mini remains separate")
check(ui.minis.AutoParryMini.config.Bind=="AutoParry" and ui.minis.AutoSpamMini.config.Bind=="AutoSpam","quick minis bind original controls")
local palette={}
for _,id in ipairs({"AutoParryMini","AutoSpamMini","ManualSpamMini","AutoDarkMini","UpDashMini"}) do
  local m=assert(ui.minis[id])
  local cfg=m.config
  check(cfg.Shape=="square" and cfg.Size==56 and cfg.CornerRadius==12 and cfg.Config==false,id.." geometry")
  local color=cfg.Action and cfg.Color or cfg.States[2].Color
  check(color and not palette[color],id.." distinct color")
  palette[color]=true
  if not cfg.Action then
    check(cfg.States[1].Value==false and cfg.States[2].Value==true and cfg.States[1].Color~=color,id.." toggle states")
  end
  check(cfg.Width==56 and cfg.Height==56,id.." explicit square dimensions")
  local dimensions=id
  if id=="ManualSpamMini" then
    dimensions="ManualSpamButton"
    check(cfg.Title=="Manual Spam" and not cfg.Action,"single manual button")
    check(not ui.Options[id..".Width"] and not ui.Options[id..".Height"],"ignore legacy panel dimensions")
  end
  local function set(key,value)
    local prefix=(key=="Width" or key=="Height") and dimensions or id
    ui.Options[prefix.."."..key]:SetValue(value)
  end
  set("Scale",125); set("Width",72); set("Height",64)
  set("Locked",true); set("Invisible",true)
  check(m.scale==1.5 and m.Instance.Size.X.Offset==72 and m.Instance.Size.Y.Offset==64 and m.locked and m.invisible,id.." adjustments")
  set("Invisible",false); set("Locked",false)
end
local o=ui.Options
check(not o.DynamicParry.Value and not o.DynamicParryDeactivation.Value and o.DynamicParryMode.Value=="Hold","dynamic defaults")
check(o.ParryOnDeath and not o.ParryOnDeath.Value and g.apToggle==o.AutoParry,"death control")
o.ClickMethod:SetValue("Nativo otimizado")
check(o.ClickMethod.Value=="optimizedNativeClick()" and config.clickMethod=="Nativo otimizado","legacy click method")
o.ClickMethod:SetValue("MouseButton1Down")
check(config.clickMethod=="Button","button method")
o.APClickMethod:SetValue("optimizedNativeClick()")
check(config.apClickMethod=="Nativo otimizado" and config.clickMethod=="Button","independent AP input")
o.APClickMethod:SetValue("Same as Spam")
check(config.apClickMethod==nil,"inherit spam input")
o.ClickMethod:SetValue("Deflect()")
local panel=ui.minis.ManualSpamMini
o.ManualSpam:SetValue(true)
o.ManualSpamMode:SetValue("Hold")
panel.config.OnPress()
check(spam.manualEnabled and panel.visible,"manual hold")
panel.config.OnRelease()
panel.config.Callback(true)
check(not spam.manualEnabled and not panel.state,"no reactivation after release")
o.ManualSpamMode:SetValue("Toggle")
panel.config.Callback(true)
check(spam.manualEnabled,"manual toggle")
o.ManualSpam:SetValue(false)
check(not spam.manualEnabled and not panel.visible,"manual stops when hidden")
e.mode="match"; e.humanoid={Health=10}; g.getData=function() return 1 end
ap.roster=function() return {1,2} end
o.ManualSpamUIOnDuel:SetValue(true)
check(panel.visible and not spam.manualEnabled and not o.ManualSpam.Value,"duel only shows panel")
ap.roster=function() return {1,2,3} end
spam.refreshPanel()
check(not panel.visible,"panel hides on duel exit")
ui.minis.AutoDarkMini:Press()
check(config.autoDark and ui.minis.UpDashMini.config.Action,"ability shortcuts")
check(o.SpinSword.cfg.IgnoreConfig and o.SpinEmote.cfg.IgnoreConfig and o.SpinExplosion.cfg.IgnoreConfig,"no autoload spins")
ui.minis.AutoParryMini:Press()
check(ap.enabled==false and ui.Options.AutoParry.Value==false,"AP mini switches actual AP option off")
ui.Options.AutoParry:SetValue(true)
check(ui.minis.AutoParryMini:GetState()==true and ap.enabled==true,"main AP control synchronizes mini")
check(spam.enabled and o.AutoSpam.Value and o.AutoDash.Value and o.AutoFierce.Value,"mobile defaults")
check(not o.DynamicParryKey and not o.UpDashKeybind and ui.minis.UpDashMini.config.Action,"touch-only actions")
o.SpamMS:SetValue(2)
o.SpamCPS:SetValue(87)
o.SpamCPF:SetValue(7)
for _,method in ipairs({"Deflect()","MouseButton1Down","optimizedNativeClick()"}) do
  o.ClickMethod:SetValue(method)
  o.SpamMode:SetValue("CPS")
  check(config.spamCps==87,"independent CPS")
  o.SpamMode:SetValue("MS")
  check(config.spamMs==2,"independent MS")
  o.SpamMode:SetValue("Automático")
  o.SpamMode:SetValue("CPF")
  check(config.spamCpf==7,"preserve CPF")
  ui:LoadConfig("settings")
  check(config.spamCps==87 and config.spamMs==2 and config.spamCpf==7,"load never converts rates")
end
spam.opponentId=2
ui.minis.AutoSpamMini:Press()
check(spam.enabled==false and not spam.opponentId and spam.reason=="disabled","auto spam mini stops exchange immediately")
ui.Options.MuteSwordSounds:SetValue(true)
check(config.muteSwordSounds and player.Setting_SwordSounds==false and sword.stopped==1,"audio toggle mutes and stops sword sound")
check(other.stopped==0,"other sound effects are preserved")
player:SetAttribute("Setting_SwordSounds",true)
check(player.Setting_SwordSounds==false,"mute stays enforced when native preference changes")
ui.Options.MuteSwordSounds:SetValue(false)
check(not config.muteSwordSounds and player.Setting_SwordSounds==true,"audio toggle restores previous sound preference")
g.saveUiSettings()
check(ui.saved=="settings" and not diag.uiSettingsError,"successful config save has no error")
ui.canSave=false
g.saveUiSettings()
check(diag.uiSettingsError=="config-write-unavailable","config save failure is recorded")
ui.config.OnSave(true)
check(not diag.uiSettingsError and writes==1,"manual config save also persists positions")
check(positions.AutoParryMini and positions.AutoSpamMini and not positions.SwordSoundsMini and positions.mini,"all mini positions are persisted")
ui.Options.SpamCPF:SetValue(12)
ui.Options["Config.Theme"]:SetValue("Kawaii")
ui.buttons["Restore Defaults"]()
check(ui.Options.SpamCPF.Value==5 and ui.theme=="Dark","restore defaults resets rate and theme")
ui.buttons["Stop Script"]()
check(spam.stopped,"settings can stop the script")
spam.stopped=false
local runs=0
e.downloadLatest=function() error("offline") end
e.Runtime.report=function(reason) diag.lastError=tostring(reason) end
check(not ui.footer.Callback() and not spam.stopped,"failed restart download keeps current session alive")
e.downloadLatest=function() return e.loadstring("restart-source") end
e.loadstring=function(source) assert(source=="restart-source") return function() assert(spam.stopped) runs=runs+1 end end
check(ui.footer.Callback() and spam.stopped and runs==1,"restart stages code then stops old session and starts new one")
return count
