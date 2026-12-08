--!nonstrict
-- pathfind: тест — клик по земле, бот идёт в точку

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

-- module
local Pathfind = require(game:GetService("ReplicatedStorage"):WaitForChild("Pathfind"))
-- /module

local bot = Pathfind.new({
	autoStart = false,
	log = false,
	brain = { mode = "path" },
	visual = { enabled = true },
})
bot:Start()

local player = Players.LocalPlayer
local mouse = player:GetMouse()

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.FilterDescendantsInstances = { player.Character }

player.CharacterAdded:Connect(function(character)
	rayParams.FilterDescendantsInstances = { character }
end)

local function pointFromInput(input)
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end

	local screen
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		screen = UserInputService:GetMouseLocation()
	else
		screen = Vector2.new(input.Position.X, input.Position.Y)
	end

	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local result = workspace:Raycast(ray.Origin, ray.Direction * 2000, rayParams)
	return result and result.Position
end

local function onInput(input, processed)
	if processed then
		return
	end

	if input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch then
		local point = pointFromInput(input)
		if not point and mouse and mouse.Hit then
			point = mouse.Hit.Position
		end
		if point then
			bot:GoTo(point)
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		bot:ClearPath()
	end
end

UserInputService.InputBegan:Connect(onInput)

return bot
