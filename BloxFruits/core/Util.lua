--!nonstrict
-- BloxFruits / core.Util: мелочи, на которых держится всё остальное

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local VirtualUser = game:GetService("VirtualUser")
local RunService = game:GetService("RunService")

local Util = {}

Util.Player = Players.LocalPlayer
Util.SeaIds = {
	[2753915549] = 1,
	[4442272183] = 2,
	[7449423635] = 3,
	[85211729168715] = 1,
	[79091703265657] = 2,
	[100117331123089] = 3,
}

local tween

function Util.Log(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[#parts + 1] = tostring(select(i, ...))
	end
	print("[BloxFruits] " .. table.concat(parts, " "))
end

function Util.Sea()
	return Util.SeaIds[game.PlaceId]
end

function Util.Char()
	local chr = Util.Player.Character
	if not chr or not chr.PrimaryPart then
		return nil
	end
	if not chr:FindFirstChild("Humanoid") then
		return nil
	end
	if chr.Humanoid.Health <= 0 then
		return nil
	end
	return chr
end

function Util.Root()
	local chr = Util.Char()
	return chr and chr.PrimaryPart or nil
end

function Util.Remotes()
	local rs = game:GetService("ReplicatedStorage")
	local folder = rs:FindFirstChild("Remotes")
	if folder then
		return folder:FindFirstChild("CommF_"), folder
	end
	local found = rs:FindFirstChild("CommF_", true)
	return found, found and found.Parent or nil
end

function Util.Invoke(...)
	local remote = Util.Remotes()
	if not remote then
		return nil
	end
	local pack = { ... }
	local ok, result = pcall(function()
		return remote:InvokeServer(unpack(pack))
	end)
	if ok then
		return result
	end
	return nil
end

function Util.StopMove()
	local chr = Util.Char()
	if not chr then
		return
	end
	if tween then
		tween:Cancel()
		tween = nil
	end
	local hum = chr.Humanoid
	hum:Move(Vector3.zero, false)
	hum.AutoRotate = true
end

function Util.GoTo(position, speed)
	local root = Util.Root()
	if not root or not position then
		return false
	end
	if tween then
		tween:Cancel()
		tween = nil
	end
	speed = speed or 220
	local dist = (root.Position - position).Magnitude
	if dist < 4 then
		return true
	end
	tween = TweenService:Create(
		root,
		TweenInfo.new(math.clamp(dist / math.max(speed, 1), 0.12, 8), Enum.EasingStyle.Linear),
		{ CFrame = CFrame.new(position) }
	)
	tween:Play()
	return true
end

function Util.Horizontal(position)
	local root = Util.Root()
	if not root or not position then
		return position
	end
	return Vector3.new(position.X, root.Position.Y, position.Z)
end

function Util.Click(times)
	times = times or 1
	local camera = workspace.CurrentCamera
	for _ = 1, times do
		VirtualUser:CaptureController()
		VirtualUser:Button1Down(Vector2.new(camera.ViewportSize.X * 0.5, camera.ViewportSize.Y * 0.5), camera.CFrame)
		VirtualUser:Button1Up(Vector2.new(camera.ViewportSize.X * 0.5, camera.ViewportSize.Y * 0.5), camera.CFrame)
	end
end

function Util.Press(key)
	key = key:upper()
	local VIM = game:GetService("VirtualInputManager")
	local codes = {
		Z = Enum.KeyCode.Z, X = Enum.KeyCode.X, C = Enum.KeyCode.C,
		V = Enum.KeyCode.V, F = Enum.KeyCode.F, E = Enum.KeyCode.E, Q = Enum.KeyCode.Q,
	}
	local code = codes[key]
	if not code then
		return
	end
	VIM:SendKeyEvent(true, code, false, game)
	task.wait(0.05)
	VIM:SendKeyEvent(false, code, false, game)
end

function Util.EquipMelee()
	local char = Util.Char()
	if not char then
		return
	end
	local hum = char.Humanoid
	if char:FindFirstChildOfClass("Tool") then
		return
	end
	local backpack = Util.Player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end
	local better = { "Superhuman", "Godhuman", "Death Step", "Sharkman Karate", "Dragon Talon", "Electric Claw", "Sanguine Art" }
	for _, name in ipairs(better) do
		local tool = backpack:FindFirstChild(name)
		if tool then
			hum:EquipTool(tool)
			return
		end
	end
	local melee = backpack:FindFirstChild("Combat") or backpack:FindFirstChild("Dark Step") or backpack:FindFirstChild("Black Leg")
	if melee then
		hum:EquipTool(melee)
	end
end

function Util.Haki()
	local backpack = Util.Player:FindFirstChildOfClass("Backpack")
	local char = Util.Char()
	local tool = (backpack and backpack:FindFirstChild("Buso Haki")) or (char and char:FindFirstChild("Buso Haki"))
	if tool and char then
		if char:FindFirstChild("Buso Haki") then
			tool.Parent = backpack
			task.wait(0.05)
		end
		char.Humanoid:EquipTool(tool)
		task.wait(0.1)
		tool:Activate()
		task.wait(0.15)
		if char:FindFirstChild("Buso") then
			-- Buso висит на персонаже, значит включён
		end
		tool.Parent = backpack
	end
end

function Util.Enemies()
	local folder = workspace:FindFirstChild("Enemies")
	return folder and folder:GetChildren() or {}
end

function Util.QuestVisible()
	local gui = Util.Player:FindFirstChild("PlayerGui")
	local main = gui and gui:FindFirstChild("Main")
	local quest = main and main:FindFirstChild("Quest")
	return quest and quest.Visible or false
end

function Util.Alive()
	local chr = Util.Char()
	return chr ~= nil
end

function Util.OnHeartbeat(fn)
	return RunService.Heartbeat:Connect(fn)
end

return Util
