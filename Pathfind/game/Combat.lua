--!nonstrict
-- pathfind: бой через родные knit-события игры

local Combat = {}
Combat.__index = Combat

local DASH_SERVICE = "MovementService"
local BLOCK_SERVICE = "BlockService"
local ITEM_SERVICE = "ItemService"

function Combat.new(ctx)
	return setmetatable({
		ctx = ctx,
		cfg = ctx.config.combat or {},
		cooldowns = {},
		blocking = false,
		held = nil,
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

function Combat:MovesetName()
	local character = self:Character()
	return character and character:GetAttribute("Moveset")
end

function Combat:MovesetService()
	local name = self:MovesetName()
	if type(name) ~= "string" or name == "" then
		return nil
	end
	return name .. "Service"
end

function Combat:Cooldown(name, seconds)
	local untilTime = self.cooldowns[name]
	if untilTime and self:Now() < untilTime then
		return false
	end
	self.cooldowns[name] = self:Now() + (seconds or 0)
	return true
end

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
		for _, state in ipairs({ "Stun", "Emote" }) do
			if info:FindFirstChild(state) then
				return false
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

function Combat:IsHolding()
	local held = self.held
	return held ~= nil and self:Now() < held.untilTime
end

function Combat:IsBlocking()
	local info = self:Info()
	return (info and info:FindFirstChild("Block") ~= nil) or self.blocking
end

-- хитбокс: кого реально задевает удар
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

-- m1: <moveset>service.re.activated(false, nil)
function Combat:Melee(target)
	-- сначала проверяем хитбокс, иначе кулдаун сгорит на промахе
	if target and typeof(target) == "Instance" then
		if not self:InHitbox(target, (self.cfg.meleeRange or 8) + 3) then
			return false
		end
	end
	if not self:Cooldown("m1", self.cfg.m1Interval or 0.3) then
		return false
	end

	local service = self:MovesetService()
	if service and self.ctx.remotes:Fire(service, "Activated", false, nil) then
		return true
	end
	return self.ctx.remotes:Fire(ITEM_SERVICE, "M1", "Down", target)
end

-- тяжёлый удар: тот же activated, но с true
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

	local service = self:MovesetService()
	if service then
		if self.ctx.remotes:Fire(service, "RightActivated") then
			return true
		end
		if self.ctx.remotes:Fire(service, "Activated", true, nil) then
			return true
		end
	end
	return self.ctx.remotes:Fire(ITEM_SERVICE, "M2", target)
end

function Combat:Ultimate(target)
	if not self:Cooldown("ultimate", self.cfg.ultimateCooldown or 40) then
		return false
	end
	local service = self:MovesetService()
	if not service then
		return false
	end
	return self.ctx.remotes:Fire(service, "Ultimate", target)
end

-- рывок без атаки
function Combat:Dash(direction)
	if not self:Cooldown("dash", self.cfg.dashCooldown or 0.35) then
		return false
	end
	return self.ctx.remotes:Fire(DASH_SERVICE, "Dash", direction or "Back")
end

-- рывок с атакой: пробивает блок, только вперёд
function Combat:Chase(direction, target)
	if not self:Cooldown("chase", self.cfg.chaseCooldown or 1.6) then
		return false
	end
	local service = self:MovesetService()
	if not service then
		return false
	end
	return self.ctx.remotes:Fire(service, "Chase", false, direction or "Front", target or nil)
end

function Combat:Block(state)
	if state == nil then
		state = true
	end
	if state == self.blocking then
		return true
	end

	self.blocking = state
	local action = state and "Activated" or "Deactivated"
	if self.ctx.remotes:Fire(BLOCK_SERVICE, action) then
		return true
	end
	local target = self.ctx.perception:GetTarget()
	return self.ctx.remotes:Fire(BLOCK_SERVICE, action, target and target.model or nil)
end

-- аргумент скилла зависит от tip
function Combat:SkillArgs(entry, target)
	local tip = entry.item:GetAttribute("Tip")
	local lower = type(tip) == "string" and string.lower(tip) or ""
	local motor = self.ctx.motor
	local root = motor and motor.root
	local look = root and root.CFrame.LookVector or Vector3.new(0, 0, -1)
	local targetRoot = target and (target:FindFirstChild("HumanoidRootPart") or target.PrimaryPart)
	local targetPos = targetRoot and targetRoot.Position

	if lower == "direction" then
		local dir = Vector3.new(look.X, 0, look.Z)
		if targetPos and root then
			local flat = Vector3.new(targetPos.X - root.Position.X, 0, targetPos.Z - root.Position.Z)
			if flat.Magnitude > 0.5 then
				dir = flat
			end
		end
		return dir.Unit * 20
	end

	if lower == "use again" then
		local point = targetPos or ((root and root.Position or Vector3.zero) + look * 12)
		return { false, nil, point, Vector3.zero }
	end

	if lower == "hold" then
		return nil
	end

	if lower == "target" then
		return target
	end

	return nil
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
	if self:IsHolding() then
		return false
	end
	if not self:Cooldown("skill", self.cfg.skillCooldown or 0.2) then
		return false
	end

	local service = entry.item:GetAttribute("Service")
	if not service then
		return false
	end

	local args = self:SkillArgs(entry, target)
	local ok = self.ctx.remotes:Fire(service, "Activated", entry.item, args)
	if not ok then
		ok = self.ctx.remotes:Fire(service, "Activated", entry.item)
	end
	if not ok then
		return false
	end

	moveset:MarkUsed(entry, self.cfg.skillLock or 0.6)

	local tip = entry.item:GetAttribute("Tip")
	if type(tip) == "string" and string.lower(tip) == "hold" then
		self.held = { entry = entry, untilTime = self:Now() + (self.cfg.holdTime or 2.2) }
	end

	return true
end

-- отпустить удержание
function Combat:ReleaseHold()
	local held = self.held
	if not held then
		return false
	end
	self.held = nil

	local service = held.entry.item:GetAttribute("Service")
	if not service then
		return false
	end
	return self.ctx.remotes:Fire(service, "Activated", held.entry.item, nil)
end

function Combat:PickSkill(target, distance)
	local moveset = self.ctx.moveset
	if not moveset or self:IsHolding() then
		return nil
	end

	local function usable(entry)
		if not entry or not moveset:Ready(entry) then
			return false
		end
		if not entry.item:GetAttribute("Service") then
			return false
		end
		local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 22
		return distance <= range
	end

	for _, name in ipairs(self.cfg.skillOrder or {}) do
		local entry = moveset:Find(name)
		if usable(entry) then
			return entry
		end
	end

	if self.cfg.autoSkills == false then
		return nil
	end

	local best = nil
	for _, entry in ipairs(moveset:List()) do
		if usable(entry) then
			local lastUse = entry.item:GetAttribute("LastUse")
			if not best then
				best = entry
			else
				local bestUse = best.item:GetAttribute("LastUse") or 0
				if typeof(lastUse) == "number" and typeof(bestUse) == "number" and lastUse < bestUse then
					best = entry
				end
			end
		end
	end

	return best
end

function Combat:Reset()
	for key in pairs(self.cooldowns) do
		self.cooldowns[key] = nil
	end
	self.blocking = false
	self.held = nil
end

return Combat
