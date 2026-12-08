--!nonstrict
-- pathfind: адаптер для knit-игры — info, ragdoll, sprint

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Generic = require(script.Parent.Generic)

local JJK = setmetatable({}, Generic)
JJK.__index = JJK
JJK.name = "JJK"

-- состояния в Character.Info, запрещающие движение/прыжок
local MOVEBLOCK = {
	Stun = true,
	NoJump = true, -- блокирует только прыжок, обрабатывается отдельно
}

local function info(character)
	if not character then
		return nil
	end
	return character:FindFirstChild("Info")
end

function JJK.detect()
	if not workspace:FindFirstChild("Characters") then
		return false
	end
	local humanoidInfo = false
	for _, model in ipairs(workspace.Characters:GetChildren()) do
		if model:IsA("Model") and model:FindFirstChild("Info") then
			humanoidInfo = true
			break
		end
	end
	local knit = ReplicatedStorage:FindFirstChild("Knit")
	return humanoidInfo and knit ~= nil
end

function JJK.new(config)
	local self = setmetatable({}, JJK)
	self.config = config
	self._infoCache = {}
	return self
end

function JJK:IsAlive(character)
	return character ~= nil
		and character:GetAttribute("Dead") ~= true
		and Generic.IsAlive(self, character)
end

function JJK:IsRagdolled(character)
	if not character then
		return false
	end
	local ragdoll = character:GetAttribute("Ragdoll")
	return typeof(ragdoll) == "number" and ragdoll > 0
end

function JJK:IsStunned(character)
	if not character then
		return true
	end
	if self:IsRagdolled(character) then
		return true
	end
	local stun = character:GetAttribute("Stun")
	if typeof(stun) == "number" and stun > 0 then
		return true
	end
	local folder = info(character)
	if folder and folder:FindFirstChild("Stun") then
		return true
	end
	return Generic.IsStunned(self, character)
end

function JJK:CanMove(character)
	if not self:IsAlive(character) or self:IsStunned(character) then
		return false
	end
	local folder = info(character)
	if folder and folder:FindFirstChild("Block") and not folder:FindFirstChild("AllowMove") then
		-- в блоке персонаж двигается медленно, но не полностью стоит
		return true
	end
	return true
end

function JJK:CanJump(character)
	if not self:IsAlive(character) or self:IsStunned(character) then
		return false
	end
	local folder = info(character)
	if folder and (folder:FindFirstChild("Held") or folder:FindFirstChild("NoJump")) then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.JumpPower <= 0 then
		return false
	end
	return true
end

function JJK:SetSprint(character, state)
	if not character then
		return false
	end
	local folder = info(character)
	if folder and folder:FindFirstChild("NoSprint") then
		-- родная система сама сбрасывает Sprint, не мешаем ей
		return false
	end
	return pcall(function()
		character:SetAttribute("Sprint", state or nil)
	end)
end

function JJK:GetMoveScale(character)
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return 1
	end
	local scale = 1
	local s1 = humanoid:GetAttribute("Speed")
	local s2 = humanoid:GetAttribute("Speed2")
	if typeof(s1) == "number" and s1 > 0 then
		scale *= s1
	end
	if typeof(s2) == "number" and s2 > 0 then
		scale *= s2
	end
	return scale
end

-- "Куда бежать" — в этой игре полезно знать про заряд неуязвимости (Evade)
function JJK:GetEvade(character)
	local evade = character and character:GetAttribute("Evade")
	if typeof(evade) == "number" then
		return math.clamp(evade / 50, 0, 1)
	end
	return 0
end

function JJK:GetStance(character)
	local folder = info(character)
	local stance = folder and folder:FindFirstChild("Stance")
	if stance and stance:IsA("StringValue") then
		return stance.Value
	end
	return nil
end

function JJK:IsInDangerState(character)
	if not character then
		return true
	end
	local folder = info(character)
	if not folder then
		return false
	end
	return folder:FindFirstChild("Knockback") ~= nil or folder:FindFirstChild("ForceEsc") ~= nil
end

function JJK:GetThreat(character)
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return 0
	end
	local hp = humanoid.Health / math.max(humanoid.MaxHealth, 1)
	local threat = 0.2 + (1 - hp) * 0.45
	if character:GetAttribute("Burst") then
		threat += 0.15
	end
	return math.clamp(threat, 0, 1)
end

-- Карта игры: лучи и LOS пускаем только по навмешу
function JJK:GetMapInclude()
	local include = {}
	local names = self.config and self.config.mapInclude or { "Map", "Domains", "Spawns" }
	for _, name in ipairs(names) do
		local instance = workspace:FindFirstChild(name)
		if instance then
			include[#include + 1] = instance
		end
	end
	if #include == 0 then
		local map = workspace:FindFirstChild("Map")
		if map then
			include[1] = map
		end
	end
	return include
end

function JJK:GetCandidates()
	local candidates = {}
	local folder = workspace:FindFirstChild("Characters")
	local seen = {}
	if folder then
		for _, model in ipairs(folder:GetChildren()) do
			if model:IsA("Model") and not seen[model] then
				seen[model] = true
				candidates[#candidates + 1] = model
			end
		end
	end
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		if character and character.Parent and not seen[character] then
			seen[character] = true
			candidates[#candidates + 1] = character
		end
	end
	return candidates
end

return JJK
