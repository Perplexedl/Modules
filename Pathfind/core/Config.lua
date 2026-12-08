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
