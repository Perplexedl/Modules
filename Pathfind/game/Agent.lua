--!nonstrict
-- pathfind: pvp-агент — прицел, блок, уклонение, скиллы, m1

local Agent = {}
Agent.__index = Agent

function Agent.new(ctx)
	return setmetatable({
		ctx = ctx,
		cfg = ctx.config.combat or {},
		combo = ctx.combo,
		blockUntil = 0,
		dodgeAt = 0,
		lastMelee = 0,
		lastSkill = 0,
		lastM2 = 0,
		blocking = false,
		summonTried = 0,
	}, Agent)
end

function Agent:Now()
	return os.clock()
end

function Agent:Enabled()
	return self.cfg.enabled ~= false
end

local function flat(vector)
	return Vector3.new(vector.X, 0, vector.Z)
end

-- цель смотрит в нашу сторону
function Agent:FacingMe(target)
	local root = target and target.root
	local me = self.ctx.perception.self.position
	if not root then
		return false
	end
	local toMe = flat(me - root.Position)
	if toMe.Magnitude < 0.5 then
		return true
	end
	return root.CFrame.LookVector:Dot(toMe.Unit) > (self.cfg.faceDot or 0.35)
end

function Agent:ReleaseBlock()
	if not self.blocking then
		return
	end
	self.blocking = false
	self.ctx.combat:Block(false)
end

-- блок держим ограниченное время
function Agent:UpdateBlock(dt, target)
	if not self.blocking then
		return
	end
	local expired = self:Now() >= self.blockUntil
	local farAway = target and target.distance > (self.cfg.blockRange or 12) * 1.6
	if expired or farAway or not target then
		self:ReleaseBlock()
	end
end

-- цель реально атакует: каст, замах, рывок или нас только что ударили
function Agent:IsThreatened(target)
	if not target or not target.model then
		return false
	end

	local info = target.model:FindFirstChild("Info")
	if info then
		for _, state in ipairs({ "InSkill", "Attacking", "Startup", "Casting", "M1" }) do
			if info:FindFirstChild(state) then
				return true
			end
		end
	end

	local me = self.ctx.perception.self
	if me.lastDamageAt and (os.clock() - me.lastDamageAt) < 0.6 then
		return true
	end

	local root = target.root
	if root then
		local velocity = root.AssemblyLinearVelocity
		local speed = (velocity and velocity.Magnitude) or 0
		local gap = target.distance or math.huge
		if speed > 42 and gap < 9 then
			return true
		end
	end

	return false
end

function Agent:ShouldBlock(target)
	local cfg = self.cfg
	if cfg.block == false or not target or not target.visible then
		return false
	end
	if target.distance > (cfg.blockRange or 12) then
		return false
	end
	if not self:FacingMe(target) then
		return false
	end
	if not self:IsThreatened(target) then
		return false
	end
	local combat = self.ctx.combat
	if not combat:CanAct() then
		return false
	end
	if combat:IsCasting() then
		return false
	end
	return true
end

function Agent:TryBlock(target)
	if self.blocking then
		return false
	end
	if not self:ShouldBlock(target) then
		return false
	end

	local combat = self.ctx.combat
	if not combat:Cooldown("block", self.cfg.blockCooldown or 1.1) then
		return false
	end
	if not combat:Block(true) then
		return false
	end

	self.blocking = true
	self.blockUntil = self:Now() + (self.cfg.blockHold or 0.35)
	if self.ctx.motor then
		self.ctx.motor:ApplySprint(false)
	end
	return true
end

-- куда прыгать дэшем: назад или в бок, но не в стену
function Agent:DashDirection(target)
	local root = self.ctx.motor.root
	if not root then
		return "Back"
	end

	local options = { "Back", "Left", "Right" }
	local enemy = target and target.root
	if not enemy then
		return options[math.random(#options)]
	end

	local toEnemy = flat(enemy.Position - root.Position)
	if toEnemy.Magnitude < 0.5 then
		return options[math.random(#options)]
	end
	toEnemy = toEnemy.Unit

	local world = self.ctx.navWorld
	local best, bestScore = nil, -math.huge
	for _, name in ipairs(options) do
		local dir
		if name == "Back" then
			dir = -toEnemy
		elseif name == "Left" then
			dir = Vector3.new(-toEnemy.Z, 0, toEnemy.X)
		else
			dir = Vector3.new(toEnemy.Z, 0, -toEnemy.X)
		end

		local probe = root.Position + dir * 12
		local score = math.random() * 0.3
		if world then
			if world:capsuleFree(probe, 2, 5) then
				score += 1
			else
				score -= 1.5
			end
		end
		if score > bestScore then
			best, bestScore = name, score
		end
	end

	return best or "Back"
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
	local incoming = self.ctx.perception:GetIncomingProjectile()

	if not (lowHp or enemyCasting or incoming) then
		return false
	end
	if target and target.distance > (cfg.dodgeRange or 22) and not incoming then
		return false
	end

	local direction = self:DashDirection(target)
	if not self.ctx.combat:Dash(direction) then
		return false
	end

	self.dodgeAt = now
	self.ctx.emit("dodged", direction)
	return true
end

function Agent:combat_threatened(target, distance)
	if type(target) ~= "table" or not target.model then
		return false
	end

	local cfg = self.cfg or (self.ctx and self.ctx.config and self.ctx.config.combat) or {}
	local limit = (cfg.blockRange or 12) + 4
	local gap = tonumber(distance) or tonumber(target.distance) or math.huge
	if gap > limit then
		return false
	end
	return self:IsThreatened(target)
end

-- цель в блоке: пробиваем рывком-атакой, иначе хитбокс уходит в защиту
function Agent:TryBreakBlock(target, distance)
	local cfg = self.cfg
	if cfg.breakBlock == false then
		return false
	end
	if not target or not target.model or distance > (cfg.breakBlockRange or 16) then
		return false
	end
	if not target.blocking then
		return false
	end

	local motor = self.ctx.motor
	if motor then
		motor:ApplySprint(false)
	end
	if self.ctx.combat:Chase("Front", target.model) then
		self.ctx.emit("chaseAttack", target.model)
		return true
	end
	return false
end

-- призыв напарника (Рика у Юты): один раз за бой, когда цель уже близко
function Agent:ShouldSummon(target, distance)
	local cfg = self.cfg
	if cfg.useSummon == false or not target then
		return false
	end
	if self.ctx.combat:IsSummoned() then
		return false
	end
	if distance > (cfg.summonRange or 26) then
		return false
	end
	local me = self.ctx.perception.self
	if me.hpRatio and me.hpRatio < (cfg.summonHp or 0.2) then
		return false
	end
	return true
end

function Agent:Tick(target, distance, dt)
	if not self:Enabled() then
		return
	end

	local combat = self.ctx.combat
	local motor = self.ctx.motor
	if not combat then
		return
	end

	-- в куполе уходим, атаки не тратим
	local domain = self.ctx.domain
	if domain and domain:IsInside() then
		if self.blocking then
			self:ReleaseBlock()
		end
		return
	end

	self:UpdateBlock(dt, target)

	if combat:IsHolding() and (not target or distance > (self.cfg.holdRange or 14)) then
		combat:ReleaseHold()
	end

	if not combat:CanAct() then
		return
	end

	-- защита только когда реально бьют
	if self:combat_threatened(target, distance) then
		if self:TryBlock(target) then
			return
		end
		if self:TryDodge(target) then
			return
		end
	end

	if not target then
		return
	end
	if distance > (self.cfg.followRange or 120) then
		return
	end

	-- прицел и корпус на цель: без этого m1 и скиллы уходят мимо
	combat:Aim(target)
	if motor and target.root then
		motor:SetFacing(target.root.Position)
	end

	if self.summonFor ~= target.model then
		self.summonFor = target.model
		combat.summonTries = 0
	end

	if self:ShouldSummon(target, distance) and combat:Summon() then
		self.ctx.emit("summoned", target.model)
		return
	end

	if self.cfg.useUltimate ~= false and target.hpRatio and target.hpRatio <= (self.cfg.ultimateHp or 0.3) then
		if combat:Ultimate(target.model) then
			self.ctx.emit("ultimate", target.model)
			return
		end
	end

	if self:TryBreakBlock(target, distance) then
		return
	end

	local reach = combat:Reach()
	if distance > reach then
		-- рядом, но не достаём: догоняем рывком-атакой
		if distance <= (self.cfg.chaseGap or 12) and combat:Chase("Front", target.model) then
			self.ctx.emit("chaseAttack", target.model)
			return
		end
		return
	end

	if motor then
		motor:ApplySprint(false)
	end

	if self.combo and self.combo:Update(target, distance, dt) then
		return
	end

	combat:Melee(target.model, distance)
end

function Agent:Reset()
	if self.combo then
		self.combo:Reset()
	end
	if self.blocking then
		self:ReleaseBlock()
	end
	self.blockUntil = 0
	self.dodgeAt = 0
	self.lastMelee = 0
	self.lastSkill = 0
	self.lastM2 = 0
end

return Agent
