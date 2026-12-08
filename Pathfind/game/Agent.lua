--!nonstrict
-- pathfind: боевой агент — блок, дэш, скиллы, м1

local Agent = {}
Agent.__index = Agent

function Agent.new(ctx)
	return setmetatable({
		ctx = ctx,
		cfg = ctx.config.combat or {},
		blockUntil = 0,
		dodgeAt = 0,
		lastMelee = 0,
		lastSkill = 0,
		blocking = false,
	}, Agent)
end

function Agent:Now()
	return os.clock()
end

function Agent:Enabled()
	return self.cfg.enabled ~= false
end

function Agent:FacingMe(target)
	local root = target and target.root
	local me = self.ctx.perception.self.position
	if not root then
		return false
	end
	local look = root.CFrame.LookVector
	local toMe = me - root.Position
	local flat = Vector3.new(toMe.X, 0, toMe.Z)
	if flat.Magnitude < 0.5 then
		return true
	end
	return look:Dot(flat.Unit) > (self.cfg.faceDot or 0.35)
end

-- блок держим ограниченное время, потом отпускаем
function Agent:UpdateBlock(dt)
	local combat = self.ctx.combat
	if not combat then
		return
	end
	if self.blocking and self:Now() >= self.blockUntil then
		self.blocking = false
		combat:Block(false)
	end
end

function Agent:ShouldBlock(target)
	local cfg = self.cfg
	if cfg.block == false then
		return false
	end
	if not target or not target.visible then
		return false
	end
	if target.distance > (cfg.blockRange or 12) then
		return false
	end
	if not self:FacingMe(target) then
		return false
	end
	if self.ctx.combat:CanAct() == false then
		return false
	end
	return true
end

function Agent:TryBlock(target)
	if self.blocking then
		return
	end
	if not self:ShouldBlock(target) then
		return
	end
	local combat = self.ctx.combat
	if not combat:Cooldown("block", self.cfg.blockCooldown or 0.6) then
		return
	end
	if combat:Block(true) then
		self.blocking = true
		self.blockUntil = self:Now() + (self.cfg.blockHold or 0.45)
		self.ctx.emit("blocked")
	end
end

function Agent:TryDodge(target)
	local cfg = self.cfg
	if cfg.dodge == false then
		return false
	end

	local now = self:Now()
	if now - self.dodgeAt < (cfg.dodgeCooldown or 1.1) then
		return false
	end

	local me = self.ctx.perception.self
	local lowHp = me.hpRatio <= (cfg.dodgeHp or 0.45)
	local enemyCasting = false
	if target and target.model then
		local info = target.model:FindFirstChild("Info")
		enemyCasting = info ~= nil and info:FindFirstChild("InSkill") ~= nil
	end
	local dangerZone = self.ctx.domain and self.ctx.domain:IsInside()

	if not (lowHp or enemyCasting or dangerZone) then
		return false
	end
	if target and target.distance > (cfg.dodgeRange or 22) and not dangerZone then
		return false
	end

	local direction = "Back"
	local root = self.ctx.motor and self.ctx.motor.root
	if target and target.root and root then
		local toTarget = target.root.Position - root.Position
		local flat = Vector3.new(toTarget.X, 0, toTarget.Z)
		if flat.Magnitude > 0.5 then
			local look = root.CFrame.LookVector
			local dot = look:Dot(flat.Unit)
			direction = dot > 0.4 and "Back" or (math.random() < 0.5 and "Left" or "Right")
		end
	end

	if self.ctx.combat:Dash(direction) then
		self.dodgeAt = now
		self.ctx.emit("dodged", direction)
		return true
	end
	return false
end

-- основной тик в бою
function Agent:Tick(target, distance, dt)
	if not self:Enabled() then
		return
	end

	self:UpdateBlock(dt)

	local combat = self.ctx.combat
	if not combat or not combat:CanAct() then
		return
	end

	-- 1) сначала защита
	if self:TryBlock(target) then
		return
	end
	if self:TryDodge(target) then
		return
	end

	if not target or not target.visible then
		return
	end

	-- 2) скиллы с приоритетом
	local cfg = self.cfg
	if self:Now() - self.lastSkill >= (cfg.skillInterval or 0.6) then
		local skill = combat:PickSkill(target, distance)
		if skill and combat:Skill(skill, target.model) then
			self.lastSkill = self:Now()
			return
		end
	end

	-- 3) ближний бой
	if distance <= (cfg.meleeRange or 7) then
		if combat:Melee(target.model) then
			self.lastMelee = self:Now()
		end
	end
end

return Agent
