--!nonstrict
-- pathfind: навигация — путь, вейпоинты, застревания

local Util = require(script.Parent.Util)

local Navigator = {}
Navigator.__index = Navigator

local RECOVERY = {
	{ name = "strafe", duration = 0.45 },
	{ name = "jump", duration = 0.35 },
	{ name = "repath", duration = 0.15 },
	{ name = "wander", duration = 0.55 },
	{ name = "rebuild", duration = 0.30 },
	{ name = "giveup", duration = 1.10 },
}

function Navigator.new(ctx)
	local self = setmetatable({}, Navigator)
	self.ctx = ctx
	self.cfg = ctx.config.nav
	self.budget = ctx.util.newBudget(1 / math.max(self.cfg.repathInterval, 0.05), 2)

	self.path = nil
	self._blockedConn = nil

	self.waypoints = {}
	self.index = 0
	self.destination = nil
	self.needReplan = false
	self.computing = false
	self.lastCompute = -math.huge
	self.pathTime = 0
	self.failCount = 0

	self.manual = { dir = Vector3.zero, sprint = false, untilTime = 0 }
	self.sprintWanted = true
	self.arriveCallback = nil

	self.stuck = { level = 0, anchor = nil, timer = 0 }
	self.recovery = { active = false, name = nil, untilTime = 0, dir = Vector3.zero, fired = false }

	self._slideSign = (math.random(0, 1) == 0) and 1 or -1
	self._lastAutoJump = 0
	self._lastPos = nil

	self.stats = {
		computes = 0,
		failures = 0,
		blocked = 0,
		stuckEvents = 0,
		jumps = 0,
		distance = 0,
	}

	self:CreatePath()
	return self
end

-- Путь / агент

function Navigator:CreatePath(overrides)
	local params = {}
	for key, value in pairs(self.cfg.agent) do
		params[key] = value
	end
	if overrides then
		for key, value in pairs(overrides) do
			params[key] = value
		end
	end

	if self._blockedConn then
		self._blockedConn:Disconnect()
		self._blockedConn = nil
	end

	local pathfinding = self.ctx.pathfindingService
	local ok, path = pcall(function()
		return pathfinding:CreatePath(params)
	end)
	if not ok or not path then
		ok, path = pcall(function()
			return pathfinding:CreatePath()
		end)
	end
	if not ok or not path then
		return false
	end

	self.path = path
	self._blockedConn = path.Blocked:Connect(function()
		self.needReplan = true
		self.stats.blocked += 1
	end)
	return true
end

function Navigator:Bind()
	self.waypoints = {}
	self.index = 0
	self.stuck.level = 0
	self.stuck.anchor = nil
	self.stuck.timer = 0
	self.recovery.active = false
	self.manual.untilTime = 0
	self.manual.dir = Vector3.zero
	self.lastCompute = -math.huge
	self.needReplan = false
	self:CreatePath()
end

-- api

function Navigator:SetDestination(position, force)
	if typeof(position) ~= "Vector3" then
		return
	end
	local previous = self.destination
	self.destination = position
	if not previous or force or #self.waypoints == 0 or Util.hDist(previous, position) > self.cfg.repathDistance then
		self.needReplan = true
	end
end

function Navigator:ClearDestination()
	self.destination = nil
	self.waypoints = {}
	self.index = 0
	self.needReplan = false
	self.failCount = 0
	if self.ctx.motor then
		self.ctx.motor:Climb(nil)
	end
end

function Navigator:HasDestination()
	return self.destination ~= nil
end

function Navigator:GetDestination()
	return self.destination
end

function Navigator:SetSprintWanted(value)
	self.sprintWanted = value ~= false
end

function Navigator:OnArrive(callback)
	self.arriveCallback = callback
end

-- Ручное управление на этот тик (используется боевыми состояниями).
-- Нулевое направление = "отпустить управление", а не "стоять 0.35 с".
function Navigator:Manual(direction, sprint)
	local magnitude = direction and direction.Magnitude or 0
	if magnitude > 1e-4 then
		self.manual.dir = direction
		self.manual.sprint = sprint == true
		self.manual.untilTime = Util.now() + 0.35
	else
		self.manual.dir = Vector3.zero
		self.manual.sprint = false
		self.manual.untilTime = 0
	end
end

function Navigator:IsRecovering()
	return self.recovery.active
end

-- Проверки проходимости

function Navigator:CanWalkStraight(fromPos, toPos)
	local world = self.ctx.navWorld
	local delta = toPos - fromPos
	local flat = Vector3.new(delta.X, 0, delta.Z)
	local distance = flat.Magnitude
	if distance < 0.5 then
		return true
	end
	if math.abs(delta.Y) > 7 then
		return false
	end

	local eye = fromPos + Vector3.new(0, 1.6, 0)
	local direction = flat + Vector3.new(0, math.clamp(delta.Y, -3, 1), 0)
	local hit = world:sphere(eye, self.cfg.directPathSkin, direction)
	if hit then
		return false
	end

	-- не идём в пустоту (обрыв/яма)
	local ground = world:ray(toPos + Vector3.new(0, 6, 0), Vector3.new(0, -16, 0))
	if not ground then
		return false
	end
	return true
end

-- Шаг навигации (каждый кадр)

function Navigator:Step(dt)
	local motor = self.ctx.motor
	if not motor:IsValid() then
		return
	end
	local position = motor.root.Position
	local now = Util.now()

	if self.manual.untilTime > now then
		self:ExecuteMove(self.manual.dir, self.manual.sprint, dt)
		self:TrackProgress(dt, position)
		return
	end

	if self.recovery.active then
		self:UpdateRecovery(dt, position)
		return
	end

	local destination = self.destination
	if not destination then
		motor:SetMove(Vector3.zero, false)
		return
	end

	local horizontal = Util.hDist(position, destination)
	if horizontal <= self.cfg.arriveDistance then
		motor:SetMove(Vector3.zero, false)
		self.waypoints = {}
		self.index = 0
		self.destination = nil
		local callback = self.arriveCallback
		self.arriveCallback = nil
		if callback then
			task.spawn(callback)
		end
		if self.ctx.emit then
			self.ctx.emit("arrived", destination)
		end
		return
	end

	-- быстрый путь: цель видно — идём напрямую, без навмеша
	if horizontal <= self.cfg.directPathRange and self:CanWalkStraight(position, destination) then
		self.waypoints = {}
		self.index = 0
		self:ExecuteMove(destination - position, self.sprintWanted, dt)
		self:TrackProgress(dt, position)
		return
	end

	local stale = (now - self.pathTime) > self.cfg.pathLifetime
	if (self.needReplan or #self.waypoints == 0 or stale) and not self.computing then
		self:Compute(destination)
	end

	if #self.waypoints == 0 then
		if self.failCount >= 2 then
			self.ctx.motor:SetMove(Vector3.zero, false)
			local now = Util.now()
			if now >= (self.nextFallbackAt or 0) then
				self.nextFallbackAt = now + 1
				self:TryFallback(destination)
			end
			if self.failCount >= 6 then
				self.failCount = 0
				self:ClearDestination()
				if self.ctx.emit then
					self.ctx.emit("noPath", destination)
				end
			end
			return
		end

		self:ExecuteMove(destination - position, self.sprintWanted, dt)
		self:TrackProgress(dt, position)
		return
	end

	self:FollowWaypoints(dt, position)
end

function Navigator:FollowWaypoints(dt, position)
	local waypoints = self.waypoints
	local count = #waypoints
	local index = math.clamp(self.index > 0 and self.index or 1, 1, count)
	local waypoint = waypoints[index]
	local advanced = 0

	while waypoint and advanced < 4 do
		local reached = Util.hDist(position, waypoint.Position) <= self.cfg.waypointReached
		if not reached and index < count then
			local nextWaypoint = waypoints[index + 1]
			local segment = Util.flatUnit(nextWaypoint.Position - waypoint.Position)
			if segment.Magnitude > 0.01 then
				local toUs = Util.flatUnit(position - waypoint.Position)
				if toUs:Dot(segment) > 0.8 and Util.hDist(position, waypoint.Position) < 7 then
					reached = true
				end
			end
		end
		if not reached then
			break
		end
		index += 1
		advanced += 1
		waypoint = waypoints[index]
	end

	-- пропускаем промежуточные вейпоинты, если до следующего видно напрямую
	local skips = 0
	while waypoint and index < count and skips < 3 do
		local nextWaypoint = waypoints[index + 1]
		local plainNext = nextWaypoint.Action == Enum.PathWaypointAction.Walk and (nextWaypoint.Label == nil or nextWaypoint.Label == "")
		if not plainNext then
			break
		end
		if Util.hDist(position, nextWaypoint.Position) > 45 then
			break
		end
		if self:CanWalkStraight(position + Vector3.new(0, 0.4, 0), nextWaypoint.Position + Vector3.new(0, 0.4, 0)) then
			index += 1
			waypoint = waypoints[index]
			skips += 1
		else
			break
		end
	end

	self.index = index
	if not waypoint then
		self.waypoints = {}
		self.index = 0
		return
	end

	local distance = Util.hDist(position, waypoint.Position)

	-- climb-вейпоинтов в роблоксе нет: лестница приходит как Custom
	if waypoint.Action == Enum.PathWaypointAction.Custom then
		local motor = self.ctx.motor
		motor:Climb(waypoint.Position - position)
		self:TrackProgress(dt, position)
		return
	end
	self.ctx.motor:Climb(nil)

	if waypoint.Action == Enum.PathWaypointAction.Jump and distance < 4.5 then
		if self.ctx.motor:Jump() then
			self.stats.jumps += 1
		end
	elseif self.cfg.autoStepUp and distance < 3 then
		local direction = Util.flatUnit(waypoint.Position - position)
		if direction.Magnitude > 0.01 then
			self:TryAutoJump(direction)
		end
	end

	self:ExecuteMove(waypoint.Position - position, self.sprintWanted, dt)
	self:TrackProgress(dt, position)
end

-- Движение с объездом стен

function Navigator:ExecuteMove(direction, sprint, dt)
	local motor = self.ctx.motor
	local world = self.ctx.navWorld
	local position = motor.root.Position

	local forward, magnitude = Util.flatUnit(direction)
	if magnitude < 1e-4 then
		motor:SetMove(Vector3.zero, false)
		return
	end

	local probe = position + Vector3.new(0, 1.4, 0)
	local hit = world:sphere(probe, 1.05, forward * 2.8)
	if hit then
		local normal = Util.flatUnit(hit.Normal)
		local tangent = forward - normal * forward:Dot(normal)
		if tangent.Magnitude < 0.05 then
			tangent = Vector3.new(-forward.Z, 0, forward.X) * self._slideSign
		end
		forward = Util.flatUnit(tangent)
		self:TryAutoJump(forward)
	end

	motor:SetMove(forward, sprint)
end

function Navigator:TryAutoJump(direction)
	if not self.cfg.autoStepUp then
		return
	end
	local now = Util.now()
	if (now - self._lastAutoJump) < 0.5 then
		return
	end
	local motor = self.ctx.motor
	local humanoid = motor.humanoid
	if not humanoid or humanoid.FloorMaterial == Enum.Material.Air then
		return
	end

	local world = self.ctx.navWorld
	local position = motor.root.Position
	local low = world:ray(position + Vector3.new(0, 0.6, 0), direction * 1.9)
	if not low then
		return
	end
	local high = world:ray(position + Vector3.new(0, 3.0, 0), direction * 1.9)
	if high then
		return
	end

	self._lastAutoJump = now
	if motor:Jump() then
		self.stats.jumps += 1
	end
end

-- Застревание и восстановление

function Navigator:TrackProgress(dt, position)
		-- в бою вплотную мы почти не двигаемся: это не «застрял», а норма
	if self.suppressStuck then
		self.stuck.anchor = position
		self.stuck.timer = 0
		self.stuck.level = 0
		return
	end

	local stuck = self.stuck
	if not stuck.anchor then
		stuck.anchor = position
		stuck.timer = 0
		return
	end
	local moved = (position - stuck.anchor).Magnitude
	if moved >= math.max(self.cfg.stuckDistance, 2.5) then
		stuck.anchor = position
		stuck.timer = 0
		stuck.level = math.max(0, stuck.level - 1)
		return
	end
	stuck.timer += dt
	if stuck.timer >= self.cfg.stuckTimeout then
		stuck.anchor = position
		stuck.timer = 0
		self:BeginRecovery()
	end
end

function Navigator:BeginRecovery()
	local stuck = self.stuck
	stuck.level = math.min(stuck.level + 1, #RECOVERY)
	local step = RECOVERY[stuck.level]

	self.recovery.active = true
	self.recovery.name = step.name
	self.recovery.untilTime = Util.now() + step.duration
	self.recovery.dir = Util.flatUnit(Vector3.new(math.random() - 0.5, 0, math.random() - 0.5))
	self.stats.stuckEvents += 1

	if step.name == "repath" then
		self:ForceReplan(false)
	elseif step.name == "rebuild" or step.name == "giveup" then
		self:ForceReplan(true)
		if step.name == "giveup" then
			self.destination = nil
			if self.ctx.emit then
				self.ctx.emit("navigatorGaveUp")
			end
		end
	end

	if self.ctx.emit then
		self.ctx.emit("stuck", step.name, stuck.level)
	end
end

function Navigator:UpdateRecovery(dt, position)
	local now = Util.now()
	if now >= self.recovery.untilTime then
		self.recovery.active = false
		self.recovery.name = nil
		self:ForceReplan(false)
		return
	end

	local motor = self.ctx.motor
	local destination = self.destination
	local name = self.recovery.name

	if name == "strafe" then
		local toDest = destination and Util.flatUnit(destination - position) or self.recovery.dir
		if toDest.Magnitude < 0.01 then
			toDest = self.recovery.dir
		end
		local side = Vector3.new(-toDest.Z, 0, toDest.X) * ((self.stuck.level % 2 == 1) and 1 or -1)
		motor:SetMove(side, false)
	elseif name == "jump" then
		local toDest = destination and Util.flatUnit(destination - position) or self.recovery.dir
		motor:SetMove(toDest, true)
		motor:Jump()
	elseif name == "repath" then
		motor:SetMove(destination and (destination - position) or self.recovery.dir, false)
	elseif name == "wander" then
		motor:SetMove(self.recovery.dir, false)
		-- поворачиваем "взгляд" каждые ~0.2с, чтобы выбраться из угла
		if (now % 0.2) < 0.02 then
			self.recovery.dir = Util.rotateY(self.recovery.dir, math.rad(math.random(-70, 70)))
		end
	elseif name == "rebuild" then
		motor:Stop()
	elseif name == "giveup" then
		motor:SetMove(self.recovery.dir, true)
	end
end

function Navigator:ForceReplan(rebuild)
	self.needReplan = true
	self.lastCompute = -math.huge
	if rebuild then
		if self.stuck.level >= 4 then
			self:CreatePath({ WaypointSpacing = 3, AgentRadius = 1.5 })
		else
			self:CreatePath()
		end
	end
end

-- Пересчёт пути

function Navigator:Compute(destination)
	if self.computing then
		return
	end
	local now = Util.now()
	if (now - self.lastCompute) < self.cfg.repathInterval then
		return
	end
	if not self.budget:take(1) then
		return
	end
	if not self.path then
		return
	end

	local motor = self.ctx.motor
	local startPosition = motor.root and motor.root.Position or destination
	local path = self.path

	self.lastCompute = now
	self.needReplan = false
	self.computing = true

	task.spawn(function()
		local ok, err = pcall(function()
			path:ComputeAsync(startPosition, destination)
			if path.Status == Enum.PathStatus.Success then
				local raw = path:GetWaypoints()
				self.waypoints = self.cfg.smoothing and self:Simplify(raw, startPosition) or raw
				self.index = (#self.waypoints >= 2) and 2 or 1
				self.pathTime = Util.now()
				self.failCount = 0
				self.stats.computes += 1
			else
				self.waypoints = {}
				self.failCount += 1
				self.stats.failures += 1
			end
		end)
		self.computing = false
		if not ok then
			self.failCount += 1
			self.stats.failures += 1
			if self.ctx.config.log then
				warn("[Pathfind] ComputeAsync: " .. tostring(err))
			end
		end
		if self.ctx.emit then
			self.ctx.emit("pathComputed", #self.waypoints)
		end
	end)
end

-- цель недостижима: ищем ближайшую точку, до которой путь есть
function Navigator:TryFallback(destination)
	if self.computing or not self.path then
		return
	end
	local motor = self.ctx.motor
	local startPosition = motor.root and motor.root.Position
	if not startPosition then
		return
	end

	local world = self.ctx.navWorld
	local candidates = {}
	local toUs = Util.flatUnit(startPosition - destination)
	if toUs.Magnitude < 0.05 then
		toUs = Vector3.new(1, 0, 0)
	end
	for _, distance in ipairs({ 4, 8, 14, 22 }) do
		candidates[#candidates + 1] = destination + toUs * distance
	end
	for step = 1, 8 do
		local angle = (step / 8) * math.pi * 2
		local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
		candidates[#candidates + 1] = destination + dir * 8
	end

	self.computing = true
	task.spawn(function()
		local path = self.path
		local found = nil
		for _, point in ipairs(candidates) do
			local ground = world and world:ground(point, 8, 40)
			local target = ground and (ground.Position + Vector3.new(0, 3, 0)) or point
			local ok = pcall(function()
				path:ComputeAsync(startPosition, target)
			end)
			if ok and path.Status == Enum.PathStatus.Success then
				local raw = path:GetWaypoints()
				if #raw >= 2 then
					found = { point = target, waypoints = self.cfg.smoothing and self:Simplify(raw, startPosition) or raw }
					break
				end
			end
		end

		self.computing = false
		if found then
			self.destination = found.point
			self.waypoints = found.waypoints
			self.index = (#self.waypoints >= 2) and 2 or 1
			self.pathTime = Util.now()
			self.failCount = 0
			if self.ctx.emit then
				self.ctx.emit("fallbackPath", found.point)
			end
		end
	end)
end

-- Сглаживание вейпоинтов (string pulling)

function Navigator:Simplify(rawWaypoints, startPosition)
	local result = {}
	local anchor = startPosition
	local count = #rawWaypoints

	local function isSpecial(waypoint)
		return waypoint.Action ~= Enum.PathWaypointAction.Walk
			or (waypoint.Label ~= nil and waypoint.Label ~= "")
	end

	local index = 1
	while index <= count do
		local waypoint = rawWaypoints[index]
		local nextWaypoint = rawWaypoints[index + 1]

		if isSpecial(waypoint) or not nextWaypoint then
			result[#result + 1] = waypoint
			anchor = waypoint.Position
			index += 1
		elseif isSpecial(nextWaypoint) then
			result[#result + 1] = waypoint
			anchor = waypoint.Position
			index += 1
		elseif self:SegmentClear(anchor + Vector3.new(0, 1.6, 0), nextWaypoint.Position + Vector3.new(0, 1.6, 0), 0.9) then
			index += 1 -- этот вейпоинт не нужен
		else
			result[#result + 1] = waypoint
			anchor = waypoint.Position
			index += 1
		end
	end

	return result
end

function Navigator:SegmentClear(fromPos, toPos, radius)
	local world = self.ctx.navWorld
	local delta = toPos - fromPos
	if delta.Magnitude < 0.1 then
		return true
	end
	return world:sphere(fromPos, radius, delta) == nil
end

-- Прочее

function Navigator:GetWaypoints()
	return self.waypoints
end

function Navigator:GetStats()
	local stats = {}
	for key, value in pairs(self.stats) do
		stats[key] = value
	end
	local motor = self.ctx.motor
	stats.distance = motor and motor.stats and motor.stats.distance or 0
	stats.pathLength = #self.waypoints
	stats.index = self.index
	stats.computing = self.computing
	stats.recovering = self.recovery.active and self.recovery.name or false
	return stats
end

function Navigator:Stop()
	self:ClearDestination()
	self.manual.dir = Vector3.zero
	self.manual.untilTime = 0
	self.recovery.active = false
	self.stuck.level = 0
	if self._blockedConn then
		self._blockedConn:Disconnect()
		self._blockedConn = nil
	end
end

return Navigator
