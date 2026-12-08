--!nonstrict
-- если сборка уже вставлена в executor руками: запуск без http

local source = "сюда вставить содержимое Pathfind_Executor.lua"
local chunk = loadstring(source, "pathfind")
if chunk then
	chunk()
end
