--!strict
-- [[ cosmetics ]]

function Game.muteSwordAudio()
  if running and CONFIG.muteSwordSounds and player:GetAttribute("Setting_SwordSounds") ~= false then player:SetAttribute("Setting_SwordSounds", false) end
end
function Game.setMuteSwordSounds(value)
  local previous = CONFIG.muteSwordSounds
  CONFIG.muteSwordSounds = value == true
  if CONFIG.muteSwordSounds then
    Game.muteSwordAudio()
    for _, node in ipairs(workspace:GetChildren()) do
      local sound = node:IsA("BasePart") and node:FindFirstChildOfClass("Sound")
      if sound and sound:GetAttribute("SFXKind") == "SwordSounds" then sound:Stop() end
    end
  elseif previous then
    player:SetAttribute("Setting_SwordSounds", savedSwordSounds)
  end
end
function Game.muteWeaponVFX()
  if running and CONFIG.reduceCosmeticVFX and player:GetAttribute("Setting_WeaponVFX") ~= false then player:SetAttribute("Setting_WeaponVFX", false) end
end
function Game.hideAuras()
  if running and CONFIG.reduceCosmeticVFX and workspace:GetAttribute("ShowAuras") ~= false then workspace:SetAttribute("ShowAuras", false) end
end
function Game.muteResilienceVFX()
  local module = path(RS, "TS/VFX")
  if not module or not module:IsA("ModuleScript") then return end
  local ok, exports = pcall(require, module)
  if not ok or type(exports) ~= "table" or type(exports.VFX) ~= "table" or not running then return end
  local vfx = exports.VFX
  for _, method in ipairs({ "Spawn", "SpawnAtCFrame" }) do
    local original = vfx[method]
    if type(original) == "function" then
      local wrapper = function(self, name, ...)
        if running and name == "HitboxGrow" then return end
        return original(self, name, ...)
      end
      hooks[#hooks + 1] = { object = vfx, method = method, original = rawget(vfx, method), wrapper = wrapper }
      vfx[method] = wrapper
    end
  end
end
function Game.muteSwordVisual(node)
  if not (node:IsA("ParticleEmitter") or node:IsA("Trail") or node:IsA("Beam") or node:IsA("Light")) then return end
  if mutedVisuals[node] == nil then mutedVisuals[node] = node.Enabled end
  node.Enabled = false
  if node:IsA("ParticleEmitter") or node:IsA("Trail") then node:Clear() end
end
function Game.watchCosmeticVFX(char, prefix)
  local key = prefix .. "cosmetic-vfx"
  if not CONFIG.reduceCosmeticVFX or not char then
    Runtime.bind(key, nil)
    Runtime.bind(prefix .. "sword-vfx", nil)
    return
  end
  local function watchSword(sword)
    if not running or sword.Name ~= "Sword" then return end
    Runtime.bind(prefix .. "sword-vfx", sword, sword.DescendantAdded, Game.muteSwordVisual)
    for _, effect in ipairs(sword:GetDescendants()) do
      Game.muteSwordVisual(effect)
    end
  end
  Runtime.bind(prefix .. "sword-vfx", nil)
  Runtime.bind(key, char, char.ChildAdded, watchSword)
  local sword = char:FindFirstChild("Sword")
  if sword then watchSword(sword) end
end
function Game.restoreCosmeticVFX()
  if not CONFIG.reduceCosmeticVFX then return end
  if player:GetAttribute("Setting_WeaponVFX") == false then player:SetAttribute("Setting_WeaponVFX", savedWeaponVFX) end
  for node, enabled in pairs(mutedVisuals) do
    if node.Parent then node.Enabled = enabled end
  end
  if workspace:GetAttribute("ShowAuras") == false then workspace:SetAttribute("ShowAuras", savedShowAuras) end
  table.clear(mutedVisuals)
end
