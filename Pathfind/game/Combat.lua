--!nonstrict
-- pathfind: боевые действия (m1, скиллы, блок, дэш, чейз)

local Combat = {}
Combat.__index = Combat

local BLOCK_SERVICE = "BlockService"
local DASH_SERVICE = "MovementService"
local M1_SERVICE = "ItemService"

function Combat.new(ctx)
	return setmetatable({
		ctx = ctx,
		cfg = ctx.config.combat or {},
		cooldowns = {},
		blocking = false,
		lastSkill = 0,
	}, Combat)
end

function Combat:Now()
	return os.clock()
end

function Combat:Character()
	return self.ctx.motor and self.ctx.motor.character
end

function Combat:Info()
	local character = self:Character()
	return character and character:FindFirstChild("Info")
end

function Combat:Cooldown(name, seconds)
	local untilTime = self.cooldowns[name]
	if untilTime and self:Now() < untilTime then
		return false
	end
	self.cooldowns[name] = self:Now() + (seconds or 0)
	return true
end

-- можно ли вообще что-то делать
function Combat:CanAct()
	local character = self:Character()
	if not character then
		return false
	end
	if character:GetAttribute("Dead") == true then
		return false
	end

	local ragdoll = character:GetAttribute("Ragdoll")
	if typeof(ragdoll) == "number" and ragdoll > 0 then
		return false
	end

	local adapter = self.ctx.adapter
	if adapter and adapter.IsStunned and adapter:IsStunned(character) then
		return false
	end

	local info = self:Info()
	if info then
		if info:GetAttribute("NoStun") ~= true then
			for _, state in ipairs({ "Stun", "InSkill", "Emote" }) do
				if info:FindFirstChild(state) then
					return false
				end
			end
		end
	end

	return true
end

function Combat:IsCasting()
	local info = self:Info()
	if not info then
		return false
	end
	return info:FindFirstChild("InSkill") ~= nil or info:FindFirstChild("Casting") ~= nil
end

function Combat:IsBlocking()
	local info = self:Info()
	return (info and info:FindFirstChild("Block") ~= nil) or self.blocking
end

-- direction: "Front" | "Back" | "Left" | "Right"
function Combat:Dash(direction)
	if not self:Cooldown("dash", self.cfg.dashCooldown or 0.35) then
		return false
	end
	if self.ctx.motor then
		self.ctx.motor.lastDash = self:Now()
	end
	return self.ctx.remotes:Fire(DASH_SERVICE, "Dash", direction or "Front")
end

function Combat:Chase(direction)
	local character = self:Character()
	local moveset = character and character:GetAttribute("Moveset")
	if not moveset then
		return false
	end
	local target = self.ctx.perception:GetTarget()
	return self.ctx.remotes:Fire(moveset .. "Service", "Chase", false, direction or "Front", target and target.model or nil)
end

function Combat:Block(state)
	if state == nil then
		state = true
	end
	self.blocking = state
	local target = self.ctx.perception:GetTarget()
	return self.ctx.remotes:Fire(BLOCK_SERVICE, state and "Activated" or "Deactivated", target and target.model or nil)
end

-- кого реально задевает удар в радиусе
function Combat:HitboxTargets(radius)
	local root = self.ctx.motor and self.ctx.motor.root
	local character = self:Character()
	if not root or not character then
		return {}
	end

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.MaxParts = 40

	local center = root.Position + root.CFrame.LookVector * 2
	local ok, parts = pcall(function()
		return workspace:GetPartBoundsInRadius(center, radius or 6, params)
	end)
	if not ok or type(parts) ~= "table" then
		return {}
	end

	local seen, list = {}, {}
	for _, part in ipairs(parts) do
		local model = part:FindFirstAncestorOfClass("Model")
		local humanoid = model and model:FindFirstChildOfClass("Humanoid")
		if model and humanoid and humanoid.Health > 0 and not seen[model] then
			seen[model] = true
			list[#list + 1] = model
		end
	end
	return list
end

function Combat:InHitbox(target, radius)
	if not target then
		return false
	end
	for _, model in ipairs(self:HitboxTargets(radius)) do
		if model == target then
			return true
		end
	end
	return false
end

function Combat:Melee(target)
	if not self:Cooldown("m1", self.cfg.m1Interval or 0.32) then
		return false
	end
	-- бьём только то, что реально в хитбоксе
	if target and typeof(target) == "Instance" then
		local radius = (self.cfg.meleeRange or 7) + 1.5
		if not self:InHitbox(target, radius) then
			return false
		end
	end

	local humanoid = self.ctx.motor and self.ctx.motor.humanoid
	local mode = "Down"
	if humanoid and humanoid.FloorMaterial == Enum.Material.Air then
		mode = humanoid.Jump and "Up" or "Down"
	end

	-- 1) родной контроллер игры: он сам знает формат и кулдауны
	local tool = self.ctx.remotes:GetController("ToolController")
	if tool then
		local attempts = {
			function()
				return tool:UseSetService("M1", mode)
			end,
			function()
				return tool:UseSetService("M1", mode, target)
			end,
			function()
				return tool:M1(mode, target)
			end,
			function()
				return tool:Attack(target)
			end,
		}
		for _, attempt in ipairs(attempts) do
			if pcall(attempt) then
				return true
			end
		end
	end

	-- 2) remotes напрямую
	local moveset = self:Character() and self:Character():GetAttribute("Moveset")
	local names = { M1_SERVICE, moveset and (moveset .. "Service") or nil, "ToolService" }
	for _, name in ipairs(names) do
		if name then
			if self.ctx.remotes:Fire(name, "M1", mode, target) then
				return true
			end
			if self.ctx.remotes:Fire(name, "Melee", mode, target) then
				return true
			end
		end
	end
	return false
end

-- тяжёлый удар (в игре висит на правой кнопке мыши)
function Combat:M2(target)
	local character = self:Character()
	local cooldown = 15
	if character then
		local value = character:GetAttribute("M2_CD")
		if typeof(value) == "number" and value > 0 then
			cooldown = value
		end
	end
	if not self:Cooldown("m2", cooldown) then
		return false
	end

	local controller = self.ctx.remotes:GetController("ToolController")
	if controller then
		local attempts = {
			function()
				return controller:UseSetService("M2", target)
			end,
			function()
				return controller:M2(target)
			end,
		}
		for _, attempt in ipairs(attempts) do
			if pcall(attempt) then
				return true
			end
		end
	end

	if self.ctx.remotes:Fire(M1_SERVICE, "M2", target) then
		return true
	end
	return self.ctx.remotes:Fire("ToolService", "M2", target)
end

function Combat:Skill(skill, target)
	local moveset = self.ctx.moveset
	if not moveset then
		return false
	end

	local entry = moveset:Find(skill)
	if not entry then
		return false
	end
	if not moveset:Ready(entry) then
		return false
	end

	local service = entry.item:GetAttribute("Service")
	if not service then
		return false
	end
	if not self:Cooldown("skill", self.cfg.skillCooldown or 0.18) then
		return false
	end

	local tip = entry.item:GetAttribute("Tip")
	local humanoid = self.ctx.motor and self.ctx.motor.humanoid
	local airborne = humanoid ~= nil and humanoid.FloorMaterial == Enum.Material.Air
	if type(tip) == "string" then
		local lower = string.lower(tip)
		if lower == "air" and not airborne then
			return false
		end
		if lower == "target" and not target then
			return false
		end
		if lower == "ground" and airborne then
			return false
		end
	end
	local argument = (type(tip) == "string" and string.lower(tip) == "target") and target or nil
	local ok = false
	local controller = self.ctx.remotes:GetController("ToolController")
	if controller then
		local name = entry.name
		ok = pcall(function()
			return controller:UseSetService(name, argument)
		end) or pcall(function()
			return controller:UseSkill(name, argument)
		end)
	end
	if not ok then
		ok = self.ctx.remotes:Fire(service, "Activated", entry.item, argument)
	end
	if ok then
		moveset:MarkUsed(entry, self.cfg.skillLock or 0.5)
		self.lastSkill = self:Now()
	end
	return ok
end

-- приоритет: сначала то, что помечено в конфиге, потом по ключам
function Combat:PickSkill(target, distance)
	local moveset = self.ctx.moveset
	if not moveset then
		return nil
	end

	local order = self.cfg.skillOrder or {}
	for _, name in ipairs(order) do
		local entry = moveset:Find(name)
		if entry and moveset:Ready(entry) then
			local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 20
			if distance <= range then
				return entry
			end
		end
	end

	if self.cfg.autoSkills == false then
		return nil
	end

	for _, entry in ipairs(moveset:List()) do
		if moveset:Ready(entry) and entry.item:GetAttribute("Service") then
			local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 20
			if distance <= range then
				return entry
			end
		end
	end

	return nil
end

function Combat:Reset()
	for key in pairs(self.cooldowns) do
		self.cooldowns[key] = nil
	end
	self.blocking = false
end

return Combat
