--!nonstrict
-- только ходьба: пкм — путь, лкм — стоп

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
	brain = { mode = "idle" },
	visual = { enabled = true },
})

bot:Start()

local function params()
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { player.Character }
	return rayParams
end

local function hit()
	local screen = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	return workspace:Raycast(ray.Origin, ray.Direction * 2000, params())
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		local result = hit()
		if result then
			bot:GoTo(result.Position)
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		bot:Halt()
	end
end)
