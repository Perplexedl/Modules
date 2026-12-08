--!nonstrict
-- pathfind: цепочки боя — m1 x N -> скилл по плану -> добивание

local Combo = {}
Combo.__index = Combo

local PLANS = {
	Yuta = { "Severing Path", "Resolute Slash", "Outburst", "Second Wind" },
	Gojo = { "Rapid Punches", "Twofold Kick", "Lapse Blue", "Reversal Red", "Hollow Purple" },
	Itadori = { "Cursed Strikes", "Divergent Fist", "Manji Kick", "Crushing Blow" },
	Yuji = { "Cursed Strikes", "Divergent Fist", "Manji Kick", "Crushing Blow" },
	Megumi = { "Divine Dog", "Toad", "Nue", "Rabbit Escape", "Shadow Swarm" },
	Hakari = { "Shutter Doors", "Fever Breaker", "Reserve Ball", "Rough Energy" },
	Mahito = { "Focus Strike", "Stockpile", "Soul Fire", "Body Repel" },
	Todo = { "Elbow Drop", "Swift Kick", "Pebble Throw", "Brute Force" },
	Toji = { "Crosscut", "Flourish", "Rupture", "Debilitate" },
	Choso = { "Blood Edge", "Supernova", "Piercing Blood", "Red Scale" },
	Nanami = { "Stabilize", "Cleaving Whirl", "Ratio Breaker", "Collapse" },
	Naoya = { "Decisive Strike", "Projection Breaker", "Bleedout", "Top Speed" },
	Higuruma = { "Pressing Charges", "Extended Swings", "Justice Served", "Verdict" },
	Kashimo = { "Cursory Impact", "Decisive Strike", "Flux" },
	Kurourushi = { "Festering Strikes", "Chokehold", "Roach Swarm" },
	MeiMei = { "Impetus Updraft", "Circling", "Bird Control" },
	Hanami = { "Surging Thorns", "Root Swarm", "Defense Response" },
	Uraume = { "Blind Rage", "Thin Ice Breaker", "Sky Distortion" },
	Yuki = { "Rising Rage", "Garuda Stab", "Mass Breaker" },
	Charles = { "Despair", "Shut Up", "Sacrilegious" },
	Haruta = { "Backstab", "Ambush", "Trip" },
	Reggie = { "Coupon", "Homerun", "Piano Drop" },
	Ryu = { "Unsatisfied", "Granite Blast", "Appetizer" },
	Mechamaru = { "Ultra Spin", "Boost On", "Decisive Strike" },
	Geto = { "Rush", "Dismantle", "Flame Arrow" },
	Sukuna = { "Dismantle", "Cleave", "Flame Arrow" },
	Heian = { "Dismantle V2", "Cleave Rush", "Furnace Arrow" },
	Locust = { "Clever", "Wing Throw", "Wing King", "Black Mucus" },
}

-- когда призыв активен (Рика и подобные), свои удары
local SUMMON_PLANS = {
	Yuta = { "Rika Haymaker", "Rika Downslam", "Rika Smash", "Rika Grab", "Rika Slam" },
}

local function normalize(text)
	if type(text) ~= "string" then
		return ""
	end
	return (string.lower(text):gsub("[^%w]", ""))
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
end

function Combo:MovesetName()
	local character = self.ctx.motor and self.ctx.motor.character
	local name = character and character:GetAttribute("Moveset")
	if type(name) == "string" and name ~= "" then
		return name
	end
	return nil
end

function Combo:Plan()
	local name = self:MovesetName()
	if not name then
		return {}
	end

	local combat = self.ctx.combat
	if combat and combat:IsSummoned() then
		local summon = SUMMON_PLANS[name]
		if summon then
			return summon
		end
	end

	local plan = PLANS[name] or PLANS[(name:gsub("%s", ""))]
	if plan then
		return plan
	end

	-- имя незнакомое (например, игра подменила мувсет на "Rika"):
	-- берём скиллы, которые реально лежат в мувсете
	local combat = self.ctx.combat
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

-- следующий скилл плана (по кругу), иначе любой готовый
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
			if entry and moveset:Ready(entry) then
				local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 22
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

-- один шаг боя вплотную; true = действие сделано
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

	-- 1) цель в хитстане после наших ударов — вставляем скилл (true combo)
	if self.hits >= (cfg.m1Chain or 3) and (combat:HitWindow() or combat:ChainExhausted()) then
		if now - self.lastSkillAt >= (cfg.skillDelay or 0.08) then
			local entry = self:NextSkill(target.model, distance)
			if entry and combat:Skill(entry, target.model, distance) then
				self.hits = 0
				self.lastSkillAt = now
				if target.ragdolled and now >= (self.lastDownslam or 0) + (cfg.downslamCooldown or 2.5) then
					self.downslamAt = now + (cfg.downslamDelay or 0.22)
					self.lastDownslam = now
				end
				self:Advance()
				return true
			end
		end
	end

	-- 1.5) цель упала после скилла — добиваем сверху (прыжок + m1)
	if cfg.useDownslam ~= false and target.ragdolled and self.downslamAt and now >= self.downslamAt then
		self.downslamAt = nil
		if self.ctx.motor and self.ctx.motor:Jump() then
			self.downUntil = now + (cfg.downslamDelay or 0.22)
		end
	end
	if self.downUntil and now >= self.downUntil and combat:Melee(target.model, distance) then
		self.downUntil = nil
		self.lastMeleeAt = now
		return true
	end

	-- 2) цепочка исчерпана, скиллов нет — перебиваем тяжёлым
	if combat:ChainExhausted() then
		if now - self.lastM2At >= (cfg.m2Delay or 0.2) and combat:M2(target.model) then
			self.lastM2At = now
			self.hits = 0
			return true
		end
		return false
	end

	-- 3) обычные m1
	if combat:Melee(target.model, distance) then
		self.hits += 1
		self.lastMeleeAt = now
		return true
	end

	return false
end

Combo.PLANS = PLANS
Combo.SUMMON_PLANS = SUMMON_PLANS

return Combo
