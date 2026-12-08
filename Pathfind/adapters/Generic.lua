--!nonstrict
-- pathfind: адаптер по умолчанию

local Generic = {}
Generic.__index = Generic
Generic.name = "Generic"

function Generic.new(config)
	local self = setmetatable({}, Generic)
	self.config = config
	return self
end

function Generic:GetHumanoid(character)
	if not character then
		return nil
	end
	return character:FindFirstChildOfClass("Humanoid")
end

function Generic:IsAlive(character)
	local humanoid = self:GetHumanoid(character)
	return humanoid ~= nil and humanoid.Health > 0
end

function Generic:IsStunned(character)
	local humanoid = self:GetHumanoid(character)
	if not humanoid then
		return true
	end
	local state = humanoid:GetState()
	return state == Enum.HumanoidStateType.Physics
		or state == Enum.HumanoidStateType.PlatformStanding
		or state == Enum.HumanoidStateType.FallingDown
		or state == Enum.HumanoidStateType.Ragdoll
end

function Generic:IsRagdolled(character)
	return self:IsStunned(character)
end

function Generic:CanMove(character)
	return self:IsAlive(character) and not self:IsStunned(character)
end

function Generic:CanJump(character)
	local humanoid = self:GetHumanoid(character)
	if not humanoid or humanoid.Health <= 0 then
		return false
	end
	return humanoid:GetState() ~= Enum.HumanoidStateType.Physics
end

-- true = "я сам умею включать спринт" (через атрибут/скорость)
function Generic:SetSprint(character, state)
	local attr = self.config and self.config.motor and self.config.motor.sprintAttribute
	if not attr or attr == "" or not character then
		return false
	end
	if character:GetAttribute(attr) == nil and not state then
		return false
	end
	return pcall(function()
		character:SetAttribute(attr, state or nil)
	end)
end

-- Модификатор скорости от эффектов игры (замедление/ускорение)
function Generic:GetMoveScale(character)
	local humanoid = self:GetHumanoid(character)
	if not humanoid then
		return 1
	end
	local scale = 1
	local speedAttr = humanoid:GetAttribute("Speed")
	if typeof(speedAttr) == "number" and speedAttr > 0 then
		scale *= speedAttr
	end
	return scale
end

-- "Опасность" цели: 0..1, влияет на выбор, кого бить
function Generic:GetThreat(character)
	local humanoid = self:GetHumanoid(character)
	if not humanoid then
		return 0
	end
	local scale = 1 - (humanoid.Health / math.max(humanoid.MaxHealth, 1))
	return 0.25 + scale * 0.5
end

function Generic:GetWeaponRange(character)
	return 10
end

-- Деревья, по которым строим лучи (карта), и каталог ригов
function Generic:GetMapInclude()
	return self.config and self.config.mapInclude or { "Map" }
end

function Generic:GetCharacterFolder()
	return self.config and self.config.characterFolder or "Characters"
end

-- Список кандидатов в цели (модели персонажей)
function Generic:GetCandidates()
	local candidates = {}
	local seen = {}

	local folder = workspace:FindFirstChild(self:GetCharacterFolder())
	if folder then
		for _, model in ipairs(folder:GetChildren()) do
			if model:IsA("Model") and not seen[model] then
				seen[model] = true
				candidates[#candidates + 1] = model
			end
		end
	end

	for _, player in ipairs(game:GetService("Players"):GetPlayers()) do
		local character = player.Character
		if character and character.Parent and not seen[character] then
			seen[character] = true
			candidates[#candidates + 1] = character
		end
	end

	return candidates
end

return Generic
