--!nonstrict
-- pathfind: pvp-агент — блок, уклонение, скиллы, m1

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
		lastM2 = 0,
		blocking = false,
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

-- мы смотрим на цель (нужно для m1, иначе удар уходит мимо)
function Agent:FacingTarget(target)
	local root = self.ctx.motor.root
	local enemy = target and target.root
	if not root or not enemy then
		return false
	end
	local toEnemy = flat(enemy.Position - root.Position)
	if toEnemy.Magnitude < 0.5 then
		return true
	end
	return root.CFrame.LookVector:Dot(toEnemy.Unit) > 0.55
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

-- цель в радиусе и замахивается: скилл, рывок, высокая скорость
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
	local combat = self.ctx.combat
	if combat:CanAct() == false then
		return false
	end
	if combat.IsCasting and combat:IsCasting() then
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
	if not combat:Cooldown("block", self.cfg.blockCooldown or 0.6) then
		return false
	end
	if not combat:Block(true) then
		return false
	end

	self.blocking = true
	self.blockUntil = self:Now() + (self.cfg.blockHold or 0.45)
	-- в блоке спринт выключаем: игра иначе режет защиту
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
				score += 1 -- есть куда встать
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

-- основной тик боя: защита -> скиллы -> m1
-- цель в блоке: пробиваем рывком-атакой, иначе хитбокс уходит в защиту
function Agent:TryBreakBlock(target, distance)
	local cfg = self.cfg
	if cfg.breakBlock == false then
		return false
	end
	if not target or not target.model or distance > (cfg.breakBlockRange or 16) then
		return false
	end

	local info = target.model:FindFirstChild("Info")
	local blocking = (info and info:FindFirstChild("Block") ~= nil) or target.blocking
	if not blocking then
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

function Agent:Tick(target, distance, dt)
	if not self:Enabled() then
		return
	end

	local combat = self.ctx.combat
	local motor = self.ctx.motor

	-- в куполе уходим, атаки не тратим
	local domain = self.ctx.domain
	if domain and domain:IsInside() then
		if self.blocking then
			self:ReleaseBlock()
		end
		return
	end

	self:UpdateBlock(dt, target)

	-- удержание отпускаем, если цель ушла
	if combat:IsHolding() and (not target or distance > (self.cfg.holdRange or 14)) then
		combat:ReleaseHold()
	end

	if not combat:CanAct() then
		return
	end

	if self:TryBreakBlock(target, distance) then
		return
	end
	if self:TryBlock(target) then
		return
	end
	if self:TryDodge(target) then
		return
	end

	if not target then
		return
	end

	-- вплотную бьём даже если луч карты не увидел цель
	local close = distance <= (self.cfg.meleeRange or 8) + 2
	if not target.visible and not close then
		return
	end

	-- спринт в упор мешает попадать
	if motor and distance <= (self.cfg.stopSprintNear or 9) then
		motor:ApplySprint(false)
	end

	if self:Now() - self.lastSkill >= (self.cfg.skillInterval or 0.6) then
		local skill = combat:PickSkill(target, distance)
		if skill and combat:Skill(skill, target.model) then
			self.lastSkill = self:Now()
			return
		end
	end

	local reach = (self.cfg.meleeRange or 7) + 1
	if distance <= reach and self:FacingTarget(target) then
		-- тяжёлый удар раз в пару секунд, если цель рядом
		if self:Now() - (self.lastM2 or 0) >= (self.cfg.m2Interval or 1.6) then
			if combat:M2(target.model) then
				self.lastM2 = self:Now()
				return
			end
		end
		if combat:Melee(target.model) then
			self.lastMelee = self:Now()
		end
	end
end

function Agent:Reset()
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
