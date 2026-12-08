--!nonstrict
-- BloxFruits / AutoFarmEXP: запускает всё сразу, без гуи и без кнопок

local BloxFruits = loadstring(game:HttpGet(
	"https://raw.githubusercontent.com/Perplexedl/Modules/main/BloxFruits/init.lua"
))

if typeof(BloxFruits) == "function" then
	local ok = pcall(BloxFruits)
	if not ok then
		warn("[BloxFruits] не смог загрузить модуль")
		return
	end
end

local Folder = game:GetService("ReplicatedStorage"):FindFirstChild("BloxFruits")
if not Folder then
	warn("[BloxFruits] нет ReplicatedStorage.BloxFruits — модуль должен быть вставлен как папка с init.lua")
	return
end

local Bot = require(Folder)
Bot.new():Start()
