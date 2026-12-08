--[[
	BloxFruits_Full — весь скрипт одним файлом.
	Авто-фарм EXP по квестам (сам берёт квест, стаскивает мобов, бьёт), авто-статы
	(Melee + Defense, по 1-2 очка сразу в две), авто-коды, авто-диагностика.
	Без гуи, стартует сам. Вставь целиком в экзекутор и запусти.
]]

--!nonstrict

local SOURCES = {}
local CACHE = {}

-- прокси для script.Parent.X: из строки "game.AutoFarm" собираем дерево
local function make(path)
	return setmetatable({ __path = path }, {
		__index = function(_, key)
			if key == "Parent" then
				local up = path:match("^(.*)%.[^%.]+$") or ""
				return make(up)
			elseif key == "Name" then
				return (path:match("([^%.]+)$")) or "BloxFruits"
			elseif path == "" then
				return make(key)
			end
			return make(path .. "." .. key)
		end,
	})
end

local function loadModule(name)
	if type(name) == "table" then
		name = rawget(name, "__path")
	end
	if type(name) ~= "string" then
		return name
	end
	local raw = name:gsub("%.", "/")
	local candidates = { raw }
	if raw:sub(1, 5) == "init/" then
		candidates[#candidates + 1] = raw:sub(6)
	end
	local key
	for _, candidate in ipairs(candidates) do
		if SOURCES[candidate] then
			key = candidate
			break
		end
	end
	if not key then
		warn("[BloxFruits] нет модуля " .. tostring(name))
		return nil
	end
	if not CACHE[key] then
		local env = setmetatable({}, { __index = getfenv(0) })
		env.script = make(key:gsub("/", "."))
		env.require = loadModule
		local fn = assert(loadstring(SOURCES[key], "BloxFruits/" .. key))
		setfenv(fn, env)
		CACHE[key] = fn()
	end
	return CACHE[key]
end


SOURCES['core/Util'] = [==[
--!nonstrict
-- BloxFruits / core.Util: мелочи, на которых держится всё остальное

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local VirtualUser = game:GetService("VirtualUser")
local RunService = game:GetService("RunService")

local Util = {}

Util.Player = Players.LocalPlayer
Util.SeaIds = {
	[2753915549] = 1,
	[4442272183] = 2,
	[7449423635] = 3,
	[85211729168715] = 1,
	[79091703265657] = 2,
	[100117331123089] = 3,
}

local tween

function Util.Log(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[#parts + 1] = tostring(select(i, ...))
	end
	print("[BloxFruits] " .. table.concat(parts, " "))
end

function Util.Sea()
	return Util.SeaIds[game.PlaceId]
end

function Util.Char()
	local chr = Util.Player.Character
	if not chr or not chr.PrimaryPart then
		return nil
	end
	if not chr:FindFirstChild("Humanoid") then
		return nil
	end
	if chr.Humanoid.Health <= 0 then
		return nil
	end
	return chr
end

function Util.Root()
	local chr = Util.Char()
	return chr and chr.PrimaryPart or nil
end

function Util.Remotes()
	local rs = game:GetService("ReplicatedStorage")
	local folder = rs:FindFirstChild("Remotes")
	if folder then
		return folder:FindFirstChild("CommF_"), folder
	end
	local found = rs:FindFirstChild("CommF_", true)
	return found, found and found.Parent or nil
end

function Util.Invoke(...)
	local remote = Util.Remotes()
	if not remote then
		return nil
	end
	local pack = { ... }
	local ok, result = pcall(function()
		return remote:InvokeServer(unpack(pack))
	end)
	if ok then
		return result
	end
	return nil
end

function Util.StopMove()
	local chr = Util.Char()
	if not chr then
		return
	end
	if tween then
		tween:Cancel()
		tween = nil
	end
	local hum = chr.Humanoid
	hum:Move(Vector3.zero, false)
	hum.AutoRotate = true
end

function Util.GoTo(position, speed)
	local root = Util.Root()
	if not root or not position then
		return false
	end
	if tween then
		tween:Cancel()
		tween = nil
	end
	speed = speed or 220
	local dist = (root.Position - position).Magnitude
	if dist < 4 then
		return true
	end
	tween = TweenService:Create(
		root,
		TweenInfo.new(math.clamp(dist / math.max(speed, 1), 0.12, 8), Enum.EasingStyle.Linear),
		{ CFrame = CFrame.new(position) }
	)
	tween:Play()
	return true
end

function Util.Horizontal(position)
	local root = Util.Root()
	if not root or not position then
		return position
	end
	return Vector3.new(position.X, root.Position.Y, position.Z)
end

function Util.Click(times)
	times = times or 1
	local camera = workspace.CurrentCamera
	for _ = 1, times do
		VirtualUser:CaptureController()
		VirtualUser:Button1Down(Vector2.new(camera.ViewportSize.X * 0.5, camera.ViewportSize.Y * 0.5), camera.CFrame)
		VirtualUser:Button1Up(Vector2.new(camera.ViewportSize.X * 0.5, camera.ViewportSize.Y * 0.5), camera.CFrame)
	end
end

function Util.Press(key)
	key = key:upper()
	local VIM = game:GetService("VirtualInputManager")
	local codes = {
		Z = Enum.KeyCode.Z, X = Enum.KeyCode.X, C = Enum.KeyCode.C,
		V = Enum.KeyCode.V, F = Enum.KeyCode.F, E = Enum.KeyCode.E, Q = Enum.KeyCode.Q,
	}
	local code = codes[key]
	if not code then
		return
	end
	VIM:SendKeyEvent(true, code, false, game)
	task.wait(0.05)
	VIM:SendKeyEvent(false, code, false, game)
end

function Util.EquipMelee()
	local char = Util.Char()
	if not char then
		return
	end
	local hum = char.Humanoid
	if char:FindFirstChildOfClass("Tool") then
		return
	end
	local backpack = Util.Player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end
	local better = { "Superhuman", "Godhuman", "Death Step", "Sharkman Karate", "Dragon Talon", "Electric Claw", "Sanguine Art" }
	for _, name in ipairs(better) do
		local tool = backpack:FindFirstChild(name)
		if tool then
			hum:EquipTool(tool)
			return
		end
	end
	local melee = backpack:FindFirstChild("Combat") or backpack:FindFirstChild("Dark Step") or backpack:FindFirstChild("Black Leg")
	if melee then
		hum:EquipTool(melee)
	end
end

function Util.Haki()
	local backpack = Util.Player:FindFirstChildOfClass("Backpack")
	local char = Util.Char()
	local tool = (backpack and backpack:FindFirstChild("Buso Haki")) or (char and char:FindFirstChild("Buso Haki"))
	if tool and char then
		if char:FindFirstChild("Buso Haki") then
			tool.Parent = backpack
			task.wait(0.05)
		end
		char.Humanoid:EquipTool(tool)
		task.wait(0.1)
		tool:Activate()
		task.wait(0.15)
		if char:FindFirstChild("Buso") then
			-- Buso висит на персонаже, значит включён
		end
		tool.Parent = backpack
	end
end

function Util.Enemies()
	local folder = workspace:FindFirstChild("Enemies")
	return folder and folder:GetChildren() or {}
end

function Util.QuestVisible()
	local gui = Util.Player:FindFirstChild("PlayerGui")
	local main = gui and gui:FindFirstChild("Main")
	local quest = main and main:FindFirstChild("Quest")
	return quest and quest.Visible or false
end

function Util.Alive()
	local chr = Util.Char()
	return chr ~= nil
end

function Util.OnHeartbeat(fn)
	return RunService.Heartbeat:Connect(fn)
end

return Util
]==]

SOURCES['core/Config'] = [==[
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
]==]

SOURCES['data/Quests'] = [==[
--!nonstrict
-- BloxFruits / data.Quests: квесты всех морей по уровням

local Quests = {

	[1] = {
		{ level = 1, mob = "Bandit", quest = "BanditQuest1", num = 1, giver = CFrame.new(1059.37195, 15.4495068, 1550.4231), spot = CFrame.new(1045.9626464844, 27.002508163452, 1560.8203125) },
		{ level = 10, mob = "Monkey", quest = "JungleQuest", num = 1, giver = CFrame.new(-1598.08911, 35.5501175, 153.377838), spot = CFrame.new(-1448.5180664062, 67.853012084961, 11.465796470642) },
		{ level = 15, mob = "Gorilla", quest = "JungleQuest", num = 2, giver = CFrame.new(-1598.08911, 35.5501175, 153.377838), spot = CFrame.new(-1129.8836669922, 40.46354675293, -525.42370605469) },
		{ level = 30, mob = "Pirate", quest = "BuggyQuest1", num = 1, giver = CFrame.new(-1141.07483, 4.10001802, 3831.5498), spot = CFrame.new(-1103.5134277344, 13.752052307129, 3896.0910644531) },
		{ level = 40, mob = "Brute", quest = "BuggyQuest1", num = 2, giver = CFrame.new(-1141.07483, 4.10001802, 3831.5498), spot = CFrame.new(-1140.0837402344, 14.809885025024, 4322.9213867188) },
		{ level = 60, mob = "Desert Bandit", quest = "DesertQuest", num = 1, giver = CFrame.new(894.488647, 5.14000702, 4392.43359), spot = CFrame.new(924.7998046875, 6.4486746788025, 4481.5859375) },
		{ level = 75, mob = "Desert Officer", quest = "DesertQuest", num = 2, giver = CFrame.new(894.488647, 5.14000702, 4392.43359), spot = CFrame.new(1608.2822265625, 8.6142244338989, 4371.0073242188) },
		{ level = 90, mob = "Snow Bandit", quest = "SnowQuest", num = 1, giver = CFrame.new(1389.74451, 88.1519318, -1298.90796), spot = CFrame.new(1354.3479003906, 87.272773742676, -1393.9465332031) },
		{ level = 100, mob = "Snowman", quest = "SnowQuest", num = 2, giver = CFrame.new(1389.74451, 88.1519318, -1298.90796), spot = CFrame.new(1201.6412353516, 144.57958984375, -1550.0670166016) },
		{ level = 120, mob = "Chief Petty Officer", quest = "MarineQuest2", num = 1, giver = CFrame.new(-5039.58643, 27.3500385, 4324.68018), spot = CFrame.new(-4881.2309570312, 22.652044296265, 4273.7524414062) },
		{ level = 150, mob = "Sky Bandit", quest = "SkyQuest", num = 1, giver = CFrame.new(-4839.53027, 716.368591, -2619.44165), spot = CFrame.new(-4953.20703125, 295.74420166016, -2899.2290039062) },
		{ level = 175, mob = "Dark Master", quest = "SkyQuest", num = 2, giver = CFrame.new(-4839.53027, 716.368591, -2619.44165), spot = CFrame.new(-5259.8447265625, 391.39767456055, -2229.0354003906) },
		{ level = 190, mob = "Prisoner", quest = "PrisonerQuest", num = 1, giver = CFrame.new(5308.93115, 1.65517521, 475.120514), spot = CFrame.new(5098.9736328125, -0.3204058110714, 474.23733520508) },
		{ level = 210, mob = "Dangerous Prisoner", quest = "PrisonerQuest", num = 2, giver = CFrame.new(5308.93115, 1.65517521, 475.120514), spot = CFrame.new(5654.5634765625, 15.633401870728, 866.29919433594) },
		{ level = 250, mob = "Toga Warrior", quest = "ColosseumQuest", num = 1, giver = CFrame.new(-1580.04663, 6.35000277, -2986.47534), spot = CFrame.new(-1820.21484375, 51.683856964111, -2740.6650390625) },
		{ level = 275, mob = "Gladiator", quest = "ColosseumQuest", num = 2, giver = CFrame.new(-1580.04663, 6.35000277, -2986.47534), spot = CFrame.new(-1292.8381347656, 56.380882263184, -3339.0314941406) },
		{ level = 300, mob = "Military Soldier", quest = "MagmaQuest", num = 1, giver = CFrame.new(-5313.37012, 10.9500084, 8515.29395), spot = CFrame.new(-5411.1645507812, 11.081554412842, 8454.29296875) },
		{ level = 325, mob = "Military Spy", quest = "MagmaQuest", num = 2, giver = CFrame.new(-5313.37012, 10.9500084, 8515.29395), spot = CFrame.new(-5802.8681640625, 86.262413024902, 8828.859375) },
		{ level = 375, mob = "Fishman Warrior", quest = "FishmanQuest", num = 1, giver = CFrame.new(61122.65234375, 18.497442245483, 1569.3997802734), spot = CFrame.new(60878.30078125, 18.482830047607, 1543.7574462891), Vector3.new(61163.8515625, 11.6796875, 1819.7841796875) },
		{ level = 400, mob = "Fishman Commando", quest = "FishmanQuest", num = 2, giver = CFrame.new(61122.65234375, 18.497442245483, 1569.3997802734), spot = CFrame.new(61922.6328125, 18.482830047607, 1493.9343261719), Vector3.new(61163.8515625, 11.6796875, 1819.7841796875) },
		{ level = 450, mob = "God\\'s Guard", quest = "SkyExp1Quest", num = 1, giver = CFrame.new(-4721.88867, 843.874695, -1949.96643), spot = CFrame.new(-4710.04296875, 845.27697753906, -1927.3079833984), Vector3.new(-4607.82275, 872.54248, -1667.55688) },
		{ level = 475, mob = "Shanda", quest = "SkyExp1Quest", num = 2, giver = CFrame.new(-7859.09814, 5544.19043, -381.476196), spot = CFrame.new(-7678.4897460938, 5566.4038085938, -497.21560668945), Vector3.new(-7894.6176757813, 5547.1416015625, -380.29119873047) },
		{ level = 525, mob = "Royal Squad", quest = "SkyExp2Quest", num = 1, giver = CFrame.new(-7906.81592, 5634.6626, -1411.99194), spot = CFrame.new(-7624.2524414062, 5658.1333007812, -1467.3542480469) },
		{ level = 550, mob = "Royal Soldier", quest = "SkyExp2Quest", num = 2, giver = CFrame.new(-7906.81592, 5634.6626, -1411.99194), spot = CFrame.new(-7836.7534179688, 5645.6640625, -1790.6236572266) },
		{ level = 625, mob = "Galley Pirate", quest = "FountainQuest", num = 1, giver = CFrame.new(5259.81982, 37.3500175, 4050.0293), spot = CFrame.new(5551.0219726562, 78.901351928711, 3930.4128417969) },
		{ level = 650, mob = "Galley Captain", quest = "FountainQuest", num = 2, giver = CFrame.new(5259.81982, 37.3500175, 4050.0293), spot = CFrame.new(5441.9516601562, 42.502059936523, 4950.09375) },
	},

	[2] = {
		{ level = 700, mob = "Raider", quest = "Area1Quest", num = 1, giver = CFrame.new(-429.543518, 71.7699966, 1836.18188), spot = CFrame.new(-728.32672119141, 52.779319763184, 2345.7705078125) },
		{ level = 725, mob = "Mercenary", quest = "Area1Quest", num = 2, giver = CFrame.new(-429.543518, 71.7699966, 1836.18188), spot = CFrame.new(-1004.3244018555, 80.158866882324, 1424.6193847656) },
		{ level = 775, mob = "Swan Pirate", quest = "Area2Quest", num = 1, giver = CFrame.new(638.43811, 71.769989, 918.282898), spot = CFrame.new(1068.6643066406, 137.61428833008, 1322.1060791016) },
		{ level = 800, mob = "Factory Staff", quest = "Area2Quest", num = 2, giver = CFrame.new(632.698608, 73.1055908, 918.666321), spot = CFrame.new(73.078674316406, 81.863441467285, -27.470672607422) },
		{ level = 875, mob = "Marine Lieutenant", quest = "MarineQuest3", num = 1, giver = CFrame.new(-2440.79639, 71.7140732, -3216.06812), spot = CFrame.new(-2821.3723144531, 75.897277832031, -3070.0891113281) },
		{ level = 900, mob = "Marine Captain", quest = "MarineQuest3", num = 2, giver = CFrame.new(-2440.79639, 71.7140732, -3216.06812), spot = CFrame.new(-1861.2310791016, 80.176582336426, -3254.6975097656) },
		{ level = 950, mob = "Zombie", quest = "ZombieQuest", num = 1, giver = CFrame.new(-5497.06152, 47.5923004, -795.237061), spot = CFrame.new(-5657.7768554688, 78.969734191895, -928.68701171875) },
		{ level = 975, mob = "Vampire", quest = "ZombieQuest", num = 2, giver = CFrame.new(-5497.06152, 47.5923004, -795.237061), spot = CFrame.new(-6037.66796875, 32.184638977051, -1340.6597900391) },
		{ level = 1000, mob = "Snow Trooper", quest = "SnowMountainQuest", num = 1, giver = CFrame.new(609.858826, 400.119904, -5372.25928), spot = CFrame.new(549.14733886719, 427.38705444336, -5563.6987304688) },
		{ level = 1050, mob = "Winter Warrior", quest = "SnowMountainQuest", num = 2, giver = CFrame.new(609.858826, 400.119904, -5372.25928), spot = CFrame.new(1142.7451171875, 475.63980102539, -5199.4165039062) },
		{ level = 1100, mob = "Lab Subordinate", quest = "IceSideQuest", num = 1, giver = CFrame.new(-6064.06885, 15.2422857, -4902.97852), spot = CFrame.new(-5707.4716796875, 15.951709747314, -4513.3920898438) },
		{ level = 1125, mob = "Horned Warrior", quest = "IceSideQuest", num = 2, giver = CFrame.new(-6064.06885, 15.2422857, -4902.97852), spot = CFrame.new(-6341.3666992188, 15.951770782471, -5723.162109375) },
		{ level = 1175, mob = "Magma Ninja", quest = "FireSideQuest", num = 1, giver = CFrame.new(-5428.03174, 15.0622921, -5299.43457), spot = CFrame.new(-5449.6728515625, 76.658744812012, -5808.2006835938) },
		{ level = 1200, mob = "Lava Pirate", quest = "FireSideQuest", num = 2, giver = CFrame.new(-5428.03174, 15.0622921, -5299.43457), spot = CFrame.new(-5213.3315429688, 49.737880706787, -4701.451171875) },
		{ level = 1250, mob = "Ship Deckhand", quest = "ShipQuest1", num = 1, giver = CFrame.new(1037.80127, 125.092171, 32911.6016), spot = CFrame.new(1212.0111083984, 150.79205322266, 33059.24609375), Vector3.new(923.21252441406, 126.9760055542, 32852.83203125) },
		{ level = 1275, mob = "Ship Engineer", quest = "ShipQuest1", num = 2, giver = CFrame.new(1037.80127, 125.092171, 32911.6016), spot = CFrame.new(919.47863769531, 43.544013977051, 32779.96875), Vector3.new(923.21252441406, 126.9760055542, 32852.83203125) },
		{ level = 1300, mob = "Ship Steward", quest = "ShipQuest2", num = 1, giver = CFrame.new(968.80957, 125.092171, 33244.125), spot = CFrame.new(919.43853759766, 129.55599975586, 33436.03515625), Vector3.new(923.21252441406, 126.9760055542, 32852.83203125) },
		{ level = 1325, mob = "Ship Officer", quest = "ShipQuest2", num = 2, giver = CFrame.new(968.80957, 125.092171, 33244.125), spot = CFrame.new(1036.0179443359, 181.4390411377, 33315.7265625), Vector3.new(923.21252441406, 126.9760055542, 32852.83203125) },
		{ level = 1350, mob = "Arctic Warrior", quest = "FrostQuest", num = 1, giver = CFrame.new(5667.6582, 26.7997818, -6486.08984), spot = CFrame.new(5966.24609375, 62.970020294189, -6179.3828125), Vector3.new(-6508.5581054688, 5000.0349960327, -132.83953857422) },
		{ level = 1375, mob = "Snow Lurker", quest = "FrostQuest", num = 2, giver = CFrame.new(5667.6582, 26.7997818, -6486.08984), spot = CFrame.new(5407.0737304688, 69.194374084473, -6880.8803710938) },
		{ level = 1425, mob = "Sea Soldier", quest = "ForgottenQuest", num = 1, giver = CFrame.new(-3054.44458, 235.544281, -10142.8193), spot = CFrame.new(-3028.2236328125, 64.674514770508, -9775.4267578125) },
		{ level = 1450, mob = "Water Fighter", quest = "ForgottenQuest", num = 2, giver = CFrame.new(-3054, 240, -10146), spot = CFrame.new(-3291, 252, -10501) },
	},

	[3] = {
		{ level = 1500, mob = "Pirate Millionaire", quest = "PiratePortQuest", num = 1, giver = CFrame.new(-290.074677, 42.9034653, 5581.58984), spot = CFrame.new(-245.99638366699, 47.30615234375, 5584.1005859375) },
		{ level = 1525, mob = "Pistol Billionaire", quest = "PiratePortQuest", num = 2, giver = CFrame.new(-290.074677, 42.9034653, 5581.58984), spot = CFrame.new(-187.33015441895, 86.239875793457, 6013.513671875) },
		{ level = 1575, mob = "Dragon Crew Warrior", quest = "DragonCrewQuest", num = 1, giver = CFrame.new(6738.9614257812, 127.81645965576, -713.51147460938), spot = CFrame.new(6920.7143554688, 56.1559715271, -942.50445556641) },
		{ level = 1600, mob = "Dragon Crew Archer", quest = "DragonCrewQuest", num = 2, giver = CFrame.new(6738.9614257812, 127.81645965576, -713.51147460938), spot = CFrame.new(6817.9125976562, 484.80444335938, 513.41412353516) },
		{ level = 1625, mob = "Hydra Enforcer", quest = "VenomCrewQuest", num = 1, giver = CFrame.new(5213.8740234375, 1004.5042724609, 758.69445800781), spot = CFrame.new(4584.6928710938, 1002.6435546875, 705.7958984375) },
		{ level = 1650, mob = "Venomous Assailant", quest = "VenomCrewQuest", num = 2, giver = CFrame.new(5213.8740234375, 1004.5042724609, 758.69445800781), spot = CFrame.new(4638.7856445312, 1078.9409179688, 881.80023193359) },
		{ level = 1700, mob = "Marine Commodore", quest = "MarineTreeIsland", num = 1, giver = CFrame.new(2180.54126, 27.8156815, -6741.5498), spot = CFrame.new(2286.0078125, 73.133918762207, -7159.8090820312) },
		{ level = 1725, mob = "Marine Rear Admiral", quest = "MarineTreeIsland", num = 2, giver = CFrame.new(2179.98828125, 28.731239318848, -6740.0551757813), spot = CFrame.new(3656.7736816406, 160.52406311035, -7001.5986328125) },
		{ level = 1775, mob = "Fishman Raider", quest = "DeepForestIsland3", num = 1, giver = CFrame.new(-10581.6563, 330.872955, -8761.18652), spot = CFrame.new(-10407.526367188, 331.76263427734, -8368.5166015625) },
		{ level = 1800, mob = "Fishman Captain", quest = "DeepForestIsland3", num = 2, giver = CFrame.new(-10581.6563, 330.872955, -8761.18652), spot = CFrame.new(-10994.701171875, 352.38140869141, -9002.1103515625) },
		{ level = 1825, mob = "Forest Pirate", quest = "DeepForestIsland", num = 1, giver = CFrame.new(-13234.04, 331.488495, -7625.40137), spot = CFrame.new(-13274.478515625, 332.37814331055, -7769.5805664062) },
		{ level = 1850, mob = "Mythological Pirate", quest = "DeepForestIsland", num = 2, giver = CFrame.new(-13234.04, 331.488495, -7625.40137), spot = CFrame.new(-13680.607421875, 501.08154296875, -6991.189453125) },
		{ level = 1900, mob = "Jungle Pirate", quest = "DeepForestIsland2", num = 1, giver = CFrame.new(-12680.3818, 389.971039, -9902.01953), spot = CFrame.new(-12256.16015625, 331.73828125, -10485.836914062) },
		{ level = 1925, mob = "Musketeer Pirate", quest = "DeepForestIsland2", num = 2, giver = CFrame.new(-12680.3818, 389.971039, -9902.01953), spot = CFrame.new(-13457.904296875, 391.54565429688, -9859.177734375) },
		{ level = 1975, mob = "Reborn Skeleton", quest = "HauntedQuest1", num = 1, giver = CFrame.new(-9479.2168, 141.215088, 5566.09277), spot = CFrame.new(-8763.7236328125, 165.72299194336, 6159.8618164062) },
		{ level = 2000, mob = "Living Zombie", quest = "HauntedQuest1", num = 2, giver = CFrame.new(-9479.2168, 141.215088, 5566.09277), spot = CFrame.new(-10144.131835938, 138.6266784668, 5838.0888671875) },
		{ level = 2025, mob = "Demonic Soul", quest = "HauntedQuest2", num = 1, giver = CFrame.new(-9516.99316, 172.017181, 6078.46533), spot = CFrame.new(-9505.8720703125, 172.10482788086, 6158.9931640625) },
		{ level = 2050, mob = "Posessed Mummy", quest = "HauntedQuest2", num = 2, giver = CFrame.new(-9516.99316, 172.017181, 6078.46533), spot = CFrame.new(-9582.0224609375, 6.2515273094177, 6205.478515625) },
		{ level = 2075, mob = "Peanut Scout", quest = "NutsIslandQuest", num = 1, giver = CFrame.new(-2104.3908691406, 38.104167938232, -10194.21875), spot = CFrame.new(-2143.2419433594, 47.721984863281, -10029.995117188) },
		{ level = 2100, mob = "Peanut President", quest = "NutsIslandQuest", num = 2, giver = CFrame.new(-2104.3908691406, 38.104167938232, -10194.21875), spot = CFrame.new(-1859.3540039062, 38.103168487549, -10422.4296875) },
		{ level = 2125, mob = "Ice Cream Chef", quest = "IceCreamIslandQuest", num = 1, giver = CFrame.new(-820.64825439453, 65.819526672363, -10965.795898438), spot = CFrame.new(-872.24658203125, 65.81957244873, -10919.95703125) },
		{ level = 2150, mob = "Ice Cream Commander", quest = "IceCreamIslandQuest", num = 2, giver = CFrame.new(-820.64825439453, 65.819526672363, -10965.795898438), spot = CFrame.new(-558.06103515625, 112.04895782471, -11290.774414062) },
		{ level = 2200, mob = "Cookie Crafter", quest = "CakeQuest1", num = 1, giver = CFrame.new(-2021.32007, 37.7982254, -12028.7295), spot = CFrame.new(-2374.13671875, 37.798263549805, -12125.30859375) },
		{ level = 2225, mob = "Cake Guard", quest = "CakeQuest1", num = 2, giver = CFrame.new(-2021.32007, 37.7982254, -12028.7295), spot = CFrame.new(-1598.3070068359, 43.773197174072, -12244.581054688) },
		{ level = 2250, mob = "Baking Staff", quest = "CakeQuest2", num = 1, giver = CFrame.new(-1927.91602, 37.7981339, -12842.5391), spot = CFrame.new(-1887.8099365234, 77.618507385254, -12998.350585938) },
		{ level = 2275, mob = "Head Baker", quest = "CakeQuest2", num = 2, giver = CFrame.new(-1927.91602, 37.7981339, -12842.5391), spot = CFrame.new(-2216.1882324219, 82.884521484375, -12869.293945312) },
		{ level = 2300, mob = "Cocoa Warrior", quest = "ChocQuest1", num = 1, giver = CFrame.new(233.22836303711, 29.876001358032, -12201.233398438), spot = CFrame.new(-21.553283691406, 80.574996948242, -12352.387695312) },
		{ level = 2325, mob = "Chocolate Bar Battler", quest = "ChocQuest1", num = 2, giver = CFrame.new(233.22836303711, 29.876001358032, -12201.233398438), spot = CFrame.new(582.59057617188, 77.188095092773, -12463.162109375) },
		{ level = 2350, mob = "Sweet Thief", quest = "ChocQuest2", num = 1, giver = CFrame.new(150.50663757324, 30.693693161011, -12774.502929688), spot = CFrame.new(165.1884765625, 76.058853149414, -12600.836914062) },
		{ level = 2375, mob = "Candy Rebel", quest = "ChocQuest2", num = 2, giver = CFrame.new(150.50663757324, 30.693693161011, -12774.502929688), spot = CFrame.new(134.86563110352, 77.247680664062, -12876.547851562) },
		{ level = 2400, mob = "Candy Pirate", quest = "CandyQuest1", num = 1, giver = CFrame.new(-1150.0400390625, 20.378934860229, -14446.334960938), spot = CFrame.new(-1310.5003662109, 26.016523361206, -14562.404296875) },
		{ level = 2425, mob = "Snow Demon", quest = "CandyQuest1", num = 2, giver = CFrame.new(-1150.0400390625, 20.378934860229, -14446.334960938), spot = CFrame.new(-880.20062255859, 71.247764587402, -14538.609375) },
		{ level = 2450, mob = "Isle Outlaw", quest = "TikiQuest1", num = 1, giver = CFrame.new(-16547.748046875, 61.135334014893, -173.41360473633), spot = CFrame.new(-16442.814453125, 116.13899993896, -264.46377563477) },
		{ level = 2475, mob = "Island Boy", quest = "TikiQuest1", num = 2, giver = CFrame.new(-16547.748046875, 61.135334014893, -173.41360473633), spot = CFrame.new(-16901.26171875, 84.067565917969, -192.88906860352) },
		{ level = 2525, mob = "Isle Champion", quest = "TikiQuest2", num = 2, giver = CFrame.new(-16539.078125, 55.686328887939, 1051.5738525391), spot = CFrame.new(-16641.6796875, 235.78254699707, 1031.2829589844) },
		{ level = 2550, mob = "Serpent Hunter", quest = "TikiQuest3", num = 1, giver = CFrame.new(-16665.1914, 104.596405, 1579.69434), spot = CFrame.new(-16521.0625, 106.09285, 1488.78467) },
		{ level = 2575, mob = "Skull Slayer", quest = "TikiQuest3", num = 2, giver = CFrame.new(-16665.1914, 104.596405, 1579.69434), spot = CFrame.new(-16855.043, 122.457253, 1478.15308) },
		{ level = 2600, mob = "Reef Bandit", quest = "SubmergedQuest1", num = 1, giver = CFrame.new(10780.107421875, -2087.7214355469, 9261.865234375), spot = CFrame.new(10943.0811, -2083.03516, 9177.33691) },
		{ level = 2625, mob = "Coral Pirate", quest = "SubmergedQuest1", num = 2, giver = CFrame.new(10780.107421875, -2087.7214355469, 9261.865234375), spot = CFrame.new(10713.4473, -2093.04517, 9307.14844) },
		{ level = 2650, mob = "Sea Chanter", quest = "SubmergedQuest2", num = 1, giver = CFrame.new(10883.587890625, -2086.1970214844, 10032.196289062), spot = CFrame.new(10647.606445312, -2077.6257324219, 10079.962890625) },
		{ level = 2675, mob = "High Disciple", quest = "SubmergedQuest3", num = 1, giver = CFrame.new(9635.8701171875, -1992.4481201172, 9614.3935546875), spot = CFrame.new(9843.578125, -1993.4559326172, 9696.48046875) },
		{ level = 2700, mob = "Grand Devotee", quest = "SubmergedQuest3", num = 2, giver = CFrame.new(9635.8701171875, -1992.4481201172, 9614.3935546875), spot = CFrame.new(9591.0546875, -1993.4742431641, 9808.705078125) },
	},

	-- точка входа на каждое море (если море не то, что нужно)
	Portals = {
		[1] = Vector3.new(-7894.62, 5547.14, -380.29),
		[2] = Vector3.new(-6508.56, 5000.03, -132.84),
		[3] = Vector3.new(-1042.0, 88.0, 5651.0),
	},
}

function Quests.ForLevel(sea, level)
	local list = Quests[sea]
	if not list then return nil end
	local pick = list[1]
	for _, q in ipairs(list) do
		if level >= q.level then pick = q else break end
	end
	return pick
end

function Quests.ForQuest(sea, name, num)
	local list = Quests[sea]
	if not list then return nil end
	for _, q in ipairs(list) do
		if q.quest == name and (num == nil or q.num == num) then return q end
	end
	return nil
end

return Quests
]==]

SOURCES['data/Codes'] = [==[
--!nonstrict
-- BloxFruits / data.Codes: коды, которые вводятся при старте

local Codes = {
	"EASTEREXP",
	"KITT_RESET",
	"SUB2GAMERROBOT_EXP1",
	"SUB2GAMERROBOT_RESET1",
	"Sub2UncleKizaru",
	"Axiore",
	"Bluxxy",
	"Enyu_is_Pro",
	"JCWK",
	"Kittgaming",
	"Magicbus",
	"Starcodeheo",
	"StrawHatMaine",
	"Sub2CaptainMaui",
	"Sub2Daigrock",
	"Sub2Fer999",
	"Sub2NoobMaster123",
	"Sub2OfficialNoobie",
	"TantaiGaming",
	"TheGreatAce",
	"Bignews",
	"Fudd10",
	"Fudd10_v2",
	"Chandler",
}

function Codes.Redeem(log)
	local Remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
	if not Remotes then
		return 0
	end
	local remote = Remotes:FindFirstChild("Redeem") or Remotes:FindFirstChild("CommF_")
	if not remote then
		return 0
	end

	local ok = 0
	for _, code in ipairs(Codes) do
		local fine, result = pcall(function()
			return remote:InvokeServer(code)
		end)
		if fine and result then
			ok = ok + 1
			log("код " .. code .. ": ok")
		elseif not fine then
			log("код " .. code .. ": ремоут не ответил")
			break
		end
		task.wait(0.25)
	end
	return ok
end

return Codes
]==]

SOURCES['core/Diagnose'] = [==[
--!nonstrict
-- BloxFruits / core.Diagnose: авто-проверка уровня, квеста, статов и сервера

local Players = game:GetService("Players")
local Config = require(script.Parent.Config)
local Util = require(script.Parent.Util)

local Diagnose = {}
Diagnose.__index = Diagnose

function Diagnose.new()
	return setmetatable({ last = 0, state = {}, history = {} }, Diagnose)
end

local function dataValue(name)
	local data = Util.Player:FindFirstChild("Data")
	local value = data and data:FindFirstChild(name)
	return value and value.Value
end

function Diagnose:Level()
	return tonumber(dataValue("Level")) or 1
end

function Diagnose:Points()
	return tonumber(dataValue("Points")) or 0
end

function Diagnose:Stats()
	return {
		Melee = tonumber(dataValue("Melee")) or 0,
		Defense = tonumber(dataValue("Defense")) or 0,
		Sword = tonumber(dataValue("Sword")) or 0,
		Gun = tonumber(dataValue("Gun")) or 0,
		["Demon Fruit"] = tonumber(dataValue("Demon Fruit")) or 0,
	}
end

function Diagnose:Team()
	return tostring(dataValue("Team") or "")
end

function Diagnose:ActiveQuest()
	local info = Util.Invoke("getQuests")
	if type(info) ~= "table" then
		return nil
	end
	if info.QuestNumber == nil and info.QuestTitle == nil then
		return nil
	end
	return info
end

function Diagnose:Snapshot()
	local quest = self:ActiveQuest()
	local stats = self:Stats()
	return {
		sea = Util.Sea(),
		level = self:Level(),
		points = self:Points(),
		beli = tonumber(dataValue("Beli")) or 0,
		team = self:Team(),
		quest = quest and quest.QuestTitle or nil,
		questId = quest and quest.QuestNumber or nil,
		questBody = quest and quest.QuestBody or nil,
		melee = stats.Melee,
		defense = stats.Defense,
		alive = Util.Alive(),
		questGui = Util.QuestVisible(),
	}
end

function Diagnose:Report(force)
	local now = os.clock()
	if not force and now - self.last < Config.DiagnoseEvery then
		return self.state
	end
	self.last = now

	local snap = self:Snapshot()
	self.state = snap
	if Config.Log then
		Util.Log(string.format(
			"море %s | лвл %d | очки %d | Melee %d | Defense %d | команда %s | квест: %s",
			tostring(snap.sea), snap.level, snap.points, snap.melee, snap.defense,
			(snap.team ~= "" and snap.team or "-"),
			snap.quest and (snap.quest .. " (" .. tostring(snap.questId) .. ")") or "нет"
		))
	end
	return snap
end

function Diagnose:Online()
	local char = Util.Char()
	if not char then
		return false
	end
	return true
end

function Diagnose:Missing()
	local missing = {}
	if Util.Sea() == nil then
		missing[#missing + 1] = "место не похоже на Blox Fruits"
	end
	if not Util.Remotes() then
		missing[#missing + 1] = "нет ReplicatedStorage.Remotes.CommF_"
	end
	if not workspace:FindFirstChild("Enemies") then
		missing[#missing + 1] = "нет workspace.Enemies"
	end
	local data = Util.Player:FindFirstChild("Data")
	if not data or not data:FindFirstChild("Level") then
		missing[#missing + 1] = "нет Data.Level (не прогрузился персонаж)"
	end
	return missing
end

function Diagnose:Ready()
	local missing = self:Missing()
	for _, item in ipairs(missing) do
		if Config.Log then
			Util.Log("диагностика: " .. item)
		end
	end
	return #missing == 0
end

return Diagnose
]==]

SOURCES['core/Travel'] = [==[
--!nonstrict
-- BloxFruits / core.Travel: рывки по точкам без гуи

local Config = require(script.Parent.Config)
local Util = require(script.Parent.Util)

local Travel = {}
Travel.__index = Travel

function Travel.new()
	return setmetatable({ busy = false }, Travel)
end

function Travel:Move(position)
	if not position then
		return false
	end
	local root = Util.Root()
	if not root then
		return false
	end
	local goal = Util.Horizontal(position)
	Util.GoTo(goal, Config.TweenSpeed)
	local target = Vector3.new(goal.X, goal.Y, goal.Z)
	for _ = 1, 90 do
		root = Util.Root()
		if not root or not Util.Alive() then
			return false
		end
		if (root.Position - target).Magnitude < 14 then
			return true
		end
		task.wait(0.1)
	end
	return true
end

function Travel:Portal(sea)
	local Quests = require(script.Parent.Parent.data.Quests)
	local spot = Quests.Portals[sea]
	if not spot then
		return false
	end
	if Config.Log then
		Util.Log("иду к порталу моря " .. tostring(sea))
	end
	self:Move(spot)
	Util.Invoke("requestEntrance", spot)
	task.wait(1.5)
	return true
end

return Travel
]==]

SOURCES['game/Combat'] = [==[
--!nonstrict
-- BloxFruits / game.Combat: удары, умения, haki

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)

local Combat = {}
Combat.__index = Combat

function Combat.new()
	return setmetatable({ hakiAt = 0, lastSkill = 0, skillIndex = 0 }, Combat)
end

function Combat:Prepare()
	Util.EquipMelee()
	if Config.AutoHaki and os.clock() - self.hakiAt > 8 then
		self.hakiAt = os.clock()
		pcall(function()
			Util.Haki()
		end)
		Util.EquipMelee()
	end
end

function Combat:Skills()
	if not Config.AutoSkill then
		return
	end
	if os.clock() - self.lastSkill < Config.SkillGap then
		return
	end
	self.lastSkill = os.clock()
	self.skillIndex = self.skillIndex % #Config.SkillKeys + 1
	pcall(function()
		Util.Press(Config.SkillKeys[self.skillIndex])
	end)
end

function Combat:Attack()
	Util.Click(1)
end

function Combat:Tick()
	self:Prepare()
	self:Attack()
	self:Skills()
end

return Combat
]==]

SOURCES['game/Bring'] = [==[
--!nonstrict
-- BloxFruits / game.Bring: стаскивает мобов в одну точку к игроку

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)

local Bring = {}
Bring.__index = Bring

function Bring.new()
	return setmetatable({ mark = nil, count = 0 }, Bring)
end

function Bring:Reset()
	self.mark = Util.Root() and Util.Root().Position or nil
	self.count = 0
end

function Bring:Run(mobName)
	if not Config.BringMobs then
		return
	end
	local root = Util.Root()
	if not root then
		return
	end
	if not self.mark or (self.mark - root.Position).Magnitude > 40 then
		self.mark = root.Position
	end
	local center = CFrame.new(self.mark)
	local moved = 0
	for _, model in ipairs(Util.Enemies()) do
		if moved >= Config.BringLimit then
			break
		end
		local same = mobName == nil or model.Name == mobName
		local hum = model:FindFirstChildOfClass("Humanoid")
		local part = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
		if same and hum and part and hum.Health > 0 and (part.Position - root.Position).Magnitude <= Config.BringRadius then
			pcall(function()
				part.CFrame = center * CFrame.new(math.random(-6, 6), 0, math.random(-6, 6))
			end)
			moved = moved + 1
		end
	end
	self.count = moved
end

return Bring
]==]

SOURCES['game/AutoFarm'] = [==[
--!nonstrict
-- BloxFruits / game.AutoFarm: сам берёт квест, таскает мобов, бьёт и берёт следующий

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)
local Quests = require(script.Parent.Parent.data.Quests)
local Combat = require(script.Parent.Combat)
local Bring = require(script.Parent.Bring)
local Travel = require(script.Parent.Parent.core.Travel)

local AutoFarm = {}
AutoFarm.__index = AutoFarm

function AutoFarm.new(diagnose)
	return setmetatable({
		diagnose = diagnose,
		combat = Combat.new(),
		bring = Bring.new(),
		travel = Travel.new(),
		quest = nil,
		state = "idle",
		fails = 0,
		lastPick = 0,
	}, AutoFarm)
end

function AutoFarm:Pick(level)
	local sea = Util.Sea()
	if not sea then
		return nil
	end
	local quest = Quests.ForLevel(sea, level)
	local tries = 0
	while quest and (Config.Blacklist[quest.quest .. quest.num] or Config.Blacklist[quest.quest]) and tries < 8 do
		local list = Quests[sea]
		local index = 1
		for i, q in ipairs(list) do
			if q == quest then
				index = i
				break
			end
		end
		quest = list[math.max(1, index - 1)]
		tries = tries + 1
	end
	return quest
end

function AutoFarm:Current()
	local info = self.diagnose:ActiveQuest()
	if not info then
		return nil, nil
	end
	local title = info.QuestTitle or ""
	local mob = info.QuestBody
	if not mob then
		local known = self:Pick(self.diagnose:Level())
		if known and known.mob and title:find(known.mob, 1, true) then
			mob = known.mob
		end
	end
	return title, mob
end

function AutoFarm:StartQuest(quest)
	if not quest then
		return false
	end
	if self.state ~= "walk:giver" then
		self.state = "walk:giver"
		if Config.Log then
			Util.Log("квест " .. quest.quest .. " #" .. tostring(quest.num) .. " → иду к выдающему")
		end
		self.travel:Move(quest.giver.Position)
	end
	if not Util.Alive() then
		return false
	end
	local root = Util.Root()
	if root and (root.Position - quest.giver.Position).Magnitude > 45 then
		self.travel:Move(quest.giver.Position)
		return false
	end
	local result = Util.Invoke("StartQuest", quest.quest, quest.num)
	task.wait(0.4)
	if result or self.diagnose:ActiveQuest() then
		self.fails = 0
		self.state = "farm"
		self.bring:Reset()
		if Config.Log then
			Util.Log("квест взят: " .. quest.mob)
		end
		return true
	end
	self.fails = self.fails + 1
	if self.fails >= 3 then
		Config.Blacklist[quest.quest] = true
		if Config.Log then
			Util.Log("квест не даётся, в блэклист: " .. quest.quest)
		end
		self.fails = 0
	end
	return false
end

function AutoFarm:NearestMob(name)
	local root = Util.Root()
	if not root then
		return nil
	end
	local best, bestDist = nil, math.huge
	for _, model in ipairs(Util.Enemies()) do
		if not name or model.Name == name or model.Name:find(name, 1, true) then
			local hum = model:FindFirstChildOfClass("Humanoid")
			local part = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
			if hum and part and hum.Health > 0 then
				local dist = (part.Position - root.Position).Magnitude
				if dist < bestDist and dist <= Config.AttackRadius then
					best, bestDist = model, dist
				end
			end
		end
	end
	return best, bestDist
end

function AutoFarm:Farm(mobName, fallback)
	self.state = "farm"
	local model, dist = self:NearestMob(mobName)
	if not model and fallback then
		model, dist = self:NearestMob(nil)
	end
	if not model then
		if Config.Log and os.clock() - self.lastPick > 6 then
			self.lastPick = os.clock()
			Util.Log("мобов рядом нет, иду к точке спавна")
		end
		local quest = self:Pick(self.diagnose:Level())
		if quest then
			self.travel:Move(quest.spot.Position)
		end
		return
	end

	local part = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if not part then
		return
	end
	local root = Util.Root()
	if not root then
		return
	end

	if Config.BringMobs then
		self.bring:Run(model.Name)
	end

	if dist > Config.MobDistance then
		local offset = (root.Position - part.Position).Unit * Config.MobDistance
		self.travel:Move(part.Position + offset)
		return
	end
	self.combat:Tick()
end

function AutoFarm:Tick()
	if not Config.Farm then
		self.state = "off"
		return
	end
	if not Util.Alive() then
		self.state = "respawn"
		Util.StopMove()
		return
	end

	local level = self.diagnose:Level()
	local title, mob = self:Current()

	if title and mob then
		self:Farm(mob, false)
		return
	end

	if title and not mob then
		local known = self:Pick(level)
		if known then
			self:Farm(known.mob, true)
			return
		end
	end

	self.fails = 0
	self:StartQuest(self:Pick(level))
end

return AutoFarm
]==]

SOURCES['game/AutoStats'] = [==[
--!nonstrict
-- BloxFruits / game.AutoStats: Melee + Defense, по 1-2 очка сразу в две

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)

local AutoStats = {}
AutoStats.__index = AutoStats

function AutoStats.new(diagnose)
	return setmetatable({ diagnose = diagnose, last = 0, turn = 1 }, AutoStats)
end

function AutoStats:Put(stat, amount)
	return Util.Invoke("AddPoint", stat, amount)
end

function AutoStats:Tick()
	if not Config.AutoStats then
		return
	end
	if os.clock() - self.last < Config.StatsPause then
		return
	end
	self.last = os.clock()

	local points = self.diagnose:Points()
	if points < Config.StatsNeed then
		return
	end

	local free = math.min(points, Config.StatsSplit)
	for _, stat in ipairs(Config.Stats) do
		if free <= 0 then
			break
		end
		local before = self.diagnose:Points()
		self:Put(stat, free)
		task.wait(Config.StatsPause)
		local after = self.diagnose:Points()
		if after < before and Config.Log then
			Util.Log("стат " .. stat .. " +" .. tostring(before - after))
		end
	end
end

return AutoStats
]==]

SOURCES['init'] = [==[
--!nonstrict
-- BloxFruits: авто-фарм опыта по квестам, авто-статы, авто-коды. Без гуи.

local Players = game:GetService("Players")
local Config = require(script.core.Config)
local Util = require(script.core.Util)
local Diagnose = require(script.core.Diagnose)
local Codes = require(script.data.Codes)
local AutoFarm = require(script.game.AutoFarm)
local AutoStats = require(script.game.AutoStats)

local BloxFruits = {}
BloxFruits.__index = BloxFruits

local function log(...)
	if Config.Log then
		Util.Log(...)
	end
end

local function antiAfk()
	local VirtualUser = game:GetService("VirtualUser")
	Util.Player.Idled:Connect(function()
		VirtualUser:CaptureController()
		VirtualUser:Button2Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
		task.wait(1)
		VirtualUser:Button2Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
	end)
end

function BloxFruits.new()
	local self = setmetatable({ running = false }, BloxFruits)
	self.diagnose = Diagnose.new()
	self.farm = AutoFarm.new(self.diagnose)
	self.stats = AutoStats.new(self.diagnose)
	return self
end

function BloxFruits:WaitReady()
	for _ = 1, 60 do
		if self.diagnose:Ready() and Util.Alive() then
			return true
		end
		task.wait(1)
	end
	return false
end

function BloxFruits:Codes()
	if not Config.AutoCodes then
		return
	end
	task.wait(Config.RedeemDelay)
	local count = Codes.Redeem(log)
	log("кодов принято: " .. tostring(count))
end

function BloxFruits:Start()
	if self.running then
		return self
	end
	self.running = true
	if Config.Antiafk then
		antiAfk()
	end
	log("старт: море " .. tostring(Util.Sea()) .. ", лвл " .. tostring(self.diagnose:Level()))

	task.spawn(function()
		self:Codes()
	end)

	task.spawn(function()
		if not self:WaitReady() then
			log("не дождался загрузки, продолжаю как есть")
		end
		self.diagnose:Report(true)
		while self.running do
			local ok, err = pcall(function()
				self.stats:Tick()
				self.farm:Tick()
				self.diagnose:Report(false)
			end)
			if not ok then
				log("tick: " .. tostring(err))
			end
			task.wait(0.1)
		end
	end)

	return self
end

function BloxFruits:Stop()
	self.running = false
	Util.StopMove()
	log("стоп")
end

function BloxFruits:Status()
	return self.diagnose:Report(true)
end

function BloxFruits:Destroy()
	self:Stop()
	self.diagnose = nil
end

return BloxFruits
]==]

local BloxFruits = loadModule("init")
BloxFruits.new():Start()
