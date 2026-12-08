--!nonstrict
-- только ходьба: z (или пкм) — путь под курсор, x — стоп

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- module
local Pathfind = require(ReplicatedStorage.Pathfind)
-- /module

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local mouse = player:GetMouse()

local bot = Pathfind.new({
	autoStart = false,
	log = false,
	brain = { mode = "idle" },
	visual = { enabled = true },
	motor = { jumpEnabled = true, sprintEnabled = true },
})

bot:Start()

player.CharacterAdded:Connect(function()
	task.wait(0.6)
	pcall(function()
		bot:Stop()
	end)
	bot = Pathfind.new({
		autoStart = false,
		log = false,
		brain = { mode = "idle" },
		visual = { enabled = true },
		motor = { jumpEnabled = true, sprintEnabled = true },
	})
	bot:Start()
end)

local function rayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character }
	return params
end

local function underCursor()
	local ok, hit = pcall(function()
		return workspace:Raycast(mouse.UnitRay.Origin, mouse.UnitRay.Direction * 800, rayParams())
	end)
	return ok and hit or nil
end

local function go()
	local hit = underCursor()
	if hit then
		bot:GoTo(hit.Position)
	end
end

UserInputService.InputBegan:Connect(function(input)
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.Z or input.UserInputType == Enum.UserInputType.MouseButton2 then
		go()
	elseif input.KeyCode == Enum.KeyCode.X then
		bot:Halt()
	end
end)

return bot
