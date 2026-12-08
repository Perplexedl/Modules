--!nonstrict
-- какая из ссылок живая: печатает размер ответа по каждому пути

local BASE = "https://raw.githubusercontent.com/Perplexedl/Modules/main/"
local PATHS = {
	"Pathfind/init.lua",
	"Pathfind/Pathfind_Executor.lua",
	"Pathfind/Loader.lua",
	"Pathfind_Executor.lua",
}

for _, path in ipairs(PATHS) do
	local ok, body = pcall(function()
		return game:HttpGet(BASE .. path, true)
	end)
	local size = ok and type(body) == "string" and #body or 0
	local mark = (ok and size > 200) and "ok  " or "нет "
	print(mark .. " " .. path .. " (" .. size .. " байт)")
end
