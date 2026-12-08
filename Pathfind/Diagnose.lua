--!nonstrict
-- pathfind diagnose: печатает состояние и делает короткий тест ходьбы

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer

local function getBot()
	local env = getgenv and getgenv() or _G
	if env and env.Pathfind then
		return env.Pathfind
	end
	local ok, module = pcall(require, ReplicatedStorage:FindFirstChild("Pathfind"))
	if ok then
		local bot = module.new({ autoStart = false, log = false, brain = { mode = "idle" }, visual = { enabled = true } })
		bot:Start()
		return bot
	end
	return nil
end

local bot = getBot()
if not bot then
	print("[diagnose] нет объекта бота: сначала запусти сборку (Pathfind_Executor.lua)")
	return
end

print("[diagnose] версия " .. tostring(bot.VERSION) .. ", адаптер " .. tostring(bot.adapterName))
print("[diagnose] запущен: " .. tostring(bot:IsRunning()) .. ", режим: " .. tostring(bot:GetMode()))

local character = player.Character
print("[diagnose] персонаж: " .. tostring(character and character.Name))
print("[diagnose] тело валидно: " .. tostring(bot.motor:IsValid()))
print("[diagnose] navWorld include: " .. tostring(bot.navWorld and #(bot.navWorld.include or {})))
print("[diagnose] цель: " .. tostring(bot.perception:GetTarget() and bot.perception:GetTarget().name))
print("[diagnose] в домене: " .. tostring(bot:InDomain()))

local skills = bot:GetSkills()
print("[diagnose] скиллов в moveset: " .. #skills)
for _, skill in ipairs(skills) do
	print(("  - %s (key %s) -> %s, tip %s, готов: %s"):format(
		skill.name,
		tostring(skill.key),
		tostring(skill.service),
		tostring(skill.tip),
		tostring(bot.moveset:Ready(skill))
	))
end

print("[diagnose] remotes: m1 " .. tostring(bot.remotes:Has("ItemService", "M1"))
	.. ", dash " .. tostring(bot.remotes:Has("MovementService", "Dash"))
	.. ", block " .. tostring(bot.remotes:Has("BlockService", "Activated")))

-- короткий тест ходьбы: 6 стадов вперёд по земле
if bot.motor.root then
	local start = bot.motor.root.Position
	local target = start + bot.motor.root.CFrame.LookVector * 6
	print("[diagnose] тест ходьбы в " .. tostring(target))
	bot:GoTo(target)
	task.wait(2)
	local now = bot.motor.root and bot.motor.root.Position or start
	print(("[diagnose] прошёл %.1f стадов, режим %s, путь %s, точек %d"):format(
		(now - start).Magnitude,
		bot:GetMode(),
		tostring(bot.navigator:HasDestination()),
		#bot.navigator:GetWaypoints()
	))
	bot:Halt()
else
	print("[diagnose] нет HumanoidRootPart: персонаж ещё не загрузился")
end
