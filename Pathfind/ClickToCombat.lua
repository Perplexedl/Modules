--!nonstrict
-- pathfind: z — приказ по курсору (земля = идти, игрок = pvp), x — стоп

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- module
local Pathfind = require(ReplicatedStorage.Pathfind)
-- /module

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local mouse = player:GetMouse()

local function config()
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
			meleeRange = 8,
		},
	}
end

local bot = Pathfind.new(config())
bot:Start()

-- пересоздаём бота после респавна: старые привязки к модели умирают
player.CharacterAdded:Connect(function()
	task.wait(0.6)
	pcall(function()
		bot:Stop()
	end)
	bot = Pathfind.new(config())
	bot:Start()
end)

local function rayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character }
	return params
end

-- точка под курсором (работает и при залоченной мыши)
local function underCursor()
	local origin = camera.CFrame.Position
	local direction
	if mouse.Hit and UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
		direction = (camera.CFrame.Position + camera.CFrame.LookVector * 500) - origin
	else
		direction = mouse.UnitRay.Direction
		origin = mouse.UnitRay.Origin
	end

	local hit = workspace:Raycast(origin, direction.Unit * 800, rayParams())
	if hit then
		return hit
	end

	-- мимо геометрии: ищем пол чуть впереди курсора
	local ahead = origin + direction.Unit * 60
	local ground = workspace:Raycast(ahead + Vector3.new(0, 60, 0), Vector3.new(0, -300, 0), rayParams())
	return ground
end

local function characterOf(instance)
	if not instance then
		return nil
	end
	local model = instance:FindFirstAncestorOfClass("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") and Players:GetPlayerFromCharacter(model) then
			return model
		end
		model = model:FindFirstAncestorOfClass("Model")
	end
	return nil
end

-- следит, тронулся ли бот: видно в консоли, если что-то не так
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
		if moved < 1 then
			print(("[pathfind] %s: стою на месте (режим %s, путь %s, точек %d)")
				:format(label, bot:GetMode(), tostring(bot.navigator:HasDestination()), #bot.navigator:GetWaypoints()))
		else
			print(("[pathfind] %s: иду, прошёл %.0f стадов"):format(label, moved))
		end
	end)
end

local function command()
	local hit = underCursor()
	local enemy = hit and characterOf(hit.Instance)
	local from = bot.motor.root and bot.motor.root.Position or Vector3.zero

	if enemy and enemy ~= player.Character then
		bot:AttackPlayer(enemy) -- сближение + блок + скиллы
		watch("бой с " .. enemy.Name, from)
		return
	end
	if hit then
		bot:GoTo(hit.Position) -- обычная навигация
		watch("путь", from)
	end
end

UserInputService.InputBegan:Connect(function(input)
	-- обработанный игрой ввод тоже слушаем: иначе пкм не доходит
	if UserInputService:GetFocusedTextBox() then
		return
	end

	local key = input.KeyCode
	if key == Enum.KeyCode.Z or input.UserInputType == Enum.UserInputType.MouseButton2 then
		command()
	elseif key == Enum.KeyCode.X then
		bot:Halt()
	end
end)

return bot
