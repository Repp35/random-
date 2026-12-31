--!strict
-- [[ loader ]]

local url = "https://raw.githubusercontent.com/Repp35/random-/main/scripts/exodus_rp7/dist.luau"
local source = game:HttpGet(url)
local chunk, err = loadstring(source)
assert(type(chunk) == "function", err or "Distribuição indisponível")

return chunk()
