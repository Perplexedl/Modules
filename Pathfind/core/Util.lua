--!nonstrict
-- pathfind: утилиты — математика, лучи, бюджеты

local Workspace = game:GetService("Workspace")

local Util = {}

Util.RING8 = {
	Vector3.new(1, 0, 0), Vector3.new(-1, 0, 0),
	Vector3.new(0, 0, 1), Vector3.new(0, 0, -1),
	Vector3.new(0.707, 0, 0.707), Vector3.new(-0.707, 0, 0.707),
	Vector3.new(0.707, 0, -0.707), Vector3.new(-0.707, 0, -0.707),
}

Util.UP = Vector3.new(0, 1, 0)

-- Возможности текущего клиента (определяем один раз)

local function canSet(obj, prop, value)
	return (pcall(function()
		obj[prop] = value
	end))
end

Util.CAPS = {
	Spherecast = type(Workspace.Spherecast) == "function",
	Blockcast = type(Workspace.Blockcast) == "function",
	NewFilterAPI = canSet(RaycastParams.new(), "ExcludeInstances", {}),
	OverlapTolerance = canSet(OverlapParams.new(), "Tolerance", 0),
	RayMargin = canSet(RaycastParams.new(), "Margin", 0.05),
	RespectCanCollide = canSet(RaycastParams.new(), "RespectCanCollide", false),
}

-- Безопасные вызовы

function Util.trySet(obj, prop, value)
	return canSet(obj, prop, value)
end

function Util.safe(fn, ...)
	local results = table.pack(pcall(fn, ...))
	if not results[1] then
		return false, results[2]
	end
	return true, table.unpack(results, 2, results.n)
end

function Util.noop() end

-- Математика

function Util.clamp01(x)
	if x ~= x then
		return 0
	end
	if x < 0 then
		return 0
	elseif x > 1 then
		return 1
	end
	return x
end

function Util.clamp(x, a, b)
	if x ~= x then
		return a
	end
	if x < a then
		return a
	elseif x > b then
		return b
	end
	return x
end

function Util.lerp(a, b, t)
	return a + (b - a) * t
end

-- Кадронезависимое сглаживание (экспоненциальный демпфер)
function Util.damp(current, target, lambda, dt)
	return Util.lerp(current, target, 1 - math.exp(-lambda * dt))
end

function Util.flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

function Util.flatUnit(v)
	local f = Vector3.new(v.X, 0, v.Z)
	local m = f.Magnitude
	if m < 1e-4 then
		return Vector3.zero, 0
	end
	return f / m, m
end

function Util.hDist(a, b)
	return (Vector3.new(a.X, 0, a.Z) - Vector3.new(b.X, 0, b.Z)).Magnitude
end

function Util.rotateY(v, radians)
	local c, s = math.cos(radians), math.sin(radians)
	return Vector3.new(v.X * c - v.Z * s, v.Y, v.X * s + v.Z * c)
end

function Util.angleBetweenFlat(a, b)
	local ua = Util.flatUnit(a)
	local ub = Util.flatUnit(b)
	local dot = Util.clamp(ua:Dot(ub), -1, 1)
	return math.acos(dot)
end

function Util.sign(x)
	return x >= 0 and 1 or -1
end

function Util.randomRange(a, b)
	return a + math.random() * (b - a)
end

function Util.round(x, step)
	step = step or 1
	return math.floor(x / step + 0.5) * step
end

-- Время / бюджеты / сглаживание значений

function Util.now()
	return os.clock()
end

-- Токен-бакет: ограничивает частоту дорогих операций (репасинг и т.п.)
function Util.newBudget(perSecond, burst)
	local budget = {
		perSecond = perSecond,
		burst = burst or math.max(1, perSecond),
		tokens = burst or perSecond,
		last = Util.now(),
	}
	function budget:take(cost)
		local t = Util.now()
		local dt = t - self.last
		self.last = t
		self.tokens = math.min(self.burst, self.tokens + dt * self.perSecond)
		cost = cost or 1
		if self.tokens >= cost then
			self.tokens -= cost
			return true
		end
		return false
	end
	function budget:reset()
		self.tokens = self.burst
		self.last = Util.now()
	end
	return budget
end

function Util.newEma(alpha)
	return { value = nil, alpha = alpha or 0.2 }
end

function Util.pushEma(ema, sample)
	if ema.value == nil then
		ema.value = sample
	else
		ema.value = ema.value + (sample - ema.value) * ema.alpha
	end
	return ema.value
end

-- Скользящее окно (для замера полученного урона DPS и т.п.)
function Util.newWindow(seconds, capacity)
	return { seconds = seconds or 3, items = {}, capacity = capacity or 64 }
end

function Util.pushWindow(win, value)
	local t = Util.now()
	local items = win.items
	items[#items + 1] = { t = t, v = value }
	local cutoff = t - win.seconds
	local i = 1
	while i <= #items and items[i].t < cutoff do
		i += 1
	end
	if i > 1 then
		table.move(items, i, #items, 1)
		for k = #items - i + 2, #items do
			items[k] = nil
		end
	end
	if #items > win.capacity then
		table.move(items, #items - win.capacity + 1, #items, 1)
		for k = win.capacity + 1, #items do
			items[k] = nil
		end
	end
end

function Util.windowSum(win)
	local sum = 0
	for _, item in ipairs(win.items) do
		sum += item.v
	end
	return sum
end

-- Пространственные запросы

local World = {}
World.__index = World

-- newWorld{ include = {workspace.Map}, exclude = {character}, ignoreWater = true }
function Util.newWorld(opts)
	opts = opts or {}
	local self = setmetatable({}, World)

	self.rayParams = RaycastParams.new()
	self.rayParams.IgnoreWater = opts.ignoreWater ~= false
	if Util.CAPS.RespectCanCollide and opts.respectCanCollide then
		Util.trySet(self.rayParams, "RespectCanCollide", true)
	end
	self.overlapParams = OverlapParams.new()
	if Util.CAPS.OverlapTolerance then
		Util.trySet(self.overlapParams, "Tolerance", 0.01)
	end

	self.include = opts.include
	self.exclude = opts.exclude
	self:setFilter(self.include, self.exclude)
	return self
end

function World:setFilter(include, exclude)
	self.include = include
	self.exclude = exclude
	local p = self.rayParams

	if Util.CAPS.NewFilterAPI then
		Util.trySet(p, "IncludeInstances", include)
		Util.trySet(p, "ExcludeInstances", exclude)
		Util.trySet(self.overlapParams, "IncludeInstances", include)
		Util.trySet(self.overlapParams, "ExcludeInstances", exclude)
		self.usingNewAPI = true
		return
	end

	local useInclude = include ~= nil and #include > 0
	p.FilterType = useInclude and Enum.RaycastFilterType.Include or Enum.RaycastFilterType.Exclude
	p.FilterDescendantsInstances = useInclude and include or (exclude or {})
	self.usingNewAPI = false
end

function World:setExclude(exclude)
	self:setFilter(self.include, exclude)
end

function World:ray(origin, direction)
	if direction.Magnitude < 1e-4 then
		return nil
	end
	return Workspace:Raycast(origin, direction, self.rayParams)
end

-- Толстый луч. Показывает новый Spherecast, но деградирует до Raycast+Margin
-- и, в крайнем случае, до обычного луча.
function World:sphere(origin, radius, direction)
	if direction.Magnitude < 1e-4 then
		return nil
	end
	if Util.CAPS.Spherecast and radius > 0.01 then
		local ok, result = pcall(function()
			return Workspace:Spherecast(origin, radius, direction, self.rayParams)
		end)
		if ok then
			return result
		end
	end
	if Util.CAPS.RayMargin and radius > 0.01 then
		local previous = self.rayParams.Margin
		self.rayParams.Margin = math.min(radius, 0.05)
		local result = Workspace:Raycast(origin, direction, self.rayParams)
		self.rayParams.Margin = previous
		return result
	end
	return Workspace:Raycast(origin, direction, self.rayParams)
end

function World:los(fromPos, toPos, skin)
	local delta = toPos - fromPos
	if delta.Magnitude < 1e-3 then
		return true, nil
	end
	local hit = self:sphere(fromPos, skin or 0.2, delta)
	return hit == nil, hit
end

function World:firstHit(fromPos, toPos)
	return self:ray(fromPos, toPos - fromPos)
end

-- Поиск пола под точкой (для снаппинга точек навигации)
function World:ground(pos, upOffset, downDistance)
	local origin = pos + Vector3.new(0, upOffset or 6, 0)
	return self:ray(origin, Vector3.new(0, -(downDistance or 20), 0))
end

-- Свободен ли "капсульный" объём (примерно габарит персонажа)
function World:capsuleFree(pos, radius, height)
	local up = Vector3.new(0, 1, 0)
	local footY = pos.Y - (height * 0.5 - 1)

	local floorHit = self:ray(Vector3.new(pos.X, footY + 1, pos.Z), Vector3.new(0, -3.5, 0))
	if not floorHit then
		return false, "nofloor"
	end

	local ring = Util.RING8
	for i = 1, #ring do
		local dir = ring[i]
		for _, h in ipairs({ 1, height * 0.6 }) do
			local hit = self:ray(Vector3.new(pos.X, footY + h, pos.Z), dir * (radius + 0.25))
			if hit then
				return false, "wall"
			end
		end
	end

	local headHit = self:ray(Vector3.new(pos.X, footY + 1, pos.Z), up * (height + 0.4))
	if headHit then
		return false, "low"
	end

	return true
end

-- Объёмные запросы (новый OverlapParams с Tolerance / RespectCanCollide)
function World:overlap(pos, radius, maxParts)
	Util.trySet(self.overlapParams, "MaxParts", maxParts or 0)
	return Workspace:GetPartBoundsInRadius(pos, radius, self.overlapParams)
end

-- Разное

function Util.findFirstDescendant(parent, className)
	for _, child in ipairs(parent:GetDescendants()) do
		if child:IsA(className) then
			return child
		end
	end
	return nil
end

function Util.formatDuration(seconds)
	seconds = math.max(0, math.floor(seconds or 0))
	local m = math.floor(seconds / 60)
	local s = seconds % 60
	return string.format("%d:%02d", m, s)
end

function Util.vecToStr(v)
	return string.format("(%.1f, %.1f, %.1f)", v.X, v.Y, v.Z)
end

return Util
