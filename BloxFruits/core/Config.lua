--!nonstrict
-- BloxFruits / core.Config: все значения, которые можно крутить

local Config = {
	-- диагностика и логи
	Startup = true, -- стартовать сам, кнопок нет
	Log = true, -- писать в консоль
	DiagnoseEvery = 10, -- раз в сколько секунд проверять лвл/квест/статы

	-- коды
	AutoCodes = true,
	RedeemDelay = 1, -- пауза между кодами

	-- квесты и фарм
	Farm = true,
	SafeFarm = true, -- без краж мобов, чтобы меньше ловить репорты
	RejoinOnError = false, -- перезаходить в игру, если застряли совсем

	MobDistance = 12, -- на каком расстоянии стоять от моба
	BringMobs = true, -- стаскивать мобов в одну точку
	BringRadius = 260, -- радиус сбора мобов вокруг себя
	BringLimit = 60, -- больше не таскать за раз
	AttackRadius = 260, -- кого считать своей целью
	TweenSpeed = 220, -- скорость рывка, studs/s
	TPDelay = 0.35, -- пауза после рывка

	-- бой
	AutoHaki = true, -- Buso Haki перед ударами
	AutoSkill = true, -- M1 + умения по откату
	SkillKeys = { "Z", "X", "C", "V", "F" },
	SkillGap = 0.45,
	ClickGap = 0.12,

	-- статы
	AutoStats = true,
	Stats = { "Melee", "Defense" }, -- качаем ровно эти две
	StatsSplit = 1, -- сколько очков на каждый стат за один заход (1-2)
	StatsNeed = 1, -- минимум свободных очков, чтобы вкладываться
	StatsPause = 0.25, -- пауза между вложениями

	-- прочее
	Antiafk = true,
	Blacklist = {}, -- сюда попадают квесты, которые не дали стартовать
}

return Config
