--!nonstrict
-- приказы: пкм по земле — идёт, лкм по игроку — pvp, лкм по земле — стоп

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
	brain = { mode = "idle" }, -- стоим, пока не дали приказ
	visual = { enabled = true },
	motor = { sprintEnabled = true, jumpEnabled = true },
	combat = { enabled = true, autoSkills = true, block = true, dodge = true },
})

bot:Start()

local function rayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character }
	return params
end

local function pick()
	local screen = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	return workspace:Raycast(ray.Origin, ray.Direction * 2000, rayParams())
end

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

local function onLeftClick(hit)
	local enemy = hit and characterOf(hit.Instance)
	if enemy and enemy ~= player.Character then
		bot:AttackPlayer(enemy) -- цель залочена, дальше бой сам
		return
	end
	bot:Halt() -- клик по земле = стоп
end

local function onRightClick(hit)
	if not hit then
		return
	end
	local enemy = hit and characterOf(hit.Instance)
	if enemy and enemy ~= player.Character then
		bot:AttackPlayer(enemy)
		return
	end
	bot:GoTo(hit.Position) -- обычная навигация по земле
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType ~= Enum.UserInputType.MouseButton1
		and input.UserInputType ~= Enum.UserInputType.MouseButton2 then
		return
	end

	local hit = pick()
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		onLeftClick(hit)
	else
		onRightClick(hit)
	end
end)
