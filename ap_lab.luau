-- [[ Auto Parry Lab: TouchTap ]]
local CONFIG = { clicksPerSecond = 50 }
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Run = game:GetService("RunService")
local player = assert(Players.LocalPlayer, "Execute no cliente")
local uid = player.UserId
local function finite(n)
  return type(n) == "number" and n == n and math.abs(n) < math.huge
end

local env = _G
local executorEnvironment = false
if type(getgenv) == "function" then
  local ok, value = pcall(getgenv)
  if ok and type(value) == "table" then
    env, executorEnvironment = value, true
  end
end

-- access
local accessState = { mode = "checking", binding = "none" }
do
  local USERS = {
    "Renannnhh",
    "Charlin_alemanha",
    "Nixon1_l",
    "Naosonixo1_l",
    "xXdemesquitaXx",
    "KGie2tn236h00ZN",
  }
  local FILE = "AutoParryLab_access.json"
  local IP_URL = "https://api.ipify.org?format=json"
  local Http = game:GetService("HttpService")
  local readLocal = env.readfile or readfile
  local writeLocal = env.writefile or writefile
  local requestHttp = env.request or env.http_request or request or http_request
  if type(requestHttp) ~= "function" then
    local provider = env.syn or syn
    requestHttp = type(provider) == "table" and provider.request or nil
  end
  local identify = env.identifyexecutor or env.getexecutorname or identifyexecutor or getexecutorname
  local identified, executorName = false, nil
  if type(identify) == "function" then
    identified, executorName = pcall(identify)
  end
  local httpCapable = type(requestHttp) == "function"
  if not httpCapable then
    local ok, method = pcall(function() return game.HttpGet end)
    httpCapable = ok and type(method) == "function"
  end
  if not executorEnvironment or not identified or type(executorName) ~= "string" or not executorName:find("%S") or type(readLocal) ~= "function" or type(writeLocal) ~= "function" or not httpCapable then
    warn("[Auto Parry] Execucao encerrada: ambiente incompativel.")
    return
  end
  local function ipv4(value)
    if type(value) ~= "string" then
      return
    end
    local a, b, c, d = value:match("^%s*(%d+)%.(%d+)%.(%d+)%.(%d+)%s*$")
    if not a then
      return
    end
    a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
    if a > 255 or b > 255 or c > 255 or d > 255 then
      return
    end
    return string.format("%d.%d.%d.%d", a, b, c, d)
  end
  local function publicIP()
    local body
    if type(requestHttp) == "function" then
      local ok, response = pcall(requestHttp, { Url = IP_URL, Method = "GET" })
      if ok and type(response) == "table" then
        local status = response.StatusCode or response.Status
        if type(status) == "number" and status >= 200 and status < 300 then
          body = response.Body
        end
      end
    end
    if type(body) ~= "string" then
      local ok, response = pcall(function() return game:HttpGet(IP_URL) end)
      if ok then
        body = response
      end
    end
    if type(body) ~= "string" or #body > 4096 then
      return
    end
    local ok, data = pcall(Http.JSONDecode, Http, body)
    return ipv4(ok and type(data) == "table" and data.ip or body)
  end
  local function readBinding()
    if type(readLocal) ~= "function" then
      return
    end
    local ok, raw = pcall(readLocal, FILE)
    if not ok or type(raw) ~= "string" or #raw > 4096 then
      return
    end
    local decoded, record = pcall(Http.JSONDecode, Http, raw)
    if not decoded or type(record) ~= "table" or record.version ~= 1 then
      return
    end
    local index, owner = record.allowedIndex, record.ownerUserId
    if not finite(index) or index % 1 ~= 0 or not USERS[index] or not finite(owner) or owner % 1 ~= 0 or owner <= 0 then
      return
    end
    record.ip = ipv4(record.ip)
    return record.ip and record or nil
  end
  local index
  for i, name in ipairs(USERS) do
    if string.lower(player.Name) == string.lower(name) then
      index = i
      break
    end
  end
  if index then
    accessState.mode, accessState.binding = "account", "pending"
    task.spawn(function()
      local ok, saved = pcall(function()
        local ip = publicIP()
        if not ip then
          return false
        end
        local record = { version = 1, allowedIndex = index, ownerUserId = uid, ip = ip }
        writeLocal(FILE, Http:JSONEncode(record))
        local verified = readBinding()
        return verified ~= nil and verified.allowedIndex == index and verified.ownerUserId == uid and verified.ip == ip
      end)
      accessState.binding = ok and saved and "saved" or "unavailable"
    end)
  else
    local record = readBinding()
    if not record then
      warn("[Auto Parry] Acesso negado: execute primeiro uma conta liberada neste aparelho.")
      return
    end
    local ok, owner = pcall(Players.GetUserIdFromNameAsync, Players, USERS[record.allowedIndex])
    if not ok or owner ~= record.ownerUserId then
      warn("[Auto Parry] Acesso negado: vinculo local invalido.")
      return
    end
    local ip = publicIP()
    if not ip or ip ~= record.ip then
      warn("[Auto Parry] Acesso negado: a rede nao corresponde ao vinculo local.")
      return
    end
    accessState.mode, accessState.binding = "local-ip", "verified"
  end
end

-- runtime
if type(env.AutoParryLabStop) == "function" then
  pcall(env.AutoParryLabStop)
end

local running, accumulator, calls, errors = true, 0, 0, 0
local startedAt = os.clock()
local tap = RS:FindFirstChild("TouchTap")
local connection
local D = {
  version = "TouchTap-50cps",
  running = true,
  ready = false,
  requestedCps = CONFIG.clicksPerSecond,
  transport = "TouchTap",
  access = accessState,
}
env.AutoParryLabDiagnostics = D

local function stats()
  return {
    running = running,
    calls = calls,
    errors = errors,
    requestedCps = CONFIG.clicksPerSecond,
    averageCps = calls / math.max(os.clock() - startedAt, 0.001),
    transport = "TouchTap",
    ready = D.ready,
    lastError = D.lastError,
  }
end

local function stop()
  if not running then return end
  running, D.running, D.ready = false, false, false
  if connection then connection:Disconnect() end
  if env.AutoParryLabStop == stop then env.AutoParryLabStop = nil end
  if env.AutoParryLabStats == stats then env.AutoParryLabStats = nil end
end

connection = Run.Heartbeat:Connect(function(dt)
  if not running then return end
  if not tap or tap.Parent ~= RS then
    tap = RS:FindFirstChild("TouchTap")
  end
  D.ready = tap ~= nil and tap:IsA("BindableEvent")
  if not D.ready then
    accumulator = 0
    D.lastError = "ReplicatedStorage.TouchTap indisponivel"
    return
  end
  accumulator = accumulator + dt * CONFIG.clicksPerSecond
  local count = math.floor(accumulator)
  accumulator = accumulator - count
  for _ = 1, count do
    if not running then break end
    local ok, err = pcall(tap.Fire, tap)
    if ok then
      calls = calls + 1
      D.lastError = nil
    else
      errors = errors + 1
      D.lastError = tostring(err)
    end
  end
end)

env.AutoParryLabStop, env.AutoParryLabStats = stop, stats
print("[Auto Parry] TouchTap: 50 CPS.")
return stop
