--!strict
-- [[ updater ]]

-- loader
local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
local LOADER_MARKER = "AutoParryLabBlockLoader:v2"
local function httpGet(url)
  local ok, value = pcall(function() return game:HttpGet(url, true) end)
  if ok and type(value) == "string" and #value > 0 then return value end
  if not ok and tostring(value):lower():find("resolve", 1, true) then error(value) end
  return game:HttpGet(url)
end
local function latestRevision(preferFeed)
  local http = game:GetService("HttpService")
  local nonce = http:GenerateGUID(false)
  local function api()
    local url = "https://api.github.com/repos/Repp35/random-/commits?sha=main&path=scripts/exodus_rp7/dist.luau&per_page=1&_=" .. nonce
    local first = http:JSONDecode(httpGet(url))[1]
    return first.sha, first.commit and first.commit.committer and first.commit.committer.date
  end
  local function atom()
    local feed = httpGet("https://github.com/Repp35/random-/commits/main.atom?_=" .. nonce)
    return feed:match("Grit::Commit/(%x+)") or feed:match("/commit/(%x+)"), feed:match("<updated>(.-)</updated>")
  end
  for _, read in ipairs(preferFeed and { atom, api } or { api, atom }) do
    local ok, sha, date = pcall(read)
    if ok and type(sha) == "string" and #sha == 40 and sha:match("^%x+$") then return sha, date end
  end
  return nil
end
local function downloadLatest(currentRevision, currentSource, rejected)
  local resolved, sha, date = pcall(latestRevision, currentRevision ~= nil)
  if not resolved then
    sha, date = nil, nil
  end
  if sha and (sha == currentRevision or (type(rejected) == "table" and rejected.revision == sha)) then return nil, sha end
  local path = "/scripts/exodus_rp7/dist.luau"
  local ref = sha or "main"
  if not sha then path = path .. "?_=" .. tostring(DateTime.now().UnixTimestampMillis) end
  local lastError
  for _, url in ipairs({
    "https://raw.githubusercontent.com/Repp35/random-/" .. ref .. path,
    "https://cdn.jsdelivr.net/gh/Repp35/random-@" .. ref .. path,
  }) do
    local ok, source = pcall(httpGet, url)
    if ok and type(source) == "string" and source:find(LOADER_MARKER, 1, true) then
      if source == currentSource then return nil, sha or currentRevision or ref end
      if not sha then
        local fingerprint = 0
        for i = 1, #source do
          fingerprint = (fingerprint * 31 + string.byte(source, i)) % 4294967296
        end
        sha = "main-" .. tostring(fingerprint)
        if type(rejected) == "table" and rejected.revision == sha then return nil, sha end
      end
      local chunk, err = loadstring(source)
      if type(chunk) == "function" then return chunk, sha, date, source end
      if ref == "main" then sha = nil end
      lastError = err
    else
      lastError = ok and "dist invalida" or tostring(source)
    end
  end
  error("RP7: falha no download da dist: " .. tostring(lastError))
end
if loadedMarker ~= LOADER_MARKER then
  local ok, chunk, revision, date, source = pcall(downloadLatest)
  if ok and type(chunk) == "function" then return chunk(LOADER_MARKER, date, revision, source) end
  warn("[Auto Parry] Loader indisponivel; usando copia local: " .. tostring(chunk))
end
