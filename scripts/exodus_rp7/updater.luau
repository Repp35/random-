--!strict
-- [[ updater ]]

-- loader
local loadedMarker, loadedCommitDate, loadedRevision, loadedSource = ...
local LOADER_MARKER = "AutoParryLabBlockLoader:v2"
local function httpGet(url)
  local ok, value = pcall(function() return game:HttpGet(url, true) end)
  if ok and type(value) == "string" and #value > 0 then return value end
  return game:HttpGet(url)
end
local function downloadLatest(currentRevision, currentSource, rejected)
  local http = game:GetService("HttpService")
  local feed = httpGet("https://github.com/Repp35/random-/commits/main.atom?_=" .. http:GenerateGUID(false))
  local sha = feed:match("Grit::Commit/(%x+)") or feed:match("/commit/(%x+)")
  assert(sha and #sha == 40, "Feed de commits indisponivel")
  if sha == currentRevision or (type(rejected) == "table" and rejected.revision == sha) then return nil, sha end
  local source = httpGet("https://raw.githubusercontent.com/Repp35/random-/" .. sha .. "/scripts/exodus_rp7/dist.luau")
  assert(type(source) == "string" and #source > 0, "Versao vazia")
  if source == currentSource then return nil, sha end
  local chunk, err = loadstring(source)
  assert(type(chunk) == "function", err or "Falha ao compilar")
  return chunk, sha, feed:match("<updated>(.-)</updated>"), source
end
if loadedMarker ~= LOADER_MARKER then
  local ok, chunk, revision, date, source = pcall(downloadLatest)
  if ok and type(chunk) == "function" then return chunk(LOADER_MARKER, date, revision, source) end
  warn("[Auto Parry] Loader indisponivel; usando copia local: " .. tostring(chunk))
end
