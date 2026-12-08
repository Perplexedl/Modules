--!nonstrict
-- pathfind example: клик по земле — идёт, клик по игроку — бой

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- module
local Pathfind = require(ReplicatedStorage.Pathfind)
-- /module

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local bot = Pathfind.new({
	autoStart = false,
	log = false,
	adapter = "auto",
	brain = { mode = "path" },
	visual = { enabled = true },
	combat = { enabled = true, autoSkills = true, block = true, dodge = true },
})

bot:Start()

-- рейкаст из камеры под курсор
local function pick(screen)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character }

	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 2000, params)
	return hit
end

-- находим персонажа игрока по части
local function characterOf(instance)
	local model = instance:FindFirstAncestorOfClass("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") and Players:GetPlayerFromCharacter(model) then
			return model
		end
		model = model:FindFirstAncestorOfClass("Model")
	end
	return nil
end

local function onLeftClick()
	local screen = UserInputService:GetMouseLocation()
	local hit = pick(screen)
	if not hit then
		bot:ClearPath()
		return
	end

	local enemy = characterOf(hit.Instance)
	if enemy and enemy ~= player.Character then
		-- файт: цель в восприятии, дальше агент сам бьёт и блокирует
		bot:SetTargetFilter(function(model)
			return model == enemy
		end)
		bot:SetMode("engage")
		bot:GoTo(enemy:GetPivot().Position)
		return
	end

	-- просто точка на земле
	bot:SetTargetFilter(nil)
	bot:GoTo(hit.Position)
end

local function onRightClick()
	bot:ClearPath()
	bot:SetMode("idle")
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		onLeftClick()
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		onRightClick()
	end
end)
