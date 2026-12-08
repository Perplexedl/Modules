-- pathfind 1.13.0
-- одиночная сборка из Pathfind/*.lua, собирается tools/build.py

local __modules = {}
local __cache = {}

local function __req(name)
	local cached = __cache[name]
	if cached ~= nil then
		return cached
	end
	local factory = __modules[name]
	if not factory then
		error("pathfind: нет модуля " .. tostring(name), 2)
	end
	local result = factory()
	if result == nil then
		result = true
	end
	__cache[name] = result
	return result
end

__modules["core.Util"] = function()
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
end

__modules["core.Config"] = function()
    --!nonstrict
    -- pathfind: настройки

    local Config = {}

    Config.VERSION = "1.13.0"
    Config.NAME = "Pathfind"

    Config.DEFAULTS = {
    	-- ядро
    	autoStart = true,
    	brainHz = 15, -- частота "мышления" (utility AI), Гц
    	navHz = 60, -- частота управления телом, Гц
    	controlMode = "humanoid", -- "humanoid" (Humanoid:Move) | "none"
    	disablePlayerControls = false, -- не трогаем управление игрока: ходить можно самому
    	log = true,

    	-- тело (Motor)
    	motor = {
    		jumpEnabled = true,
    		jumpCooldown = 0.55,
    		sprintEnabled = true,
    		-- не трогаем WalkSpeed, если в игре есть свой контроллер движения:
    		-- он всё равно перезапишет значение каждый кадр.
    		setWalkSpeed = false,
    		baseWalkSpeed = 16,
    		sprintMultiplier = 1.35,
    		sprintAttribute = "Sprint", -- атрибут, который читает родной контроллер игры
    		faceTarget = true, -- стрейф с разворотом на цель (AutoRotate = false)
    		velocityFallback = true, -- если игра держит персонажа на месте, толкаем телом
    		cameraFollow = true, -- доворачиваем камеру по ходу движения, иначе игра не даёт спринт
    		cameraFollowLambda = 7,
    		cameraAlignDot = 0.9,
    		faceLambda = 14, -- скорость доворота корпуса
    	},

    	-- восприятие (Perception)
    	perception = {
    		maxTrackingRange = 220, -- дальше — не считаем целью
    		losRange = 190, -- дальше — не проверяем линию видимости
    		scanInterval = 0.1, -- как часто пересканировать мир
    		forgetTime = 5, -- сколько помним цель после потери видимости
    		targetStickiness = 0.18, -- бонус текущей цели (меньше "дёрганья")
    		ignoreTeam = true,
    		ignoreFriends = true,
    		ignoreNames = {}, -- {"Guard", "Dummy"}
    		ignoreAttributes = { "HidePlayer", "NoTarget", "Spectate", "Invulnerable" },
    		threatRange = 32, -- радиус, в котором враг считается угрозой
    		-- необязательно: своя функция фильтра (model) -> true, если это враг
    		isEnemy = nil :: ((any) -> boolean)?,
    	},

    	-- навигация (Navigator)
    	nav = {
    		agent = {
    			AgentRadius = 2,
    			AgentHeight = 5,
    			AgentCanJump = true,
    			AgentCanClimb = true,
    			WaypointSpacing = 6,
    			Costs = {
    				Water = 25,
    				CrackedLava = 400,
    				Mud = 8,
    				DangerZone = math.huge,
    			},
    		},
    		repathInterval = 0.35, -- минимальный интервал между ComputeAsync
    		repathDistance = 6, -- цель сместилась -> пересчёт
    		pathLifetime = 6, -- через сколько секунд путь устаревает
    		waypointReached = 2.2, -- порог "дошёл до вейпоинта"
    		arriveDistance = 3, -- порог "дошёл до цели"
    		directPathRange = 60, -- в этом радиусе при прямой видимости идём без навмеша
    		directPathSkin = 0.9, -- радиус shapecast для проверки прямой
    		smoothing = true, -- string-pulling вейпоинтов
    		autoStepUp = true, -- прыжок на ступеньки/бордюры
    		autoJumpLedges = true,
    		stuckTimeout = 1.0, -- сколько секунд "тупим" до реакции
    		stuckDistance = 1.1, -- минимальный прогресс за stuckTimeout
    		recoveries = true,
    		-- бездна/пропасти: не идём и не дэшимся в пустоту
    		avoidVoid = true,
    		voidDepth = 45, -- на сколько прощупываем пол вниз
    		voidDrop = 18, -- пол ниже нас на столько — считаем обрывом
    		voidProbe = 10, -- на сколько вперёд смотрим
    		debug = false,
    	},

    	-- мозг / поведение (brain)
    	brain = {
    		mode = "idle", -- по умолчанию ждём приказ: "idle" | "path" | "engage" | "auto" | ...
    		aggression = 0.6, -- 0..1
    		preferredRange = 4.5, -- держимся вплотную: m1 бьёт только в упор
    		engageRange = 55, -- ближе этого — можно драться
    		fleeHpThreshold = 0.32, -- ниже этого HP думаем об отступлении
    		criticalHpThreshold = 0.15,
    		recoverHpThreshold = 0.55, -- вышли из flee только после восстановления HP
    		fleeRadii = { 18, 30, 46 },
    		fleeRefresh = 0.8,
    		roamRadius = 45,
    		roamWait = { 0.4, 2.2 }, -- паузы между точками патруля
    		stalkRange = 26,
    		guardRadius = 40,
    		anchor = nil, -- Vector3 — точка "дома" (по умолчанию спавн)
    		hysteresis = 0.08, -- насколько новое состояние должно быть лучше текущего
    		minDwell = 0.55, -- минимум секунд в состоянии
    		reactionTime = 0.22, -- "человеческая" задержка реакции на новую цель
    		strafeInterval = 0.9,
    		jitter = 0.25, -- микродрожание прицела/движения
    		jumpiness = 0.15, -- вероятность случайного прыжка в бою
    	},

    	-- уклонения (необязательно)
    	dodge = {
    		enabled = false, -- включить скан летящих объектов
    		radius = 10, -- радиус обнаружения
    		minSpeed = 45, -- минимальная скорость объекта
    		cooldown = 1.4,
    		scanInterval = 0.15,
    	},

    	-- адаптер игры
    	adapter = "auto", -- "auto" | "generic" | "jjk"
    	-- Имена деревьев карты для лучей/LOS (как в оригинальном контроллере игры)
    	mapInclude = { "Map", "Domains", "Spawns", "Terrain" },
    	-- Каталог ригов-персонажей (если в игре они не в Players)
    	characterFolder = "Characters",

    	-- боевой слой (game/): блок, дэш, скиллы, м1
    	combat = {
    		enabled = true, -- вообще трогать скиллы и удары
    		autoSkills = true, -- использовать всё, что готово (иначе только skillOrder)
    		skillOrder = {}, -- {"Lapse Blue", "Reversal Red"} — приоритет
    		skillRange = 13, -- реальная дистанция каста: 20+ студов — заведомый промах
    		skillCastRange = 13, -- дефолт, если у скилла нет атрибута Range
    		skillMeleeRange = 8, -- ударные скиллы (Smash/Haymaker/Slash) — только вплотную
    		skillFarRange = 16, -- снаряды/волны (Launch/Path/Beam) — с дистанции
    		skillCastRanges = { -- дальность по подсказке скилла (Tip)
    			["target"] = 12,
    			["direction"] = 18,
    			["use again"] = 9,
    			["hold"] = 11,
    			[""] = 13,
    		},
    		retrySkill = true, -- игра не подтвердила скилл — пробуем вторым способом (remote)
    		retryLimit = 2, -- больше двух повторов подряд не делаем
    		skillMethod = "key", -- сначала клавиша: хитбокс считает сама игра, remote — запасной путь
    		directionNudge = true, -- DIRECTION-скиллы летят по последнему движению: шагаем к цели перед кастом
    		aimSnapRange = 32, -- ближе этого прицел ставим мгновенно, а не плавно
    		skillInterval = 0.15, -- пауза между скиллами (скиллы — основной урон, а не добивка)
    		skillCooldown = 0.12, -- общий лок на вызов
    		skillLock = 0.5, -- не спамить тот же скилл
    		meleeRange = 6, -- M1-хитбокс в JJS 8x8x8, реальная доставаемость ~6 студов
    		m1Interval = 0.34, -- пауза между m1 (по атрибуту LastM1)
    		m1Method = "click", -- M1 = клик мышью: remote-вызовы сервер игнорирует
    		m1AimPause = true, -- прицел доворачивается до клика
    		remoteDeadLimit = 6,
    		noDamageAttacks = 18, -- столько атак без урона -> предупреждение про ввод
    		noDamageWindow = 10, -- и не меньше этого времени -- столько неподтверждённых remote-ударов -> remote выключается
    		m1HardInterval = 0.16, -- жёсткий клиентский лимит: атрибут может врать, пулемёта не будет
    		m1SpamLimit = 3, -- столько неподтверждённых ударов подряд -> пауза
    		m1SpamBackoff = 0.9, -- пауза, когда удары не засчитываются
    		m1Recover = 0.9, -- отдых после 5-го удара цепочки (CurrentM1 = 5)
    		m1FaceDot = 0.45, -- насколько надо смотреть в цель
    		m1CheckWindow = 0.35, -- сколько ждём подтверждения удара
    		aimRange = 45, -- в этом радиусе держим камеру на цели
    		aimLambda = 16, -- плавность прицела
    		aimHeight = 1,
    		hitstunWindow = 0.8, -- окно после удара для скилла (true combo)
    		againDelay = 0.33, -- второй ввод (USE AGAIN) — по макросам ЧМ ≈ 300-400 мс
    		thirdDelay = 0.22, -- второе повторное нажатие для USE THRICE
    		-- чёрная молния: скилл-повтор в окно хитстана
    		blackFlash = true,
    		blackFlashChain = 2, -- сколько m1 до попытки (2-3 удара — цель уже в хитстане)
    		blackFlashDelay = 0.35, -- повторный ввод скилла ЧМ: 300-400 мс от первого нажатия
    		blackFlashBack = true, -- в спину ЧМ без кулдауна — можно чаще
    		blackFlashCooldown = 3.5,
    		-- идеальный блок: блок в кадр удара + m1 = ЧМ-каунтер (универсальная механика)
    		perfectBlock = true,
    		perfectBlockRange = 7,
    		perfectBlockDelay = 0.09,
    		perfectBlockCooldown = 1.2,
    		-- каунтеры: ловим замах/атаку цели
    		counter = true,
    		counterRange = 9,
    		counterCooldown = 1.6,
    		-- анти-байт: не лезем в чужой замах/каунтер
    		antiBait = true,
    		antiBaitRange = 14,
    		antiBaitCooldown = 1.4,
    		-- hp-политика
    		healHp = 0.45, -- своё hp ниже — сначала хил/сейв
    		finishHp = 0.25, -- hp цели ниже — добиваем тяжёлым
    		keepHp = 0.42, -- своё hp ниже и у цели больше — играем от защиты
    		baitRange = 10,
    		insideRange = 12,
    		-- нейтрал-гейм: не в лоб, а по дистанции с кружением
    		orbitDistance = 9, -- комфортная дистанция кружения
    		orbitMax = 14, -- дальше этого не отходим (иначе просто догоняем)
    		orbitFlip = 1, -- как часто менять направление кружения
    		orbitFlipJitter = 0.8,
    		kiteHp = 0.3, -- свой hp ниже — разрываем дистанцию и лечимся
    		animRange = 30, -- до какой дистанции читаем анимации врага
    		probeInput = true, -- на старте проверить, доходят ли клавиши/клики до игры
    		probeWait = 0.25, -- сколько ждём ответа InputBegan при пробе ввода -- ближе этого «мы в размене»: детект застревания отключён -- от каунтера цели отходим дэшем в этом радиусе
    		castMax = 1.2, -- сколько секунд Info.InSkill считается настоящим кастом
    		skillCheckWindow = 0.5,
    		evadeMin = 12, -- не тратим дэш, если эвейда мало
    		useSummon = true, -- жать R (Рика) когда есть напарник
    		summonRange = 26,
    		summonMovesets = { "Yuta" }, -- у кого жать R, даже если папки призыва ещё нет
    		summonCooldown = 3,
    	summonTries = 2,
    	summonSettle = 0.6,
    		summonHp = 0.2,
    		m2Interval = 1.6, -- как часто пробуем тяжёлый удар
    		block = true,
    		blockRange = 12,
    		blockHold = 0.4, -- сколько держим блок
    		blockCooldown = 0.55, -- чаще перекрываем удары, иначе между блоками «окно»
    		faceDot = 0.35, -- цель должна смотреть в нашу сторону
    		dodge = true,
    		dodgeRange = 22,
    		dodgeHp = 0.45,
    		dodgeCooldown = 1.1,
    		dashCooldown = 0.35,
    		chaseCooldown = 1.2,
    		breakBlock = true,
    		breakBlockRange = 16,
    		breakBlockCooldown = 0.8, -- тяжёлый удар/скилл в блок, когда рывок на кулдауне
    		chaseGap = 12, -- с этой дистанции догоняем рывком-атакой
    		holdRange = 14,
    		combo = true,
    		comboTime = 4,
    		m1Chain = 4, -- сколько m1 держим до вставки скилла
    		skillDelay = 0.06, -- пауза между скиллами в комбо
    		skillPressure = true, -- жать скиллы по кулдауну, а не только в окне после m1
    		skillPressureGap = 0.25, -- как часто пробуем давление скиллами
    		punishAfterBlock = 0.55, -- заблокировали удар — у врага двойной endlag, бьём в это окно
    		ragdollCancelIntoEnemy = true, -- рэгдолл-кансел не тратим на отход: идём в врага
    		threatRange = 14, -- с этой дистанции следим за замахом врага
    		threatReactMin = 0.16, -- реагируем, если до удара осталось меньше этого (иначе поздно)
    		threatFaceDot = 0.15, -- враг должен смотреть в нашу сторону (его замах про нас)
    		m1Startup = 0.22, -- стартап m1 в JJS 0.16-0.23 с
    		skillHitDelay = 0.14, -- сколько летит хитбокс скилла после каста
    		dashThreatSpeed = 28, -- скорость, с которой дэш врага считаем атакой
    		perfectWindow = 0.18, -- окно идеального блока: до удара не больше этого
    		cancelRange = 20, -- рэгдолл-кансел в врага в этом радиусе
    		hitboxScanInterval = 0.08, -- как часто сканируем летящие хитбоксы
    		hitboxMinSize = 2, -- мелочь за хитбокс не считаем
    		nudgeTime = 0.1, -- шаг в цель перед DIRECTION-скиллом
    		m2Delay = 0.2,
    		useUltimate = true,
    		ultimateHp = 0.5, -- ульта нужна раньше: ждать 30% hp цели бессмысленно
    		ultimateLosingHp = 0.4, -- своё hp ниже — ульта как перелом боя
    		domainCooldown = 45, -- DomainService.Activated
    		useDomain = true,
    		ultimateCooldown = 40,
    		useDownslam = true, -- добивать упавшую цель прыжком и m1
    		downslamDelay = 0.22,
    		downslamCooldown = 2.5,
    		chainMemory = 2, -- сколько секунд верим атрибуту CurrentM1
    		leaveDomains = true, -- выходить из купола
    		holdTime = 1.2, -- сколько держим скилл с tip hold
    		holdMinTime = 0.35, -- раньше этого не отпускаем
    		waitHold = true, -- не бьём в цель, которая держит каунтер (Info.Hold)
    		jumpRequestCooldown = 0.45, -- выход из стана через JumpRequest
    		wakeupCooldown = 0.5,
    		-- 0 = держим цель, пока она жива (конец боя только смерть цели или новая точка/приказ)
    		lockTime = 0,
    		fightToDeath = true, -- не бросаем бой сам: только смерть цели/новая команда/Halt
    		punishAfterHit = true, -- сразу отвечаем, когда по нам попали
    		punishWindow = 0.9, -- сколько секунд после урона считаем это поводом для ответа
    		punishCooldown = 0.9,
    		blockOnChain = true, -- блок, если цель в цепочке m1 рядом (даже без флагов Info)
    		followRange = 120, -- дальше этого цель просто догоняем
    		stopSprintNear = 8, -- в упор не спринтуем, иначе удары мимо
    		zTargetRange = 34, -- Z берёт бой с ближайшим игроком в этом радиусе, даже если клик в землю
    		-- каталог сервисов игры (game/Services.lua)
    		serviceFallback = true, -- подставлять сервис скилла по имени, если нет атрибута Service
    		useAwaken = true, -- <Moveset>Service.Awaken: если remote нет, бот просто напишет в лог
    		awakenHp = 0.35, -- своё hp ниже — пробуждение оправдано
    		awakenCooldown = 60,
    		useResetDash = true, -- сбрасывать кулдаун дэша, когда эвейда мало
    	},

    	-- визуализация
    	visual = {
    		enabled = true,
    		path = true,
    		trail = true,
    		aura = true,
    		focus = true,
    		destination = true,
    		maxSegments = 14,
    		width = 0.45,
    		textureLength = 1.3,
    		textureSpeed = 1.5,
    		trailSamples = 10,
    		pillarHeight = 3.5,
    		texture = "rbxassetid://10822615828",
    		stripeTexture = "rbxassetid://7216855489",
    		dotTexture = "rbxassetid://241876428",
    	},

    	-- отладка / телеметрия
    	debug = {
    		path = false, -- рисовать вейпоинты
    		state = false, -- подпись состояния над головой
    		debugHz = 10,
    	},
    	telemetry = true,
    }

    -- Глубокое слияние: массивы и не-табличные значения заменяются целиком
    local function isDictionary(t)
    	if type(t) ~= "table" then
    		return false
    	end
    	for k in pairs(t) do
    		if type(k) ~= "string" then
    			return false
    		end
    	end
    	return true
    end

    function Config.merge(base, override)
    	local result = {}
    	for k, v in pairs(base) do
    		result[k] = v
    	end
    	if type(override) ~= "table" then
    		return result
    	end
    	for k, v in pairs(override) do
    		if isDictionary(v) and isDictionary(result[k]) then
    			result[k] = Config.merge(result[k], v)
    		else
    			result[k] = v
    		end
    	end
    	return result
    end

    -- Приведение/валидация критичных значений
    function Config.validate(cfg)
    	cfg.brainHz = math.clamp(cfg.brainHz or 15, 1, 60)
    	cfg.navHz = math.clamp(cfg.navHz or 60, 10, 240)
    	cfg.brain.aggression = math.clamp(cfg.brain.aggression or 0.6, 0, 1)
    	cfg.brain.fleeHpThreshold = math.clamp(cfg.brain.fleeHpThreshold or 0.32, 0.01, 0.99)
    	cfg.brain.criticalHpThreshold = math.clamp(cfg.brain.criticalHpThreshold, 0.01, cfg.brain.fleeHpThreshold)
    	cfg.brain.recoverHpThreshold = math.max(cfg.brain.recoverHpThreshold, cfg.brain.fleeHpThreshold)
    	cfg.brain.preferredRange = math.max(cfg.brain.preferredRange or 9, 3)
    	cfg.nav.waypointReached = math.max(cfg.nav.waypointReached or 2.2, 0.8)
    	cfg.nav.stuckTimeout = math.max(cfg.nav.stuckTimeout or 1, 0.25)
    	return cfg
    end

    function Config.new(userConfig)
    	return Config.validate(Config.merge(Config.DEFAULTS, userConfig or {}))
    end

    return Config
end

__modules["core.Motor"] = function()
    --!nonstrict
    -- pathfind: тело персонажа — движение, прыжки, спринт

    local Players = game:GetService("Players")

    local Motor = {}
    Motor.__index = Motor

    local LocalPlayer = Players.LocalPlayer

    local controlsCache = nil
    local controlsDisabled = false

    local function getControls()
    	if controlsCache ~= nil then
    		return controlsCache or nil
    	end
    	local playerScripts = LocalPlayer and LocalPlayer:FindFirstChild("PlayerScripts")
    	local playerModule = playerScripts and playerScripts:FindFirstChild("PlayerModule")
    	if not playerModule then
    		controlsCache = false
    		return nil
    	end
    	local ok, module = pcall(require, playerModule)
    	if not ok then
    		controlsCache = false
    		return nil
    	end
    	local ok2, controls = pcall(function()
    		return module:GetControls()
    	end)
    	controlsCache = (ok2 and controls) and controls or false
    	return controlsCache or nil
    end

    function Motor.new(ctx)
    	local self = setmetatable({}, Motor)
    	self.ctx = ctx
    	self.cfg = ctx.config.motor
    	self.character = nil
    	self.humanoid = nil
    	self.root = nil
    	self.alive = false

    	self.moveDir = Vector3.zero
    	self.wantSprint = false
    	self.sprintActive = false

    	self.lastJump = 0
    	self.lastDash = 0
    	self.jumpCount = 0

    	self.moving = false
    	self.climbDir = nil
    	self.controlsHeld = false
    	self.stalled = false
    	self.stallCount = 0
    	self._stallMoved = 0
    	self._stallTime = 0
    	self.facing = false
    	self.facingPoint = nil
    	self.autoRotateRestore = true

    	self.stats = {
    		jumps = 0,
    		distance = 0,
    	}
    	self._lastPos = nil
    	return self
    end

    -- Привязка к персонажу

    function Motor:Bind(character)
    	self:Unbind()
    	if not character then
    		return false
    	end

    	local humanoid = character:FindFirstChildOfClass("Humanoid")
    	local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
    	if not humanoid then
    		local waited = character:WaitForChild("Humanoid", 5)
    		humanoid = waited
    	end
    	if not humanoid then
    		return false
    	end
    	root = root or humanoid.RootPart

    	self.character = character
    	self.humanoid = humanoid
    	self.root = root
    	self.alive = humanoid.Health > 0
    	self.autoRotateRestore = humanoid.AutoRotate
    	self._lastPos = root and root.Position or nil

    	self._diedConn = humanoid.Died:Connect(function()
    		self.alive = false
    		self.moveDir = Vector3.zero
    		self.wantSprint = false
    		if self.ctx.emit then
    			self.ctx.emit("died")
    		end
    	end)

    	self:SetControlsDisabled(self.ctx.config.disablePlayerControls)
    	return true
    end

    function Motor:Unbind()
    	if self._diedConn then
    		self._diedConn:Disconnect()
    		self._diedConn = nil
    	end
    	if self.humanoid and self.facing then
    		pcall(function()
    			self.humanoid.AutoRotate = true
    		end)
    	end
    	self.facing = false
    	if self.controlsHeld then
    		self:SetControlsDisabled(false)
    		self.controlsHeld = false
    	end
    	self.character = nil
    	self.humanoid = nil
    	self.root = nil
    	self.alive = false
    	self.moveDir = Vector3.zero
    end

    function Motor:IsMoving()
    	return self.moving == true
    end

    function Motor:IsValid()
    	local humanoid = self.humanoid
    	return humanoid ~= nil
    		and humanoid.Parent ~= nil
    		and self.root ~= nil
    		and self.root.Parent ~= nil
    		and humanoid.Health > 0
    end

    -- Управление вводом игрока

    function Motor:SetControlsDisabled(disabled)
    	local controls = getControls()
    	if not controls then
    		return false
    	end
    	if disabled and not controlsDisabled then
    		local ok = pcall(function()
    			controls:Disable()
    		end)
    		controlsDisabled = ok
    		return ok
    	elseif not disabled and controlsDisabled then
    		local ok = pcall(function()
    			controls:Enable()
    		end)
    		controlsDisabled = false
    		return ok
    	end
    	return true
    end

    function Motor:RestoreControls()
    	self:SetControlsDisabled(false)
    end

    -- api управления

    -- direction — мировое направление (масштаб не важен), sprint — bool
    function Motor:SetMove(direction, sprint)
    	if direction and direction.Magnitude > 1e-4 then
    		local flat = Vector3.new(direction.X, 0, direction.Z)
    		-- мелкие векторы считаем нулём: иначе бот мелко дёргается на месте
    		if flat.Magnitude > 0.35 then
    			self.moveDir = flat.Unit
    		else
    			self.moveDir = Vector3.zero
    		end
    	else
    		self.moveDir = Vector3.zero
    	end
    	self.wantSprint = sprint == true
    end

    -- подъём по лестнице: направление не сплющиваем, иначе персонаж не лезет
    function Motor:Climb(direction)
    	if direction and direction.Magnitude > 1e-3 then
    		self.climbDir = direction.Unit
    	else
    		self.climbDir = nil
    	end
    end

    function Motor:IsClimbing()
    	local humanoid = self.humanoid
    	return humanoid ~= nil and humanoid:GetState() == Enum.HumanoidStateType.Climbing
    end

    function Motor:Stop()
    	self.moveDir = Vector3.zero
    	self.wantSprint = false
    	self.moving = false
    	self.climbDir = nil
    	self.stalled = false
    	self._stallMoved = 0
    	self._stallTime = 0
    	if self.controlsHeld then
    		self:SetControlsDisabled(false)
    		self.controlsHeld = false
    	end
    	if self.humanoid then
    		pcall(function()
    			self.humanoid:Move(Vector3.zero, false)
    		end)
    	end
    end

    function Motor:CanJump()
    	if not self.cfg.jumpEnabled or not self:IsValid() then
    		return false
    	end
    	local humanoid = self.humanoid
    	if humanoid.FloorMaterial == Enum.Material.Air then
    		return false
    	end
    	local adapter = self.ctx.adapter
    	if adapter and adapter.CanJump and adapter:CanJump(self.character) == false then
    		return false
    	end
    	return (os.clock() - self.lastJump) >= self.cfg.jumpCooldown
    end

    function Motor:Jump()
    	if not self:CanJump() then
    		return false
    	end
    	self.lastJump = os.clock()
    	self.jumpCount += 1
    	self.stats.jumps += 1
    	local humanoid = self.humanoid
    	humanoid.Jump = true
    	return true
    end

    -- Спринт

    function Motor:ApplySprint(state)
    	if state == self.sprintActive then
    		return
    	end
    	self.sprintActive = state

    	local adapter = self.ctx.adapter
    	local character = self.character
    	local humanoid = self.humanoid
    	if not character or not humanoid then
    		return
    	end

    	if adapter and adapter.SetSprint and adapter:SetSprint(character, state) then
    		return
    	end

    	-- фолбэк: атрибут, который читает родной контроллер игры
    	if self.cfg.sprintAttribute and self.cfg.sprintAttribute ~= "" then
    		local ok = pcall(function()
    			character:SetAttribute(self.cfg.sprintAttribute, state or nil)
    		end)
    		if ok and character:GetAttribute(self.cfg.sprintAttribute) == (state or nil) then
    			return
    		end
    	end

    	if self.cfg.setWalkSpeed then
    		local base = self.cfg.baseWalkSpeed
    		humanoid.WalkSpeed = state and (base * self.cfg.sprintMultiplier) or base
    	end
    end

    -- Разворот корпуса (для стрейфа)

    function Motor:SetFacing(point)
    	if not self:IsValid() then
    		return
    	end
    	if point == nil then
    		if self.facing and self.humanoid then
    			pcall(function()
    				self.humanoid.AutoRotate = self.autoRotateRestore
    			end)
    		end
    		self.facing = false
    		self.facingPoint = nil
    		return
    	end
    	self.facingPoint = point
    	if not self.facing then
    		self.facing = true
    		if self.humanoid then
    			pcall(function()
    				self.humanoid.AutoRotate = false
    			end)
    		end
    	end
    end

    local function rotateTowards(current, target, lambda, dt)
    	local cf = current:Lerp(target, 1 - math.exp(-lambda * dt))
    	return cf
    end

    function Motor:UpdateFacing(dt)
    	if not self.facing or not self.facingPoint or not self:IsValid() then
    		return
    	end
    	local root = self.root
    	local target = self.facingPoint
    	local pos = root.Position
    	local flat, mag = Vector3.new(target.X - pos.X, 0, target.Z - pos.Z), nil
    	mag = flat.Magnitude
    	if mag < 0.4 then
    		return
    	end
    	local desired = CFrame.lookAt(pos, pos + flat)
    	-- сохраняем наклон/физику: интерполируем только поворот вокруг Y
    	local current = root.CFrame
    	local newCF = rotateTowards(current - current.Position, desired - desired.Position, self.cfg.faceLambda, dt)
    	root.CFrame = CFrame.new(current.Position) * newCF
    end

    -- камера: игра считает спринт только когда движение совпадает с взглядом
    function Motor:UpdateCamera(dt)
    	if self.cfg.cameraFollow == false then
    		return
    	end
    	-- камерой управляет боевой прицел — не мешаем
    	if self.aimUntil and os.clock() < self.aimUntil then
    		return
    	end
    	if not self.moving or self.moveDir.Magnitude < 0.1 then
    		return
    	end
    	local camera = workspace.CurrentCamera
    	if not camera then
    		return
    	end

    	local look = camera.CFrame.LookVector
    	local flat = Vector3.new(look.X, 0, look.Z)
    	if flat.Magnitude < 1e-3 then
    		return
    	end
    	if flat.Unit:Dot(self.moveDir) >= (self.cfg.cameraAlignDot or 0.9) then
    		return
    	end

    	local origin = camera.CFrame.Position
    	local desired = CFrame.lookAt(origin, origin + self.moveDir * 10 + Vector3.new(0, -2, 0))
    	local alpha = 1 - math.exp(-(self.cfg.cameraFollowLambda or 7) * (dt or 1 / 60))
    	pcall(function()
    		camera.CFrame = camera.CFrame:Lerp(desired, alpha)
    	end)
    end

    -- Кадровый шаг

    function Motor:Step(dt)
    	self.lastDt = dt
    	if not self:IsValid() then
    		return
    	end
    	local humanoid = self.humanoid
    	local root = self.root

    	local adapter = self.ctx.adapter
    	local canMove = true
    	if adapter and adapter.CanMove then
    		canMove = adapter:CanMove(self.character) ~= false
    	end

    	-- двигаем только пока есть команда: иначе не мешаем игроку ходить самому
    	if canMove and self.climbDir then
    		self:SetControlsDisabled(true)
    		self.controlsHeld = true
    		pcall(function()
    			humanoid:Move(self.climbDir, false)
    		end)
    		self.moving = true
    		self:ApplySprint(false)
    		self:UpdateFacing(dt)
    		return
    	end

    	if canMove then
    		local wants = self.moveDir.Magnitude > 0.01
    		if wants then
    			-- пока бот ведёт персонажа, штатное управление не должно перебивать move
    			if not self.controlsHeld then
    				if self:SetControlsDisabled(true) then
    					self.controlsHeld = true
    				end
    			end

    			-- игра может обнулить скорость или перетереть move: подстраховываемся
    			if self.stalled then
    				if humanoid.WalkSpeed < 1 then
    					pcall(function()
    						humanoid.WalkSpeed = self.cfg.baseWalkSpeed or 16
    					end)
    				end
    				if humanoid.MoveTo then
    					pcall(function()
    						humanoid:MoveTo(root.Position + self.moveDir * 8)
    					end)
    				end

    				-- игра всё равно держит на месте: двигаем телом напрямую
    				if self.stallCount >= 3 and self.cfg.velocityFallback ~= false then
    					local speed = humanoid.WalkSpeed
    					if not speed or speed < 0.5 then
    						speed = self.cfg.baseWalkSpeed or 16
    					end
    					if self.wantSprint then
    						speed *= (self.cfg.sprintMultiplier or 1.35)
    					end
    					pcall(function()
    						local velocity = root.AssemblyLinearVelocity
    						root.AssemblyLinearVelocity = Vector3.new(
    							self.moveDir.X * speed,
    							velocity.Y,
    							self.moveDir.Z * speed
    						)
    					end)
    				end
    			end

    			humanoid:Move(self.moveDir, false)
    			self.moving = true
    		else
    			if self.moving then
    				humanoid:Move(Vector3.zero, false)
    			end
    			self.moving = false
    			if self.controlsHeld then
    				self:SetControlsDisabled(false)
    				self.controlsHeld = false
    			end
    		end
    		self:ApplySprint(self.wantSprint and wants)
    	else
    		humanoid:Move(Vector3.zero, false)
    		self:ApplySprint(false)
    	end

    	self:UpdateFacing(dt)
    	self:UpdateCamera(dt)

    	-- статистика пройденного расстояния
    	local pos = root.Position
    	if self._lastPos then
    		local d = (pos - self._lastPos).Magnitude
    		if d < 60 then
    			self.stats.distance += d
    		end

    		-- идём, но не двигаемся: игра перебивает движение
    		if self.moving then
    			self._stallMoved += d
    			self._stallTime += dt or 0
    			if self._stallTime >= 0.4 then
    				local wasStalled = self.stalled
    				self.stalled = self._stallMoved < 0.3
    				if self.stalled then
    					self.stallCount += 1
    					if not wasStalled and self.ctx.emit then
    						self.ctx.emit("motorStalled")
    					end
    				else
    					self.stallCount = 0
    				end
    				self._stallMoved = 0
    				self._stallTime = 0
    			end
    		else
    			self._stallMoved = 0
    			self._stallTime = 0
    			self.stalled = false
    			self.stallCount = 0
    		end
    	end
    	self._lastPos = pos
    end

    return Motor
end

__modules["core.Perception"] = function()
    --!nonstrict
    -- pathfind: восприятие — цели, видимость, hp, угрозы

    local Players = game:GetService("Players")

    local Perception = {}
    Perception.__index = Perception

    function Perception.new(ctx)
    	local self = setmetatable({}, Perception)
    	self.ctx = ctx
    	self.cfg = ctx.config.perception
    	self.adapter = ctx.adapter
    	self.world = ctx.navWorld

    	self.character = nil
    	self.humanoid = nil
    	self.root = nil

    	self.entities = {} -- [model] = entity
    	self.list = {} -- массив сущностей (переиспользуется)
    	self.target = nil
    	self.targetAcquiredAt = 0
    	self.lock = nil -- выбранный игрок: не даём perception менять цель
    	self.lockAt = 0

    	self.self = {
    		hp = 100,
    		maxHp = 100,
    		hpRatio = 1,
    		lastHp = 100,
    		dpsTaken = 0,
    		lastDamageAt = 0,
    		alive = true,
    		stunned = false,
    		ragdolled = false,
    		canMove = true,
    		velocity = Vector3.zero,
    		position = Vector3.zero,
    	}

    	self.hpWindow = nil
    	self.friendIds = nil
    	self._scanAt = 0
    	self._scanAcc = 0
    	return self
    end

    function Perception:Bind(character)
    	self.character = character
    	self.humanoid = character and character:FindFirstChildOfClass("Humanoid")
    	self.root = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
    	self.hpWindow = self.ctx.util.newWindow(3.5, 96)
    	self.entities = {}
    	self.list = {}
    	self.target = nil

    	-- чтобы первый кадр не считался "полученным уроном"
    	local humanoid = self.humanoid
    	if humanoid then
    		self.self.hp = humanoid.Health
    		self.self.maxHp = math.max(humanoid.MaxHealth, 1)
    		self.self.hpRatio = self.self.hp / self.self.maxHp
    		self.self.lastHp = humanoid.Health
    	end

    	local player = Players.LocalPlayer
    	if self.cfg.ignoreFriends and player then
    		task.spawn(function()
    			local ok, pages = pcall(function()
    				return Players:GetFriendsAsync(player.UserId)
    			end)
    			if not ok or not pages then
    				return
    			end
    			local ids = {}
    			local okLoop = pcall(function()
    				for _ = 1, 4 do
    					for _, item in ipairs(pages:GetCurrentPage()) do
    						ids[item.Id] = true
    					end
    					if pages.IsFinished then
    						break
    					end
    					pages:AdvanceToNextPageAsync()
    				end
    			end)
    			if okLoop then
    				self.friendIds = ids
    			end
    		end)
    	end
    end

    function Perception:Unbind()
    	self.character = nil
    	self.humanoid = nil
    	self.root = nil
    	self.entities = {}
    	self.list = {}
    	self.target = nil
    end

    -- Фильтры

    function Perception:IsIgnored(model)
    	local cfg = self.cfg
    	for _, attr in ipairs(cfg.ignoreAttributes or {}) do
    		local value = model:GetAttribute(attr)
    		if value == true then
    			return true
    		end
    	end
    	for _, name in ipairs(cfg.ignoreNames or {}) do
    		if model.Name == name then
    			return true
    		end
    	end
    	if model:GetAttribute("Dead") == true then
    		return true
    	end

    	local player = Players:GetPlayerFromCharacter(model)
    	if player then
    		if player == Players.LocalPlayer then
    			return true
    		end
    		if cfg.ignoreTeam and player.Team and Players.LocalPlayer and player.Team == Players.LocalPlayer.Team then
    			return true
    		end
    		if cfg.ignoreFriends and self.friendIds and self.friendIds[player.UserId] then
    			return true
    		end
    	end

    	if cfg.isEnemy then
    		local ok, result = pcall(cfg.isEnemy, model)
    		if ok and result == false then
    			return true
    		end
    	end

    	return false
    end

    -- Сканирование

    function Perception:Update(dt)
    	self._scanAcc += dt
    	if self._scanAcc < self.cfg.scanInterval then
    		self:UpdateSelf(dt)
    		return
    	end
    	self._scanAcc = 0

    	self:UpdateSelf(dt)
    	self:Scan()
    	self:Prune()
    	self:SelectTarget()
    end

    function Perception:UpdateSelf(dt)
    	local humanoid, root, character = self.humanoid, self.root, self.character
    	local s = self.self
    	if not humanoid or not humanoid.Parent or not root or not root.Parent then
    		s.alive = false
    		s.hpRatio = 0
    		return
    	end

    	s.alive = humanoid.Health > 0
    	s.hp = humanoid.Health
    	s.maxHp = math.max(humanoid.MaxHealth, 1)
    	s.hpRatio = self.ctx.util.clamp01(s.hp / s.maxHp)
    	s.position = root.Position
    	s.velocity = root.AssemblyLinearVelocity
    	s.stunned = self.adapter:IsStunned(character)
    	s.ragdolled = self.adapter:IsRagdolled(character)
    	s.canMove = self.adapter:CanMove(character)

    	local delta = s.lastHp - s.hp
    	if delta > 0.5 then
    		self.ctx.util.pushWindow(self.hpWindow, delta)
    		s.lastDamageAt = self.ctx.util.now()
    	end
    	s.lastHp = s.hp
    	s.dpsTaken = self.ctx.util.windowSum(self.hpWindow) / math.max(self.hpWindow.seconds, 0.001)
    end

    function Perception:Scan()
    	local cfg = self.cfg
    	local util = self.ctx.util
    	local myPos = self.self.position
    	local world = self.world
    	local selfCharacter = self.character

    	local candidates = self.adapter:GetCandidates()
    	local list = {}
    	local now = util.now()

    	for _, model in ipairs(candidates) do
    		if model ~= selfCharacter and model.Parent and not self:IsIgnored(model) then
    			local humanoid = model:FindFirstChildOfClass("Humanoid")
    			local root = humanoid and (model:FindFirstChild("HumanoidRootPart") or humanoid.RootPart)
    			if humanoid and root and humanoid.Health > 0 then
    				local distance = (root.Position - myPos).Magnitude
    				if distance <= cfg.maxTrackingRange then
    					local entity = self.entities[model]
    					if not entity then
    						entity = {
    							model = model,
    							humanoid = humanoid,
    							root = root,
    							player = Players:GetPlayerFromCharacter(model),
    							name = model.Name,
    							visible = false,
    							lastSeen = 0,
    							lastPos = root.Position,
    							distance = distance,
    							threat = 0,
    						}
    						self.entities[model] = entity
    					end

    					entity.distance = distance
    					entity.humanoid = humanoid
    					entity.root = root
    					entity.hp = humanoid.Health
    					entity.maxHp = math.max(humanoid.MaxHealth, 1)
    					entity.hpRatio = util.clamp01(entity.hp / entity.maxHp)
    					entity.velocity = root.AssemblyLinearVelocity
    					entity.threat = self.adapter:GetThreat(model)
    					entity.ragdolled = self.adapter:IsRagdolled(model)
    					entity.stunned = self.adapter:IsStunned(model)
    					entity.blocking = self:IsBlocking(model)
    					entity.casting = self:IsCasting(model)

    					-- линия видимости: проверяем не чаще, чем нужно
    					if distance <= cfg.losRange then
    						local eyeA = myPos + Vector3.new(0, 2, 0)
    						local eyeB = root.Position + Vector3.new(0, 1.5, 0)
    						local clear = world:los(eyeA, eyeB, 0.2)
    						entity.visible = clear
    						if clear then
    							entity.lastSeen = now
    							entity.lastPos = root.Position
    						end
    					else
    						entity.visible = false
    					end

    					list[#list + 1] = entity
    				end
    			end
    		end
    	end

    	self.list = list
    end

    function Perception:Prune()
    	local now = self.ctx.util.now()
    	local keepTime = self.cfg.forgetTime * 2
    	local lock = self:GetLock()
    	for model, entity in pairs(self.entities) do
    		if model ~= lock and (not model.Parent or (now - entity.lastSeen) > keepTime) then
    			self.entities[model] = nil
    			if self.target == entity then
    				self.target = nil
    			end
    		end
    	end
    end

    -- Выбор цели

    function Perception:ScoreEntity(entity)
    	local cfg = self.cfg
    	local score = 0

    	-- ближе = важнее
    	score += (1 - self.ctx.util.clamp01(entity.distance / cfg.maxTrackingRange)) * 1.0
    	-- видимая цель важнее
    	if entity.visible then
    		score += 0.55
    	end
    	-- добивать раненых выгодно
    	score += (1 - entity.hpRatio) * 0.35
    	-- угроза
    	score += (entity.threat or 0) * 0.35
    	-- "липкость": не переключаемся каждые пол-секунды
    	if entity == self.target then
    		score += cfg.targetStickiness
    	end
    	-- цель, которую недавно видели, всё ещё интересна
    	if not entity.visible then
    		local sinceSeen = self.ctx.util.now() - entity.lastSeen
    		score -= self.ctx.util.clamp01(sinceSeen / cfg.forgetTime) * 0.6
    	end

    	return score
    end

    -- сущность по модели: нужна, когда цель не попала в обычный скан
    -- (npc из workspace.characters, далёкая модель, только что заспавненный игрок)
    function Perception:EntityFor(model)
    	if not model or not model.Parent then
    		return nil
    	end
    	local humanoid = model:FindFirstChildOfClass("Humanoid")
    	if not humanoid or humanoid.Health <= 0 then
    		return nil
    	end
    	local root = model:FindFirstChild("HumanoidRootPart") or humanoid.RootPart or model.PrimaryPart
    	if not root then
    		return nil
    	end

    	local entity = self.entities[model]
    	if not entity then
    		entity = { model = model, lastSeen = 0, lastPos = root.Position }
    		self.entities[model] = entity
    	end

    	local me = self.self.position
    	entity.model = model
    	entity.humanoid = humanoid
    	entity.root = root
    	entity.player = Players:GetPlayerFromCharacter(model)
    	entity.name = model.Name
    	entity.distance = (root.Position - me).Magnitude
    	entity.hp = humanoid.Health
    	entity.maxHp = math.max(humanoid.MaxHealth, 1)
    	entity.hpRatio = math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
    	entity.velocity = root.AssemblyLinearVelocity
    	entity.threat = self.adapter and self.adapter.GetThreat and self.adapter:GetThreat(model) or 0
    	entity.ragdolled = self.adapter and self.adapter.IsRagdolled and self.adapter:IsRagdolled(model) or false
    	entity.stunned = self.adapter and self.adapter.IsStunned and self.adapter:IsStunned(model) or false
    	entity.lastPos = root.Position
    	entity.lastSeen = self.ctx.util.now()
    	entity.blocking = self:IsBlocking(model)
    	entity.casting = self:IsCasting(model)
    	entity.blockBroken = self:IsBlockBroken(model)

    	-- вблизи считаем видимой: бой не должен ломаться из-за лучей карты
    	if entity.distance <= 40 then
    		entity.visible = true
    	end

    	return entity
    end

    -- фиксируем цель по приказу (клик по игроку)
    function Perception:SetLock(model)
    	if model == nil then
    		self.lock = nil
    		self.lockAt = 0
    		return
    	end
    	self.lock = model
    	self.lockAt = self.ctx.util.now()
    end

    function Perception:GetLock()
    	local model = self.lock
    	if not model then
    		return nil
    	end
    	if not model.Parent then
    		self.lock = nil
    		return nil
    	end
    	local humanoid = model:FindFirstChildOfClass("Humanoid")
    	if not humanoid or humanoid.Health <= 0 then
    		self.lock = nil
    		return nil
    	end
    	-- lockTime = 0 -> держим цель до её смерти, новой точки или новой команды
    	local cfg = self.ctx.config.combat or {}
    	local keep = cfg.lockTime or 0
    	if keep > 0 and (self.ctx.util.now() - self.lockAt) > keep then
    		self.lock = nil
    		return nil
    	end
    	return model
    end

    function Perception:ClearLock()
    	self.lock = nil
    	self.lockAt = 0
    end

    function Perception:SelectTarget()
    	local lock = self:GetLock()
    	if lock then
    		local entity = self.entities[lock]
    		if entity then
    			if self.target ~= entity then
    				self.target = entity
    				self.targetAcquiredAt = self.ctx.util.now()
    				if self.ctx.emit then
    					self.ctx.emit("targetChanged", entity)
    				end
    			end
    			return
    		end
    	end

    	local best, bestScore = nil, -math.huge
    	for _, entity in ipairs(self.list) do
    		local score = self:ScoreEntity(entity)
    		if score > bestScore then
    			best, bestScore = entity, score
    		end
    	end

    	local previous = self.target
    	self.target = best
    	if best and best ~= previous then
    		self.targetAcquiredAt = self.ctx.util.now()
    		if self.ctx.emit then
    			self.ctx.emit("targetChanged", best)
    		end
    	end
    end

    -- цель держит блок (щит пишется в Info)
    function Perception:IsBlocking(model)
    	local info = model and model:FindFirstChild("Info")
    	if not info then
    		return false
    	end
    	return info:FindFirstChild("Block") ~= nil
    end

    -- цель кастует скилл/ульту
    function Perception:IsCasting(model)
    	local info = model and model:FindFirstChild("Info")
    	if not info then
    		return false
    	end
    	return info:FindFirstChild("InSkill") ~= nil or info:FindFirstChild("Casting") ~= nil
    end

    -- у цели сломан блок/она в оглушении от пробития: идеальное окно на урон
    function Perception:IsBlockBroken(model)
    	local info = model and model:FindFirstChild("Info")
    	if not info then
    		return false
    	end
    	if info:FindFirstChild("BrokenBlock") or info:FindFirstChild("BlockBroken") then
    		return true
    	end
    	local attr = model:GetAttribute("BrokenBlock") or model:GetAttribute("brokeblock")
    	return attr == true
    end

    function Perception:GetTarget()
    	-- приказ важнее авто-выбора: собираем сущность прямо из модели
    	local lock = self:GetLock()
    	if lock then
    		local locked = self:EntityFor(lock)
    		if locked then
    			self.target = locked
    			return locked
    		end
    	end

    	local target = self.target
    	if target and target.model.Parent and (target.humanoid.Health > 0) then
    		return target
    	end
    	return nil
    end

    -- Ближайшая видимая угроза в радиусе
    function Perception:GetNearestThreat(radius)
    	radius = radius or self.cfg.threatRange
    	local best, bestDist = nil, math.huge
    	for _, entity in ipairs(self.list) do
    		if entity.visible and entity.distance < radius and not entity.ragdolled then
    			if entity.distance < bestDist then
    				best, bestDist = entity, entity.distance
    			end
    		end
    	end
    	return best, bestDist
    end

    function Perception:CountThreats(radius)
    	radius = radius or self.cfg.threatRange
    	local count = 0
    	for _, entity in ipairs(self.list) do
    		if entity.visible and entity.distance < radius and not entity.ragdolled then
    			count += 1
    		end
    	end
    	return count
    end

    function Perception:GetEntities()
    	return self.list
    end

    -- Уклонение от летящих объектов (необязательно, config.dodge)

    -- «что летит в тебя»: хитбоксы и снаряды рядом (скан с прореживанием, чтобы не лагать)
    local HITBOX_WORDS = {
    	"hitbox", "hurtbox", "slash", "wave", "projectile", "impact", "shock", "beam",
    	"spike", "crush", "punch", "kick", "blast", "burst", "debris", "orb", "aura",
    }

    local function nameMatchesHitbox(name)
    	local text = tostring(name or ""):lower()
    	for _, word in ipairs(HITBOX_WORDS) do
    		if text:find(word, 1, true) then
    			return true
    		end
    	end
    	return false
    end

    function Perception:GetIncomingHitbox()
    	local cfg = self.ctx.config.combat or {}
    	local now = self.ctx.util.now()
    	if now < (self._hitboxNextAt or 0) then
    		return self._hitboxCached
    	end
    	self._hitboxNextAt = now + (cfg.hitboxScanInterval or 0.08)

    	local world = self.ctx.allWorld
    	if not world or not self.self.alive then
    		self._hitboxCached = nil
    		return nil
    	end

    	local center = self.self.position + Vector3.new(0, 2, 0)
    	local radius = cfg.threatRange or 14
    	local parts = world:overlap(center, radius, 90)
    	if not parts then
    		self._hitboxCached = nil
    		return nil
    	end

    	local best, bestDistance = nil, math.huge
    	for _, part in ipairs(parts) do
    		if part:IsA("BasePart") and nameMatchesHitbox(part.Name) then
    			local size = part.Size
    			if math.max(size.X, size.Y, size.Z) >= (cfg.hitboxMinSize or 2) then
    				local distance = (center - part.Position).Magnitude
    				-- своё не считаем угрозой
    				local owner = part:FindFirstAncestorOfClass("Model")
    				local mine = owner and self.self.character and owner == self.self.character
    				if not mine and distance < bestDistance then
    					best, bestDistance = part, distance
    				end
    			end
    		end
    	end

    	self._hitboxCached = best
    	return best
    end

    -- классификация атаки по имени анимации/скилла
    local THREAT_WORDS = {
    	rush = { "rush", "dash", "charge", "clash", "pounce", "ambush", "blitz", "runner", "lunge" },
    	grab = { "grab", "choke", "devour", "bite", "seize", "snatch", "crush", "strangle", "trap" },
    	far = { "beam", "arrow", "blast", "wave", "shot", "launch", "path", "bolt", "jaws", "projectile", "orbs", "ranged", "pierc" },
    	aoe = { "domain", "expansion", "furnace", "meteor", "nova", "storm", "shrine" },
    }

    local function classifyThreat(name)
    	local text = tostring(name or ""):lower()
    	for kind, words in pairs(THREAT_WORDS) do
    		for _, word in ipairs(words) do
    			if text:find(word, 1, true) then
    				return kind
    			end
    		end
    	end
    	return nil
    end

    -- что сейчас проигрывает аниматор врага
    function Perception:Tracks(model)
    	local humanoid = model and model:FindFirstChildOfClass("Humanoid")
    	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
    	if not animator then
    		return {}
    	end
    	local ok, tracks = pcall(function()
    		return animator:GetPlayingAnimationTracks()
    	end)
    	if not ok or type(tracks) ~= "table" then
    		return {}
    	end
    	return tracks
    end

    -- чтение замаха по анимации: видно раньше, чем по атрибутам и Info
    function Perception:AnimThreat(target, distance)
    	local cfg = self.ctx.config.combat or {}
    	if not target or not target.model then
    		return nil
    	end
    	local gap = tonumber(distance) or tonumber(target.distance) or math.huge
    	if gap > (cfg.animRange or 30) then
    		return nil
    	end
    	for _, track in ipairs(self:Tracks(target.model)) do
    		local name = ""
    		pcall(function()
    			name = (track.Animation and track.Animation.Name) or track.Name or ""
    		end)
    		local kind = classifyThreat(name)
    		if kind then
    			local length, position = 0, 0
    			pcall(function()
    				length = tonumber(track.Length) or 0
    				position = tonumber(track.TimePosition) or 0
    			end)
    			local eta = 0.12
    			if length > 0 then
    				eta = math.clamp(length * 0.45 - position, 0, 0.35)
    			end
    			return { kind = kind, skill = tostring(name), eta = eta, source = "anim" }
    		end
    	end
    	return nil
    end

    -- замах врага: когда именно прилетит (по таймингам JJS: m1 startup 0.16-0.23 с)
    function Perception:AttackTelegraph(target, distance)
    	local cfg = self.ctx.config.combat or {}
    	if not target or not target.model then
    		return nil
    	end
    	local gap = tonumber(distance) or tonumber(target.distance) or math.huge
    	if gap > (cfg.threatRange or 14) then
    		return nil
    	end

    	local model = target.model
    	local root = target.root
    	local myPosition = self.self.position

    	-- 1) анимация — самый ранний признак замаха
    	local anim = self:AnimThreat(target, gap)
    	if anim then
    		return anim
    	end

    	-- смотрит ли в нашу сторону: иначе его замах не про нас
    	if root then
    		local toMe = myPosition - root.Position
    		local flatTo = Vector3.new(toMe.X, 0, toMe.Z)
    		if flatTo.Magnitude > 0.6 then
    			local dot = root.CFrame.LookVector:Dot(flatTo.Unit)
    			if dot < (cfg.threatFaceDot or 0.15) then
    				return nil
    			end
    		end
    	end

    	local info = model:FindFirstChild("Info")
    	if info and info:FindFirstChild("Counter") then
    		return { kind = "counter", eta = 0 }
    	end
    	if info and info:FindFirstChild("Hold") then
    		return { kind = "hold", eta = 0 }
    	end

    	local nowServer = workspace:GetServerTimeNow()

    	-- цепочка m1: атрибут LastM1 ставит сервер, по нему и считаем момент удара
    	local okStamp, stamp = pcall(function()
    		return model:GetAttribute("LastM1")
    	end)
    	if okStamp and typeof(stamp) == "number" and stamp > 0 then
    		local age = nowServer - stamp
    		if age >= 0 and age <= (cfg.threatReactMin or 0.16) + 0.1 then
    			return { kind = "m1", eta = math.max(0, (cfg.m1Startup or 0.22) - age) }
    		end
    	end

    	-- скилл в касте: хитбокс обычно выходит через 0.12-0.2 с
    	if info and info:FindFirstChild("InSkill") then
    		return { kind = "skill", eta = cfg.skillHitDelay or 0.14 }
    	end

    	-- дэш-атака: несётся на нас быстро
    	if root then
    		local velocity = root.AssemblyLinearVelocity
    		local speed = velocity and velocity.Magnitude or 0
    		local toMe = myPosition - root.Position
    		local flatTo = Vector3.new(toMe.X, 0, toMe.Z)
    		local flatVel = velocity and Vector3.new(velocity.X, 0, velocity.Z) or Vector3.zero
    		if speed > (cfg.dashThreatSpeed or 28) and flatTo.Magnitude > 0.5
    			and flatVel.Unit:Dot(flatTo.Unit) > 0.6 then
    			return { kind = "dash", eta = flatTo.Magnitude / math.max(speed, 1) }
    		end
    	end

    	return nil
    end

    function Perception:GetIncomingProjectile()
    	local dodge = self.ctx.config.dodge
    	if not dodge or not dodge.enabled then
    		return nil
    	end
    	local now = self.ctx.util.now()
    	if now < (self._projectileNextAt or 0) then
    		return self._projectileCached
    	end
    	self._projectileNextAt = now + (dodge.scanInterval or 0.15)

    	local world = self.ctx.allWorld
    	if not world or not self.self.alive then
    		return nil
    	end

    	local center = self.self.position + Vector3.new(0, 2, 0)
    	local parts = world:overlap(center, dodge.radius, 80)
    	if not parts then
    		return nil
    	end

    	local best, bestDistance = nil, math.huge
    	for _, part in ipairs(parts) do
    		if part:IsA("BasePart") and not part.Anchored then
    			local velocity = part.AssemblyLinearVelocity
    			local speed = velocity.Magnitude
    			if speed >= (dodge.minSpeed or 45) then
    				local offset = center - part.Position
    				local distance = offset.Magnitude
    				if distance > 0.6 and distance < bestDistance then
    					if velocity.Unit:Dot(offset.Unit) > 0.8 then
    						best, bestDistance = part, distance
    					end
    				end
    			end
    		end
    	end

    	self._projectileCached = best
    	return best
    end

    return Perception
end

__modules["core.Navigator"] = function()
    --!nonstrict
    -- pathfind: навигация — путь, вейпоинты, застревания

    local Util = __req("core.Util")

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
end

__modules["core.Brain"] = function()
    --!nonstrict
    -- pathfind: мозг — выбор поведения по полезности

    local Util = __req("core.Util")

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
end

__modules["core.Telemetry"] = function()
    --!nonstrict
    -- pathfind: статистика и отладочная отрисовка

    local Telemetry = {}
    Telemetry.__index = Telemetry

    function Telemetry.new(ctx)
    	local self = setmetatable({}, Telemetry)
    	self.ctx = ctx
    	self.cfg = ctx.config
    	self.startedAt = os.clock()
    	self.frames = 0
    	self.fpsTimer = 0
    	self.fps = 60
    	self.counters = {}
    	self.folder = nil
    	self.markers = {}
    	self.label = nil
    	self.labelText = nil
    	return self
    end

    function Telemetry:Mark(name, amount)
    	self.counters[name] = (self.counters[name] or 0) + (amount or 1)
    end

    function Telemetry:Get(name)
    	return self.counters[name] or 0
    end

    function Telemetry:Update(dt)
    	self.frames += 1
    	self.fpsTimer += dt
    	if self.fpsTimer >= 1 then
    		self.fps = self.frames / self.fpsTimer
    		self.frames = 0
    		self.fpsTimer = 0
    	end
    end

    -- Визуализация

    function Telemetry:EnsureFolder()
    	if self.folder and self.folder.Parent then
    		return self.folder
    	end
    	local existing = workspace:FindFirstChild("PathfindDebug")
    	if existing then
    		existing:Destroy()
    	end
    	local folder = Instance.new("Folder")
    	folder.Name = "PathfindDebug"
    	folder.Parent = workspace
    	self.folder = folder
    	return folder
    end

    local function createMarker(parent)
    	local part = Instance.new("Part")
    	part.Name = "Waypoint"
    	part.Shape = Enum.PartType.Ball
    	part.Size = Vector3.new(0.55, 0.55, 0.55)
    	part.Material = Enum.Material.Neon
    	part.Anchored = true
    	part.CanCollide = false
    	part.CanQuery = false
    	part.CanTouch = false
    	part.CastShadow = false
    	part.TopSurface = Enum.SurfaceType.Smooth
    	part.BottomSurface = Enum.SurfaceType.Smooth
    	part.Parent = parent
    	return part
    end

    function Telemetry:ClearPath()
    	for _, marker in ipairs(self.markers) do
    		marker.Transparency = 1
    	end
    end

    function Telemetry:DrawPath(waypoints, destination, currentIndex)
    	if not self.cfg.debug.path then
    		self:ClearPath()
    		return
    	end

    	local folder = self:EnsureFolder()
    	local count = #waypoints
    	local used = 0

    	for index = 1, count do
    		local waypoint = waypoints[index]
    		local marker = self.markers[index]
    		if not marker or not marker.Parent then
    			marker = createMarker(folder)
    			self.markers[index] = marker
    		end
    		marker.Position = waypoint.Position + Vector3.new(0, 1.5, 0)
    		marker.Transparency = 0.15
    		if index == currentIndex then
    			marker.Color = Color3.fromRGB(255, 210, 60)
    			marker.Size = Vector3.new(0.9, 0.9, 0.9)
    		elseif waypoint.Action == Enum.PathWaypointAction.Jump then
    			marker.Color = Color3.fromRGB(255, 90, 90)
    			marker.Size = Vector3.new(0.7, 0.7, 0.7)
    		else
    			marker.Color = Color3.fromRGB(70, 200, 255)
    			marker.Size = Vector3.new(0.55, 0.55, 0.55)
    		end
    		used = index
    	end

    	for index = used + 1, #self.markers do
    		self.markers[index].Transparency = 1
    	end

    	if destination then
    		local destMarker = self.markers[used + 1]
    		if not destMarker or not destMarker.Parent then
    			destMarker = createMarker(folder)
    			self.markers[used + 1] = destMarker
    		end
    		destMarker.Position = destination + Vector3.new(0, 2, 0)
    		destMarker.Color = Color3.fromRGB(120, 255, 120)
    		destMarker.Size = Vector3.new(1.2, 1.2, 1.2)
    		destMarker.Transparency = 0.1
    		for index = used + 2, #self.markers do
    			self.markers[index].Transparency = 1
    		end
    	end
    end

    function Telemetry:SetLabel(text)
    	if not self.cfg.debug.state then
    		if self.label then
    			self.label.Enabled = false
    		end
    		return
    	end
    	local motor = self.ctx.motor
    	local root = motor and motor.root
    	if not root then
    		return
    	end
    	if not self.label or not self.label.Parent then
    		local billboard = Instance.new("BillboardGui")
    		billboard.Name = "PathfindState"
    		billboard.Size = UDim2.fromOffset(240, 42)
    		billboard.StudsOffset = Vector3.new(0, 3.2, 0)
    		billboard.AlwaysOnTop = true
    		billboard.Adornee = root
    		billboard.Parent = root

    		local label = Instance.new("TextLabel")
    		label.BackgroundTransparency = 1
    		label.Size = UDim2.fromScale(1, 1)
    		label.Font = Enum.Font.Code
    		label.TextScaled = true
    		label.TextColor3 = Color3.fromRGB(230, 240, 255)
    		label.TextStrokeTransparency = 0.3
    		label.Text = ""
    		label.Parent = billboard
    		self.label = label
    	end
    	if text ~= self.labelText then
    		self.labelText = text
    		self.label.Text = text
    	end
    end

    -- Отчёт

    function Telemetry:GetReport()
    	local util = self.ctx.util
    	local nav = self.ctx.navigator
    	local brain = self.ctx.brain
    	local perception = self.ctx.perception
    	local navStats = nav and nav:GetStats() or {}

    	local lines = {}
    	lines[#lines + 1] = ("Pathfind %s | uptime %s | %.0f FPS"):format(
    		self.ctx.version or "?",
    		util.formatDuration(os.clock() - self.startedAt),
    		self.fps
    	)
    	lines[#lines + 1] = ("state: %s (%s)  hp: %.0f%%  dps: %.1f"):format(
    		tostring(brain and brain:GetState() or "?"),
    		tostring(brain and brain:GetMode() or "?"),
    		(perception and perception.self.hpRatio or 0) * 100,
    		(perception and perception.self.dpsTaken or 0)
    	)
    	lines[#lines + 1] = ("paths: %d ok / %d fail | blocked: %d | stuck: %d"):format(
    		navStats.computes or 0,
    		navStats.failures or 0,
    		navStats.blocked or 0,
    		navStats.stuckEvents or 0
    	)
    	lines[#lines + 1] = ("waypoints: %d (idx %d) | dist: %.0f studs | jumps: %d"):format(
    		navStats.pathLength or 0,
    		navStats.index or 0,
    		navStats.distance or 0,
    		navStats.jumps or 0
    	)
    	return table.concat(lines, "\n")
    end

    function Telemetry:Stop()
    	self:ClearPath()
    	if self.folder then
    		self.folder:Destroy()
    		self.folder = nil
    	end
    	self.markers = {}
    	if self.label then
    		local billboard = self.label.Parent
    		if billboard then
    			billboard:Destroy()
    		end
    		self.label = nil
    	end
    end

    return Telemetry
end

__modules["visual.Visual"] = function()
    --!nonstrict
    -- pathfind: визуализатор — пунктирные beams, трейл, аура состояния

    local Workspace = game:GetService("Workspace")

    local Visual = {}
    Visual.__index = Visual

    local COLORS = {
    	idle = Color3.fromRGB(120, 140, 170),
    	path = Color3.fromRGB(90, 175, 255),
    	roam = Color3.fromRGB(90, 175, 255),
    	chase = Color3.fromRGB(80, 230, 255),
    	engage = Color3.fromRGB(255, 170, 70),
    	flee = Color3.fromRGB(255, 80, 80),
    	guard = Color3.fromRGB(120, 255, 160),
    	stalk = Color3.fromRGB(190, 130, 255),
    }

    local FOLDER_NAME = "pathfind_visual"

    local TRANS_CACHE = {}
    local function transparency(value)
    	local key = math.floor(value * 20 + 0.5) / 20
    	local sequence = TRANS_CACHE[key]
    	if not sequence then
    		sequence = NumberSequence.new(key)
    		TRANS_CACHE[key] = sequence
    	end
    	return sequence
    end

    local COLOR_CACHE = {}
    local function colorSequence(color)
    	local key = tostring(color)
    	local sequence = COLOR_CACHE[key]
    	if not sequence then
    		sequence = ColorSequence.new(color)
    		COLOR_CACHE[key] = sequence
    	end
    	return sequence
    end

    local function makeAttachment(parent, name)
    	local attachment = Instance.new("Attachment")
    	attachment.Name = name
    	attachment.Parent = parent
    	return attachment
    end

    local function makeBeam(parent, a0, a1, texture, color, width, textureLength, textureSpeed)
    	local beam = Instance.new("Beam")
    	beam.Name = "dash"
    	beam.Attachment0 = a0
    	beam.Attachment1 = a1
    	beam.Texture = texture
    	beam.TextureMode = Enum.TextureMode.Wrap
    	beam.TextureLength = textureLength
    	beam.TextureSpeed = textureSpeed
    	beam.FaceCamera = true
    	beam.Segments = 1
    	beam.Width0 = width
    	beam.Width1 = width
    	beam.LightEmission = 1
    	beam.LightInfluence = 0
    	beam.Color = ColorSequence.new(color)
    	beam.Transparency = NumberSequence.new(0.15)
    	beam.Enabled = false
    	beam.Parent = parent
    	return beam
    end

    function Visual.new(ctx)
    	local self = setmetatable({}, Visual)
    	self.ctx = ctx
    	self.cfg = ctx.config.visual
    	self.color = COLORS.idle
    	self.state = "idle"
    	self.folder = nil
    	self.anchor = nil
    	self.pools = {}
    	self.trail = {}
    	self.trailTimer = 0
    	self.character = nil
    	self.visible = self.cfg.enabled ~= false
    	return self
    end

    function Visual:Ensure()
    	if self.folder and self.folder.Parent then
    		return true
    	end

    	local old = Workspace:FindFirstChild(FOLDER_NAME)
    	if old then
    		old:Destroy()
    	end

    	local folder = Instance.new("Folder")
    	folder.Name = FOLDER_NAME
    	folder.Parent = Workspace

    	local anchor = Instance.new("Part")
    	anchor.Name = "anchor"
    	anchor.Size = Vector3.new(0.05, 0.05, 0.05)
    	anchor.Transparency = 1
    	anchor.Anchored = true
    	anchor.CanCollide = false
    	anchor.CanQuery = false
    	anchor.CanTouch = false
    	anchor.CastShadow = false
    	anchor.CFrame = CFrame.new()
    	anchor.Parent = folder

    	self.folder = folder
    	self.anchor = anchor

    	local cfg = self.cfg
    	self.pools.path = self:_pool("path", cfg.maxSegments, cfg.texture, cfg.width, cfg.textureLength, cfg.textureSpeed)
    	self.pools.pillar = self:_pool("pillar", 7, cfg.dotTexture, 0.28, 1.6, 0.9)
    	self.pools.aura = self:_pool("aura", 8, cfg.stripeTexture, 0.2, 0.9, 2.2)
    	self.pools.ring = self:_pool("ring", 10, cfg.texture, 0.22, 1.1, 1.2)
    	self.pools.trail = self:_pool("trail", cfg.trailSamples, cfg.stripeTexture, 0.5, 1.2, 0)
    	self.pools.focus = self:_pool("focus", 1, cfg.dotTexture, 0.14, 2.0, 3.2)

    	self:_applyColor()
    	return true
    end

    function Visual:_pool(name, count, texture, width, textureLength, textureSpeed)
    	local list = {}
    	for index = 1, count do
    		local a0 = makeAttachment(self.anchor, name .. "_a" .. index)
    		local a1 = makeAttachment(self.anchor, name .. "_b" .. index)
    		local beam = makeBeam(self.folder, a0, a1, texture, self.color, width, textureLength, textureSpeed)
    		list[index] = { a0 = a0, a1 = a1, beam = beam, width = width }
    	end
    	return list
    end

    function Visual:_applyColor()
    	local sequence = colorSequence(self.color)
    	for _, pool in pairs(self.pools) do
    		for _, item in ipairs(pool) do
    			item.beam.Color = sequence
    		end
    	end
    end

    function Visual:_segment(item, fromPos, toPos, width, alpha, enabled)
    	if not enabled then
    		if item.beam.Enabled then
    			item.beam.Enabled = false
    		end
    		return
    	end
    	local length = (toPos - fromPos).Magnitude
    	if length < 0.08 then
    		if item.beam.Enabled then
    			item.beam.Enabled = false
    		end
    		return
    	end

    	item.a0.Position = fromPos
    	item.a1.Position = toPos
    	item.beam.Enabled = true

    	if item.beam.Width0 ~= width then
    		item.beam.Width0 = width
    		item.beam.Width1 = width
    	end

    	local sequence = transparency(alpha)
    	if item.beam.Transparency ~= sequence then
    		item.beam.Transparency = sequence
    	end
    end

    function Visual:_hidePool(name)
    	local pool = self.pools[name]
    	if not pool then
    		return
    	end
    	for _, item in ipairs(pool) do
    		if item.beam.Enabled then
    			item.beam.Enabled = false
    		end
    	end
    end

    function Visual:SetState(state)
    	if not state or state == self.state then
    		return
    	end
    	self.state = state
    	self.color = COLORS[state] or COLORS.idle
    	if self.folder then
    		self:_applyColor()
    	end
    end

    function Visual:SetCharacter(character)
    	self.character = character
    	self.trail = {}
    end

    function Visual:SetVisible(visible)
    	self.visible = visible == true
    	if not self.visible then
    		self:Hide()
    	end
    	return self.visible
    end

    --=====================================================================
    -- кадр
    --=====================================================================

    function Visual:Render(dt)
    	if not self.visible or not self.cfg.enabled then
    		return
    	end

    	local motor = self.ctx.motor
    	if not motor or not motor:IsValid() then
    		self:Hide()
    		return
    	end
    	if not self:Ensure() then
    		return
    	end

    	local cfg = self.cfg
    	local root = motor.root
    	local position = root.Position
    	local now = os.clock()
    	local pulse = 0.5 + 0.5 * math.sin(now * 3.4)

    	self:RenderPath(position, pulse)
    	self:RenderAura(position, now, pulse)
    	self:RenderTrail(position, dt, root)
    	self:RenderFocus(position, pulse)
    end

    function Visual:RenderPath(position, pulse)
    	local cfg = self.cfg
    	local navigator = self.ctx.navigator
    	local pool = self.pools.path

    	if not cfg.path or not navigator then
    		self:_hidePool("path")
    		self:_hidePool("pillar")
    		self:_hidePool("ring")
    		return
    	end

    	local waypoints = navigator:GetWaypoints()
    	local destination = navigator:GetDestination()
    	local startIndex = math.max(navigator.index or 1, 1)

    	local points = { position + Vector3.new(0, 1.4, 0) }
    	local limit = math.min(#waypoints, startIndex + cfg.maxSegments - 2)
    	for index = startIndex, limit do
    		points[#points + 1] = waypoints[index].Position + Vector3.new(0, 1.4, 0)
    	end
    	if destination then
    		points[#points + 1] = destination + Vector3.new(0, 1.4, 0)
    	end

    	local segments = math.min(#points - 1, #pool)
    	for index = 1, #pool do
    		local item = pool[index]
    		if index <= segments then
    			local alpha = 0.05 + index / (segments + 1) * 0.25
    			self:_segment(item, points[index], points[index + 1], cfg.width, alpha, true)
    		elseif item.beam.Enabled then
    			item.beam.Enabled = false
    		end
    	end

    	-- световые столбы на вейпоинтах
    	local pillar = self.pools.pillar
    	local used = 0
    	for index = 2, #points - 1 do
    		if used >= #pillar then
    			break
    		end
    		used += 1
    		local item = pillar[used]
    		local base = points[index] - Vector3.new(0, 1.4, 0)
    		self:_segment(item, base, base + Vector3.new(0, cfg.pillarHeight, 0), 0.26, 0.35 + pulse * 0.2, true)
    	end
    	for index = used + 1, #pillar do
    		if pillar[index].beam.Enabled then
    			pillar[index].beam.Enabled = false
    		end
    	end

    	-- кольцо на цели
    	local ring = self.pools.ring
    	if cfg.destination and destination then
    		local radius = 2.2
    		for index = 1, #ring do
    			local angle0 = (index - 1) / #ring * math.pi * 2 + os.clock() * 0.9
    			local angle1 = angle0 + (math.pi * 2 / #ring) * 0.62
    			local from = destination + Vector3.new(math.cos(angle0), 0.15, math.sin(angle0)) * radius
    			local to = destination + Vector3.new(math.cos(angle1), 0.15, math.sin(angle1)) * radius
    			self:_segment(ring[index], from, to, 0.2, 0.2 + pulse * 0.25, true)
    		end
    	else
    		self:_hidePool("ring")
    	end
    end

    function Visual:RenderAura(position, now, pulse)
    	if not self.cfg.aura then
    		self:_hidePool("aura")
    		return
    	end
    	local aura = self.pools.aura
    	local navigator = self.ctx.navigator
    	local recovering = navigator and navigator:IsRecovering()
    	local spin = now * (self.state == "flee" and 4.5 or (recovering and 6.5 or 1.6))
    	local radius = 1.5 + pulse * 0.18 + (recovering and 0.35 or 0)
    	local feet = position + Vector3.new(0, 0.25, 0)

    	for index = 1, #aura do
    		local angle0 = (index - 1) / #aura * math.pi * 2 + spin
    		local angle1 = angle0 + (math.pi * 2 / #aura) * 0.55
    		local from = feet + Vector3.new(math.cos(angle0), 0, math.sin(angle0)) * radius
    		local to = feet + Vector3.new(math.cos(angle1), 0, math.sin(angle1)) * radius
    		self:_segment(aura[index], from, to, 0.16, 0.25 + pulse * 0.3, true)
    	end
    end

    function Visual:RenderTrail(position, dt, root)
    	if not self.cfg.trail then
    		self:_hidePool("trail")
    		return
    	end

    	self.trailTimer += dt
    	if self.trailTimer >= 0.045 then
    		self.trailTimer = 0
    		table.insert(self.trail, 1, position + Vector3.new(0, 0.6, 0))
    		while #self.trail > self.cfg.trailSamples + 1 do
    			table.remove(self.trail)
    		end
    	end

    	local pool = self.pools.trail
    	for index = 1, #pool do
    		local from = self.trail[index]
    		local to = self.trail[index + 1]
    		local item = pool[index]
    		if from and to then
    			local taper = 1 - (index - 1) / #pool
    			self:_segment(item, from, to, 0.42 * taper, 0.55 + (1 - taper) * 0.4, true)
    		elseif item.beam.Enabled then
    			item.beam.Enabled = false
    		end
    	end
    end

    function Visual:RenderFocus(position, pulse)
    	local perception = self.ctx.perception
    	local target = perception and perception:GetTarget()
    	local pool = self.pools.focus

    	if not self.cfg.focus or not target or not target.root then
    		self:_hidePool("focus")
    		return
    	end
    	if not target.visible then
    		self:_hidePool("focus")
    		return
    	end

    	local from = position + Vector3.new(0, 2.2, 0)
    	local to = target.root.Position + Vector3.new(0, 1.4, 0)
    	self:_segment(pool[1], from, to, 0.13, 0.55 - pulse * 0.15, true)
    end

    function Visual:Hide()
    	if not self.folder then
    		return
    	end
    	for _, pool in pairs(self.pools) do
    		for _, item in ipairs(pool) do
    			item.beam.Enabled = false
    		end
    	end
    end

    function Visual:Destroy()
    	self.trail = {}
    	self.pools = {}
    	if self.folder then
    		self.folder:Destroy()
    		self.folder = nil
    		self.anchor = nil
    	end
    end

    return Visual
end

__modules["visual.UI"] = function()
    --!nonstrict
    -- pathfind: панель управления

    local UserInputService = game:GetService("UserInputService")
    local RunService = game:GetService("RunService")
    local Players = game:GetService("Players")

    local UI = {}
    UI.__index = UI

    local THEME = {
    	bg = Color3.fromRGB(18, 20, 26),
    	panel = Color3.fromRGB(26, 29, 38),
    	accent = Color3.fromRGB(90, 170, 255),
    	accent2 = Color3.fromRGB(120, 255, 170),
    	warn = Color3.fromRGB(255, 170, 70),
    	bad = Color3.fromRGB(255, 90, 90),
    	text = Color3.fromRGB(226, 232, 240),
    	dim = Color3.fromRGB(140, 150, 165),
    }

    local MODES = { "auto", "path", "chase", "engage", "flee", "roam", "guard", "stalk", "idle" }

    local function make(className, properties)
    	local instance = Instance.new(className)
    	for key, value in pairs(properties or {}) do
    		instance[key] = value
    	end
    	return instance
    end

    local function corner(instance, radius)
    	local cornerInstance = Instance.new("UICorner")
    	cornerInstance.CornerRadius = UDim.new(0, radius or 6)
    	cornerInstance.Parent = instance
    	return cornerInstance
    end

    function UI.new(bot)
    	local self = setmetatable({}, UI)
    	self.bot = bot
    	self.modeIndex = 1
    	self._conns = {}

    	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

    	local gui = make("ScreenGui", {
    		Name = "PathfindUI",
    		ResetOnSpawn = false,
    		IgnoreGuiInset = true,
    		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    	})
    	gui.Parent = playerGui
    	self.gui = gui

    	-- Окно
    	local frame = make("Frame", {
    		Name = "Main",
    		Size = UDim2.fromOffset(268, 268),
    		Position = UDim2.new(0, 18, 0, 18),
    		BackgroundColor3 = THEME.bg,
    		BackgroundTransparency = 0.06,
    		BorderSizePixel = 0,
    		Active = true,
    	})
    	corner(frame, 10)
    	frame.Parent = gui
    	self.frame = frame

    	local stroke = Instance.new("UIStroke")
    	stroke.Color = Color3.fromRGB(60, 68, 85)
    	stroke.Thickness = 1
    	stroke.Parent = frame

    	local title = make("TextLabel", {
    		Name = "Title",
    		Size = UDim2.new(1, 0, 0, 34),
    		BackgroundTransparency = 1,
    		Font = Enum.Font.GothamBold,
    		Text = "  Pathfind  " .. (bot and bot.VERSION or ""),
    		TextColor3 = THEME.text,
    		TextSize = 15,
    		TextXAlignment = Enum.TextXAlignment.Left,
    	})
    	title.Parent = frame

    	local adapterLabel = make("TextLabel", {
    		Size = UDim2.new(1, -14, 0, 16),
    		Position = UDim2.new(0, 14, 0, 30),
    		BackgroundTransparency = 1,
    		Font = Enum.Font.Code,
    		Text = "adapter: " .. tostring(bot and bot.adapterName or "?"),
    		TextColor3 = THEME.dim,
    		TextSize = 11,
    		TextXAlignment = Enum.TextXAlignment.Left,
    	})
    	adapterLabel.Parent = frame

    	local status = make("TextLabel", {
    		Name = "Status",
    		Size = UDim2.new(1, -20, 0, 76),
    		Position = UDim2.new(0, 10, 0, 48),
    		BackgroundColor3 = THEME.panel,
    		BackgroundTransparency = 0.2,
    		Font = Enum.Font.Code,
    		TextColor3 = THEME.text,
    		TextSize = 11,
    		TextXAlignment = Enum.TextXAlignment.Left,
    		TextYAlignment = Enum.TextYAlignment.Top,
    		TextWrapped = true,
    		Text = "ожидание...",
    	})
    	corner(status, 6)
    	status.Parent = frame
    	self.status = status

    	-- Кнопки
    	local function button(text, position, size, color)
    		local instance = make("TextButton", {
    			Size = size,
    			Position = position,
    			BackgroundColor3 = color or THEME.panel,
    			BackgroundTransparency = 0.1,
    			BorderSizePixel = 0,
    			AutoButtonColor = true,
    			Font = Enum.Font.GothamSemibold,
    			Text = text,
    			TextColor3 = THEME.text,
    			TextSize = 12,
    		})
    		corner(instance, 6)
    		instance.Parent = frame
    		return instance
    	end

    	local toggle = button("СТАРТ", UDim2.new(0, 10, 0, 130), UDim2.fromOffset(122, 32), Color3.fromRGB(32, 74, 54))
    	self.toggle = toggle

    	local modeButton = button("РЕЖИМ: auto", UDim2.new(0, 136, 0, 130), UDim2.fromOffset(122, 32))
    	self.modeButton = modeButton

    	local aggroMinus = button("-", UDim2.new(0, 10, 0, 168), UDim2.fromOffset(38, 30))
    	local aggroLabel = make("TextLabel", {
    		Size = UDim2.fromOffset(160, 30),
    		Position = UDim2.new(0, 54, 0, 168),
    		BackgroundTransparency = 1,
    		Font = Enum.Font.Code,
    		TextColor3 = THEME.dim,
    		TextSize = 11,
    		Text = "агрессия: 0.6",
    	})
    	aggroLabel.Parent = frame
    	self.aggroLabel = aggroLabel
    	local aggroPlus = button("+", UDim2.new(0, 220, 0, 168), UDim2.fromOffset(38, 30))

    	local pathToggle = button("ПУТЬ: выкл", UDim2.new(0, 10, 0, 204), UDim2.fromOffset(174, 28))
    	self.pathToggle = pathToggle

    	local reportButton = button("ЛОГ", UDim2.new(0, 190, 0, 204), UDim2.fromOffset(68, 28))

    	local closeButton = make("TextButton", {
    		Size = UDim2.fromOffset(22, 22),
    		Position = UDim2.new(1, -28, 0, 8),
    		BackgroundColor3 = Color3.fromRGB(60, 26, 30),
    		BackgroundTransparency = 0.1,
    		BorderSizePixel = 0,
    		Font = Enum.Font.GothamBold,
    		Text = "x",
    		TextColor3 = THEME.text,
    		TextSize = 12,
    	})
    	corner(closeButton, 5)
    	closeButton.Parent = frame
    	self.closeButton = closeButton

    	-- Перетаскивание
    	local dragging = false
    	local dragStart = Vector2.zero
    	local startPosition = UDim2.new(0, 0, 0, 0)

    	self._conns[#self._conns + 1] = title.InputBegan:Connect(function(input)
    		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
    			dragging = true
    			dragStart = Vector2.new(input.Position.X, input.Position.Y)
    			startPosition = frame.Position
    		end
    	end)
    	self._conns[#self._conns + 1] = UserInputService.InputChanged:Connect(function(input)
    		if not dragging then
    			return
    		end
    		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
    			local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStart
    			frame.Position = UDim2.new(
    				startPosition.X.Scale,
    				startPosition.X.Offset + delta.X,
    				startPosition.Y.Scale,
    				startPosition.Y.Offset + delta.Y
    			)
    		end
    	end)
    	self._conns[#self._conns + 1] = UserInputService.InputEnded:Connect(function(input)
    		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
    			dragging = false
    		end
    	end)

    	-- Обработчики
    	self._conns[#self._conns + 1] = toggle.MouseButton1Click:Connect(function()
    		self:RefreshToggle(true)
    	end)

    	self._conns[#self._conns + 1] = modeButton.MouseButton1Click:Connect(function()
    		self.modeIndex = self.modeIndex % #MODES + 1
    		local mode = MODES[self.modeIndex]
    		bot:SetMode(mode)
    		modeButton.Text = "РЕЖИМ: " .. mode
    	end)

    	self._conns[#self._conns + 1] = aggroMinus.MouseButton1Click:Connect(function()
    		bot:SetAggression((bot.config.brain.aggression or 0.5) - 0.1)
    		self:RefreshAggro()
    	end)
    	self._conns[#self._conns + 1] = aggroPlus.MouseButton1Click:Connect(function()
    		bot:SetAggression((bot.config.brain.aggression or 0.5) + 0.1)
    		self:RefreshAggro()
    	end)

    	self._conns[#self._conns + 1] = pathToggle.MouseButton1Click:Connect(function()
    		bot.config.debug.path = not bot.config.debug.path
    		pathToggle.Text = bot.config.debug.path and "ПУТЬ: вкл" or "ПУТЬ: выкл"
    		pathToggle.BackgroundColor3 = bot.config.debug.path and Color3.fromRGB(32, 60, 74) or THEME.panel
    	end)

    	self._conns[#self._conns + 1] = reportButton.MouseButton1Click:Connect(function()
    		print(bot:GetReport())
    	end)

    	self._conns[#self._conns + 1] = closeButton.MouseButton1Click:Connect(function()
    		frame.Visible = false
    	end)

    	-- Обновление статуса
    	local accumulator = 0
    	self._conns[#self._conns + 1] = RunService.Heartbeat:Connect(function(dt)
    		accumulator += dt
    		if accumulator < 0.2 then
    			return
    		end
    		accumulator = 0
    		self:RefreshStatus()
    	end)

    	self:RefreshAggro()
    	self:RefreshToggle(false)
    	return self
    end

    function UI:RefreshAggro()
    	local aggression = self.bot.config.brain.aggression or 0.5
    	self.aggroLabel.Text = ("агрессия: %.1f"):format(aggression)
    end

    function UI:RefreshToggle(flip)
    	if flip then
    		if self.bot:IsRunning() then
    			self.bot:Stop()
    		else
    			self.bot:Start()
    		end
    	end
    	local running = self.bot:IsRunning()
    	self.toggle.Text = running and "СТОП" or "СТАРТ"
    	self.toggle.BackgroundColor3 = running and Color3.fromRGB(72, 32, 34) or Color3.fromRGB(32, 74, 54)
    end

    function UI:RefreshStatus()
    	local status = self.bot:GetStatus()
    	local stateColor = THEME.accent2
    	if status.state == "flee" then
    		stateColor = THEME.bad
    	elseif status.state == "engage" or status.state == "chase" then
    		stateColor = THEME.warn
    	end

    	local targetText = status.target
    		and ("%s %.0f%%%s"):format(status.target, (status.targetDistance or 0), status.targetVisible and " 👁" or " ?")
    		or "нет"

    	local lines = {
    		("состояние: %s | hp: %.0f%%"):format(status.state, (status.hpRatio or 0) * 100),
    		("цель: %s"):format(targetText),
    		("dps: %.1f | fps: %.0f"):format(status.dpsTaken or 0, status.fps or 0),
    		("пути: %d/%d | wpt: %d | stuck: %d"):format(
    			status.navigator.computes or 0,
    			status.navigator.failures or 0,
    			status.navigator.pathLength or 0,
    			status.navigator.stuckEvents or 0
    		),
    		("оглушён: %s"):format(status.stunned and "да" or "нет"),
    	}
    	self.status.Text = table.concat(lines, "\n")
    	self.status.TextColor3 = status.hpRatio and status.hpRatio < 0.3 and THEME.bad or THEME.text
    	self.stateColor = stateColor
    end

    function UI:Destroy()
    	for _, connection in ipairs(self._conns) do
    		pcall(function()
    			connection:Disconnect()
    		end)
    	end
    	self._conns = {}
    	if self.gui then
    		self.gui:Destroy()
    		self.gui = nil
    	end
    end

    return UI
end

__modules["adapters.Generic"] = function()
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
end

__modules["adapters.JJK"] = function()
    --!nonstrict
    -- pathfind: адаптер для knit-игры — info, ragdoll, sprint

    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")

    local Generic = __req("adapters.Generic")

    local JJK = setmetatable({}, Generic)
    JJK.__index = JJK
    JJK.name = "JJK"

    -- состояния в Character.Info, запрещающие движение/прыжок
    local MOVEBLOCK = {
    	Stun = true,
    	NoJump = true, -- блокирует только прыжок, обрабатывается отдельно
    }

    local function info(character)
    	if not character then
    		return nil
    	end
    	return character:FindFirstChild("Info")
    end

    function JJK.detect()
    	if not workspace:FindFirstChild("Characters") then
    		return false
    	end
    	local humanoidInfo = false
    	for _, model in ipairs(workspace.Characters:GetChildren()) do
    		if model:IsA("Model") and model:FindFirstChild("Info") then
    			humanoidInfo = true
    			break
    		end
    	end
    	local knit = ReplicatedStorage:FindFirstChild("Knit")
    	return humanoidInfo and knit ~= nil
    end

    function JJK.new(config)
    	local self = setmetatable({}, JJK)
    	self.config = config
    	self._infoCache = {}
    	return self
    end

    function JJK:IsAlive(character)
    	return character ~= nil
    		and character:GetAttribute("Dead") ~= true
    		and Generic.IsAlive(self, character)
    end

    function JJK:IsRagdolled(character)
    	if not character then
    		return false
    	end
    	local ragdoll = character:GetAttribute("Ragdoll")
    	return typeof(ragdoll) == "number" and ragdoll > 0
    end

    function JJK:IsStunned(character)
    	if not character then
    		return true
    	end
    	if self:IsRagdolled(character) then
    		return true
    	end
    	local stun = character:GetAttribute("Stun")
    	if typeof(stun) == "number" and stun > 0 then
    		return true
    	end
    	local folder = info(character)
    	if folder and folder:FindFirstChild("Stun") then
    		return true
    	end
    	return Generic.IsStunned(self, character)
    end

    function JJK:CanMove(character)
    	if not self:IsAlive(character) or self:IsStunned(character) then
    		return false
    	end
    	local folder = info(character)
    	if folder and folder:FindFirstChild("Block") and not folder:FindFirstChild("AllowMove") then
    		-- в блоке персонаж двигается медленно, но не полностью стоит
    		return true
    	end
    	return true
    end

    function JJK:CanJump(character)
    	if not self:IsAlive(character) or self:IsStunned(character) then
    		return false
    	end
    	local folder = info(character)
    	if folder and (folder:FindFirstChild("Held") or folder:FindFirstChild("NoJump")) then
    		return false
    	end
    	local humanoid = character:FindFirstChildOfClass("Humanoid")
    	if humanoid and humanoid.JumpPower <= 0 then
    		return false
    	end
    	return true
    end

    function JJK:SetSprint(character, state)
    	if not character then
    		return false
    	end
    	local folder = info(character)
    	if folder and folder:FindFirstChild("NoSprint") then
    		-- родная система сама сбрасывает Sprint, не мешаем ей
    		return false
    	end
    	return pcall(function()
    		character:SetAttribute("Sprint", state or nil)
    	end)
    end

    function JJK:GetMoveScale(character)
    	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    	if not humanoid then
    		return 1
    	end
    	local scale = 1
    	local s1 = humanoid:GetAttribute("Speed")
    	local s2 = humanoid:GetAttribute("Speed2")
    	if typeof(s1) == "number" and s1 > 0 then
    		scale *= s1
    	end
    	if typeof(s2) == "number" and s2 > 0 then
    		scale *= s2
    	end
    	return scale
    end

    -- "Куда бежать" — в этой игре полезно знать про заряд неуязвимости (Evade)
    function JJK:GetEvade(character)
    	local evade = character and character:GetAttribute("Evade")
    	if typeof(evade) == "number" then
    		return math.clamp(evade / 50, 0, 1)
    	end
    	return 0
    end

    function JJK:GetStance(character)
    	local folder = info(character)
    	local stance = folder and folder:FindFirstChild("Stance")
    	if stance and stance:IsA("StringValue") then
    		return stance.Value
    	end
    	return nil
    end

    function JJK:IsInDangerState(character)
    	if not character then
    		return true
    	end
    	local folder = info(character)
    	if not folder then
    		return false
    	end
    	return folder:FindFirstChild("Knockback") ~= nil or folder:FindFirstChild("ForceEsc") ~= nil
    end

    function JJK:GetThreat(character)
    	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    	if not humanoid then
    		return 0
    	end
    	local hp = humanoid.Health / math.max(humanoid.MaxHealth, 1)
    	local threat = 0.2 + (1 - hp) * 0.45
    	if character:GetAttribute("Burst") then
    		threat += 0.15
    	end
    	return math.clamp(threat, 0, 1)
    end

    -- Карта игры: лучи и LOS пускаем только по навмешу
    function JJK:GetMapInclude()
    	local include = {}
    	local names = self.config and self.config.mapInclude or { "Map", "Domains", "Spawns" }
    	for _, name in ipairs(names) do
    		local instance = workspace:FindFirstChild(name)
    		if instance then
    			include[#include + 1] = instance
    		end
    	end
    	if #include == 0 then
    		local map = workspace:FindFirstChild("Map")
    		if map then
    			include[1] = map
    		end
    	end
    	return include
    end

    function JJK:GetCandidates()
    	local candidates = {}
    	local folder = workspace:FindFirstChild("Characters")
    	local seen = {}
    	if folder then
    		for _, model in ipairs(folder:GetChildren()) do
    			if model:IsA("Model") and not seen[model] then
    				seen[model] = true
    				candidates[#candidates + 1] = model
    			end
    		end
    	end
    	for _, player in ipairs(Players:GetPlayers()) do
    		local character = player.Character
    		if character and character.Parent and not seen[character] then
    			seen[character] = true
    			candidates[#candidates + 1] = character
    		end
    	end
    	return candidates
    end

    return JJK
end

__modules["game.Services"] = function()
    --!nonstrict
    -- pathfind: каталог сервисов и событий игры (взят из самого place-файла)
    -- сервисы = папки Knit Services, у каждой внутри RE с событиями.
    -- нужно, чтобы: (1) подставить сервис скилла, если у него нет атрибута Service,
    -- (2) понимать, какие механики в игре есть, и не гадать наугад.

    local Services = {}

    -- все сервисы игры (навыки персонажей, домены, движение, блок, античит)
    Services.LIST = {
    	"AbsoluteDestructionService", "AbsoluteService", "AchievementService", "AdaptationService",
    	"AmbushService", "AnkleCutterService", "AntiCheatService", "AppetizerService",
    	"ArroganceService", "BackstabService", "BeamService", "BigMovesService",
    	"BirdControlService", "BlackMucusService", "BleedoutService", "BlindRageService",
    	"BlindsideService", "BlockService", "BloodEdgeService", "BloodRainService",
    	"BluntCutService", "BluntTraumaService", "BodyDisfigureService", "BodyRepelService",
    	"BoostOn2Service", "BoostOnService", "BrothersService", "BruteForceService",
    	"BudShotService", "BuildService", "CachedPolicyService", "CandiesService",
    	"CaptureService", "CharlesService", "CheapShotService", "ChokeholdService",
    	"ChosoService", "CirclingService", "CleaveRushService", "CleaveService",
    	"CleavingWhirlService", "CleverService", "ClimaxJumpService", "CollapseService",
    	"CopyService", "CopyWheelService", "CouponService", "CreatorService",
    	"CrosscutService", "CrushJawService", "CrushingBlowService", "CrushingRushdownService",
    	"CursedBudsService", "CursedStrikesService", "CursoryImpactService", "CustomService",
    	"DebilitateService", "DebreeService", "DebugService", "DecisiveStrike2Service",
    	"DecisiveStrikeService", "DefenseResponseService", "DespairService", "DetachService",
    	"DirtyPlayService", "DiscordService", "DismantleService", "DismantleV2Service",
    	"DivergentFistService", "DivineDogService", "DivinePummelService", "DomainService",
    	"DreamsService", "DroneStrikeService", "DuelService", "EarthquakeService",
    	"ElbowDropService", "ElbowRushService", "EmoteService", "EnergyRippleService",
    	"EnergySurgeService", "ExecutionService", "ExperienceService", "ExtendSwingService",
    	"EyeCatchService", "FaceBlitzService", "FesteringStrikesService", "FeverBreakerService",
    	"FinalJudgementService", "FinalShowdownService", "FlameArrowService", "FlashFreezingService",
    	"FlecheService", "FlourishService", "FlowerBeamService", "FlowerFieldService",
    	"FocusStrikeService", "FurnaceArrowService", "GarageSaleService", "GarudaReboundService",
    	"GarudaStabService", "GojoService", "GokuService", "GraniteBlastService",
    	"GrappleService", "GreatSerpentService", "GroundPitchService", "GushingWoundService",
    	"HadNoIdeaService", "HakariService", "HanamiService", "HandicapService",
    	"HarutaService", "HeadSplitterService", "HeatEmissionService", "HeianService",
    	"HighTimeService", "HiromiService", "HitboxService", "HollowPurpleService",
    	"HomerunService", "HouseService", "IdleTransfigurationService", "IdolDebutService",
    	"ImpetusUpdraftService", "InfiniteVoidService", "InterrogateService", "ItadoriService",
    	"ItemService", "JoinService", "JudgeReachService", "JusticeServedService",
    	"KamehamehaService", "KamutokeService", "KiSpamService", "KnockbackService",
    	"KoganeService", "KurourushiService", "LapseBlueMaxService", "LapseBlueService",
    	"LassoService", "LeaderboardService", "LitteringService", "LocustService",
    	"LoveBeamService", "LuckyRushdownService", "LuckyVolleyService", "MahitoService",
    	"MahoragaService", "MahoragaUseService", "MalevolantShrineService", "ManjiKickService",
    	"MassBreakerService", "MaxElephantService", "MayhemService", "MechamaruService",
    	"MegumiService", "MeiMeiService", "MiracleCannonService", "Mokou1Service",
    	"Mokou2Service", "Mokou3Service", "Mokou4Service", "MokouService",
    	"MovementService", "MovesetService", "MurmurateService", "MutualLoveService",
    	"NanamiService", "NaoyaService", "NepService", "NueService",
    	"OutburstService", "OverLuckService", "PebbleThrowService", "PeopleService",
    	"PianoDropService", "PiercingBloodService", "PigeonViolaService", "PlasmaWaveService",
    	"PoleVaultService", "PressingChargesService", "ProfileCtaService", "ProjectionBreakerService",
    	"PuppetBarrageService", "RabbitEscapeService", "RagdollService", "RankedService",
    	"RapidPunchesService", "RatioBreakerService", "RedScaleService", "ReggieService",
    	"ReserveBallService", "ResoluteSlashService", "ResoluteSwingService", "ReversalRedMaxService",
    	"ReversalRedService", "RevolveService", "RikaDownslamService", "RikaGrabService",
    	"RikaHaymakerService", "RikaLaunchService", "RikaLoveBeamService", "RikaService",
    	"RikaSlamService", "RikaSmashService", "RikaThrowService", "RisingRageService",
    	"RoachSwarmService", "RoadRageService", "RootRampageService", "RootSurfService",
    	"RootSwarmService", "RoughEnergyService", "RouletteService", "RuptureService",
    	"RushService", "RyuService", "SacrilegiousService", "SeaOfBranchesService",
    	"SecondHelpingService", "SecondWindService", "SelfPerfectionService", "SettingsService",
    	"SeveranceKickService", "SeveringPathService", "ShadowSwarmService", "SharpenService",
    	"ShopService", "ShutUpService", "ShutterDoorService", "SkyDistortionService",
    	"SlicingExorcismService", "SoulfireService", "SpeedCrashService", "SpikeWrathService",
    	"StabilizeService", "StaffExtendService", "StaffUppercutService", "StockpileService",
    	"SuperTzeService", "SupernovaService", "SurgingThornsService", "SwiftKickService",
    	"TechniqueChargeService", "TelemetryService", "TendrilGrabService", "ThinIceBreakerService",
    	"ThirdWheelService", "ThisDessertService", "TimeCellMoonPalaceService", "ToadService",
    	"TodoService", "TojiService", "TopSpeedService", "TranscendService",
    	"TripService", "TripleSentenceService", "TurbulanceService", "TwofoldKickService",
    	"UltraCannon2Service", "UltraCannonService", "UltraSpinService", "UnsatisfiedService",
    	"UroService", "VRService", "VeilstepService", "VerdictService",
    	"WerentInvitedService", "WhatAreYouAfterService", "WhiplashService", "WideSPStrikesService",
    	"WingKingService", "WingThrowService", "WorkshopService", "YukiService",
    	"YutaService",
    }

    -- общие события, которые встречаются у сервисов (RE.<имя>)
    Services.EVENTS = {
    	"AcceptRules", "Action", "Activated", "Activated2",
    	"Awaken", "BuildEvent", "BuildExperiencePlaytestTeleport", "Buy",
    	"CFix", "CanChatWith", "Change", "ChangeInv",
    	"ChangeMVP", "ChangeSkin", "Chase", "Chat",
    	"CmdrEvent", "Code", "Create", "CreateOrJoinParty",
    	"CustomUpload", "Daily", "Dash", "DataLoad",
    	"DataQuery", "Deactivated", "Debree", "Debug",
    	"Delete", "Destroy", "Donate", "Drop",
    	"DropkickHitbox", "Effects", "EjectHitbox", "Emote",
    	"EmoteEnd", "Equip", "Event", "ExpChatFeatureValueChanged",
    	"FX", "Favourite", "Filter", "ForceFun",
    	"Give", "Hitbox", "IntegrityCheckProcessorKey2_AutomaticAssetCaptureSender_LocalizationService", "IntegrityCheckProcessorKey2_DynamicTranslationSender_LocalizationService",
    	"IntegrityCheckProcessorKey2_LocalizationTableAnalyticsSender_LocalizationService", "IntegrityCheckProcessorKey2_TextSafetyAnalyticsSender_LocalizationService", "JumpRequest", "LOOK",
    	"Load", "LoadPack", "Loaded", "M1",
    	"M2", "MatchEnd", "Melee", "Message",
    	"MobileLayout", "ModerateChatSettingUpdated", "MoveAway", "MoveIn",
    	"NewPlayerCanManageDetails", "NewPlayerGroupDetails", "Notification", "OpenShop",
    	"PARTICLE", "Packs", "PlatformLeaderboardPush", "PlatformLeaderboardTabClosed",
    	"PlatformLeaderboardTabOpened", "Playlist", "Preview", "Purchase",
    	"ReferredPlayerJoin", "RemoteEvent", "Report", "Request",
    	"RequestDeviceCameraOrientationCapability", "RequestPlayerProfileSettings", "Reset", "ResetDash",
    	"Respawn", "RightActivated", "RightDeactivated", "SFX",
    	"SendPlayerBlockList", "SendPlayerProfileSettings", "SendRobux", "ServerSideBulkPurchaseEvent",
    	"SetDialogInUse", "SetPlayerBlockList", "SetUserActive", "Setting",
    	"ShowFriendJoinedPlayerToast", "ShowPlayerJoinedFriendsToast", "SlotName", "Special",
    	"Spectate", "Talk", "Teleport", "TeleportToPurchasedVIPServer",
    	"Throwable", "Ultimate", "UltimateEnchain", "Unban",
    	"Update", "UpdateLocalPlayerBlockList", "UpdateLog", "UpdateOdds",
    	"UpdatePlayerBlockList", "UpdatePlayerProfileSettings", "Upload", "Votekick",
    	"Vows", "Weekly",
    }

    -- сервисы, которые точно есть на клиенте и нужны бою
    Services.CORE = {
    	MovesetService = true,
    	MovementService = true,
    	BlockService = true,
    	HitboxService = true,
    	DomainService = true,
    	CustomService = true,
    	ItemService = true,
    	AntiCheatService = true,
    	RagdollService = true,
    }

    local index = nil

    local function normalize(text)
    	if type(text) ~= "string" then
    		return ""
    	end
    	return (string.lower(text):gsub("[^%w]", ""))
    end

    function Services.Index()
    	if index then
    		return index
    	end
    	index = {}
    	for _, name in ipairs(Services.LIST) do
    		index[normalize(name)] = name
    	end
    	return index
    end

    -- "Severing Path" -> "SeveringPathService", "Outburst" -> "OutburstService"
    function Services.Match(text)
    	local key = normalize(text)
    	if key == "" then
    		return nil
    	end
    	local map = Services.Index()
    	if map[key .. "service"] then
    		return map[key .. "service"]
    	end
    	if map[key] then
    		return map[key]
    	end
    	-- частичное совпадение: имя скилла в игре короче имени сервиса
    	local best, bestLength = nil, 0
    	for normalized, name in pairs(map) do
    		if #normalized >= 6 and (normalized:find(key, 1, true) == 1 or key:find(normalized, 1, true) == 1) then
    			if #normalized > bestLength then
    				best, bestLength = name, #normalized
    			end
    		end
    	end
    	return best
    end

    function Services.IsKnown(name)
    	if type(name) ~= "string" then
    		return false
    	end
    	return Services.Index()[normalize(name)] ~= nil
    end

    -- все сервисы, чьё имя начинается с префикса персонажа (Rika* -> Рика)
    function Services.StartingWith(prefix)
    	local out = {}
    	local key = normalize(prefix)
    	if key == "" then
    		return out
    	end
    	for _, name in ipairs(Services.LIST) do
    		if normalize(name):find(key, 1, true) == 1 then
    			out[#out + 1] = name
    		end
    	end
    	return out
    end

    function Services.Count()
    	return #Services.LIST
    end

    return Services
end

__modules["game.Remotes"] = function()
    --!nonstrict
    -- pathfind: доступ к knit-remotes игры

    local ReplicatedStorage = game:GetService("ReplicatedStorage")

    local Remotes = {}
    Remotes.__index = Remotes

    function Remotes.new(ctx)
    	return setmetatable({
    		ctx = ctx,
    		events = {},
    		services = nil,
    		warned = {},
    		calls = 0,
    	}, Remotes)
    end

    function Remotes:Root()
    	local cachedServices = self.services
    	if cachedServices and cachedServices.Parent then
    		return cachedServices
    	end

    	local knit = ReplicatedStorage:FindFirstChild("Knit")
    	local knitModule = knit and knit:FindFirstChild("Knit")
    	local services = knitModule and knitModule:FindFirstChild("Services")
    	self.services = services
    	return services
    end

    function Remotes:Service(name)
    	local root = self:Root()
    	if not root then
    		return nil
    	end
    	local service = root:FindFirstChild(name)
    	if not service then
    		return nil
    	end
    	return service:FindFirstChild("RE") or service:FindFirstChild("RF") or service
    end

    function Remotes:Event(serviceName, action)
    	local key = tostring(serviceName) .. "/" .. tostring(action)
    	local cached = self.events[key]
    	if cached and cached.Parent then
    		return cached
    	end

    	local folder = self:Service(serviceName)
    	local event = folder and (folder:FindFirstChild(action) or folder:FindFirstChild(action .. "Event"))
    	self.events[key] = event
    	return event
    end

    function Remotes:WarnMissing(name)
    	if self.warned[name] or not self.ctx.config.log then
    		return
    	end
    	self.warned[name] = true
    	warn("[pathfind] remote не найден: " .. name)
    end

    -- fire с любым числом аргументов, ошибки не всплывают
    function Remotes:Fire(serviceName, action, ...)
    	local event = self:Event(serviceName, action)
    	if not event then
    		self:WarnMissing(serviceName .. "." .. action)
    		return false
    	end

    	local args = table.pack(...)
    	local ok = pcall(function()
    		if event:IsA("RemoteEvent") or event:IsA("UnreliableRemoteEvent") then
    			event:FireServer(table.unpack(args, 1, args.n))
    		elseif event:IsA("BindableEvent") then
    			event:Fire(table.unpack(args, 1, args.n))
    		elseif event:IsA("RemoteFunction") then
    			event:InvokeServer(table.unpack(args, 1, args.n))
    		else
    			error("неизвестный тип remote")
    		end
    	end)

    	if ok then
    		self.calls += 1
    	end
    	return ok
    end

    function Remotes:Invoke(serviceName, action, ...)
    	local event = self:Event(serviceName, action)
    	if not event or not event:IsA("RemoteFunction") then
    		return nil
    	end
    	local args = table.pack(...)
    	local ok, result = pcall(function()
    		return event:InvokeServer(table.unpack(args, 1, args.n))
    	end)
    	if not ok then
    		return nil
    	end
    	return result
    end

    -- доступ к knit-контроллерам/сервисам игры (как в её родных скриптах)
    function Remotes:Knit()
    	if self.knit ~= nil then
    		return self.knit or nil
    	end

    	local knit = ReplicatedStorage:FindFirstChild("Knit")
    	local module = knit and knit:FindFirstChild("Knit")
    	if not module then
    		self.knit = false
    		return nil
    	end

    	local ok, result = pcall(require, module)
    	self.knit = (ok and type(result) == "table") and result or false
    	return self.knit or nil
    end

    function Remotes:GetController(name)
    	local knit = self:Knit()
    	if not knit then
    		return nil
    	end
    	local ok, controller = pcall(function()
    		return knit:GetController(name)
    	end)
    	if ok and type(controller) == "table" then
    		return controller
    	end
    	return nil
    end

    function Remotes:GetService(name)
    	local knit = self:Knit()
    	if not knit then
    		return nil
    	end
    	local ok, service = pcall(function()
    		return knit:GetService(name)
    	end)
    	if ok and type(service) == "table" then
    		return service
    	end
    	return nil
    end

    -- список контроллеров игры (Knit/Controllers)
    function Remotes:Controllers()
    	local knit = ReplicatedStorage:FindFirstChild("Knit")
    	local module = knit and knit:FindFirstChild("Knit")
    	local folder = module and module:FindFirstChild("Controllers")
    	if not folder then
    		return {}
    	end
    	return folder:GetChildren()
    end

    -- вызвать родной контроллер игры: это тот же код, что работает при нажатии клавиши
    function Remotes:CallController(pattern, method, ...)
    	local needle = tostring(pattern):lower()
    	local args = table.pack(...)
    	for _, child in ipairs(self:Controllers()) do
    		local name = tostring(child.Name):lower()
    		if name:find(needle, 1, true) then
    			local controller = self:GetController(child.Name)
    			local fn = controller and controller[method]
    			if type(fn) == "function" then
    				local ok = pcall(fn, controller, table.unpack(args, 1, args.n))
    				if ok then
    					return true
    				end
    			end
    		end
    	end
    	return false
    end

    function Remotes:Has(serviceName, action)
    	return self:Event(serviceName, action) ~= nil
    end

    return Remotes
end

__modules["game.Input"] = function()
    --!nonstrict
    -- pathfind: ввод как у игрока — виртуальные клавиши/мышь (то, что делает сам игрок)

    local UserInputService = game:GetService("UserInputService")

    local Input = {}
    Input.__index = Input
    Input.cfg = nil

    local KEYCODES = {
    	[1] = Enum.KeyCode.One,
    	[2] = Enum.KeyCode.Two,
    	[3] = Enum.KeyCode.Three,
    	[4] = Enum.KeyCode.Four,
    	[5] = Enum.KeyCode.Five,
    }

    function Input.new(ctx)
    	return setmetatable({
    		ctx = ctx,
    		vim = nil,
    		checked = false,
    		held = {},
    		lastKey = nil,
    		lastAt = 0,
    	}, Input)
    end

    function Input:Now()
    	return os.clock()
    end

    -- бэкенд ввода: VirtualInputManager (лучший случай) или функции экзекьютора
    -- (keypress/mouse1click), иначе остаётся только remote — а он в этой игре удары не проводит
    function Input:Executor()
    	if self.executor ~= nil then
    		return self.executor or nil
    	end
    	local env = getgenv and getgenv() or _G
    	if not env then
    		self.executor = false
    		return nil
    	end
    	local api = {}
    	local function pick(...)
    		for _, name in ipairs({ ... }) do
    			if type(env[name]) == "function" then
    				api[name] = env[name]
    				return true
    			end
    		end
    		return false
    	end
    	local hasKeys = pick("keypress", "key_press") and true or false
    	local hasClick = pick("mouse1click", "mouse1press", "mouse1release") and true or false
    	if not hasKeys and not hasClick then
    		self.executor = false
    		return nil
    	end
    	api.hasKeys = hasKeys
    	api.hasClick = hasClick
    	self.executor = api
    	return api
    end

    -- проба ввода: реально ли экзекьютор доносит клавиши и клики до игры.
    -- Делается один раз на старте: жмём нейтральную клавишу и клик, ловим InputBegan.
    function Input:Probe()
    	if self.probed then
    		return self.probe
    	end
    	self.probed = true
    	local result = { key = false, click = false, backend = self:BackendName() }
    	local seen = { key = false, click = false }
    	local connection
    	pcall(function()
    		connection = UserInputService.InputBegan:Connect(function(input)
    			if input.UserInputType and input.UserInputType.Name == "Keyboard" then
    				seen.key = true
    			elseif input.UserInputType and input.UserInputType.Name == "MouseButton1" then
    				seen.click = true
    			end
    		end)
    	end)

    	-- нейтральная клавиша: F13 почти никогда ничего не делает в игре
    	pcall(function()
    		self:Tap(Enum.KeyCode.F13, 0.05)
    	end)
    	pcall(function()
    		self:Click()
    	end)
    	task.wait(self.cfg and self.cfg.probeWait or 0.25)

    	result.key = seen.key
    	result.click = seen.click
    	if connection then
    		pcall(function()
    			connection:Disconnect()
    		end)
    	end
    	self.probe = result
    	-- если виртуальный ввод не дошёл, но у экзекьютора есть свои функции — проверим их
    	if not result.key or not result.click then
    		local api = self:Executor()
    		if api then
    			seen.key, seen.click = false, false
    			local conn2
    			pcall(function()
    				conn2 = UserInputService.InputBegan:Connect(function(input)
    					if input.UserInputType and input.UserInputType.Name == "Keyboard" then
    						seen.key = true
    					elseif input.UserInputType and input.UserInputType.Name == "MouseButton1" then
    						seen.click = true
    					end
    				end)
    			end)
    			if api.hasKeys then
    				pcall(function()
    					self:Tap(Enum.KeyCode.F13, 0.05)
    				end)
    			end
    			if api.hasClick then
    				pcall(function()
    					self:Click()
    				end)
    			end
    			task.wait(self.cfg and self.cfg.probeWait or 0.25)
    			result.key = result.key or seen.key
    			result.click = result.click or seen.click
    			if conn2 then
    				pcall(function()
    					conn2:Disconnect()
    				end)
    			end
    			if seen.key or seen.click then
    				result.backend = "executor"
    			end
    		end
    	end
    	self.probe = result
    	if type(warn) == "function" then
    		warn(("[pathfind] ввод: backend=%s клавиши=%s клик=%s"):format(
    			tostring(result.backend),
    			tostring(result.key),
    			tostring(result.click)
    		))
    	end
    	return result
    end

    function Input:CanKey()
    	if self.probe then
    		return self.probe.key
    	end
    	return self:Vim() ~= nil or (self:Executor() ~= nil and self:Executor().hasKeys)
    end

    function Input:CanClick()
    	if self.probe then
    		return self.probe.click
    	end
    	return self:Vim() ~= nil or (self:Executor() ~= nil and self:Executor().hasClick)
    end

    function Input:BackendName()
    	if self:Vim() then
    		return "vim"
    	end
    	local api = self:Executor()
    	if api then
    		return "executor"
    	end
    	return "remote"
    end

    function Input:Vim()
    	if self.checked then
    		return self.vim
    	end
    	self.checked = true
    	local ok, service = pcall(function()
    		return game:GetService("VirtualInputManager")
    	end)
    	if ok and service and service.SendKeyEvent then
    		self.vim = service
    	else
    		self.vim = false
    	end
    	return self.vim or nil
    end

    function Input:Available()
    	return self:Vim() ~= nil
    end

    -- клавиша по атрибуту Key (1..5) или по имени
    function Input:KeyOf(entry)
    	if not entry then
    		return nil
    	end
    	local key = entry.key
    	if typeof(key) == "number" or type(key) == "number" then
    		return KEYCODES[key]
    	end
    	if type(key) == "string" and key ~= "" then
    		local ok, code = pcall(function()
    			return Enum.KeyCode[key]
    		end)
    		if ok and code then
    			return code
    		end
    	end
    	local name = entry.name or entry
    	if type(name) == "string" then
    		local ok, code = pcall(function()
    			return Enum.KeyCode[name]
    		end)
    		if ok and code then
    			return code
    		end
    	end
    	return nil
    end

    local function keyName(code)
    	if not code then
    		return "?"
    	end
    	local ok, name = pcall(function()
    		return code.Name
    	end)
    	if ok and type(name) == "string" then
    		return name
    	end
    	return tostring(code)
    end

    function Input:KeyDown(code)
    	if not code then
    		return false
    	end
    	local vim = self:Vim()
    	if not vim then
    		local api = self:Executor()
    		if not api or not api.hasKeys then
    			return false
    		end
    		local fn = api.keypress or api.key_press
    		-- разные экзекьюторы ждут Enum.KeyCode или строку
    		local ok = pcall(fn, code)
    		if not ok then
    			ok = pcall(fn, keyName(code))
    		end
    		if ok then
    			self.held[keyName(code)] = true
    			self.lastKey = code
    			self.lastAt = self:Now()
    		end
    		return ok
    	end
    	local ok = pcall(function()
    		vim:SendKeyEvent(true, code, false, game)
    	end)
    	if ok then
    		self.held[keyName(code)] = true
    		self.lastKey = code
    		self.lastAt = self:Now()
    	end
    	return ok
    end

    function Input:KeyUp(code)
    	if not code then
    		return false
    	end
    	local vim = self:Vim()
    	if not vim then
    		local api = self:Executor()
    		self.held[keyName(code)] = nil
    		if not api or not api.hasKeys then
    			return false
    		end
    		local release = api.keyrelease or api.key_release
    		if release then
    			pcall(release, code)
    		end
    		return true
    	end
    	local ok = pcall(function()
    		vim:SendKeyEvent(false, code, false, game)
    	end)
    	self.held[keyName(code)] = nil
    	return ok
    end

    -- нажатие с отпусканием через delay (игра видит обычный тап)
    function Input:Tap(code, hold)
    	if not self:KeyDown(code) then
    		return false
    	end
    	local seconds = hold or 0.06
    	task.delay(seconds, function()
    		pcall(function()
    			self:KeyUp(code)
    		end)
    	end)
    	return true
    end

    function Input:ReleaseAll()
    	for index, code in pairs(KEYCODES) do
    		if self.held[keyName(code)] then
    			self:KeyUp(KEYCODES[index])
    		end
    	end
    	self.held = {}
    end

    -- клик мышью по центру экрана (запасной путь для m1)
    function Input:Click(button)
    	local vim = self:Vim()
    	if not vim or not vim.SendMouseButtonEvent then
    		local api = self:Executor()
    		if api and api.hasClick then
    			if api.mouse1click then
    				return (pcall(api.mouse1click))
    			end
    			local downOk = pcall(api.mouse1press)
    			task.delay(0.06, function()
    				pcall(api.mouse1release)
    			end)
    			return downOk
    		end
    		return false
    	end
    	local camera = workspace.CurrentCamera
    	local size = camera and (camera.ViewportSize or nil) or nil
    	local x = size and math.floor(size.X / 2) or 400
    	local y = size and math.floor(size.Y / 2) or 300

    	local which = button or 1
    	local ok = pcall(function()
    		vim:SendMouseButtonEvent(x, y, which, true, game, 1)
    	end)
    	if ok then
    		task.delay(0.06, function()
    			pcall(function()
    				vim:SendMouseButtonEvent(x, y, which, false, game, 1)
    			end)
    		end)
    	elseif which ~= 0 then
    		-- часть экзекьюторов ждёт 0 вместо 1
    		ok = pcall(function()
    			vim:SendMouseButtonEvent(x, y, 0, true, game, 1)
    		end)
    		if ok then
    			task.delay(0.06, function()
    				pcall(function()
    					vim:SendMouseButtonEvent(x, y, 0, false, game, 1)
    				end)
    			end)
    		end
    	end
    	return ok
    end

    -- правый клик (M2/тяжёлый) — реальный ввод, как у игрока
    function Input:RightClick()
    	local vim = self:Vim()
    	if not vim or not vim.SendMouseButtonEvent then
    		local api = self:Executor()
    		if api and api.hasClick then
    			local fn = api.mouse2click
    			if type(fn) == "function" then
    				return (pcall(fn))
    			end
    		end
    		return false
    	end
    	local camera = workspace.CurrentCamera
    	local size = camera and camera.ViewportSize or nil
    	local x = size and math.floor(size.X / 2) or 400
    	local y = size and math.floor(size.Y / 2) or 300
    	local ok = pcall(function()
    		vim:SendMouseButtonEvent(x, y, 2, true, game, 1)
    	end)
    	if ok then
    		task.delay(0.06, function()
    			pcall(function()
    				vim:SendMouseButtonEvent(x, y, 2, false, game, 1)
    			end)
    		end)
    	end
    	return ok
    end

    return Input
end

__modules["game.Moveset"] = function()
    --!nonstrict
    -- pathfind: чтение скиллов персонажа (character.Moveset)

    local Moveset = {}
    Moveset.__index = Moveset

    function Moveset.new(ctx)
    	return setmetatable({ ctx = ctx, cache = {}, stamp = 0 }, Moveset)
    end

    -- персонаж берём живой: при смене персонажа/респавне модель пересоздаётся
    function Moveset:Character()
    	local combat = self.ctx.combat
    	if combat and combat.Character then
    		local ok, character = pcall(function()
    			return combat:Character()
    		end)
    		if ok and character then
    			return character
    		end
    	end
    	return self.ctx.motor and self.ctx.motor.character
    end

    function Moveset:Name()
    	local character = self:Character()
    	if not character then
    		return nil
    	end
    	local ok, name = pcall(function()
    		return character:GetAttribute("Moveset")
    	end)
    	if ok and type(name) == "string" and name ~= "" then
    		return name
    	end
    	return nil
    end

    function Moveset:Folder()
    	local character = self:Character()
    	if not character then
    		return nil
    	end
    	local folder = character:FindFirstChild("Moveset")
    	-- мувсет заменили (смена персонажа): локальные защёлки старого уже не нужны
    	if folder ~= self.folderRef then
    		self.folderRef = folder
    		self.cache = {}
    		self.stamp = (self.stamp or 0) + 1
    	end
    	return folder
    end

    function Moveset:Now()
    	local ok, value = pcall(function()
    		return workspace:GetServerTimeNow()
    	end)
    	if ok and typeof(value) == "number" then
    		return value
    	end
    	return os.clock()
    end

    -- вложенная папка мувсета (Рика у Yuta и подобные): активна, если Toggled ~= false
    function Moveset:GroupOf(skill)
    	local item = type(skill) == "table" and (skill.item or skill) or skill
    	if not item then
    		return nil
    	end
    	local ok, group = pcall(function()
    		local parent = item.Parent
    		if parent and parent:IsA("Folder") then
    			return parent
    		end
    		return nil
    	end)
    	if ok then
    		return group
    	end
    	return nil
    end

    -- можно ли вообще применять скилл: у выключенной группы (Рика не призвана) — нет
    function Moveset:Active(skill)
    	local group = self:GroupOf(skill)
    	if not group then
    		return true
    	end
    	local folder = self:Folder()
    	if folder and group == folder then
    		return true
    	end
    	local ok, toggled = pcall(function()
    		return group:GetAttribute("Toggled")
    	end)
    	if ok and toggled == false then
    		return false
    	end
    	return true
    end

    -- список скиллов с атрибутами (key / service / tip / readyAt), включая вложенные группы
    function Moveset:List()
    	local folder = self:Folder()
    	local list = {}
    	if not folder then
    		return list
    	end

    	local items = {}
    	local okChildren, children = pcall(function()
    		return folder:GetChildren()
    	end)
    	if okChildren and children then
    		for _, child in ipairs(children) do
    			items[#items + 1] = child
    			-- папка-группа (Рика): её скиллы тоже наши, но только пока группа включена
    			if child:IsA("Folder") then
    				local okToggled, toggled = pcall(function()
    					return child:GetAttribute("Toggled")
    				end)
    				if okToggled and toggled ~= false then
    					local okNested, nested = pcall(function()
    						return child:GetChildren()
    					end)
    					if okNested and nested then
    						for _, inner in ipairs(nested) do
    							items[#items + 1] = inner
    						end
    					end
    				end
    			end
    		end
    	end

    	for _, item in ipairs(items) do
    		if item:IsA("ValueBase") then
    			list[#list + 1] = {
    				item = item,
    				name = item.Name,
    				value = item.Value,
    				key = item:GetAttribute("Key"),
    				service = item:GetAttribute("Service"),
    				tip = item:GetAttribute("Tip"),
    				lastUse = item:GetAttribute("LastUse"),
    				readyAt = item:GetAttribute("ReadyAt"),
    				awake = item:GetAttribute("AWK"),
    				awake2 = item:GetAttribute("AWK2"),
    			}
    		end
    	end

    	return list
    end

    function Moveset:Find(query)
    	if query == nil then
    		return nil
    	end

    	for _, skill in ipairs(self:List()) do
    		if skill.item == query then
    			return skill
    		end
    		if type(query) == "string" then
    			if skill.name == query or string.lower(skill.name) == string.lower(query) then
    				return skill
    			end
    		elseif type(query) == "number" and skill.key == query then
    			return skill
    		end
    	end

    	return nil
    end

    function Moveset:ByKey(key)
    	for _, skill in ipairs(self:List()) do
    		if skill.key == key then
    			return skill
    		end
    	end
    	return nil
    end

    -- принимаем и entry-таблицу, и сам инстанс скилла, и имя/клавишу
    function Moveset:Entry(skill)
    	if skill == nil then
    		return nil
    	end
    	if type(skill) == "string" or type(skill) == "number" then
    		return self:Find(skill)
    	end
    	if type(skill) == "table" and skill.item == nil then
    		return self:Find(skill)
    	end
    	return skill
    end

    function Moveset:Ready(skill)
    	skill = self:Entry(skill)
    	if not skill or not skill.item.Parent then
    		return false
    	end
    	if not self:Active(skill) then
    		return false
    	end

    	local readyAt = skill.item:GetAttribute("ReadyAt")
    	if typeof(readyAt) == "number" and readyAt > 0 then
    		return self:Now() >= readyAt
    	end

    	local lastUse = skill.item:GetAttribute("LastUse")
    	if typeof(lastUse) == "number" and lastUse > 0 then
    		local cooldown = skill.item:GetAttribute("Cooldown") or skill.item:GetAttribute("CD")
    		if typeof(cooldown) == "number" and cooldown > 0 then
    			return (self:Now() - lastUse) >= cooldown
    		end
    	end

    	local localUntil = self.cache[skill.name]
    	if localUntil and self:Now() < localUntil then
    		return false
    	end

    	return true
    end

    -- локальная защёлка, чтобы не спамить один и тот же скилл
    function Moveset:MarkUsed(skill, seconds)
    	skill = self:Entry(skill)
    	if not skill then
    		return
    	end
    	self.cache[skill.name] = self:Now() + (seconds or 0.4)
    end

    function Moveset:Count()
    	return #self:List()
    end

    return Moveset
end

__modules["game.Combat"] = function()
    --!nonstrict
    -- pathfind: бой через родные события/клавиши игры с проверкой по атрибутам

    local Services = __req("game.Services")

    local Combat = {}
    Combat.__index = Combat

    local DASH_SERVICE = "MovementService"
    local BLOCK_SERVICE = "BlockService"
    local ITEM_SERVICE = "ItemService"

    local M1_CHAIN_MAX = 5

    function Combat.new(ctx)
    	return setmetatable({
    		ctx = ctx,
    		cfg = ctx.config.combat or {},
    		cooldowns = {},
    		stats = {},
    		check = nil,
    		blocking = false,
    		held = nil,
    		lastReason = nil,
    		lastM1At = 0,
    		lastSkillAt = 0,
    		castSince = nil,
    		castStaleAt = nil,
    		m1SentAt = nil,
    		m1Unconfirmed = 0,
    		heldSince = 0,
    		m1Sent = 0,
    	}, Combat)
    end

    function Combat:Now()
    	return os.clock()
    end

    -- серверное время: по нему живут LastM1 / LastUse / ReadyAt
    function Combat:ServerNow()
    	local ok, value = pcall(function()
    		return workspace:GetServerTimeNow()
    	end)
    	if ok and typeof(value) == "number" then
    		return value
    	end
    	return os.clock()
    end

    -- сколько секунд назад был штамп; часы сервера и клиента могут расходиться
    function Combat:Since(stamp)
    	if typeof(stamp) ~= "number" or stamp <= 0 then
    		return math.huge
    	end
    	local delta = self:ServerNow() - stamp
    	if delta < -1 then
    		return math.huge
    	end
    	return math.max(delta, 0)
    end

    function Combat:Character()
    	local motor = self.ctx.motor
    	local character = motor and motor.character

    	-- Персонажа могли пересоздать (смена персонажа в игре): тогда Player.Character
    	-- уже другая модель, а в моторе осталась старая. Источник правды — Player.Character.
    	local player = self.ctx.localPlayer
    	if character and player then
    		local ok, current = pcall(function()
    			return player.Character
    		end)
    		if ok and current and current ~= character then
    			return current
    		end
    	end

    	return character
    end

    function Combat:Root()
    	return self.ctx.motor and self.ctx.motor.root
    end

    -- корень цели: принимаем и сущность из perception, и модель
    function Combat:TargetRoot(target)
    	if not target then
    		return nil
    	end

    	-- у инстанса нельзя читать несуществующее поле: сначала тип, потом поля
    	if typeof(target) == "Instance" then
    		local ok, root = pcall(function()
    			return target:FindFirstChild("HumanoidRootPart") or target.PrimaryPart
    		end)
    		if ok then
    			return root
    		end
    		return nil
    	end

    	if type(target) == "table" then
    		return target.root
    	end

    	return nil
    end

    -- доля своего hp (0..1): по ней решаем, лечиться или драться
    function Combat:Health()
    	local char = self:Character()
    	if not char then
    		return 0
    	end
    	local hum = char:FindFirstChildOfClass("Humanoid")
    	if not hum or hum.MaxHealth <= 0 then
    		return 0
    	end
    	return hum.Health / hum.MaxHealth
    end

    function Combat:Info()
    	local character = self:Character()
    	return character and character:FindFirstChild("Info")
    end

    function Combat:Attr(name)
    	local character = self:Character()
    	if not character then
    		return nil
    	end
    	local ok, value = pcall(function()
    		return character:GetAttribute(name)
    	end)
    	if ok then
    		return value
    	end
    	return nil
    end

    function Combat:Chain()
    	local value = self:Attr("CurrentM1")
    	if typeof(value) == "number" then
    		return value
    	end
    	return 0
    end

    function Combat:LastM1()
    	return self:Attr("LastM1")
    end

    function Combat:Evade()
    	local value = self:Attr("Evade")
    	if typeof(value) == "number" then
    		return value
    	end
    	return 100
    end

    function Combat:MovesetName()
    	local value = self:Attr("Moveset")
    	if type(value) == "string" and value ~= "" then
    		return value
    	end
    	return nil
    end

    function Combat:MovesetService()
    	local name = self:MovesetName()
    	if not name then
    		return nil
    	end
    	return name .. "Service"
    end

    -- сервис скилла: сначала атрибут Service, иначе ищем по имени в каталоге игры
    function Combat:ServiceOf(entry)
    	if not entry or not entry.item then
    		return nil
    	end
    	local service = entry.item:GetAttribute("Service")
    	if type(service) == "string" and service ~= "" then
    		return service
    	end
    	if self.cfg.serviceFallback == false then
    		return nil
    	end
    	local guessed = Services.Match(entry.name)
    	if guessed then
    		self.stats.serviceGuessed = (self.stats.serviceGuessed or 0) + 1
    	end
    	return guessed
    end

    function Combat:KnownServiceCount()
    	return Services.Count()
    end

    function Combat:Cooldown(name, seconds)
    	local untilTime = self.cooldowns[name]
    	if untilTime and self:Now() < untilTime then
    		return false
    	end
    	self.cooldowns[name] = self:Now() + (seconds or 0)
    	return true
    end

    -- откат кулдауна: попытка, которая не нашла remote, не должна тратить ульту
    function Combat:CooldownReset(name)
    	self.cooldowns[name] = nil
    end

    function Combat:CanAct()
    	local character = self:Character()
    	if not character then
    		return false
    	end
    	if self:Attr("Dead") == true then
    		return false
    	end

    	local ragdoll = self:Attr("Ragdoll")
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

    -- Каст: Info.InSkill иногда остаётся висеть после скилла и блокирует всю ротацию.
    -- Поэтому каст считается настоящим только castMax секунд и только если реально
    -- был наш скилл/удар — иначе флаг считается мусором и игнорируется.
    function Combat:IsCasting()
    	local info = self:Info()
    	if not info then
    		self.castSince = nil
    		return false
    	end
    	local casting = info:FindFirstChild("InSkill") ~= nil or info:FindFirstChild("Casting") ~= nil
    	if not casting then
    		self.castSince = nil
    		return false
    	end

    	local now = self:Now()
    	self.castSince = self.castSince or now
    	local fresh = false
    	if now - self.lastSkillAt < (self.cfg.castMax or 1.2) then
    		fresh = true
    	end
    	if not fresh and self:Since(self:LastM1()) < (self.cfg.castMax or 1.2) then
    		fresh = true
    	end
    	if not fresh then
    		local moveset = self.ctx.moveset
    		if moveset then
    			local ok, list = pcall(function()
    				return moveset:List()
    			end)
    			if ok and list then
    				for _, entry in ipairs(list) do
    					local lastUse = entry.item:GetAttribute("LastUse")
    					if typeof(lastUse) == "number" and self:Since(lastUse) < (self.cfg.castMax or 1.2) then
    						fresh = true
    						break
    					end
    				end
    			end
    		end
    	end

    	if fresh and (now - self.castSince) <= (self.cfg.castMax or 1.2) then
    		return true
    	end

    	-- залипший флаг: считаем, что персонаж свободен
    	if not self.castStaleAt or (now - self.castStaleAt) > 5 then
    		self.castStaleAt = now
    		self.stats.castStale = (self.stats.castStale or 0) + 1
    	end
    	if (now - self.castSince) > (self.cfg.castMax or 1.2) * 2 then
    		self.castSince = nil
    	end
    	return false
    end

    function Combat:IsHolding()
    	local held = self.held
    	return held ~= nil and self:Now() < held.untilTime
    end

    function Combat:IsBlocking()
    	local info = self:Info()
    	return (info and info:FindFirstChild("Block") ~= nil) or self.blocking
    end

    function Combat:Reach()
    	return self.cfg.meleeRange or 5.5
    end

    -- цепочка m1 закончилась (5 ударов) — нужен короткий отдых, иначе игра не примет удар
    function Combat:ChainExhausted()
    	if self:Chain() < M1_CHAIN_MAX then
    		return false
    	end
    	return self:Since(self:LastM1()) < (self.cfg.m1Recover or 0.9)
    end

    -- цель ещё в хитстане после нашего удара: окно для скилла
    function Combat:HitWindow()
    	return self:Since(self:LastM1()) <= (self.cfg.hitstunWindow or 0.8)
    end

    -- прицел: игра считает направление удара и скиллов по камере
    function Combat:Aim(target)
    	local camera = workspace.CurrentCamera
    	local root = self:TargetRoot(target)
    	if not camera or not root then
    		return false
    	end
    	local origin = camera.CFrame.Position
    	if (root.Position - origin).Magnitude > (self.cfg.aimRange or 45) then
    		return false
    	end
    	local goal = CFrame.lookAt(origin, root.Position + Vector3.new(0, self.cfg.aimHeight or 1, 0))
    	local dt = (self.ctx.motor and self.ctx.motor.lastDt) or (1 / 60)
    	local alpha = 1 - math.exp(-(self.cfg.aimLambda or 16) * dt)
    	local ok = pcall(function()
    		camera.CFrame = camera.CFrame:Lerp(goal, alpha)
    	end)
    	if ok and self.ctx.motor then
    		self.ctx.motor.aimUntil = self:Now() + 0.25
    	end
    	return ok
    end

    -- мгновенный прицел прямо перед кастом: плавный lerp не успевает, и скилл уходит мимо
    function Combat:AimSnap(target)
    	local camera = workspace.CurrentCamera
    	local root = self:TargetRoot(target)
    	local myRoot = self:Root()
    	if not camera or not root then
    		return false
    	end
    	local origin = camera.CFrame.Position
    	local distance = (root.Position - origin).Magnitude
    	if distance > (self.cfg.aimRange or 45) then
    		return false
    	end
    	local goal = CFrame.lookAt(origin, root.Position + Vector3.new(0, self.cfg.aimHeight or 1, 0))
    	local ok = pcall(function()
    		camera.CFrame = goal
    	end)
    	if myRoot then
    		-- корпус тоже доворачиваем сразу, по Y, чтобы хитбокс шёл в цель
    		pcall(function()
    			local flat = Vector3.new(root.Position.X - myRoot.Position.X, 0, root.Position.Z - myRoot.Position.Z)
    			if flat.Magnitude > 0.5 then
    				myRoot.CFrame = CFrame.lookAt(myRoot.Position, myRoot.Position + flat.Unit)
    			end
    		end)
    	end
    	if self.ctx.motor then
    		self.ctx.motor.aimUntil = self:Now() + 0.3
    	end
    	if ok then
    		self.snappedAt = self:Now()
    	end
    	return ok
    end

    -- реальная дистанция каста: атрибут Range, иначе по подсказке Tip
    function Combat:SkillRange(entry)
    	if not entry or not entry.item then
    		return self.cfg.skillCastRange or 13
    	end
    	local range = entry.item:GetAttribute("Range")
    	if typeof(range) == "number" and range > 0 then
    		return range
    	end
    	local rawTip = entry.item:GetAttribute("Tip")
    	local tip = type(rawTip) == "string" and string.lower(rawTip) or ""
    	local table_ = self.cfg.skillCastRanges
    	if type(table_) == "table" and table_[tip] then
    		return table_[tip]
    	end

    	-- по имени: удары — вплотную, снаряды/волны — дальше
    	local name = string.lower(tostring(entry.name or ""))
    	local meleeWords = { "smash", "haymaker", "slash", "kick", "punch", "strike", "cut", "swing", "fist", "palm" }
    	for _, word in ipairs(meleeWords) do
    		if string.find(name, word, 1, true) then
    			return self.cfg.skillMeleeRange or 8
    		end
    	end
    	local rangeWords = { "launch", "path", "beam", "blast", "shot", "arrow", "wave", "throw", "jaws", "hollow" }
    	for _, word in ipairs(rangeWords) do
    		if string.find(name, word, 1, true) then
    			return self.cfg.skillFarRange or 16
    		end
    	end

    	return self.cfg.skillCastRange or 13
    end

    -- DIRECTION-варианты в JJS летят по последнему направлению ввода: шагаем в цель перед кастом
    function Combat:NudgeToward(entry, target)
    	local motor = self.ctx.motor
    	local root = self:Root()
    	local enemy = self:TargetRoot(target)
    	if not motor or not root or not enemy then
    		return false
    	end
    	local flat = Vector3.new(enemy.Position.X - root.Position.X, 0, enemy.Position.Z - root.Position.Z)
    	if flat.Magnitude < 0.5 then
    		return false
    	end
    	pcall(function()
    		motor:SetMove(flat.Unit, false)
    	end)
    	task.delay(self.cfg.nudgeTime or 0.1, function()
    		pcall(function()
    			motor:SetMove(Vector3.zero, false)
    		end)
    	end)
    	return true
    end

    function Combat:FacingOk(target)
    	local root = self:Root()
    	local enemy = self:TargetRoot(target)
    	if not root or not enemy then
    		return false
    	end
    	local flat = Vector3.new(enemy.Position.X - root.Position.X, 0, enemy.Position.Z - root.Position.Z)
    	if flat.Magnitude < 0.6 then
    		return true
    	end
    	return root.CFrame.LookVector:Dot(flat.Unit) > (self.cfg.m1FaceDot or 0.45)
    end

    -- ---------------------------------------------------------------- подтверждения

    function Combat:Stats(action)
    	local stats = self.stats[action]
    	if not stats then
    		stats = { misses = 0, ok = 0 }
    		self.stats[action] = stats
    	end
    	return stats
    end

    -- порядок способов отправки: рабочий первым, остальные — как фолбэк
    -- switchAfter: сколько промахов терпим, прежде чем менять способ
    -- вызов через родной контроллер игры (тот же код, что исполняет нажатие клавиши):
    -- работает даже когда экзекьютор не даёт виртуальный ввод
    function Combat:FireViaController(serviceName, action, ...)
    	local base = tostring(serviceName or ""):gsub("Service$", "")
    	if base == "" then
    		return false
    	end
    	local ok = self.ctx.remotes:CallController(base, action, ...)
    	if not ok then
    		-- у части сервисов контроллер называется иначе
    		ok = self.ctx.remotes:CallController(base, "Activated", ...)
    	end
    	return ok
    end

    -- порядок способов вызова: реальный ввод всегда первым, remote — только запасной.
    -- Ротация «по промахам» больше не подсовывает remote: сервер эту игру такие вызовы игнорирует.
    function Combat:Methods(action, list)
    	local out = {}
    	for _, method in ipairs(list) do
    		out[#out + 1] = method
    	end
    	local stats = self.stats[action]
    	if stats and stats.remoteDead and out[#out] ~= "remote" then
    		-- remote себя скомпрометировал: даже не пробуем
    		for index = #out, 1, -1 do
    			local dead = { remote = true, moveset = true, right = true, activated = true, item = true }
    			if dead[out[index]] then
    				table.remove(out, index)
    			end
    		end
    	end
    	return out
    end

    -- remote отправился, но игра ничего не подтвердила: запоминаем это навсегда
    function Combat:NoteRemoteDead(action)
    	local stats = self:Stats(action)
    	if stats.remoteDead then
    		return
    	end
    	stats.remoteDead = true
    	local input = self.ctx.input
    	local backend = input and input.BackendName and input:BackendName() or "remote"
    	if not self.warnedRemote then
    		self.warnedRemote = true
    		local message = ("[pathfind] %s не подтверждается через remote (ввод: %s). "):format(action, backend)
    			.. "Экзекьютор без виртуального ввода: удары уходят в пустоту. "
    			.. "Нужен executor с VirtualInputManager или keypress/mouse1click"
    		if type(warn) == "function" then
    			warn(message)
    		elseif type(print) == "function" then
    			print(message)
    		end
    	end
    end

    function Combat:OrderedMethods(action, list, switchAfter)
    	local stats = self:Stats(action)
    	local misses = math.floor((stats.misses or 0) / math.max(switchAfter or 1, 1))
    	local start = math.clamp(1 + misses, 1, #list)
    	local ordered = {}
    	for offset = 0, #list - 1 do
    		ordered[#ordered + 1] = list[((start - 1 + offset) % #list) + 1]
    	end
    	return ordered
    end

    function Combat:BeginCheck(action, getter, window)
    	self.check = {
    		action = action,
    		get = getter,
    		value = nil,
    		at = self:Now(),
    		window = window or 0.4,
    	}
    	local ok, value = pcall(getter)
    	if ok then
    		self.check.value = value
    	end
    end

    -- игра не подтвердила скилл (нет роста LastUse): пробуем второй способ вызова.
    -- Так «не попадает» превращается в «попробовал иначе», а не в молчание.
    function Combat:RetrySkill(check)
    	if self.cfg.retrySkill == false or not check or check.action ~= "skill" then
    		return false
    	end
    	if check.method ~= "key" then
    		return false
    	end
    	local entry = self.lastSkillEntry
    	if not entry or not entry.item or not entry.item.Parent then
    		return false
    	end
    	if (self.retryCount or 0) >= (self.cfg.retryLimit or 2) then
    		return false
    	end
    	self.retryCount = (self.retryCount or 0) + 1
    	local service = self:ServiceOf(entry)
    	if not service then
    		return false
    	end
    	local fired = self:FireSkillRemote(entry, service, self.lastSkillTarget)
    	if fired then
    		self.stats.retried = (self.stats.retried or 0) + 1
    	end
    	return fired
    end

    -- подтверждение m1: если игра не подняла LastM1 после наших ударов — сбавляем темп
    -- учли отправленную атаку (m1/скилл): по разнице с уроном ловим «бью в пустоту»
    function Combat:NoteAttack()
    	self.attackSent = (self.attackSent or 0) + 1
    end

    function Combat:MarkDamage()
    	self.lastDamageSent = self.attackSent or 0
    	self.lastDamageAt = self:Now()
    end

    -- сколько атак прошло без единого урона
    function Combat:AttacksSinceDamage()
    	return (self.attackSent or 0) - (self.lastDamageSent or 0)
    end

    function Combat:TrackM1()
    	local sentAt = self.m1SentAt
    	if not sentAt then
    		return
    	end
    	local now = self:Now()
    	if now - sentAt < (self.cfg.m1Interval or 0.34) then
    		return
    	end
    	self.m1SentAt = nil
    	local last = self:LastM1()
    	if typeof(last) == "number" and last > 0 and last ~= self.m1LastStamp then
    		self.m1Unconfirmed = 0
    		self.m1LastStamp = last
    	else
    		self.m1Unconfirmed = (self.m1Unconfirmed or 0) + 1
    	end
    end

    function Combat:Update(dt)
    	self:TrackM1()
    	local check = self.check
    	if check then
    		local ok, value = pcall(check.get)
    		if ok and value ~= nil and value ~= check.value then
    			local stats = self:Stats(check.action)
    			stats.misses = 0
    			stats.ok = (stats.ok or 0) + 1
    			stats.method = check.method
    			self.check = nil
    		elseif self:Now() - check.at > check.window then
    			local stats = self:Stats(check.action)
    			stats.misses = (stats.misses or 0) + 1
    			if check.method == "moveset" or check.method == "item" or check.method == "activated" or check.method == "right" then
    				self.remoteDeadHits = (self.remoteDeadHits or 0) + 1
    				if self.remoteDeadHits >= (self.cfg.remoteDeadLimit or 6) then
    					self:NoteRemoteDead(check.action)
    				end
    			else
    				self.remoteDeadHits = 0
    			end
    			self.check = nil
    			self:RetrySkill(check)
    		end
    	end

    	local held = self.held
    	if held and self:Now() >= held.untilTime then
    		self:ReleaseHold()
    	end
    end

    -- хитбокс: кого реально задевает удар (для диагностики и проверок)
    function Combat:HitboxTargets(radius)
    	local root = self:Root()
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

    -- ---------------------------------------------------------------- m1 / m2 / ульта

    function Combat:CanM1(target, distance)
    	if not self:CanAct() then
    		return false, "не можем действовать"
    	end
    	if self.leftSettle and self:Now() < self.leftSettle then
    		return false, "призыв"
    	end
    	if self:ChainExhausted() then
    		return false, "цепочка m1 исчерпана"
    	end
    	local misses = self:Stats("m1").misses or 0
    	local interval = (self.cfg.m1Interval or 0.34) * math.min(1 + 0.35 * misses, 2)
    	if self:Since(self:LastM1()) < interval then
    		return false, "кулдаун m1"
    	end
    	-- жёсткий клиентский лимит: даже если атрибуты LastM1 врут, пулемёта не будет
    	local sinceLocal = self:Now() - (self.lastM1At or 0)
    	if sinceLocal < (self.cfg.m1HardInterval or 0.16) then
    		return false, "лимит m1"
    	end
    	if (self.m1Unconfirmed or 0) >= (self.cfg.m1SpamLimit or 3) and sinceLocal < (self.cfg.m1SpamBackoff or 0.9) then
    		return false, "удары не засчитываются"
    	end
    	if distance and distance > self:Reach() then
    		return false, "далеко для удара"
    	end
    	if target and not self:FacingOk(target) then
    		return false, "не смотрим в цель"
    	end
    	return true
    end

    function Combat:Melee(target, distance)
    	local ok, reason = self:CanM1(target, distance)
    	if not ok then
    		self.lastReason = reason
    		return false
    	end
    	self.lastReason = nil

    	self:BeginCheck("m1", function()
    		return self:LastM1()
    	end, self.cfg.m1CheckWindow or 0.35)

    	-- M1 в этой игре — обычный клик мышью по центру экрана: сервер считает его,
    	-- а YutaService.Activated через RE уходит в пустоту (проверено дампом: 0 урона за 60 с)
    	local m1Order = self.cfg.m1Method == "remote"
    		and { "controller", "moveset", "click", "item" }
    		or { "click", "controller", "moveset", "item" }
    	if self:AimSnap(target) and self.cfg.m1AimPause then
    		-- прицел уже стоит, но кадр на доворот даёт игре увидеть направление
    	end

    	local fired = false
    	local usedMethod = nil
    	for _, method in ipairs(self:Methods("m1", m1Order)) do
    		if method == "controller" then
    			local service = self:MovesetService()
    			if service then
    				fired = self:FireViaController(service, "Activated", false, nil)
    			end
    		elseif method == "moveset" then
    			local service = self:MovesetService()
    			if service then
    				fired = self.ctx.remotes:Fire(service, "Activated", false, nil)
    			end
    		elseif method == "item" then
    			fired = self.ctx.remotes:Fire(ITEM_SERVICE, "M1", "Down", target)
    		elseif self.ctx.input then
    			-- если проба показала, что клики не доходят до игры — не тратим попытку
    			if self.ctx.input.CanClick and not self.ctx.input:CanClick() then
    				fired = false
    			else
    				fired = self.ctx.input:Click()
    			end
    		end
    		if fired then
    			usedMethod = method
    			break
    		end
    	end
    	if self.check then
    		self.check.method = usedMethod
    	end

    	if fired then
    		self:NoteAttack()
    		self.m1Sent += 1
    		self.lastM1At = self:Now()
    		self.m1SentAt = self.lastM1At
    	end
    	return fired
    end

    function Combat:M2(target)
    	local cooldown = 15
    	local value = self:Attr("M2_CD")
    	if typeof(value) == "number" and value > 0 then
    		cooldown = math.max(value, 0.4)
    	end
    	if not self:Cooldown("m2", cooldown) then
    		return false
    	end

    	self:BeginCheck("m2", function()
    		return self:Attr("LastM2")
    	end, 0.4)

    	local service = self:MovesetService()
    	local fired = false
    	local usedMethod = nil
    	for _, method in ipairs(self:Methods("m2", { "click", "controller", "right", "item", "activated" })) do
    		if method == "controller" then
    			if service then
    				fired = self:FireViaController(service, "RightActivated", target) or self:FireViaController(service, "Activated", true, nil)
    			end
    		elseif method == "click" and self.ctx.input and self.ctx.input.RightClick then
    			fired = self.ctx.input:RightClick()
    		elseif method == "right" and service then
    			fired = self.ctx.remotes:Fire(service, "RightActivated")
    		elseif method == "activated" and service then
    			fired = self.ctx.remotes:Fire(service, "Activated", true, nil)
    		elseif method == "item" then
    			fired = self.ctx.remotes:Fire(ITEM_SERVICE, "M2", target)
    		end
    		if fired then
    			usedMethod = method
    			break
    		end
    	end
    	if self.check then
    		self.check.method = usedMethod
    	end
    	return fired
    end

    function Combat:Ultimate(target)
    	if self.cfg.useUltimate == false then
    		return false
    	end
    	if not self:Cooldown("ultimate", self.cfg.ultimateCooldown or 40) then
    		return false
    	end
    	local service = self:MovesetService()
    	if not service then
    		return false
    	end
    	self:BeginCheck("ultimate", function()
    		return self:Attr("PressedSpecial")
    	end, 0.8)
    	local fired = self.ctx.remotes:Fire(service, "Ultimate", target)
    	if not fired then
    		self:CooldownReset("ultimate")
    	end
    	return fired
    end

    -- ---------------------------------------------------------------- движение в бою

    function Combat:Dash(direction)
    	if self:Evade() < (self.cfg.evadeMin or 12) then
    		return false
    	end
    	if not self:Cooldown("dash", self.cfg.dashCooldown or 0.35) then
    		return false
    	end
    	return self.ctx.remotes:Fire(DASH_SERVICE, "Dash", direction or "Back")
    end

    -- сброс кулдауна дэша (MovementService.ResetDash есть в игре)
    function Combat:ResetDash()
    	if self.cfg.useResetDash == false then
    		return false
    	end
    	if not self:Cooldown("resetdash", self.cfg.resetDashCooldown or 1.2) then
    		return false
    	end
    	return self.ctx.remotes:Fire(DASH_SERVICE, "ResetDash")
    end

    -- пробуждение: <Moveset>Service.RE.Awaken. По умолчанию выключено (нужна проверка в игре)
    function Combat:Awaken(target)
    	local cfg = self.cfg
    	if cfg.useAwaken ~= true then
    		return false
    	end
    	local service = self:MovesetService()
    	if not service then
    		return false
    	end
    	if not self:Cooldown("awaken", cfg.awakenCooldown or 60) then
    		return false
    	end
    	local fired = self.ctx.remotes:Fire(service, "Awaken", target or nil)
    	if fired then
    		self.lastAwakenAt = self:Now()
    	else
    		self:CooldownReset("awaken")
    	end
    	return fired
    end

    -- домейн/ульта: если у своего героя нет <Moveset>Service.Ultimate, пробуем DomainService
    function Combat:DomainUltimate(target)
    	if self.cfg.useDomain == false then
    		return false
    	end
    	if not self:Cooldown("domain", self.cfg.domainCooldown or 45) then
    		return false
    	end
    	local fired = self.ctx.remotes:Fire("DomainService", "Activated", nil, nil)
    	if not fired then
    		fired = self.ctx.remotes:Fire("DomainService", "Activate", nil)
    	end
    	if not fired then
    		self:CooldownReset("domain")
    	end
    	return fired
    end

    -- рывок-атака: сокращает дистанцию и пробивает блок
    function Combat:Chase(direction, target)
    	if self:Evade() < (self.cfg.evadeMin or 12) then
    		return false
    	end
    	if not self:Cooldown("chase", self.cfg.chaseCooldown or 1.2) then
    		return false
    	end
    	local service = self:MovesetService()
    	if not service then
    		return false
    	end
    	return self.ctx.remotes:Fire(service, "Chase", false, direction or "Front", target or nil)
    end

    -- просьба прыжка: игра принимает её и даёт ранний выход из стана/рэгдолла
    function Combat:JumpRequest()
    	if not self:Cooldown("jumprequest", self.cfg.jumpRequestCooldown or 0.45) then
    		return false
    	end
    	local fired = self.ctx.remotes:Fire(DASH_SERVICE, "JumpRequest")
    	if not fired and self.ctx.motor then
    		self.ctx.motor:Jump()
    		fired = true
    	end
    	return fired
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
    	local target = self.ctx.perception and self.ctx.perception:GetTarget()
    	return self.ctx.remotes:Fire(BLOCK_SERVICE, action, target and target.model or nil)
    end

    -- ---------------------------------------------------------------- скиллы

    local function lower(text)
    	return type(text) == "string" and string.lower(text) or ""
    end

    function Combat:SkillArgs(entry, target)
    	local tip = lower(entry.item:GetAttribute("Tip"))
    	local root = self:Root()
    	local look = root and root.CFrame.LookVector or Vector3.new(0, 0, -1)
    	local targetRoot = self:TargetRoot(target)
    	local targetPos = targetRoot and targetRoot.Position

    	if tip == "direction" then
    		local dir = Vector3.new(look.X, 0, look.Z)
    		if targetPos and root then
    			local flat = Vector3.new(targetPos.X - root.Position.X, 0, targetPos.Z - root.Position.Z)
    			if flat.Magnitude > 0.5 then
    				dir = flat
    			end
    		end
    		if dir.Magnitude < 1e-3 then
    			dir = Vector3.new(0, 0, -1)
    		end
    		-- в игре DIRECTION-вариант ждёт вектор направления; умножать на 20 = стрелять в стену
    		if self.cfg.directionWorld then
    			return root and (root.Position + dir.Unit * (self:SkillRange(entry) * 0.75)) or dir.Unit
    		end
    		return dir.Unit
    	end

    	if tip == "use again" then
    		local point = targetPos or ((root and root.Position or Vector3.zero) + look * 12)
    		return { false, nil, point, Vector3.zero }
    	end

    	if tip == "hold" then
    		return nil
    	end

    	if tip == "target" then
    		return target
    	end

    	return nil
    end

    function Combat:FireSkillRemote(entry, service, target)
    	local ok = self.ctx.remotes:Fire(service, "Activated", entry.item, self:SkillArgs(entry, target))
    	if not ok then
    		ok = self.ctx.remotes:Fire(service, "Activated", entry.item)
    	end
    	return ok
    end

    function Combat:Skill(entry, target, distance)
    	local moveset = self.ctx.moveset
    	local function stop(reason)
    		self.lastSkillReason = reason
    		return false
    	end

    	if not moveset then
    		return stop("нет мувсета")
    	end
    	if not (type(entry) == "table" and entry.item) then
    		entry = moveset:Find(entry)
    	end
    	if not entry or not entry.item or not entry.item.Parent then
    		return stop("нет скилла")
    	end
    	if self.leftSettle and self:Now() < self.leftSettle then
    		return stop("призыв")
    	end
    	if self:IsHolding() then
    		return stop("держим скилл")
    	end
    	if self:IsCasting() then
    		return stop("идёт каст")
    	end
    	if not moveset:Ready(entry) then
    		return stop("кулдаун скилла")
    	end

    	local range = self:SkillRange(entry)
    	if distance and distance > range then
    		return stop("далеко для скилла")
    	end

    	-- перед кастом: прицел на цель и, если надо, шаг в её сторону (DIRECTION-варианты)
    	self:AimSnap(target)
    	local tipNow = lower(entry.item:GetAttribute("Tip"))
    	if self.cfg.directionNudge ~= false and (tipNow == "direction" or tipNow == "target") then
    		if distance and distance > range * 0.6 then
    			self:NudgeToward(entry, target)
    		end
    	end

    	local service = self:ServiceOf(entry)
    	if not service then
    		return stop("нет сервиса скилла")
    	end
    	if not self:Cooldown("skill", self.cfg.skillCooldown or 0.16) then
    		return stop("пауза между скиллами")
    	end

    	self:BeginCheck("skill", function()
    		return entry.item:GetAttribute("LastUse")
    	end, self.cfg.skillCheckWindow or 0.5)

    	local tip = lower(entry.item:GetAttribute("Tip"))
    	local fired = false
    	local usedKey = false
    	local preferred = self.cfg.skillMethod == "remote"
    		and { "remote", "controller", "key" }
    		or { "key", "controller", "remote" }
    	for _, method in ipairs(self:Methods("skill", preferred)) do
    		if method == "key" and self.ctx.input then
    			if self.ctx.input.CanKey and not self.ctx.input:CanKey() then
    				fired = false
    			else
    				fired = self.ctx.input:Tap(self.ctx.input:KeyOf(entry), 0.08)
    				usedKey = fired
    			end
    		elseif method == "controller" then
    			fired = self:FireViaController(service, "Activated", entry.item, self:SkillArgs(entry, target))
    		elseif method == "remote" then
    			fired = self:FireSkillRemote(entry, service, target)
    		end
    		if fired then
    			break
    		end
    	end
    	if self.check then
    		self.check.method = usedKey and "key" or "remote"
    	end
    	if not fired then
    		return stop("скилл не отправился")
    	end
    	self.lastSkillReason = nil
    	self.lastSkillName = entry.name
    	self.lastSkillEntry = entry
    	self.lastSkillTarget = target
    	self.retryCount = 0
    	self.stats.skill = self.stats.skill or { misses = 0, ok = 0 }
    	self.stats.skill.last = entry.name

    	self:NoteAttack()
    	moveset:MarkUsed(entry, self.cfg.skillLock or 0.5)
    	self.lastSkillAt = self:Now()

    	if tip == "hold" then
    		self.held = {
    			entry = entry,
    			service = service,
    			untilTime = self:Now() + (self.cfg.holdTime or 1.2),
    		}
    		self.heldSince = self:Now()
    	else
    		-- повторные вводы: USE AGAIN / USE TWICE / USE THRICE / HIT / VARIANTS.
    		-- именно второй ввод включает чёрную молнию у скиллов-повторов.
    		local repeats = 0
    		if tip == "use again" or tip == "use twice" or tip == "variants" or tip == "hit" then
    			repeats = 1
    		elseif tip == "use thrice" then
    			repeats = 2
    		end
    		if repeats > 0 then
    			local input = self.ctx.input
    			local useKey = usedKey and input ~= nil
    			local remotes = self.ctx.remotes
    			local delay = self.nextAgainDelay or self.cfg.againDelay or 0.24
    			self.nextAgainDelay = nil
    			local step = self.cfg.thirdDelay or 0.22
    			for number = 1, repeats do
    				task.delay(delay + (number - 1) * step, function()
    					pcall(function()
    						if useKey and self.ctx.input then
    							self.ctx.input:Tap(self.ctx.input:KeyOf(entry), 0.08)
    						else
    							remotes:Fire(service, "Activated", entry.item, self:SkillArgs(entry, target))
    						end
    					end)
    				end)
    			end
    		end
    	end

    	return true
    end

    -- держим скилл только пока игра реально держит Hold/заряд — иначе бот простаивает
    function Combat:UpdateHold()
    	local held = self.held
    	if not held then
    		return false
    	end
    	if self:Now() >= held.untilTime then
    		return false
    	end
    	local info = self:Info()
    	if not info then
    		return false
    	end
    	local holding = info:FindFirstChild("Hold") ~= nil
    	if not holding then
    		local charge = info:FindFirstChild(tostring(held.entry.name):gsub("%s", "") .. "Charge")
    		holding = charge ~= nil
    	end
    	if holding then
    		return false
    	end
    	if (self.heldSince or 0) > 0 and self:Now() - self.heldSince >= (self.cfg.holdMinTime or 0.35) then
    		self:ReleaseHold()
    		return true
    	end
    	return false
    end

    function Combat:ReleaseHold()
    	local held = self.held
    	if not held then
    		return false
    	end
    	self.held = nil

    	local released = false
    	if self.ctx.input then
    		local ok = self.ctx.input:KeyUp(self.ctx.input:KeyOf(held.entry))
    		released = ok
    	end
    	local remoteOk = self.ctx.remotes:Fire(held.service, "Deactivated", held.entry.item)
    	return released or remoteOk
    end

    local HEAL_WORDS = { "secondwind", "heal", "mend", "recover", "stabilize", "regen", "cure" }

    function Combat:IsHealish(name)
    	local text = tostring(name or ""):lower():gsub("[^%a]", "")
    	for _, word in ipairs(HEAL_WORDS) do
    		if text:find(word, 1, true) then
    			return true
    		end
    	end
    	return false
    end

    -- хотим ли лечиться прямо сейчас (hp ниже healHp из конфига комбо/агента)
    function Combat:WantsHeal()
    	local threshold = 0.45
    	local combo = self.ctx.combo
    	if combo and combo.cfg and typeof(combo.cfg.healHp) == "number" then
    		threshold = combo.cfg.healHp
    	elseif combo and combo.cfg then
    		threshold = 0.35
    	end
    	local hp = self:Health()
    	return hp > 0 and hp <= threshold
    end

    function Combat:PickSkill(target, distance)
    	local moveset = self.ctx.moveset
    	if not moveset or self:IsHolding() then
    		return nil
    	end

    	local function usable(entry)
    		if not entry or not entry.item or not entry.item.Parent then
    			return false
    		end
    		-- хил-скилл не крутим в ротации: только когда hp просело
    		if self:IsHealish(entry.name) and not self:WantsHeal() then
    			return false
    		end
    		if not moveset:Ready(entry) then
    			return false
    		end
    		if not moveset:Active(entry) then
    			return false
    		end
    		if not self:ServiceOf(entry) then
    			return false
    		end
    		local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 22
    		if distance and distance > range then
    			return false
    		end
    		return true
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

    	-- при активном призыве сначала его скиллы (Рика), иначе обычные
    	local summoned = self:IsSummoned()
    	local best, bestUse, bestRank = nil, math.huge, math.huge
    	for _, entry in ipairs(moveset:List()) do
    		if usable(entry) then
    			local fromSummon = moveset:GroupOf(entry) ~= nil
    				and moveset:GroupOf(entry) ~= moveset:Folder()
    			local rank = (summoned == fromSummon) and 0 or 1
    			local lastUse = entry.item:GetAttribute("LastUse")
    			local value = typeof(lastUse) == "number" and lastUse or 0
    			if rank < bestRank or (rank == bestRank and value < bestUse) then
    				best, bestUse, bestRank = entry, value, rank
    			end
    		end
    	end

    	return best
    end

    -- ---------------------------------------------------------------- призыв (Rika и т.п.)

    function Combat:SummonFolder()
    	local character = self:Character()
    	local moveset = character and character:FindFirstChild("Moveset")
    	if not moveset then
    		return nil
    	end
    	for _, child in ipairs(moveset:GetChildren()) do
    		local ok, toggled = pcall(function()
    			return child:GetAttribute("Toggled")
    		end)
    		if ok and toggled ~= nil then
    			return child
    		end
    	end
    	return nil
    end

    function Combat:IsSummoned()
    	local folder = self:SummonFolder()
    	if not folder then
    		return false
    	end
    	local ok, toggled = pcall(function()
    		return folder:GetAttribute("Toggled")
    	end)
    	return ok and toggled == true
    end

    -- у героя вообще есть призыв (папка с Toggled) или он в списке summonMovesets
    function Combat:CanSummon()
    	if self:SummonFolder() then
    		return true
    	end
    	local name = self:MovesetName()
    	if not name then
    		return false
    	end
    	for _, allowed in ipairs(self.cfg.summonMovesets or { "Yuta" }) do
    		if allowed == name then
    			return true
    		end
    	end
    	return false
    end

    -- R: призыв напарника. Жмём только настоящей клавишей, без догадок через remote:
    -- угаданный Special ломает состояние мувсета, после него не работают скиллы
    function Combat:Summon()
    	local cfg = self.cfg
    	local function stop(reason)
    		self.lastSummonReason = reason
    		return false
    	end

    	if cfg.useSummon == false then
    		return stop("призыв выключен")
    	end
    	if not self:CanAct() then
    		return stop("нельзя действовать")
    	end
    	if self:IsSummoned() then
    		return stop("уже призван")
    	end
    	if not self:CanSummon() then
    		return stop("некому призывать")
    	end

    	-- после пары неудач больше не мешаем бою
    	if (self.summonTries or 0) >= (cfg.summonTries or 2) then
    		return stop("лимит попыток R")
    	end

    	local input = self.ctx.input
    	if not input or input:Available() == false then
    		return stop("нет доступа к клавиатуре")
    	end

    	if not self:Cooldown("summon", cfg.summonCooldown or 3) then
    		return stop("кулдаун призыва")
    	end

    	self.summonTries = (self.summonTries or 0) + 1
    	self.leftSettle = self:Now() + (cfg.summonSettle or 0.6)

    	self:BeginCheck("summon", function()
    		local folder = self:SummonFolder()
    		if not folder then
    			return false
    		end
    		return folder:GetAttribute("Toggled")
    	end, 0.8)

    	local pressed = input:Tap(Enum.KeyCode.R, 0.08)
    	self.lastSummonReason = pressed and nil or "клавиша R не прошла"
    	return pressed
    end

    -- ---------------------------------------------------------------- прочее

    function Combat:Status()
    	return {
    		chain = self:Chain(),
    		exhausted = self:ChainExhausted(),
    		summoned = self:IsSummoned(),
    		reason = self.lastReason,
    		evade = self:Evade(),
    		m1Sent = self.m1Sent,
    		check = self.check and self.check.action or nil,
    	}
    end

    function Combat:Reset()
    	for key in pairs(self.cooldowns) do
    		self.cooldowns[key] = nil
    	end
    	self.blocking = false
    	self.held = nil
    	self.check = nil
    	self.lastReason = nil
    	self.summonTries = 0
    	self.leftSettle = 0
    end

    return Combat
end

__modules["game.Domain"] = function()
    --!nonstrict
    -- pathfind: домейны — где мы внутри и куда бежать

    local Domain = {}
    Domain.__index = Domain

    local function distanceFlat(a, b)
    	local flat = Vector3.new(a.X - b.X, 0, a.Z - b.Z)
    	return flat.Magnitude
    end

    function Domain.new(ctx)
    	return setmetatable({ ctx = ctx, cached = nil, cachedAt = 0 }, Domain)
    end

    function Domain:Position()
    	local root = self.ctx.motor and self.ctx.motor.root
    	return root and root.Position or nil
    end

    local function modelCenter(model)
    	if model:IsA("Model") then
    		local primary = model.PrimaryPart
    		if primary then
    			return primary.Position
    		end
    		local ok, pivot = pcall(function()
    			return model:GetPivot().Position
    		end)
    		if ok and pivot then
    			return pivot
    		end
    		local okExtents, size = pcall(function()
    			return model:GetExtentsSize()
    		end)
    		if okExtents and size then
    			local okBox, box = pcall(function()
    				return model:GetBoundingBox()
    			end)
    			if okBox and box then
    				return box.Position
    			end
    		end
    	end
    	return model.Position
    end

    local function modelRadius(model)
    	if model:IsA("BasePart") then
    		return model.Size.Y / 2
    	end
    	local ok, size = pcall(function()
    		return model:GetExtentsSize()
    	end)
    	if ok and size then
    		return math.max(size.X, size.Z, size.Y * 0.75) / 2
    	end
    	return 60
    end

    -- домейн, внутри которого мы находимся
    function Domain:Get()
    	local position = self:Position()
    	local folders = workspace:FindFirstChild("Domains")
    	if not position or not folders then
    		return nil
    	end

    	local now = os.clock()
    	if self.cached and (now - self.cachedAt) < 0.2 then
    		return self.cached
    	end

    	local inside = nil
    	for _, model in ipairs(folders:GetChildren()) do
    		if model:IsA("Model") or model:IsA("BasePart") then
    			local center = modelCenter(model)
    			if center then
    				local distance = (position - center).Magnitude
    				local radius = modelRadius(model)
    				if distance <= radius then
    					inside = { model = model, center = center, radius = radius, distance = distance }
    					break
    				end
    			end
    		end
    	end

    	self.cached = inside
    	self.cachedAt = now
    	return inside
    end

    function Domain:IsInside()
    	return self:Get() ~= nil
    end

    -- точка снаружи купола, ближайшая к нам
    function Domain:GetEscapePoint()
    	local domain = self:Get()
    	local position = self:Position()
    	if not domain or not position then
    		return nil
    	end

    	local world = self.ctx.navWorld
    	local outward = position - domain.center
    	outward = Vector3.new(outward.X, 0, outward.Z)
    	if outward.Magnitude < 1 then
    		outward = Vector3.new(1, 0, 0)
    	end
    	outward = outward.Unit

    	local distance = domain.radius * 1.25 + 6
    	local candidates = {
    		domain.center + outward * distance,
    		domain.center + (CFrame.Angles(0, math.rad(45), 0) * outward) * distance,
    		domain.center + (CFrame.Angles(0, math.rad(-45), 0) * outward) * distance,
    		domain.center + (CFrame.Angles(0, math.rad(90), 0) * outward) * distance,
    		domain.center + (CFrame.Angles(0, math.rad(-90), 0) * outward) * distance,
    	}

    	local best, bestScore = nil, math.huge
    	for _, point in ipairs(candidates) do
    		local ground = world and world:ground(point, 30, 90) or nil
    		if ground then
    			local target = ground.Position + Vector3.new(0, 3, 0)
    			local score = distanceFlat(position, target)
    			if score < bestScore then
    				best, bestScore = target, score
    			end
    		end
    	end

    	return best or (domain.center + outward * distance + Vector3.new(0, 3, 0))
    end

    return Domain
end

__modules["game.Combo"] = function()
    --!nonstrict
    -- pathfind: цепочки боя — m1 x N -> скилл по плану -> добивание
    -- планы собраны по реальным мувсетам игры (названия из Character.Moveset)

    local Services = __req("game.Services")

    local Combo = {}
    Combo.__index = Combo

    -- порядок скиллов: сначала то, что даёт хитстан/открывает окно, тяжёлое — после
    local PLANS = {
    	Yuta = { "Severing Path", "Resolute Slash", "Outburst", "Second Wind" },
    	Gojo = { "Lapse Blue", "Rapid Punches", "Twofold Kick", "Reversal Red" },
    	Itadori = { "Cursed Strikes", "Divergent Fist", "Manji Kick", "Crushing Blow" },
    	Yuji = { "Cursed Strikes", "Divergent Fist", "Manji Kick", "Crushing Blow" },
    	Megumi = { "Toad", "Divine Dog: Totality", "Nue", "Rabbit Escape" },
    	Hakari = { "Reserve Balls", "Shutter Doors", "Rough Energy", "Fever Breaker" },
    	Mahito = { "Stockpile", "Soul Fire", "Focus Strike", "Body Repel" },
    	Todo = { "Swift Kick", "Brute Force", "Pebble Throw", "Elbow Drop" },
    	Naoya = { "Projection Breaker", "Decisive Strike", "Cursory Impact", "Bleedout" },
    	Nanami = { "Cleaving Whirlwind", "Severance Kick", "Stabilize", "Blunt Cut" },
    	Hiromi = { "Extended Swings", "Judgement's Reach", "Justice Served", "Pressing Charges" },
    	Hanami = { "Surging Thorns", "Root Swarm", "Bud Shot", "Defense Response" },
    	Ryu = { "Unsatisfied", "Second Helping", "Appetizer", "Granite Blast" },
    	Mechamaru = { "Ultra Spin", "Boost On", "Heat Emission", "Ultra Cannon" },
    	Locust = { "Clever", "Crushing Jaws", "Wing Throw", "Black Mucus" },
    	Yuki = { "Rising Rage", "Mass Breaker", "Garuda Stab", "Garuda Rebound" },
    	Charles = { "Despair", "Shut Up!", "Eye Catching", "Sacrilege" },
    	Reggie = { "Homerun", "Littering", "Pole Vault", "Coupon" },
    	Kurourushi = { "Festering Strikes", "Chokehold", "Roach Swarm", "Detach" },
    	Uro = { "Blind Rage", "Sky Distortion", "Turbulence", "Thin Ice Breaker" },
    	Haruta = { "Ambush", "Trip", "Backstab", "Cheap Shot" },
    	Choso = { "Blood Edge", "Supernova", "Piercing Blood", "Red Scale" },
    	Toji = { "Crosscut", "Flourish", "Rupture", "Debilitate" },
    	Geto = { "Rush", "Dismantle", "Flame Arrow" },
    	Sukuna = { "Dismantle", "Cleave", "Flame Arrow" },
    	Heian = { "Dismantle V2", "Cleave Rush", "Furnace Arrow" },
    	MeiMei = { "Impetus Updraft", "Circling", "Bird Control" },
    	Uraume = { "Blind Rage", "Thin Ice Breaker", "Sky Distortion" },
    	Robert = { "Shutter Doors", "Reserve Balls", "Fever Breaker" },
    	Mechamaru2 = { "Ultra Spin", "Boost On", "Ultra Cannon" },
    }

    -- когда призыв активен (Рика и подобные), свои удары
    local SUMMON_PLANS = {
    	Yuta = {
    		"Rika Haymaker", "Rika Downslam", "Rika Smash", "Rika Slam",
    		"Rika Grab", "Rika Launch", "Rika Throw", "Rika Love Beam",
    	},
    }

    -- особые действия по персонажам: чёрная молния / каунтер / хил
    -- blackFlash — скилл, чей повторный ввод даёт чёрную молнию (у Юты это 2, Resolute Slash)
    -- counter   — скилл-каунтер, который ловит атаку (у Юты это 3, Outburst)
    local PROFILES = {
    	Yuta = { blackFlash = "Resolute Slash", counter = "Outburst", heal = "Second Wind", burst = "Severing Path" },
    	Gojo = { blackFlash = "Reversal Red", counter = "Twofold Kick", burst = "Rapid Punches" },
    	Itadori = { blackFlash = "Divergent Fist", counter = "Manji Kick", burst = "Cursed Strikes" },
    	Megumi = { blackFlash = "Divine Dog: Totality", counter = "Toad", burst = "Nue" },
    	Hakari = { blackFlash = "Fever Breaker", counter = "Rough Energy", burst = "Shutter Doors" },
    	Mahito = { blackFlash = "Focus Strike", counter = "Body Repel", burst = "Stockpile" },
    	Naoya = { blackFlash = "Decisive Strike", counter = "Cursory Impact", burst = "Projection Breaker" },
    	Nanami = { blackFlash = "Severance Kick", counter = "Blunt Cut", heal = "Stabilize", burst = "Cleaving Whirlwind" },
    	Hiromi = { blackFlash = "Judgement's Reach", counter = "Pressing Charges", burst = "Justice Served" },
    	Hanami = { blackFlash = "Surging Thorns", counter = "Defense Response", burst = "Root Swarm" },
    	Mechamaru = { blackFlash = "Heat Emission", counter = "Ultra Cannon", burst = "Ultra Spin" },
    	Yuki = { blackFlash = "Garuda Rebound", counter = "Mass Breaker", burst = "Rising Rage" },
    	Charles = { blackFlash = "Shut Up!", counter = "Eye Catching", burst = "Despair" },
    	Haruta = { blackFlash = "Backstab", counter = "Trip", burst = "Ambush" },
    	Ryu = { blackFlash = "Second Helping", counter = "Granite Blast", burst = "Unsatisfied" },
    }

    local HEAL_HINTS = { "secondwind", "heal", "mend", "recover", "stabilize", "regen", "cure" }
    local COUNTER_HINTS = { "counter", "parry", "defense", "defence", "guard", "repel", "stabilize", "arrogance", "bluntcut" }
    local BURST_HINTS = { "supernova", "feverbreaker", "furnace", "hollowpurple", "max", "beam", "fist" }

    local function normalize(text)
    	if type(text) ~= "string" then
    		return ""
    	end
    	return (string.lower(text):gsub("[^%w]", ""))
    end

    local function hasHint(text, hints)
    	local key = normalize(text)
    	if key == "" then
    		return false
    	end
    	for _, hint in ipairs(hints) do
    		if string.find(key, hint, 1, true) then
    			return true
    		end
    	end
    	return false
    end

    function Combo.new(ctx)
    	return setmetatable({
    		ctx = ctx,
    		cfg = ctx.config.combat or {},
    		stage = 1,
    		index = 1,
    		hits = 0,
    		startedAt = 0,
    		lastMeleeAt = 0,
    		lastSkillAt = 0,
    		lastM2At = 0,
    		lastDownslam = 0,
    		downslamAt = nil,
    	}, Combo)
    end

    function Combo:Now()
    	return os.clock()
    end

    function Combo:Reset()
    	self.stage = 1
    	self.index = 1
    	self.hits = 0
    	self.startedAt = 0
    	self.lastMeleeAt = 0
    	self.lastSkillAt = 0
    	self.lastM2At = 0
    	self.lastDownslam = 0
    	self.downslamAt = nil
    	self.downUntil = nil
    	self.lastBlackFlash = 0
    	self.lastCounter = 0
    end

    function Combo:MovesetName()
    	local combat = self.ctx.combat
    	if combat and combat.Character then
    		local ok, character = pcall(function()
    			return combat:Character()
    		end)
    		if ok and character then
    			local name = character:GetAttribute("Moveset")
    			if type(name) == "string" and name ~= "" then
    				return name
    			end
    		end
    	end
    	local character = self.ctx.motor and self.ctx.motor.character
    	local name = character and character:GetAttribute("Moveset")
    	if type(name) == "string" and name ~= "" then
    		return name
    	end
    	return nil
    end

    -- профиль персонажа: профиль из таблицы + автоопределение по фактическим скиллам
    function Combo:Profile()
    	local name = self:MovesetName()
    	local base = (name and PROFILES[name]) or {}
    	local moveset = self.ctx.moveset
    	local profile = {
    		blackFlash = base.blackFlash,
    		counter = base.counter,
    		heal = base.heal,
    		burst = base.burst,
    	}

    	if not moveset then
    		return profile
    	end

    	local summoned = self.ctx.combat and self.ctx.combat:IsSummoned()
    	for _, entry in ipairs(moveset:List()) do
    		if not summoned or entry.name then
    			local tip = normalize(entry.tip)
    			-- повторный ввод (USE TWICE/THRICE/AGAIN/VARIANTS/HIT) — это и есть окно чёрной молнии
    			if not profile.blackFlash and (tip == "usetwice" or tip == "usethrice" or tip == "useagain"
    				or tip == "variants" or tip == "hit") then
    				profile.blackFlash = entry.name
    			end
    			if not profile.counter and hasHint(entry.name, COUNTER_HINTS) then
    				profile.counter = entry.name
    			end
    			if not profile.counter and tip == "hold" then
    				profile.counter = entry.name
    			end
    			if not profile.heal and hasHint(entry.name, HEAL_HINTS) then
    				profile.heal = entry.name
    			end
    			if not profile.burst and hasHint(entry.name, BURST_HINTS) then
    				profile.burst = entry.name
    			end
    		end
    	end

    	return profile
    end

    function Combo:Plan()
    	local name = self:MovesetName()
    	if not name then
    		return {}
    	end

    	local combat = self.ctx.combat
    	if combat and combat:IsSummoned() then
    		-- сначала скиллы призыва по каталогу услуг игры (RikaHaymaker, RikaSlam, ...)
    		local moveset = self.ctx.moveset
    		if moveset then
    			local byService = {}
    			for _, entry in ipairs(moveset:List()) do
    				local service = entry.service or Services.Match(entry.name) or ""
    				if service:sub(1, 4) == "Rika" and moveset:Active(entry) then
    					byService[#byService + 1] = entry.name
    				end
    			end
    			if #byService > 0 then
    				return byService
    			end
    		end
    		local summon = SUMMON_PLANS[name]
    		if summon then
    			return summon
    		end
    	end

    	local plan = PLANS[name] or PLANS[(name:gsub("%s", ""))]
    	if plan then
    		return plan
    	end

    	-- имя незнакомое (например, игра подменила мувсет): берём скиллы, которые реально в мувсете
    	local moveset = self.ctx.moveset
    	if not moveset then
    		return {}
    	end
    	local summoned = combat and combat:IsSummoned()
    	local derived = {}
    	for _, entry in ipairs(moveset:List()) do
    		if entry.service and moveset:Active(entry) then
    			local rika = normalize(entry.name):find("rika") ~= nil
    			if summoned == rika or not rika then
    				derived[#derived + 1] = entry.name
    			end
    		end
    	end
    	return derived
    end

    function Combo:Health()
    	local me = self.ctx.perception and self.ctx.perception.self
    	return (me and me.hpRatio) or 1
    end

    function Combo:TargetHealth(target)
    	if not target then
    		return 1
    	end
    	return target.hpRatio or 0
    end

    -- готовый скилл по имени, с проверкой кулдауна и дистанции
    function Combo:Ready(name, distance)
    	if type(name) ~= "string" then
    		return nil
    	end
    	local combat = self.ctx.combat
    	local moveset = self.ctx.moveset
    	if not moveset then
    		return nil
    	end
    	local entry = moveset:Find(name)
    	if not entry then
    		-- частичное совпадение: "Shut Up!" vs "Shut Up"
    		local key = normalize(name)
    		for _, candidate in ipairs(moveset:List()) do
    			local other = normalize(candidate.name)
    			if other ~= "" and (other:sub(1, #key) == key or key:sub(1, #other) == other) then
    				entry = candidate
    				break
    			end
    		end
    	end
    	if not entry or not moveset:Ready(entry) or not moveset:Active(entry) then
    		return nil
    	end
    	local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 22
    	if distance and distance > range then
    		return nil
    	end
    	if combat and combat:IsCasting() then
    		return nil
    	end
    	return entry
    end

    -- следующий скилл плана (по кругу), иначе любой готовый
    -- роль скилла в профиле: хил/каунтер/берст нельзя крутить как обычный урон
    function Combo:Role(name)
    	local profile = self:Profile()
    	if not profile or not name then
    		return nil
    	end
    	local key = normalize(name)
    	if profile.heal and normalize(profile.heal) == key then
    		return "heal"
    	end
    	if profile.counter and normalize(profile.counter) == key then
    		return "counter"
    	end
    	if profile.burst and normalize(profile.burst) == key then
    		return "burst"
    	end
    	return nil
    end

    -- можно ли брать этот скилл в свободную ротацию
    function Combo:AllowSkill(name)
    	local role = self:Role(name)
    	local combat = self.ctx.combat
    	if role == nil then
    		return true
    	end
    	if role == "heal" then
    		return combat ~= nil and combat:WantsHeal()
    	end
    	if role == "counter" then
    		return false -- каунтер жмём только по замаху врага
    	end
    	return true -- берст как обычный урон — нормально
    end

    function Combo:NextSkill(target, distance)
    	local combat = self.ctx.combat
    	local moveset = self.ctx.moveset
    	if not combat or not moveset then
    		return nil
    	end

    	local plan = self:Plan()
    	if #plan > 0 then
    		for offset = 0, #plan - 1 do
    			local index = ((self.index - 1 + offset) % #plan) + 1
    			local name = plan[index]
    			local entry = moveset:Find(name)
    			if not entry then
    				local key = normalize(name)
    				for _, candidate in ipairs(moveset:List()) do
    					if normalize(candidate.name):sub(1, #key) == key then
    						entry = candidate
    						break
    					end
    				end
    			end
    			if entry and self:AllowSkill(entry.name) and moveset:Ready(entry) and moveset:Active(entry) then
    				local range = self.cfg.skillRange or 13
    				if combat.SkillRange then
    					range = combat:SkillRange(entry)
    				end
    				if not distance or distance <= range then
    					self.index = index
    					return entry
    				end
    			end
    		end
    	end

    	return combat:PickSkill(target, distance)
    end

    function Combo:Advance()
    	local plan = self:Plan()
    	self.index = #plan > 0 and (self.index % #plan) + 1 or 1
    end

    -- ---------------------------------------------------------------- чёрная молния и каунтеры

    -- готовый скилл призыва (Рика): пока он есть, чёрную молнию не тратим
    function Combo:SummonReadySkill(distance)
    	local moveset = self.ctx.moveset
    	local combat = self.ctx.combat
    	if not moveset or not combat or not combat:IsSummoned() then
    		return nil
    	end
    	local base = moveset:Folder()
    	for _, entry in ipairs(moveset:List()) do
    		local group = moveset:GroupOf(entry)
    		if group and group ~= base and moveset:Ready(entry) then
    			local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 22
    			if not distance or distance <= range then
    				return entry
    			end
    		end
    	end
    	return nil
    end

    -- чёрная молния: скилл-«повтор», жмём в окно хитстана после m1
    function Combo:BlackFlash(target, distance)
    	if self.cfg.blackFlash == false then
    		return nil
    	end
    	if self.hits < (self.cfg.blackFlashChain or 2) then
    		return nil
    	end
    	-- призыв в бою сильнее: сначала его скиллы, ЧМ подождёт
    	if self:SummonReadySkill(distance) then
    		return nil
    	end
    	local cooling = (self:Now() - (self.lastBlackFlash or 0)) < (self.cfg.blackFlashCooldown or 3.5)
    	-- чёрная молния в спину не имеет кулдауна: если стоим за целью — можно и на паузе
    	if cooling and not (self.cfg.blackFlashBack ~= false and self:BehindTarget(target)) then
    		return nil
    	end
    	local profile = self:Profile()
    	return self:Ready(profile.blackFlash, distance)
    end

    -- мы за спиной цели: её взгляд направлен от нас
    function Combo:BehindTarget(target)
    	local combat = self.ctx.combat
    	local root = combat and combat:TargetRoot(target)
    	local me = self.ctx.motor and self.ctx.motor.root
    	if not root or not me then
    		return false
    	end
    	local toMe = me.Position - root.Position
    	toMe = Vector3.new(toMe.X, 0, toMe.Z)
    	if toMe.Magnitude < 0.5 then
    		return false
    	end
    	local ok, look = pcall(function()
    		return root.CFrame.LookVector
    	end)
    	if not ok or not look then
    		return false
    	end
    	look = Vector3.new(look.X, 0, look.Z)
    	if look.Magnitude < 1e-3 then
    		return false
    	end
    	return look.Unit:Dot(toMe.Unit) < -0.35
    end

    -- скилл ЧМ с правильной задержкой повторного ввода (300-400 мс)
    function Combo:FireBlackFlash(entry, target, distance)
    	local combat = self.ctx.combat
    	combat.nextAgainDelay = self.cfg.blackFlashDelay or 0.35
    	local ok = combat:Skill(entry, target, distance)
    	combat.nextAgainDelay = nil
    	if ok then
    		self:MarkBlackFlash()
    		self.lastSkillAt = self:Now()
    	end
    	return ok
    end

    -- каунтер: ловит атаку цели. Только когда цель реально бьёт (решает агент)
    function Combo:Counter(target, distance)
    	if self.cfg.counter == false then
    		return nil
    	end
    	if (self:Now() - (self.lastCounter or 0)) < (self.cfg.counterCooldown or 1.6) then
    		return nil
    	end
    	local profile = self:Profile()
    	return self:Ready(profile.counter, distance)
    end

    function Combo:MarkCounter()
    	self.lastCounter = self:Now()
    end

    function Combo:MarkBlackFlash()
    	self.lastBlackFlash = self:Now()
    	self.hits = 0
    end

    -- хил/сейв-скилл, когда своё hp низкое
    function Combo:HealSkill(target, distance)
    	local profile = self:Profile()
    	if not profile.heal then
    		return nil
    	end
    	return self:Ready(profile.heal, distance)
    end

    -- ---------------------------------------------------------------- шаг комбо

    -- один шаг боя вплотную; true = действие сделано
    function Combo:Pressure(target, distance)
    	local cfg = self.cfg
    	local combat = self.ctx.combat
    	if cfg.skillPressure == false or not combat or not target then
    		return false
    	end
    	local now = self:Now()
    	if now - (self.lastPressureAt or 0) < (cfg.skillPressureGap or 0.25) then
    		return false
    	end
    	if self.lastSkillAt and now - self.lastSkillAt < (cfg.skillDelay or 0.06) then
    		return false
    	end
    	local entry = self:NextSkill(target.model, distance)
    	if not entry then
    		return false
    	end
    	self.lastPressureAt = now
    	if combat:Skill(entry, target.model, distance) then
    		self.lastSkillAt = now
    		self:Advance()
    		return true
    	end
    	return false
    end

    function Combo:Update(target, distance, dt)
    	local cfg = self.cfg
    	local combat = self.ctx.combat
    	if not combat or not target then
    		return false
    	end
    	if cfg.combo == false then
    		return false
    	end

    	local now = self:Now()
    	if self.startedAt == 0 or (now - self.startedAt) > (cfg.comboTime or 5) then
    		self.stage = 1
    		self.hits = 0
    		self.startedAt = now
    	end

    	if distance and distance > combat:Reach() * 1.3 then
    		self.hits = 0
    		return false
    	end

    	-- цепочку читаем из игры, но только пока она свежая
    	local chain = combat:Chain()
    	local fresh = combat:Since(combat:LastM1()) < (cfg.chainMemory or 2)
    	if fresh and chain > self.hits then
    		self.hits = chain
    	end
    	if not fresh and now - self.lastMeleeAt > (cfg.chainMemory or 2) then
    		self.hits = 0
    	end
    	-- защита от вечного роста: больше длины цепочки не бывает
    	if self.hits > (cfg.m1Chain or 3) + 2 then
    		self.hits = cfg.m1Chain or 3
    	end

    	-- 0) своё hp просело — лечимся/сейвимся, а не лезем в размен
    	local hp = self:Health()
    	if hp <= (cfg.healHp or 0.35) then
    		local heal = self:HealSkill(target.model, distance)
    		if heal and combat:Skill(heal, target.model, distance) then
    			self.lastSkillAt = now
    			return true
    		end
    	end

    	-- 0.5) давление скиллами: скиллы — основной урон, жмём по готовности, m1 между ними
    	if self:Pressure(target, distance) then
    		return true
    	end

    -- 1) цель в хитстане после наших ударов — вставляем скилл (true combo)
    	if self.hits >= (cfg.m1Chain or 3) and (combat:HitWindow() or combat:ChainExhausted()) then
    		if now - self.lastSkillAt >= (cfg.skillDelay or 0.08) then
    			-- сначала чёрная молния, если окно уже открыто
    			local flash = self:BlackFlash(target.model, distance)
    			if flash and self:FireBlackFlash(flash, target.model, distance) then
    				self.ctx.emit("blackFlash", target.model)
    				return true
    			end
    			local entry = self:NextSkill(target.model, distance)
    			if entry and combat:Skill(entry, target.model, distance) then
    				self.hits = 0
    				self.lastSkillAt = now
    				self:Advance()
    				return true
    			end
    			-- скиллов в окне нет — добиваем тяжёлым ударом
    			if now - self.lastM2At >= (cfg.m2Delay or 0.5) and combat:M2(target.model) then
    				self.lastM2At = now
    				self.hits = 0
    				self:Advance()
    				return true
    			end
    		end
    	end

    	-- 2) цель почти мертва — добиваем тяжёлым и m2
    	if self:TargetHealth(target) <= (cfg.finishHp or 0.25) and now - self.lastSkillAt >= (cfg.skillDelay or 0.08) then
    		local profile = self:Profile()
    		local burst = self:Ready(profile.burst, distance)
    		if burst and combat:Skill(burst, target.model, distance) then
    			self.lastSkillAt = now
    			return true
    		end
    	end

    	-- 3) обычные m1: короткая цепочка до окна скилла
    	if not combat:ChainExhausted() then
    		if combat:Melee(target.model, distance) then
    			self.lastMeleeAt = now
    			return true
    		end
    	end

    	-- цепочка исчерпана, а скилл ещё на кулдауне — тяжёлый удар
    	if now - self.lastM2At >= (cfg.m2Delay or 0.5) and combat:M2(target.model) then
    		self.lastM2At = now
    		self.hits = 0
    		return true
    	end

    	return false
    end

    return Combo
end

__modules["game.Agent"] = function()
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
end

__modules["init"] = function()
    --!nonstrict
    -- pathfind: главный модуль — запуск, остановка, api

    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local PathfindingService = game:GetService("PathfindingService")

    local Util = __req("core.Util")
    local Config = __req("core.Config")
    local Motor = __req("core.Motor")
    local Perception = __req("core.Perception")
    local Navigator = __req("core.Navigator")
    local Brain = __req("core.Brain")
    local Telemetry = __req("core.Telemetry")
    local Visual = __req("visual.Visual")
    local GenericAdapter = __req("adapters.Generic")
    local JJKAdapter = __req("adapters.JJK")
    local Remotes = __req("game.Remotes")
    local Input = __req("game.Input")
    local Moveset = __req("game.Moveset")
    local Combat = __req("game.Combat")
    local Domain = __req("game.Domain")
    local Agent = __req("game.Agent")
    local Combo = __req("game.Combo")

    local LocalPlayer = Players.LocalPlayer

    local Pathfind = {}
    Pathfind.__index = Pathfind

    Pathfind.VERSION = Config.VERSION
    Pathfind.Config = Config
    Pathfind.Util = Util

    -- Выбор адаптера

    local function pickAdapter(config)
    	if config.adapter == "generic" then
    		return GenericAdapter
    	end
    	if config.adapter == "jjk" then
    		return JJKAdapter
    	end
    	local ok, detected = pcall(JJKAdapter.detect)
    	if ok and detected then
    		return JJKAdapter
    	end
    	return GenericAdapter
    end

    -- Конструктор

    function Pathfind.new(userConfig)
    	local self = setmetatable({}, Pathfind)

    	self.config = Config.new(userConfig)
    	self.version = Config.VERSION
    	self._listeners = {}
    	self._running = false
    	self._connections = {}
    	self._character = nil
    	self._brainAccumulator = 0
    	self._debugAccumulator = 0
    	self._startedAt = os.clock()

    	self.character = nil

    	-- адаптер игры
    	local adapterClass = pickAdapter(self.config)
    	self.adapter = adapterClass.new and adapterClass.new(self.config) or adapterClass
    	self.adapterName = adapterClass.name or "Generic"

    	-- контекст, который получают все подсистемы
    	local ctx = {
    		config = self.config,
    		util = Util,
    		localPlayer = LocalPlayer,
    		pathfindingService = PathfindingService,
    		adapter = self.adapter,
    		version = Config.VERSION,
    	}
    	ctx.emit = function(name, ...)
    		self:_emit(name, ...)
    	end
    	self.ctx = ctx

    	-- мир: лучи по навмешу карты и "общий" мир без персонажа
    	self:_buildWorlds()

    	-- подсистемы (порядок важен)
    	self.motor = Motor.new(ctx)
    	ctx.motor = self.motor

    	self.perception = Perception.new(ctx)
    	ctx.perception = self.perception

    	self.navigator = Navigator.new(ctx)
    	ctx.navigator = self.navigator

    	self.brain = Brain.new(ctx)
    	ctx.brain = self.brain
    	self.brain.anchor = self.config.brain.anchor

    	self.telemetry = Telemetry.new(ctx)
    	ctx.telemetry = self.telemetry

    	self.visual = Visual.new(ctx)
    	ctx.visual = self.visual

    	-- игровой слой: remotes, скиллы, бой, домейны
    	self.remotes = Remotes.new(ctx)
    	ctx.remotes = self.remotes

    	self.input = Input.new(ctx)
    	ctx.input = self.input

    	self.moveset = Moveset.new(ctx)
    	ctx.moveset = self.moveset

    	self.combat = Combat.new(ctx)
    	ctx.combat = self.combat

    	self.domain = Domain.new(ctx)
    	ctx.domain = self.domain

    	self.combo = Combo.new(ctx)
    	ctx.combo = self.combo

    	self.agent = Agent.new(ctx)
    	ctx.agent = self.agent
    	self._domainDashAt = 0

    	self:_hookEvents()

    	if self.config.autoStart and LocalPlayer then
    		task.defer(function()
    			if self.config.autoStart and not self._running then
    				self:Start()
    			end
    		end)
    	end

    	return self
    end

    function Pathfind:_buildWorlds()
    	local include = {}
    	local ok, mapInclude = pcall(function()
    		return self.adapter:GetMapInclude()
    	end)
    	if ok and mapInclude then
    		include = mapInclude
    	end

    	local exclude = {}
    	local character = LocalPlayer and LocalPlayer.Character
    	if character then
    		exclude[1] = character
    	end

    	-- include может прийти именами: превращаем в инстансы и отбрасываем пропавшие
    	if #include > 0 then
    		local resolved = {}
    		for _, item in ipairs(include) do
    			if typeof(item) == "Instance" then
    				resolved[#resolved + 1] = item
    			elseif type(item) == "string" then
    				local instance = workspace:FindFirstChild(item)
    				if instance then
    					resolved[#resolved + 1] = instance
    				end
    			end
    		end
    		include = resolved
    	end

    	if #include > 0 then
    		self.navWorld = Util.newWorld({ include = include })
    	else
    		self.navWorld = Util.newWorld({ exclude = exclude })
    	end
    	self.allWorld = Util.newWorld({ exclude = exclude })
    	self.ctx.navWorld = self.navWorld
    	self.ctx.allWorld = self.allWorld
    end

    function Pathfind:RefreshWorld()
    	self:_buildWorlds()
    	if self.config.log then
    		print(("[Pathfind] world refreshed (include: %d)"):format(#(self.navWorld.include or {})))
    	end
    end

    function Pathfind:_hookEvents()
    	self:On("stateChanged", function(state)
    		if self.visual then
    			self.visual:SetState(state)
    		end
    	end)

    	-- дошли: отпускаем управление, иначе с места не сойти.
    	-- В бою прибытие к точке не повод бросать цель: дерёмся, пока цель жива.
    	self:On("arrived", function()
    		if self.perception:GetLock() then
    			return
    		end
    		if self.brain:GetMode() == "path" then
    			self.brain:SetGoal(nil)
    			self.brain:SetMode("idle")
    		end
    		self.motor:Stop()
    		self.motor:RestoreControls()
    		self:_emit("arrivedStop")
    	end)

    	-- не пробиваемся стеной: три застоя подряд — приказ отменяется
    	self:On("motorStalled", function()
    		self._stallEvents = (self._stallEvents or 0) + 1
    		if self._stallEvents >= 3 then
    			self._stallEvents = 0
    			local mode = self.brain:GetMode()
    			if mode == "path" then
    				self:Halt()
    				self:_emit("gaveUp")
    			end
    		end
    	end)

    	self:On("stuck", function(name)
    		if self.config.log then
    			warn(("[Pathfind] stuck -> recovery: %s"):format(tostring(name)))
    		end
    	end)
    end

    -- События

    function Pathfind:On(event, callback)
    	local list = self._listeners[event]
    	if not list then
    		list = {}
    		self._listeners[event] = list
    	end
    	list[#list + 1] = callback
    	return function()
    		local index = table.find(list, callback)
    		if index then
    			table.remove(list, index)
    		end
    	end
    end

    function Pathfind:_emit(event, ...)
    	local list = self._listeners[event]
    	if list then
    		for _, callback in ipairs(list) do
    			local ok, err = pcall(callback, ...)
    			if not ok then
    				warn("[Pathfind] listener error: " .. tostring(err))
    			end
    		end
    	end
    	if self.telemetry then
    		self.telemetry:Mark(event)
    	end
    end

    -- Жизненный цикл

    function Pathfind:Start()
    	if self._running then
    		return true
    	end
    	if not LocalPlayer then
    		return false
    	end
    	self._running = true
    	self._startedAt = os.clock()

    	self:_bindCharacter(LocalPlayer.Character)

    	local charConn = LocalPlayer.CharacterAdded:Connect(function(character)
    		self:_bindCharacter(character)
    	end)
    	self._connections.characterAdded = charConn

    	-- PreSimulation — новое имя Stepped; у них разная подпись аргументов,
    	-- поэтому берём dt максимально терпимо.
    	local preSimulation = RunService.PreSimulation or RunService.Stepped
    	self._connections.nav = preSimulation:Connect(function(a, b)
    		local dt = b or a or (1 / 60)
    		if typeof(dt) ~= "number" then
    			dt = 1 / 60
    		end
    		self:_stepNavigation(dt)
    	end)

    	self._connections.brain = RunService.Heartbeat:Connect(function(dt)
    		self:_stepBrain(dt)
    	end)

    	self.version = Config.VERSION
    	if self.config.log then
    		print(("[pathfind %s] запущен (адаптер: %s, сервисов в каталоге: %d)"):format(
    			Config.VERSION,
    			self.adapterName,
    			self.combat and self.combat:KnownServiceCount() or 0
    		))
    	end
    	-- проба ввода: сразу видно, доходят ли до игры клавиши и клики
    	if self.config.combat and self.config.combat.probeInput ~= false then
    		task.spawn(function()
    			task.wait(1)
    			pcall(function()
    				self.input:Probe()
    			end)
    		end)
    	end
    	self:_emit("started")
    	return true
    end

    function Pathfind:Stop()
    	if not self._running then
    		return false
    	end
    	self._running = false

    	for name, connection in pairs(self._connections) do
    		pcall(function()
    			connection:Disconnect()
    		end)
    		self._connections[name] = nil
    	end

    	self.navigator:Stop()
    	if self.agent then
    		self.agent:Reset()
    	end
    	if self.combo then
    		self.combo:Reset()
    	end
    	self.combat:Reset()
    	if self.perception then
    		self.perception:ClearLock()
    	end
    	self.motor:Stop()
    	self.motor:SetFacing(nil)
    	self.motor:RestoreControls()
    	self.telemetry:Stop()
    	self.visual:Hide()

    	if self.config.log then
    		print("[Pathfind] stopped")
    	end
    	self:_emit("stopped")
    	return true
    end

    function Pathfind:Destroy()
    	self:Stop()
    	self.perception:Unbind()
    	self.motor:Unbind()
    	self.visual:Destroy()
    	self._listeners = {}
    	self.telemetry:Stop()
    end

    function Pathfind:IsRunning()
    	return self._running
    end

    -- Привязка персонажа

    function Pathfind:_bindCharacter(character)
    	if not character then
    		return false
    	end
    	if not character:FindFirstChildOfClass("Humanoid") then
    		local humanoid = character:WaitForChild("Humanoid", 6)
    		if not humanoid then
    			return false
    		end
    	end
    	if not character:FindFirstChild("HumanoidRootPart") then
    		character:WaitForChild("HumanoidRootPart", 6)
    	end

    	self.character = character
    	local bound = self.motor:Bind(character)
    	if not bound then
    		task.delay(0.35, function()
    			if self._running and self.character == character then
    				self:_bindCharacter(character)
    			end
    		end)
    		return false
    	end

    	self.perception:Bind(character)
    	self.navigator:Bind()

    	-- исключаем себя из "общих" лучей
    	local ok, pivot = pcall(function()
    		return character:GetPivot().Position
    	end)
    	if ok and pivot and not self.config.brain.anchor then
    		self.brain.anchor = pivot
    	end

    	if self.navWorld and #(self.navWorld.include or {}) == 0 then
    		self.navWorld:setFilter(nil, { character })
    	end
    	if self.allWorld then
    		self.allWorld:setFilter(nil, { character })
    	end

    	if self.visual then
    		self.visual:SetCharacter(character)
    		self.visual:SetState(self.brain:GetState())
    	end

    	if self.config.log then
    		print("[Pathfind] character bound: " .. character.Name)
    	end
    	self:_emit("characterBound", character)
    	return true
    end

    -- Кадровые циклы

    function Pathfind:_stepNavigation(dt)
    	if not self._running or not self.motor:IsValid() then
    		return
    	end

    	-- 1) навигатор решает, куда идти  →  2) мотор применяет
    	local okNav, navError = pcall(function()
    		self.navigator:Step(dt)
    	end)
    	if not okNav then
    		local now = os.clock()
    		if not self._navErrorAt or (now - self._navErrorAt) > 5 then
    			self._navErrorAt = now
    			warn("[pathfind] навигация: " .. tostring(navError))
    		end
    	end
    	self.motor:Step(dt)

    	self.visual:Render(dt)
    	self.telemetry:Update(dt)

    	-- отладочная отрисовка (не каждый кадр)
    	self._debugAccumulator += dt
    	local debugInterval = 1 / math.max(self.config.debug.debugHz, 1)
    	if self._debugAccumulator >= debugInterval then
    		self._debugAccumulator = 0
    		if self.config.debug.path then
    			self.telemetry:DrawPath(self.navigator:GetWaypoints(), self.navigator:GetDestination(), self.navigator.index)
    		end
    		if self.config.debug.state then
    			local target = self.perception:GetTarget()
    			local text = ("%s | hp %.0f%% | tgt %s (%.0f)"):format(
    				self.brain:GetState(),
    				(self.perception.self.hpRatio or 0) * 100,
    				target and target.name or "-",
    				target and target.distance or 0
    			)
    			self.telemetry:SetLabel(text)
    		end
    	end
    end

    -- Персонажа могут пересоздать (смена персонажа в игре, респавн) — тогда все ссылки
    -- на старую модель (мувсет, атрибуты, корень) устаревают, и бот видит "0 скиллов".
    function Pathfind:_refreshCharacter()
    	local player = self.ctx.localPlayer
    	if not player then
    		return false
    	end
    	local ok, current = pcall(function()
    		return player.Character
    	end)
    	if not ok or not current then
    		return false
    	end

    	-- Пока Player.Character указывает на ту же модель — всё в порядке.
    	local bound = self.motor.character
    	if bound == current then
    		return false
    	end

    	if not self:_bindCharacter(current) then
    		return false
    	end

    	-- новая модель: старые планы и защёлки больше не про этого персонажа
    	self._engagedTarget = nil
    	if self.combo then
    		self.combo:Reset()
    		self.combo.index = 1
    	end
    	if self.agent then
    		self.agent:Reset()
    	end
    	if self.moveset then
    		self.moveset.cache = {}
    		self.moveset.folderRef = nil
    	end
    	if self.config.log then
    		local name = current:GetAttribute("Moveset")
    		print(("[pathfind] персонаж обновлён: %s (%s)"):format(tostring(current.Name), tostring(name)))
    	end
    	return true
    end

    function Pathfind:_stepBrain(dt)
    	if not self._running then
    		return
    	end
    	self:_refreshCharacter()
    	local step = 1 / math.max(self.config.brainHz, 1)
    	self._brainAccumulator += dt
    	local iterations = 0
    	while self._brainAccumulator >= step and iterations < 4 do
    		self._brainAccumulator -= step
    		iterations += 1
    		self.brain:Update(step)
    	end
    	self:_stepCombat(dt)
    	if iterations >= 4 then
    		self._brainAccumulator = 0 -- не копим долг при просадках FPS
    	end
    end

    -- Боевой тик: работает только по приказу (выбранная цель)

    function Pathfind:_stepCombat(dt)
    	local cfg = self.config.combat
    	if not cfg or cfg.enabled == false then
    		return
    	end
    	if not self.motor:IsValid() then
    		return
    	end

    	local lock = self.perception:GetLock()
    	if not lock then
    		-- цель умерла/исчезла/сняли приказ: только тогда бой заканчивается
    		if self._engagedTarget then
    			self._engagedTarget = nil
    			if self.agent.blocking then
    				self.agent.blocking = false
    				self.combat:Block(false)
    			end
    			if self.combo then
    				self.combo:Reset()
    			end
    			self.combat:Reset()
    			self:_emit("targetDead")
    		end
    		-- без приказа ничего не бьём и не мешаем ходить
    		if self.agent.blocking then
    			self.agent:UpdateBlock(dt)
    		end
    		if self.brain:GetMode() == "engage" then
    			self.brain:SetMode("idle")
    			self:_emit("disengaged")
    		end
    		return
    	end

    	-- цель есть: бой не выключаем сами, режим держим боевой
    	self._engagedTarget = lock
    	if self.config.combat.fightToDeath ~= false and self.brain:GetMode() ~= "engage" then
    		self.brain:SetMode("engage")
    	end

    	local combat = self.combat
    	local now = os.clock()

    	-- подтверждение отправленных действий (LastM1/LastUse/PressedSpecial)
    	self.combat:Update(dt)

    	-- из купола выбираемся, приказ не теряем
    	if cfg.leaveDomains ~= false then
    		local domain = self.domain:Get()
    		if domain and now - (self._domainDashAt or 0) > (cfg.dashCooldown or 0.35) then
    			local root = self.motor.root
    			local position = root and root.Position
    			if position then
    				local outward = position - domain.center
    				outward = Vector3.new(outward.X, 0, outward.Z)
    				if outward.Magnitude > 0.5 then
    					local look = root.CFrame.LookVector
    					if look:Dot(outward.Unit) > -0.1 then
    						if combat:Dash("Front") then
    							self._domainDashAt = now
    							self:_emit("dodged", "Front")
    						end
    					end
    				end
    			end
    		end
    	end

    	local target = self.perception:GetTarget()
    	if not target then
    		return
    	end

    	-- далеко — сначала догоняем, удары не шлём
    	if target.distance > (cfg.followRange or 120) then
    		return
    	end

    	local dist = target.distance
    	if not dist then
    		local root = self.motor.root
    		local troot = target.root
    		if not troot and target.model then
    			local okRoot, found = pcall(function()
    				return target.model:FindFirstChild("HumanoidRootPart") or target.model.PrimaryPart
    			end)
    			if okRoot then
    				troot = found
    			end
    		end
    		if root and troot then
    			dist = (troot.Position - root.Position).Magnitude
    		end
    		dist = dist or math.huge
    		target.distance = dist
    	end

    	-- ошибка боя не должна ни спамить, ни ломать тик
    	local okCombat, combatError = xpcall(function()
    		self.agent:Tick(target, dist, dt)
    	end, function(err)
    		-- с трейсбеком: по одной строке видно, какой модуль упал
    		local trace = debug and debug.traceback and debug.traceback(tostring(err), 3) or tostring(err)
    		return tostring(err) .. "\n" .. tostring(trace)
    	end)
    	if not okCombat then
    		local stamp = os.clock()
    		if not self._combatErrorAt or (stamp - self._combatErrorAt) > 5 then
    			self._combatErrorAt = stamp
    			warn("[pathfind] бой: " .. tostring(combatError))
    		end
    	end
    end

    -- Публичное API

    -- идти в точку (клик по земле и т.п.)
    function Pathfind:GoTo(position)
    	if self.motor then
    		self.motor:SetFacing(nil)
    	end
    	if typeof(position) ~= "Vector3" then
    		return false
    	end
    	self.perception:ClearLock()
    	self.brain:SetGoal(position)
    	self.brain:SetMode("path")
    	self:_emit("goalChanged", position)
    	return true
    end

    function Pathfind:ClearPath()
    	self.brain:SetGoal(nil)
    	self.navigator:ClearDestination()
    	if self.brain:GetMode() == "path" then
    		self.brain:SetMode("idle")
    	end
    	return true
    end

    function Pathfind:SetVisual(enabled)
    	return self.visual:SetVisible(enabled == true)
    end

    function Pathfind:SetMode(mode)
    	local ok = self.brain:SetMode(mode)
    	if ok then
    		self:_emit("modeChanged", mode)
    	end
    	return ok
    end

    function Pathfind:GetMode()
    	return self.brain:GetMode()
    end

    function Pathfind:SetAggression(value)
    	self.config.brain.aggression = Util.clamp01(value)
    	return self.config.brain.aggression
    end

    function Pathfind:SetAnchor(position)
    	self.brain.anchor = position
    	self._emit("anchorChanged", position)
    end

    function Pathfind:SetTargetFilter(callback)
    	self.config.perception.isEnemy = callback
    end

    function Pathfind:GetStatus()
    	local perception = self.perception
    	local target = perception:GetTarget()
    	return {
    		running = self._running,
    		adapter = self.adapterName,
    		state = self.brain:GetState(),
    		mode = self.brain:GetMode(),
    		hp = perception.self.hp,
    		hpRatio = perception.self.hpRatio,
    		dpsTaken = perception.self.dpsTaken,
    		stunned = perception.self.stunned,
    		target = target and target.name or nil,
    		targetDistance = target and target.distance or nil,
    		targetVisible = target and target.visible or false,
    		utilities = self.brain.utilities,
    		navigator = self.navigator:GetStats(),
    		goal = self.brain:GetGoal(),
    		fps = self.telemetry.fps,
    		uptime = os.clock() - self._startedAt,
    	}
    end

    function Pathfind:GetReport()
    	return self.telemetry:GetReport()
    end

    -- игровое: ручное управление, если нужно снаружи

    -- приказ "бей этого игрока": лок цели + сближение + бой
    function Pathfind:GetGoal()
    	return self.brain:GetGoal()
    end

    function Pathfind:GetLock()
    	return self.perception:GetLock()
    end

    function Pathfind:AttackPlayer(model)
    	if typeof(model) ~= "Instance" then
    		return false
    	end
    	local humanoid = model:FindFirstChildOfClass("Humanoid")
    	if not humanoid or humanoid.Health <= 0 then
    		return false
    	end
    	if model == self.character then
    		return false
    	end

    	local previous = self.perception:GetLock()
    	self.perception:SetLock(model)
    	self._engagedTarget = model

    	-- новая цель: старые планы и счётчики больше не про неё
    	if previous ~= model then
    		if self.combo then
    			self.combo:Reset()
    		end
    		if self.agent then
    			self.agent.summonFor = nil
    			self.agent.baitAt = 0
    			self.agent.perfectAt = 0
    			self.agent.punishAt = 0
    		end
    		self.combat.summonTries = 0
    	end

    	local ok, pivot = pcall(function()
    		return model:GetPivot().Position
    	end)
    	if ok and pivot then
    		self.brain:SetGoal(pivot)
    	end
    	self.brain:SetMode("engage")
    	self:_emit("engaged", model)
    	return true
    end

    function Pathfind:ClearLock()
    	self._engagedTarget = nil
    	self.perception:ClearLock()
    	if self.brain:GetMode() == "engage" then
    		self.brain:SetMode("idle")
    		self.brain:SetGoal(nil)
    	end
    	if self.agent.blocking then
    		self.agent.blocking = false
    		self.combat:Block(false)
    	end
    end

    -- полный стоп: путь, цель, блок, тело
    function Pathfind:Halt()
    	self:ClearLock()
    	self:ClearPath()
    	self.motor:Stop()
    	self.combat:Reset()
    	return true
    end

    function Pathfind:Attack()
    	local target = self.perception:GetTarget()
    	return self.combat:Melee(target and target.model or nil)
    end

    function Pathfind:Block(state)
    	return self.combat:Block(state)
    end

    function Pathfind:Dash(direction)
    	return self.combat:Dash(direction)
    end

    function Pathfind:UseSkill(name)
    	local target = self.perception:GetTarget()
    	return self.combat:Skill(name, target and target.model or nil)
    end

    function Pathfind:GetVersion()
    	return self.version or Config.VERSION
    end

    function Pathfind:GetSkills()
    	return self.moveset:List()
    end

    function Pathfind:InDomain()
    	return self.domain:IsInside()
    end

    return Pathfind
end


-- запуск: z — приказ по курсору, x — стоп
local Pathfind = __req("init")

local function publish(name, value)
	local ok, env = pcall(function()
		return getgenv and getgenv()
	end)
	if ok and type(env) == "table" then
		if pcall(function()
			env[name] = value
		end) then
			return true
		end
	end
	return (pcall(function()
		_G[name] = value
	end))
end

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")


local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local mouse = player:GetMouse()

local function settings()
	return {
		autoStart = false,
		log = false,
		adapter = "auto",
		brain = { mode = "idle" },
		visual = { enabled = true },
		motor = { jumpEnabled = true, sprintEnabled = true, faceTarget = true },
		combat = {
			enabled = true,
			autoSkills = true,
			block = true,
			dodge = true,
			meleeRange = 6, -- 9 студов = удар в воздух: хитбокс m1 ~6
			m1Method = "click", -- m1 = клик мышью, remote в этой игре урон не проводит
			skillMethod = "key", -- скиллы — родными клавишами
		},
	}
end

-- старая копия бота из прошлого запуска мешает: глушим её
local env = getgenv and getgenv() or _G
if env and env.Pathfind and env.Pathfind.Stop then
	pcall(function()
		env.Pathfind:Stop()
	end)
end

local bot = Pathfind.new(settings())
bot:Start()

-- версия сразу в консоль: видно, какая сборка реально запущена
print((("[pathfind] версия %s | Z — бой/идти, X — стоп"):format(tostring(bot:GetVersion()))))

-- после респавна привязки к старой модели мертвы
player.CharacterAdded:Connect(function()
	task.wait(0.6)
	pcall(function()
		bot:Stop()
	end)
	bot = Pathfind.new(settings())
	bot:Start()
end)

local function rayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character }
	return params
end

-- что под курсором: берём и мышь, и камеру, смотря что доступно
local function underCursor()
	local ok, hit = pcall(function()
		local ray = mouse.UnitRay
		return workspace:Raycast(ray.Origin, ray.Direction * 900, rayParams())
	end)
	if ok and hit then
		return hit
	end

	local ok2, hit2 = pcall(function()
		return workspace:Raycast(camera.CFrame.Position, camera.CFrame.LookVector * 900, rayParams())
	end)
	if ok2 then
		return hit2
	end
	return nil
end

-- модель персонажа: игрок или npc из workspace.characters
local function characterOf(instance)
	if not instance then
		return nil
	end
	local model = instance:FindFirstAncestorOfClass("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") then
			return model
		end
		model = model:FindFirstAncestorOfClass("Model")
	end
	return nil
end

-- ближайший живой игрок/npc в радиусе: чтобы Z срабатывал рядом с игроком,
-- даже если мышью попал в землю или в его аксессуар
local function nearestTarget(range)
	local origin = bot.motor.root and bot.motor.root.Position
	if not origin then
		return nil, math.huge
	end

	local function consider(model, best, bestDistance)
		if not model or model == player.Character then
			return best, bestDistance
		end
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = model:FindFirstChild("HumanoidRootPart")
		if not humanoid or humanoid.Health <= 0 or not root then
			return best, bestDistance
		end
		local distance = (root.Position - origin).Magnitude
		if distance <= range and distance < bestDistance then
			return model, distance
		end
		return best, bestDistance
	end

	local best, bestDistance = nil, math.huge

	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player then
			best, bestDistance = consider(other.Character, best, bestDistance)
		end
	end

	local characters = workspace:FindFirstChild("Characters") or workspace:FindFirstChild("characters")
	if characters then
		for _, child in ipairs(characters:GetChildren()) do
			if child:IsA("Model") then
				best, bestDistance = consider(child, best, bestDistance)
			end
		end
	end

	return best, bestDistance
end

local function watch(label, from)
	task.spawn(function()
		task.wait(1)
		local ok, position = pcall(function()
			return bot.motor.root and bot.motor.root.Position
		end)
		if not ok or not position then
			print("[pathfind] " .. label .. ": персонаж не найден")
			return
		end
		local moved = (position - from).Magnitude
		if label == "бой" then
			local target = bot.perception:GetTarget()
			print(("[pathfind] бой: цель %s, дистанция %d, блок %s, скиллов готово %d")
				:format(
					tostring(target and target.name),
					math.floor(target and target.distance or 0),
					tostring(bot.agent.blocking),
					#bot:GetSkills()
				))
			return
		end
		if moved < 1 then
			print(("[pathfind] %s: стою на месте (режим %s, путь %s)"):format(
				label, bot:GetMode(), tostring(bot.navigator:HasDestination())))
		end
	end)
end

local function command()
	local hit = underCursor()
	local enemy = hit and characterOf(hit.Instance)
	local from = bot.motor.root and bot.motor.root.Position or Vector3.zero

	if enemy and enemy ~= player.Character then
		bot:AttackPlayer(enemy)
		watch("бой", from)
		return
	end

	-- попали в землю/стену, но рядом есть игрок: берём его (автонаведение Z)
	if not enemy then
		local nearest, distance = nearestTarget(bot.config.combat.zTargetRange or 34)
		if nearest then
			bot:AttackPlayer(nearest)
			print(("[pathfind] цель рядом: %s (%d стадов)"):format(nearest.Name, math.floor(distance)))
			watch("бой", from)
			return
		end
	end

	if hit then
		bot:GoTo(hit.Position)
		watch("путь", from)
	end
end

UserInputService.InputBegan:Connect(function(input)
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.Z then
		command()
	elseif input.KeyCode == Enum.KeyCode.X then
		bot:Halt()
	end
end)

publish("Pathfind", bot)

return bot
