--!strict
-- [[ ap lab block ]]

local url = "https://raw.githubusercontent.com/Repp35/random-/main/scripts/exodus_rp7/loader.luau"
local chunk, err = loadstring(game:HttpGet(url))
assert(type(chunk) == "function", err or "Carregador indisponível")

return chunk()
