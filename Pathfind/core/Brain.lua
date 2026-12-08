--!nonstrict
-- pathfind: мозг — выбор поведения по полезности

local Util = require(script.Parent.Util)

local Brain = {}
Brain.__index = Brain

local STATES = { "idle", "roam", "chase", "engage", "flee", "guard", "stalk", "path" }

-- таблица поведений (заполняется ниже; на уровне класса, а не инстанса)
Brain.handlers = {}

function Brain.new(ctx)
	local self = setmetatable({}, Brain)
	self.ctx = ctx
	self.full = ctx.config
	self.cfg = ctx.config.brain

	self.mode = self.cfg.mode or "auto"
	self.state = "idle"
	self.stateSince = Util.now()
	self.utilities = {}

	self.strafeSign = (math.random(0, 1) == 0) and 1 or -1
	self.strafeTimer = 0

	self.fleePoint = nil
	self.fleeRefreshAt = 0
	self.fleeUntil = 0
	self.fleeLatch = false

	self.roamPoint = nil
	self.roamWaitTimer = 0
	self.anchor = self.cfg.anchor
	self.goal = nil

	self.installed = true
	return self
end

-- Режим и переходы

function Brain:SetMode(mode)
	if mode == "auto" then
		self.mode = "auto"
		return true
	end
	local valid = false
	for _, name in ipairs(STATES) do
		if name == mode then
			valid = true
			break
		end
	end
	if not valid then
		return false
	end
	self.mode = mode
	self:Transition(mode)
	return true
end

function Brain:GetMode()
	return self.mode
end

-- внешняя точка назначения (клик по земле)
function Brain:SetGoal(position)
	self.goal = position
end

function Brain:GetGoal()
	return self.goal
end

function Brain:Transition(state)
	if state == self.state then
		return
	end
	local previous = self.state
	self.state = state
	self.stateSince = Util.now()
	self.strafeTimer = 0
	self.fleePoint = nil
	self.roamPoint = nil

	if self.ctx.emit then
		self.ctx.emit("stateChanged", state, previous)
	end
end

function Brain:GetState()
	return self.state
end

function Brain:GetStatus()
	return {
		state = self.state,
		mode = self.mode,
		since = Util.now() - self.stateSince,
		utilities = self.utilities,
		fleeLatch = self.fleeLatch,
	}
end

-- Главный тик

function Brain:Update(dt)
	local perception = self.ctx.perception
	perception:Update(dt)

	local me = perception.self
	if not me.alive then
		if self.state ~= "idle" then
			self:Transition("idle")
		end
		return
	end

	self:UpdateFleeLatch()
	local scores = self:Score()
	self.utilities = scores

	local nextState = self:Select(scores)
	if nextState ~= self.state then
		self:Transition(nextState)
	end

	local handler = Brain.handlers[self.state]
	if handler then
		local ok, err = pcall(handler, self, dt)
		if not ok and self.full.log then
			warn("[Pathfind] behaviour error (" .. self.state .. "): " .. tostring(err))
		end
	end
end

function Brain:UpdateFleeLatch()
	local me = self.ctx.perception.self
	local now = Util.now()
	local threats = self.ctx.perception:CountThreats(60)

	if me.hpRatio < self.cfg.fleeHpThreshold and threats > 0 then
		self.fleeUntil = math.max(self.fleeUntil or 0, now + 5)
	end
	if me.hpRatio >= self.cfg.recoverHpThreshold then
		self.fleeUntil = 0
	end
	self.fleeLatch = now < (self.fleeUntil or 0)
end

-- Оценка полезности состояний

function Brain:Score()
	local util = self.ctx.util
	local perception = self.ctx.perception
	local me = perception.self
	local cfg = self.cfg
	local scores = {}

	-- цель выбрана приказом (клик по игроку): только бой, без остальных режимов
	if perception:GetLock() then
		for _, name in ipairs(STATES) do
			scores[name] = 0
		end
		scores.engage = 1
		return scores
	end

	if self.mode ~= "auto" then
		for _, name in ipairs(STATES) do
			scores[name] = 0
		end
		scores[self.mode] = 1
		return scores
	end

	local target = perception:GetTarget()
	local hp = me.hpRatio
	local dps = me.dpsTaken
	local threatRange = self.full.perception.threatRange or 32
	local threats = perception:CountThreats(threatRange)

	-- flee
	local flee = 0
	if hp < cfg.fleeHpThreshold then
		flee += (1 - hp / cfg.fleeHpThreshold) * 1.5
	end
	if dps > 0 then
		flee += util.clamp01(dps / math.max(me.maxHp * 0.22, 1)) * 0.7
	end
	if threats >= 2 then
		flee += (threats - 1) * 0.2
	end
	if self.fleeLatch then
		flee = math.max(flee, 0.85)
	end
	scores.flee = util.clamp01(flee)

	-- engage
	local engage = 0
	if target and target.visible and target.distance <= cfg.engageRange then
		engage = 0.45 + cfg.aggression * 0.5
		engage += (1 - target.hpRatio) * 0.15
		if target.ragdolled or target.stunned then
			engage += 0.15 -- лежит — самое время бить
		end
	end
	if hp < cfg.fleeHpThreshold then
		-- на последних процентах HP драться не хочется даже агрессивному боту
		engage *= 0.35 + 0.65 * util.clamp01(hp / cfg.fleeHpThreshold)
	end
	scores.engage = util.clamp01(engage)

	-- chase
	local chase = 0
	if target then
		chase = 0.3 + cfg.aggression * 0.35
		if not target.visible then
			chase += 0.15
		end
		if target.distance > cfg.engageRange then
			chase += 0.2
		end
	end
	scores.chase = util.clamp01(chase)

	-- stalk
	local stalk = 0
	if target then
		stalk = 0.35 + (1 - cfg.aggression) * 0.3
		if not target.visible then
			stalk += 0.1
		end
	end
	scores.stalk = util.clamp01(stalk)

	-- guard
	local guard = 0
	if self.anchor then
		local fromAnchor = util.hDist(me.position, self.anchor)
		guard = 0.25 + util.clamp01(fromAnchor / 90) * 0.4
		if not target then
			guard += 0.2
		end
	end
	scores.guard = util.clamp01(guard)

	-- roam / idle
	scores.path = 0
	scores.roam = target and 0.2 or 0.55
	scores.idle = target and 0.05 or 0.25

	return scores
end

function Brain:Select(scores)
	-- режим зафиксирован пользователем — никаких гистерезисов
	if self.mode ~= "auto" then
		return self.mode
	end

	local current = self.state
	local currentScore = scores[current] or 0

	local best, bestScore = current, currentScore
	for _, name in ipairs(STATES) do
		local score = scores[name] or 0
		if score > bestScore then
			best, bestScore = name, score
		end
	end

	if best == current then
		return current
	end

	local dwell = Util.now() - self.stateSince
	local required = currentScore + self.cfg.hysteresis
	if bestScore >= required and dwell >= self.cfg.minDwell then
		return best
	end

	return current
end

-- Хелперы управления

-- Локальное движение (без навмеша): направление + спринт + точка взгляда
function Brain:Locomote(direction, sprint, facePoint)
	if self.ctx.navigator:HasDestination() then
		self.ctx.navigator:ClearDestination()
	end
	self.ctx.navigator:Manual(direction, sprint)
	if self.full.motor.faceTarget then
		self.ctx.motor:SetFacing(facePoint)
	else
		self.ctx.motor:SetFacing(nil)
	end
end

-- Движение по навмешу к точке
function Brain:PathTo(point, sprint)
	if typeof(point) ~= "Vector3" then
		return
	end
	self.ctx.navigator:Manual(Vector3.zero, false)
	if not self.full.motor.faceTarget then
		self.ctx.motor:SetFacing(nil)
	end
	if self.ctx.navigator:HasDestination() then
		self.ctx.navigator:SetDestination(point)
	else
		self.ctx.navigator:SetDestination(point, true)
	end
	self.ctx.navigator:SetSprintWanted(sprint ~= false)
end

function Brain:Predict(entity, seconds)
	local root = entity.root
	if not root then
		return entity.lastPos or Vector3.zero
	end
	local velocity = root.AssemblyLinearVelocity
	local flat = Vector3.new(velocity.X, 0, velocity.Z)
	if flat.Magnitude > 60 then
		flat = flat.Unit * 60
	end
	return root.Position + flat * (seconds or 0.3)
end

-- Есть ли впереди пол: обрыв/пропасть/бездна
function Brain:VoidAhead(position, direction)
	local nav = self.full.nav or {}
	if nav.avoidVoid == false then
		return false
	end
	local world = self.ctx.navWorld
	if not world or typeof(position) ~= "Vector3" then
		return false
	end
	local dir = Util.flatUnit(direction)
	if dir.Magnitude < 1e-3 then
		return false
	end

	local depth = nav.voidDepth or 45
	local drop = nav.voidDrop or 18
	local limit = nav.voidProbe or 10
	local step = math.max(limit / 3, 2)

	-- если пола не видно даже под нами, лучам в этом месте верить нельзя:
	-- лучше не блокировать бой, чем стоять столбом
	local under = world:ray(position + Vector3.new(0, 4, 0), Vector3.new(0, -depth, 0))
	if not under then
		return false
	end
	local probe = 0
	while probe < limit do
		probe += step
		local point = position + dir * probe
		local hit = world:ray(point + Vector3.new(0, 4, 0), Vector3.new(0, -depth, 0))
		if not hit then
			return true
		end
		if hit.Position.Y < position.Y - drop then
			return true
		end
	end
	return false
end

-- Лёгкая проверка габаритов точки (дешевле полной капсулы)
function Brain:PointFree(position, radius)
	local world = self.ctx.navWorld
	local floorHit = world:ray(position + Vector3.new(0, 2, 0), Vector3.new(0, -6, 0))
	if not floorHit then
		return nil
	end
	local ground = floorHit.Position
	for _, dir in ipairs(Util.RING8) do
		if world:ray(ground + Vector3.new(0, 1.2, 0), dir * (radius + 0.4)) then
			return nil
		end
	end
	return ground
end

-- Поведения

function Brain.handlers.path(self, dt)
	local goal = self.goal
	if not goal then
		self.ctx.navigator:ClearDestination()
		self.ctx.motor:SetMove(Vector3.zero, false)
		return
	end

	self:PathTo(goal, true)

	-- навигатор очистил цель после прибытия
	if not self.ctx.navigator:HasDestination() then
		self.goal = nil
	end
end

function Brain.handlers.idle(self, dt)
	self.voidBlocked = false
	self.ctx.navigator:ClearDestination()
	self.ctx.motor:SetMove(Vector3.zero, false)
	self.ctx.motor:SetFacing(nil)
end

function Brain.handlers.roam(self, dt)
	local navigator = self.ctx.navigator
	self.roamWaitTimer -= dt

	local needNewPoint = self.roamPoint == nil
		or (not navigator:HasDestination() and self.roamWaitTimer <= 0)

	if needNewPoint then
		local point = self:PickRoamPoint()
		if point then
			self.roamPoint = point
			self:PathTo(point, false)
			self.roamWaitTimer = Util.randomRange(self.cfg.roamWait[1], self.cfg.roamWait[2])
		else
			self.roamWaitTimer = 0.6
		end
	end
end

function Brain:PickRoamPoint()
	local util = self.ctx.util
	local me = self.ctx.perception.self
	local anchor = self.anchor or me.position
	local radius = self.cfg.roamRadius

	for _ = 1, 8 do
		local angle = math.random() * math.pi * 2
		local distance = radius * math.sqrt(math.random())
		local raw = anchor + Vector3.new(math.cos(angle), 0, math.sin(angle)) * distance
		local ground = self:PointFree(raw + Vector3.new(0, 8, 0), 2)
		if ground and util.hDist(ground, me.position) > 6 then
			return ground + Vector3.new(0, 3, 0)
		end
	end
	return nil
end

function Brain.handlers.chase(self, dt)
	local target = self.ctx.perception:GetTarget()
	if not target then
		return
	end

	local predicted = self:Predict(target, 0.3)
	self:PathTo(predicted, true)

	if target.visible and target.distance < 28 then
		self.ctx.motor:SetFacing(target.root.Position)
	end

	-- цель забралась выше — прыгаем
	local me = self.ctx.perception.self
	if target.distance < 14 and (target.root.Position.Y - me.position.Y) > 3.2 then
		self.ctx.motor:Jump()
	end
end

function Brain.handlers.engage(self, dt)
	local cfg = self.cfg
	local perception = self.ctx.perception
	local target = perception:GetTarget()
	if not target then
		return
	end

	local me = perception.self
	local position = me.position

	-- в куполе сначала выходим, потом дерёмся
	local domain = self.ctx.domain
	if domain and self.full.combat and self.full.combat.leaveDomains ~= false then
		local inside = domain:Get()
		if inside then
			local escape = domain:GetEscapePoint()
			if escape then
				self:PathTo(escape, true)
			end
			return
		end
	end

	local targetPos = target.root.Position
	local toTarget, distance = Util.flatUnit(targetPos - position)
	if distance < 1e-3 then
		return
	end

	-- цель за стеной — идём к последней известной точке
	if not target.visible then
		self:PathTo(target.lastPos or targetPos, true)
		return
	end

	-- уклонение от летящего в нас объекта (если включено в config.dodge)
	local projectile = perception:GetIncomingProjectile()
	if projectile then
		local now = Util.now()
		local cooldown = (self.full.dodge and self.full.dodge.cooldown) or 1.2
		if now - (self._lastDodge or 0) > cooldown then
			self._lastDodge = now
			local velocity = projectile.AssemblyLinearVelocity
			local side = Util.flatUnit(Vector3.new(-velocity.Z, 0, velocity.X)) * self.strafeSign
			self:Locomote(side, true, targetPos)
			if math.random() < 0.5 then
				self.ctx.motor:Jump()
			end
			if self.ctx.emit then
				self.ctx.emit("dodged", projectile.Name)
			end
			return
		end
	end

	-- таймер смены направления стрейфа (непредсказуемо, по-человечески)
	self.strafeTimer -= dt
	if self.strafeTimer <= 0 then
		self.strafeTimer = cfg.strafeInterval * Util.randomRange(0.7, 1.4)
		if math.random() < 0.7 then
			self.strafeSign = -self.strafeSign
		end
	end

	local preferred = cfg.preferredRange
	local reach = (self.full.combat and self.full.combat.meleeRange) or preferred

	-- далеко и прямой путь перекрыт: идём навмешем, иначе локальный ход упрётся в стену
	if distance > reach * 2.5 then
		local straight = false
		local okStraight, value = pcall(function()
			return self.ctx.navigator:CanWalkStraight(position, targetPos)
		end)
		straight = okStraight and value == true
		if not straight and not self:VoidAhead(position, toTarget) then
			self:PathTo(targetPos, true)
			return
		end
	end

	local radial = 0
	-- m1 бьёт только в упор: подходим ближе, чем просто "предпочтительная" дистанция
	if distance > reach * 0.95 then
		radial = 1
	elseif distance > reach * 0.7 then
		radial = 0.5 -- держим контакт, иначе кружим на границе и m1 уходит мимо
	elseif distance < math.max(preferred * 0.45, 1.8) then
		radial = -0.3
	end

	-- в контакте не нарезаем круги: бой важнее стрейфа
	local inContact = distance <= reach * 1.05
	local tangent = Vector3.new(-toTarget.Z, 0, toTarget.X) * self.strafeSign
	local tangentWeight = inContact and 0.15 or 0.9
	local move = Util.flatUnit(tangent * tangentWeight + toTarget * radial)
	if move.Magnitude < 0.05 then
		move = toTarget * (radial >= 0 and 1 or -1)
	end

	if not inContact and cfg.jitter > 0 and math.random() < 0.15 then
		move = Util.rotateY(move, math.rad(Util.randomRange(-10, 10)))
	end

	-- бездна: если прямой ход ведёт в пустоту — обходим краем, а не падаем
	self.voidBlocked = false
	if self:VoidAhead(position, move) then
		local side = Util.flatUnit(Vector3.new(-toTarget.Z, 0, toTarget.X)) * self.strafeSign
		local escaped = false
		for _, angle in ipairs({ 55, -55, 100, -100 }) do
			local candidate = Util.flatUnit(Util.rotateY(move, math.rad(angle)))
			if candidate.Magnitude > 0.05 and not self:VoidAhead(position, candidate) then
				move = candidate
				escaped = true
				break
			end
		end
		if not escaped then
			-- отходим от края в сторону центра карты
			if not self:VoidAhead(position, -toTarget) then
				move = -toTarget
			elseif not self:VoidAhead(position, side) then
				move = side
			else
				move = Vector3.zero
			end
			self.voidBlocked = true
		end
	end

	self:Locomote(move, radial > 0.2 and not self.voidBlocked, targetPos)

	-- прыжок-уклонение от случая к случаю (в контакте не прыгаем: удары уходят мимо)
	if not inContact and cfg.jumpiness > 0 and math.random() < cfg.jumpiness * dt * 3 then
		self.ctx.motor:Jump()
	end
end

function Brain.handlers.flee(self, dt)
	local perception = self.ctx.perception
	local me = perception.self
	local threat = perception:GetNearestThreat(70) or perception:GetTarget()
	local now = Util.now()

	local needNewGuide = self.fleePoint == nil
		or now >= self.fleeRefreshAt
		or Util.hDist(me.position, self.fleePoint) < 4

	if needNewGuide then
		self.fleePoint = self:FindFleePoint(threat and threat.root.Position or nil)
		self.fleeRefreshAt = now + self.cfg.fleeRefresh
	end

	if self.fleePoint then
		self:PathTo(self.fleePoint, true)
	else
		local away
		if threat then
			away = Util.flatUnit(me.position - threat.root.Position)
		else
			away = Util.flatUnit(Vector3.new(math.random() - 0.5, 0, math.random() - 0.5))
		end
		if away.Magnitude < 0.05 then
			away = Vector3.new(1, 0, 0)
		end
		self:Locomote(away, true, nil)
	end
end

function Brain:FindFleePoint(threatPosition)
	local util = self.ctx.util
	local me = self.ctx.perception.self
	local origin = me.position
	local best, bestScore = nil, -math.huge

	local directions = 6
	for _, radius in ipairs(self.cfg.fleeRadii) do
		for step = 1, directions do
			local angle = (step / directions) * math.pi * 2 + math.random() * 0.4
			local raw = origin + Vector3.new(math.cos(angle), 0, math.sin(angle)) * radius
			local ground = self:PointFree(raw + Vector3.new(0, 10, 0), 2)
			if ground then
				local point = ground + Vector3.new(0, 3, 0)
				local score = 0

				if threatPosition then
					score += math.min(Util.hDist(point, threatPosition), 140) / 140 * 2.2
					local covered = not self.ctx.navWorld:los(threatPosition + Vector3.new(0, 2, 0), point, 0.4)
					if covered then
						score += 1.4 -- за укрытием
					end
				end

				-- достижимость "по прямой" — дешёвая эвристика
				if self.ctx.navWorld:los(origin + Vector3.new(0, 1.6, 0), point, 0.4) then
					score += 0.4
				end

				score -= radius / 70

				if score > bestScore then
					best, bestScore = point, score
				end
			end
		end
	end

	return best
end

function Brain.handlers.guard(self, dt)
	local util = self.ctx.util
	local me = self.ctx.perception.self
	local anchor = self.anchor or me.position

	local target = self.ctx.perception:GetTarget()
	if target and target.visible and target.distance <= self.cfg.guardRadius then
		Brain.handlers.engage(self, dt)
		return
	end

	if util.hDist(me.position, anchor) > self.cfg.guardRadius * 0.6 then
		self:PathTo(anchor, false)
	else
		self.ctx.navigator:ClearDestination()
		-- мелкое "охраняющее" движение: смотрим по сторонам
		self.ctx.motor:SetMove(Vector3.zero, false)
		self.ctx.motor:SetFacing(nil)
		local yaw = (Util.now() * 0.6) % (math.pi * 2)
		local lookPoint = me.position + Vector3.new(math.cos(yaw), 0, math.sin(yaw)) * 10
		self.ctx.motor:SetFacing(lookPoint)
	end
end

function Brain.handlers.stalk(self, dt)
	local target = self.ctx.perception:GetTarget()
	if not target then
		return
	end
	local me = self.ctx.perception.self
	local distance = Util.hDist(me.position, target.root.Position)

	if distance > self.cfg.stalkRange * 1.35 then
		self:PathTo(self:Predict(target, 0.5), false)
	elseif distance < self.cfg.stalkRange * 0.6 then
		local away = Util.flatUnit(me.position - target.root.Position)
		self:Locomote(away, false, target.root.Position)
	else
		self.ctx.navigator:ClearDestination()
		local toTarget = Util.flatUnit(target.root.Position - me.position)
		local side = Vector3.new(-toTarget.Z, 0, toTarget.X) * self.strafeSign
		self:Locomote(side * 0.6, false, target.root.Position)
	end
end

return Brain
