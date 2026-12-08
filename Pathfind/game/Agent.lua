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
		baitAt = 0,
		retreatAt = 0,
		perfectAt = 0,
		punishAt = 0,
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

-- цель реально атакует: каст, замах, цепочка m1, рывок в нашу сторону или свежий урон по нам
function Agent:IsThreatened(target)
	if not target or not target.model then
		return false
	end
	local cfg = self.cfg or {}

	local info = target.model:FindFirstChild("Info")
	if info then
		for _, state in ipairs({ "InSkill", "Attacking", "Startup", "Casting", "M1", "M2", "Swing" }) do
			if info:FindFirstChild(state) then
				return true
			end
		end
	end

	local me = self.ctx.perception.self
	if me.lastDamageAt and (os.clock() - me.lastDamageAt) < (cfg.hurtWindow or 0.8) then
		return true
	end

	-- цель в цепочке m1 рядом: атрибуты игры говорят об этом раньше, чем Info
	local combat = self.ctx.combat
	local gap = target.distance or math.huge
	if cfg.blockOnChain ~= false and combat and gap <= (cfg.blockRange or 12) + 2 then
		local okLast, lastM1 = pcall(function()
			return target.model:GetAttribute("LastM1")
		end)
		if okLast and typeof(lastM1) == "number" and combat:Since(lastM1) < (cfg.chainThreat or 1.2) then
			return true
		end
	end

	local root = target.root
	if root then
		local velocity = root.AssemblyLinearVelocity
		local speed = (velocity and velocity.Magnitude) or 0
		if speed > 42 and gap < 9 then
			return true
		end
		-- бежит прямо на нас: это уже замах на размен
		local myPosition = self.ctx.perception.self.position
		local toMe = flat(myPosition - root.Position)
		local flatVelocity = flat(velocity or Vector3.zero)
		if toMe.Magnitude > 0.5 and flatVelocity.Magnitude > 24
			and flatVelocity.Unit:Dot(toMe.Unit) > 0.7 and gap < (cfg.blockRange or 12) + 4 then
			return true
		end
	end

	if target.casting then
		return true
	end

	return false
end

-- цель под защитой: IFrame (неуязвима), Counter/Parry (ловит наши удары), Hold (держит каунтер)
function Agent:TargetProtected(target)
	local model = target and target.model
	if not model then
		return nil
	end
	local info = model:FindFirstChild("Info")
	if not info then
		return nil
	end
	for _, name in ipairs({ "IFrame", "Counter", "Parry" }) do
		local ok, child = pcall(function()
			return info:FindFirstChild(name)
		end)
		if ok and child then
			return name
		end
	end
	if self.cfg.waitHold ~= false and info:FindFirstChild("Hold") then
		return "Hold"
	end
	return nil
end

-- мы сами в стане/рэгдолле: выходим прыжком, а не стоим
function Agent:SelfDisabled()
	local combat = self.ctx.combat
	local info = combat:Info()
	local stunned = false
	if info then
		stunned = info:FindFirstChild("Stun") ~= nil or info:FindFirstChild("Knockback") ~= nil
	end
	local ragdoll = combat:Attr("Ragdoll")
	local ragdolled = typeof(ragdoll) == "number" and ragdoll > 0
	return stunned or ragdolled
end

function Agent:TryWakeup()
	local now = self:Now()
	if now - (self.wakeAt or 0) < (self.cfg.wakeupCooldown or 0.5) then
		return false
	end
	self.wakeAt = now
	if self.ctx.combat:JumpRequest() then
		self.ctx.emit("wakeup")
		return true
	end
	return false
end

-- цель уязвима: лежит, станирована или сама в касте — бьём без раздумий
function Agent:TargetExposed(target)
	if not target then
		return false
	end
	if target.ragdolled or target.stunned then
		return true
	end
	if target.casting then
		return true
	end
	-- блок сломан (пробили/оглушили): цель не защищается, вкладываем всё
	if target.blockBroken then
		return true
	end
	return false
end

-- получили урон — отвечаем сразу, а не стоим
function Agent:TryPunish(target, distance)
	local cfg = self.cfg
	if cfg.punishAfterHit == false then
		return false
	end
	if not target or not target.model then
		return false
	end
	local me = self.ctx.perception.self
	if not me.lastDamageAt or me.lastDamageAt <= 0 then
		return false
	end
	if (os.clock() - me.lastDamageAt) > (cfg.punishWindow or 0.9) then
		return false
	end
	local combat = self.ctx.combat
	if (distance or math.huge) > combat:Reach() * 2.6 then
		return false
	end
	local now = self:Now()
	if now - (self.punishAt or 0) < (cfg.punishCooldown or 0.9) then
		return false
	end
	self.punishAt = now

	if self.combo then
		local entry = self.combo:NextSkill(target.model, distance)
		if entry and combat:Skill(entry, target.model, distance) then
			self.ctx.emit("punished", target.model, entry.name)
			return true
		end
	end
	if combat:Melee(target.model, distance) then
		self.ctx.emit("punished", target.model)
		return true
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
	local hitbox = nil
	local telegraph = nil
	pcall(function()
		hitbox = self.ctx.perception:GetIncomingHitbox()
		telegraph = self.ctx.perception:AttackTelegraph(target, target and target.distance)
	end)

	if not (lowHp or enemyCasting or incoming or hitbox or telegraph) then
		return false
	end
	if target and target.distance > (cfg.dodgeRange or 22) and not incoming then
		return false
	end

	local direction = self:DashDirection(target)
	-- дэш-атака/хитбокс: уходим вбок — по прямой назад он всё равно догоняет
	if (telegraph and telegraph.kind == "dash") or hitbox then
		direction = (math.random() < 0.5) and "Left" or "Right"
	end
	local combat = self.ctx.combat
	if not combat:Dash(direction) then
		-- дэш на кулдауне: сбрасываем его (MovementService.ResetDash) и пробуем ещё раз
		if not (combat:ResetDash() and combat:Dash(direction)) then
			return false
		end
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
	local combat = self.ctx.combat
	if combat:Chase("Front", target.model) then
		self.ctx.emit("chaseAttack", target.model)
		return true
	end

	-- рывок на кулдауне: в блок не долбимся — тяжёлый удар или скилл ломает защиту
	local now = self:Now()
	if now - (self.lastM2 or 0) >= (self.cfg.breakBlockCooldown or 0.8) then
		if combat:M2(target.model) then
			self.lastM2 = now
			self.ctx.emit("brokeblock", target.model)
			return true
		end
	end
	if self.combo then
		local entry = self.combo:NextSkill(target.model, distance)
		if entry and combat:Skill(entry, target.model, distance) then
			self.ctx.emit("brokeblock", target.model, entry.name)
			return true
		end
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

-- цель держит каунтер/парирование: m1 в это вкладывать нельзя
function Agent:TargetCountering(target)
	local model = target and target.model
	if not model then
		return false
	end
	local ok, info = pcall(function()
		return model:FindFirstChild("Info")
	end)
	if ok and info then
		for _, state in ipairs({ "Counter", "Parry", "Guard", "Defense", "Countering" }) do
			local okState, child = pcall(function()
				return info:FindFirstChild(state)
			end)
			if okState and child then
				return true
			end
		end
	end
	return false
end

-- цель замахивается: если мы не собираемся каунтерить — отходим, не подставляемся
function Agent:TryAntiBait(target, distance)
	local cfg = self.cfg
	if cfg.antiBait == false then
		return false
	end
	if not target or not target.model then
		return false
	end
	local now = self:Now()
	if now - self.baitAt < (cfg.antiBaitCooldown or 1.4) then
		return false
	end
	local range = cfg.antiBaitRange or 14
	if (distance or math.huge) > range then
		return false
	end
	if not self:IsThreatened(target) then
		return false
	end
	-- цель в блоке — это не приманка, это надо ломать
	if target.blocking then
		return false
	end
	self.baitAt = now
	self:ReleaseBlock()
	local combat = self.ctx.combat
	if combat:Dash("Back") then
		self.ctx.emit("dodgedk", target.model)
		return true
	end
	return false
end

-- Идеальный блок: блок ровно в кадр удара, затем сразу m1 — универсальная чёрная молния.
-- Так игра и делает ЧМ-каунтер: Perfect Block -> атака = чёрная молния.
function Agent:TryPerfectBlock(target, distance)
	local cfg = self.cfg
	if cfg.perfectBlock == false or not target or not target.model then
		return false
	end
	if (distance or math.huge) > (cfg.perfectBlockRange or 7) then
		return false
	end
	local telegraph = nil
	pcall(function()
		telegraph = self.ctx.perception:AttackTelegraph(target, distance)
	end)
	if not self:IsThreatened(target) and not telegraph then
		return false
	end
	-- в кадр удара попадаем только по таймингу; иначе это просто блок
	if telegraph and telegraph.kind ~= "hold" and telegraph.kind ~= "counter" then
		if (telegraph.eta or 0) > (cfg.perfectWindow or 0.18) then
			return false
		end
	end
	if target.blocking then
		return false
	end

	local now = self:Now()
	if now - (self.perfectAt or 0) < (cfg.perfectBlockCooldown or 1.2) then
		return false
	end
	if not self:FacingMe(target) then
		return false
	end

	local combat = self.ctx.combat
	if not combat:Block(true) then
		return false
	end
	self.perfectAt = now
	self.blocking = true
	self.blockUntil = now + 0.16

	local model = target.model
	task.delay(cfg.perfectBlockDelay or 0.09, function()
		pcall(function()
			combat:Block(false)
			if self.blocking then
				self.blocking = false
			end
			self.blockUntil = 0
			-- ответный удар: в игре именно он становится чёрной молнией
			combat:Melee(model, distance)
		end)
	end)
	self.ctx.emit("perfectBlock", model)
	return true
end

-- каунтер: скилл-каунтер в ответ на замах цели, приоритетнее блока
function Agent:TryCounter(target, distance)
	local cfg = self.cfg
	if cfg.counter == false or not self.combo then
		return false
	end
	if not target or not target.model then
		return false
	end
	if (distance or math.huge) > (cfg.counterRange or 9) then
		return false
	end
	local telegraph = nil
	pcall(function()
		telegraph = self.ctx.perception:AttackTelegraph(target, distance)
	end)
	if not self:IsThreatened(target) and not telegraph then
		return false
	end
	if telegraph and (telegraph.kind == "hold" or telegraph.kind == "counter") then
		return false -- он сам держит каунтер: в него не лезем
	end
	local entry = self.combo:Counter(target.model, distance)
	if not entry then
		return false
	end
	local combat = self.ctx.combat
	if not combat:Skill(entry, target.model, distance) then
		return false
	end
	self.combo:MarkCounter()
	self:ReleaseBlock()
	self.ctx.emit("counter", target.model, entry.name)
	return true
end

-- hp-политика: при просевшем hp не меняемся ударами, а лечимся/отходим
function Agent:LowHealth()
	local me = self.ctx.perception and self.ctx.perception.self
	if not me or not me.hpRatio then
		return false
	end
	return me.hpRatio <= (self.cfg.keepHp or 0.3)
end

-- впереди обрыв/пустота: не идём и не бьём в пустоту
function Agent:VoidBlocked()
	local brain = self.ctx.brain
	if brain and brain.voidBlocked then
		return true
	end
	return false
end

-- враг ударил в наш блок: у него двойной endlag — это окно на наказание
function Agent:TrackBlockPunish(target, distance)
	if not target or not target.model then
		return
	end
	local combat = self.ctx.combat
	local stamp = target.model:GetAttribute("LastM1")
	if typeof(stamp) ~= "number" then
		return
	end
	local prev = self.enemyM1Stamp
	self.enemyM1Stamp = stamp
	if prev == nil or stamp == prev then
		return
	end
	local info = combat:Info()
	local blocked = self.blocking or (info and info:FindFirstChild("Block") ~= nil)
	if not blocked then
		return
	end
	self.punishUntil = self:Now() + (self.cfg.punishAfterBlock or 0.55)
	self.ctx.emit("blockPunish", target.model)
end

-- наказание в окне: блок отпускаем и сразу бьём
function Agent:TryBlockPunish(target, distance)
	local untilTime = self.punishUntil or 0
	if untilTime <= 0 or self:Now() > untilTime then
		return false
	end
	if not target or not target.model then
		return false
	end
	if (distance or math.huge) > self.ctx.combat:Reach() * 1.6 then
		return false
	end
	if self.blocking then
		self:ReleaseBlock()
	end
	self.punishUntil = 0
	local combat = self.ctx.combat
	if self.combo then
		local entry = self.combo:NextSkill(target.model, distance)
		if entry and combat:Skill(entry, target.model, distance) then
			return true
		end
	end
	return combat:Melee(target.model, distance)
end

-- цель теряет hp — значит наши удары проходят; нет — предупреждаем один раз
function Agent:TrackDamage(target)
	local combat = self.ctx.combat
	if not combat or not target or type(target.hpRatio) ~= "number" then
		return
	end
	local now = self:Now()
	local prev = self.targetHpSeen
	if prev and target.hpRatio < prev - 0.001 then
		combat:MarkDamage()
		self.targetHpSeen = target.hpRatio
		return
	end
	self.targetHpSeen = target.hpRatio

	local sinceDamage = now - (combat.lastDamageAt or 0)
	if combat:AttacksSinceDamage() >= (self.cfg.noDamageAttacks or 18)
		and sinceDamage >= (self.cfg.noDamageWindow or 10) then
		if not self.warnedNoDamage then
			self.warnedNoDamage = true
			local backend = "remote"
			pcall(function()
				backend = self.ctx.input:BackendName()
			end)
			local message = ("[pathfind] %d атак без урона. Ввод: %s. "):format(combat:AttacksSinceDamage(), tostring(backend))
				.. "Если ввод remote — экзекьютор не даёт клики/клавиши, удары не проходят. Запусти Dumper.lua"
			if type(warn) == "function" then
				warn(message)
			elseif type(print) == "function" then
				print(message)
			end
		end
		self.noDamageAt = now
	end
end

-- телеграф с кэшем на кадр: не дёргаем аниматор по 10 раз за тик
function Agent:Telegraph(target, distance)
	local now = self:Now()
	local cached = self.telegraph
	if cached and now - cached.at < 0.05 then
		return cached.data
	end
	local data = nil
	pcall(function()
		data = self.ctx.perception:AttackTelegraph(target, distance)
	end)
	self.telegraph = { at = now, data = data }
	return data
end

-- НЕЙТРАЛ: не идём в лоб. Держим дистанцию, кружим, расходимся от замахов, идём вперёд только на наказание.
function Agent:NeutralMove(target, distance, dt)
	local cfg = self.cfg
	local motor = self.ctx.motor
	local combat = self.ctx.combat
	if not motor or not combat or not target or not target.root then
		return false
	end
	local myRoot = motor.root
	if not myRoot then
		return false
	end
	local now = self:Now()
	local reach = combat:Reach()
	local gap = tonumber(distance) or tonumber(target.distance) or math.huge
	local toTarget = flat(target.root.Position - myRoot.Position)
	if toTarget.Magnitude < 0.1 then
		return false
	end
	toTarget = toTarget.Unit

	-- окно наказания / цель в стане или касте — только тогда идём вперёд
	if (self.punishUntil or 0) > now or self:TargetExposed(target) then
		motor:SetMove(toTarget, gap > reach * 2)
		self.moveMode = "punish"
		return true
	end

	-- свой hp на дне: разрываем дистанцию и лечимся, а не размениваемся
	if combat:Health() <= (cfg.kiteHp or 0.3) then
		local side = Vector3.new(-toTarget.Z, 0, toTarget.X) * (self.orbitSign or 1)
		motor:SetMove(-toTarget + side * 0.6, false)
		self.moveMode = "kite"
		return true
	end

	-- в зоне своего удара: короткий шаг в цель (не стоим и не пятимся)
	if gap <= reach * 0.9 then
		motor:SetMove(toTarget * 0.6, false)
		self.moveMode = "close"
		return true
	end

	-- цель замахивается и достаёт: расходимся вбок, а не отступаем спиной
	local telegraph = self:Telegraph(target, gap)
	if telegraph and (telegraph.kind == "rush" or telegraph.kind == "far" or telegraph.kind == "grab") then
		local side = Vector3.new(-toTarget.Z, 0, toTarget.X) * (self.orbitSign or 1)
		motor:SetMove(side - toTarget * 0.35, false)
		self.moveMode = "slip"
		return true
	end

	-- далеко: догоняем
	if gap > (cfg.chaseGap or 12) + 4 then
		motor:SetMove(toTarget, true)
		self.moveMode = "chase"
		return true
	end

	-- нейтрал: кружим вокруг цели на своей дистанции, направление меняем
	if now > (self.orbitFlipAt or 0) then
		self.orbitSign = (math.random() < 0.5) and 1 or -1
		self.orbitFlipAt = now + (cfg.orbitFlip or 1.0) + math.random() * (cfg.orbitFlipJitter or 0.8)
	end
	local desired = math.clamp(cfg.orbitDistance or (reach * 1.6), reach, cfg.orbitMax or 12)
	local tangent = Vector3.new(-toTarget.Z, 0, toTarget.X) * (self.orbitSign or 1)
	local radial = toTarget * math.clamp((gap - desired) * 0.6, -1, 1)
	motor:SetMove(tangent + radial, false)
	self.moveMode = "orbit"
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

	-- держим скилл только пока игра реально держит флаг
	pcall(function()
		combat:UpdateHold()
	end)

	self:TrackDamage(target)
	self:TrackBlockPunish(target, distance)

	if self:TryBlockPunish(target, distance) then
		return
	end

	-- нас станят/уронили: сначала выход, а не «стоим и думаем»
	if self:SelfDisabled() then
		-- рэгдолл-кансел не тратим на отход: по механике JJS дэш в врага + m1 даёт размен
		if self.cfg.ragdollCancelIntoEnemy ~= false and target and target.model
			and (distance or 99) <= (self.cfg.cancelRange or 20) then
			if self.ctx.combat:Dash("Front") then
				self.ctx.emit("ragdollCancel", target.model)
				return
			end
		end
		self:TryWakeup()
		if self:TryDodge(target) then
			return
		end
		return
	end

	if not combat:CanAct() then
		return
	end

	-- тип атаки из анимаций: от захвата и снаряда уходим дэшем, от рывка — блок/каунтер
	local telegraph = self:Telegraph(target, distance)
	if telegraph and (telegraph.kind == "grab" or telegraph.kind == "far") then
		if self:TryDodge(target) then
			return
		end
	end

	-- защита только когда реально бьют: каунтер -> идеальный блок -> блок -> дэш
	if self:combat_threatened(target, distance) then
		if self:TryCounter(target, distance) then
			return
		end
		if self:TryPerfectBlock(target, distance) then
			return
		end
		if self:TryBlock(target) then
			return
		end
		if self:TryDodge(target) then
			return
		end
		if self:TryAntiBait(target, distance) then
			return
		end
	end

	-- цель в стойке каунтера: не лезем в m1, ждём окно
	if self:TargetCountering(target) and not self:LowHealth() then
		local combatNow = self.ctx.combat
		if combatNow and combatNow:IsHolding() then
			combatNow:ReleaseHold()
		end
		if (distance or 0) < (self.cfg.breakBlockRange or 16) then
			if self:TryBreakBlock(target, distance) then
				return
			end
			if self:TryDodge(target) then
				return
			end
		end
		-- сорвать стойку нечем — не замираем, продолжаем давить скиллами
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

	-- по нам попали: отвечаем сразу (скилл, иначе m1), не стоим и не думаем
	if self:TryPunish(target, distance) then
		return
	end

	-- цель лежит/станирована/в касте: самое время вложить урон
	if self:TargetExposed(target) then
		if distance > combat:Reach() and distance <= (self.cfg.exposedChaseRange or 18)
			and combat:Chase("Front", target.model) then
			self.ctx.emit("chaseAttack", target.model)
			return
		end
		if self.combo and self.combo:Update(target, distance, dt) then
			return
		end
		if combat:Melee(target.model, distance) then
			return
		end
	end

	if self.summonFor ~= target.model then
		self.summonFor = target.model
		combat.summonTries = 0
	end

	if self:ShouldSummon(target, distance) and combat:Summon() then
		self.ctx.emit("summoned", target.model)
		return
	end

	-- ульта: цель уже потрёпана ИЛИ мы проигрываем по hp
	local enemyHp = target.hpRatio
	local myHp = combat:Health()
	local ultNow = (enemyHp and enemyHp <= (self.cfg.ultimateHp or 0.5))
		or (myHp > 0 and myHp <= (self.cfg.ultimateLosingHp or 0.4))
	if self.cfg.useUltimate ~= false and ultNow then
		if combat:Ultimate(target.model) then
			self.ctx.emit("ultimate", target.model)
			return
		end
		-- у героя может не быть Ultimate — тогда домейн
		if combat:DomainUltimate(target.model) then
			self.ctx.emit("domain", target.model)
			return
		end
	end

	if self:TryBreakBlock(target, distance) then
		return
	end

	local reach = combat:Reach()
	if distance > reach then
		-- сначала движение: кружение/дистанция/расход от замаха
		self:NeutralMove(target, distance, dt)
		-- на средней дистанции скиллы достают: бьём ими, а не бежим молча
		if self.combo and self.combo:Pressure(target, distance) then
			return
		end
		if self.combo then
			local entry = self.combo:NextSkill(target.model, distance)
			if entry and combat:Skill(entry, target.model, distance) then
				return
			end
		end
		if distance <= (self.cfg.chaseGap or 12) and combat:Chase("Front", target.model) then
			self.ctx.emit("chaseAttack", target.model)
			return
		end
		return
	end

	if motor then
		motor:ApplySprint(false)
	end

	-- ближний бой: не считаем «застреванием» то, что мы просто стоим в размене
	local navigator = self.ctx.navigator
	if navigator then
		navigator.suppressStuck = (distance or 99) <= (self.cfg.insideRange or 12)
	end

	-- цель неуязвима или держит каунтер: удары только кормят её ответку
	local protectedReason = self:TargetProtected(target)
	if protectedReason then
		if protectedReason ~= "IFrame" and (distance or 0) < (self.cfg.baitRange or 10) then
			-- отходим от каунтера, чтобы он сгорел впустую
			if self.ctx.combat:Dash("Back") then
				self.ctx.emit("backOffCounter", target.model, protectedReason)
				return
			end
		end
		return
	end

	-- впереди обрыв: держим дистанцию и не тратим m1, стреляем скиллами
	if self:VoidBlocked() then
		if self.combo and self.combo:Update(target, distance, dt) then
			return
		end
		return
	end

	-- пробуждение: если включено и hp на дне — это шанс перевернуть бой
	if self.cfg.useAwaken == true and self:LowHealth() then
		if self.ctx.combat:Awaken(target.model) then
			self.ctx.emit("awaken", target.model)
			return
		end
	end

	-- своё hp низкое: сначала хил, потом уже удары
	if self:LowHealth() and self.combo then
		local heal = self.combo:HealSkill(target.model, distance)
		if heal and self.ctx.combat:Skill(heal, target.model, distance) then
			return
		end
	end

	-- вплотную не стоим: держим контакт коротким шагом
	self:NeutralMove(target, distance, dt)

	-- скиллы по готовности: это основной урон, m1 — наполнитель между ними
	if self.combo and self.combo:Pressure(target, distance) then
		return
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
	self.baitAt = 0
	self.retreatAt = 0
	self.perfectAt = 0
	self.punishAt = 0
	self.wakeAt = 0
	self.enemyM1Stamp = nil
	self.punishUntil = 0
	self.targetHpSeen = nil
	self.warnedNoDamage = false
	self.orbitSign = 1
	self.orbitFlipAt = 0
	self.telegraph = nil
	self.moveMode = nil
end

return Agent
