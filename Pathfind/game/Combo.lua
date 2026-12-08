--!nonstrict
-- pathfind: цепочки боя — m1 x N -> скилл по плану -> добивание
-- планы собраны по реальным мувсетам игры (названия из Character.Moveset)

local Services = require(script.Parent.Services)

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
