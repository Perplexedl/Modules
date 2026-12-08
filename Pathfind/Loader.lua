--!nonstrict
-- pathfind loader: ищет сборку на github и запускает

local BASE = "https://raw.githubusercontent.com/Perplexedl/Modules/main/"

-- сборка лежит внутри папки pathfind, второй путь на случай заливки файла в корень
local CANDIDATES = {
	"Pathfind/Pathfind_Executor.lua",
	"Pathfind_Executor.lua",
}

local function fetch(url)
	if game.HttpGet then
		return game:HttpGet(url, true)
	end
	local response = request({ Url = url, Method = "GET" })
	return response and response.Body
end

local source = nil
local tried = {}
for _, path in ipairs(CANDIDATES) do
	local ok, body = pcall(fetch, BASE .. path)
	if ok and type(body) == "string" and #body > 200 and not body:find("404: Not Found", 1, true) then
		source = body
		print("[pathfind] сборка: " .. path)
		break
	end
	tried[#tried + 1] = path
end

if not source then
	warn("[pathfind] не нашёл сборку. проверь пути:")
	for _, path in ipairs(tried) do
		warn("  " .. BASE .. path)
	end
	return
end

-- версия сборки: читаем из шапки файла, чтобы в консоли было видно, что запустилось
local version = source:match("pathfind%s+v?([%d%.]+)") or "?"
print(("[pathfind] версия сборки: %s"):format(version))

local chunk, err = loadstring(source, "pathfind")
if not chunk then
	warn("[pathfind] ошибка компиляции: " .. tostring(err))
	return
end

chunk()

local env = (getgenv and getgenv() or _G) or {}
local runtime = env.Pathfind
if runtime and runtime.GetVersion then
	local ok, live = pcall(function()
		return runtime:GetVersion()
	end)
	if ok and live then
		print(("[pathfind] запущен, версия %s"):format(tostring(live)))
	end
end

-- после запуска бот лежит в getgenv().Pathfind, если executor это разрешает
