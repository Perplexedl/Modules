--!nonstrict
-- pathfind: z — приказ по курсору (земля = идти, игрок/npc = бой), x — стоп

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- module
local Pathfind = require(ReplicatedStorage.Pathfind)
-- /module

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local mouse = player:GetMouse()

local function settings()
	return {
		autoStart = false,
		log = false,
		adapter = "auto",
		brain = { mode = "idle" },
		visual = { enabled = true },
		motor = { jumpEnabled = true, sprintEnabled = true, faceTarget = true },
		combat = {
			enabled = true,
			autoSkills = true,
			block = true,
			dodge = true,
			meleeRange = 6, -- 9 студов = удар в воздух: хитбокс m1 ~6
			m1Method = "click", -- m1 = клик мышью, remote в этой игре урон не проводит
			skillMethod = "key", -- скиллы — родными клавишами
		},
	}
end

-- старая копия бота из прошлого запуска мешает: глушим её
local env = getgenv and getgenv() or _G
if env and env.Pathfind and env.Pathfind.Stop then
	pcall(function()
		env.Pathfind:Stop()
	end)
end

local bot = Pathfind.new(settings())
bot:Start()

-- версия сразу в консоль: видно, какая сборка реально запущена
print((("[pathfind] версия %s | Z — бой/идти, X — стоп"):format(tostring(bot:GetVersion()))))

-- после респавна привязки к старой модели мертвы
player.CharacterAdded:Connect(function()
	task.wait(0.6)
	pcall(function()
		bot:Stop()
	end)
	bot = Pathfind.new(settings())
	bot:Start()
end)

local function rayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character }
	return params
end

-- что под курсором: берём и мышь, и камеру, смотря что доступно
local function underCursor()
	local ok, hit = pcall(function()
		local ray = mouse.UnitRay
		return workspace:Raycast(ray.Origin, ray.Direction * 900, rayParams())
	end)
	if ok and hit then
		return hit
	end

	local ok2, hit2 = pcall(function()
		return workspace:Raycast(camera.CFrame.Position, camera.CFrame.LookVector * 900, rayParams())
	end)
	if ok2 then
		return hit2
	end
	return nil
end

-- модель персонажа: игрок или npc из workspace.characters
local function characterOf(instance)
	if not instance then
		return nil
	end
	local model = instance:FindFirstAncestorOfClass("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") then
			return model
		end
		model = model:FindFirstAncestorOfClass("Model")
	end
	return nil
end

-- ближайший живой игрок/npc в радиусе: чтобы Z срабатывал рядом с игроком,
-- даже если мышью попал в землю или в его аксессуар
local function nearestTarget(range)
	local origin = bot.motor.root and bot.motor.root.Position
	if not origin then
		return nil, math.huge
	end

	local function consider(model, best, bestDistance)
		if not model or model == player.Character then
			return best, bestDistance
		end
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = model:FindFirstChild("HumanoidRootPart")
		if not humanoid or humanoid.Health <= 0 or not root then
			return best, bestDistance
		end
		local distance = (root.Position - origin).Magnitude
		if distance <= range and distance < bestDistance then
			return model, distance
		end
		return best, bestDistance
	end

	local best, bestDistance = nil, math.huge

	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player then
			best, bestDistance = consider(other.Character, best, bestDistance)
		end
	end

	local characters = workspace:FindFirstChild("Characters") or workspace:FindFirstChild("characters")
	if characters then
		for _, child in ipairs(characters:GetChildren()) do
			if child:IsA("Model") then
				best, bestDistance = consider(child, best, bestDistance)
			end
		end
	end

	return best, bestDistance
end

local function watch(label, from)
	task.spawn(function()
		task.wait(1)
		local ok, position = pcall(function()
			return bot.motor.root and bot.motor.root.Position
		end)
		if not ok or not position then
			print("[pathfind] " .. label .. ": персонаж не найден")
			return
		end
		local moved = (position - from).Magnitude
		if label == "бой" then
			local target = bot.perception:GetTarget()
			print(("[pathfind] бой: цель %s, дистанция %d, блок %s, скиллов готово %d")
				:format(
					tostring(target and target.name),
					math.floor(target and target.distance or 0),
					tostring(bot.agent.blocking),
					#bot:GetSkills()
				))
			return
		end
		if moved < 1 then
			print(("[pathfind] %s: стою на месте (режим %s, путь %s)"):format(
				label, bot:GetMode(), tostring(bot.navigator:HasDestination())))
		end
	end)
end

local function command()
	local hit = underCursor()
	local enemy = hit and characterOf(hit.Instance)
	local from = bot.motor.root and bot.motor.root.Position or Vector3.zero

	if enemy and enemy ~= player.Character then
		bot:AttackPlayer(enemy)
		watch("бой", from)
		return
	end

	-- попали в землю/стену, но рядом есть игрок: берём его (автонаведение Z)
	if not enemy then
		local nearest, distance = nearestTarget(bot.config.combat.zTargetRange or 34)
		if nearest then
			bot:AttackPlayer(nearest)
			print(("[pathfind] цель рядом: %s (%d стадов)"):format(nearest.Name, math.floor(distance)))
			watch("бой", from)
			return
		end
	end

	if hit then
		bot:GoTo(hit.Position)
		watch("путь", from)
	end
end

UserInputService.InputBegan:Connect(function(input)
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.Z then
		command()
	elseif input.KeyCode == Enum.KeyCode.X then
		bot:Halt()
	end
end)

return bot
