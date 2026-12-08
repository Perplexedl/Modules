--!nonstrict
-- pathfind: цепочки ударов по мувсету (m1 x3 -> скилл -> m2)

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

local function normalize(text)
	if type(text) ~= "string" then
		return ""
	end
	local lower = string.lower(text)
	lower = lower:gsub("[^%w]", "")
	return lower
end

function Combo.new(ctx)
	return setmetatable({
		ctx = ctx,
		cfg = ctx.config.combat or {},
		stage = 1,
		startedAt = 0,
		lastAction = 0,
		m1Hit = 0,
	}, Combo)
end

function Combo:Now()
	return os.clock()
end

function Combo:Reset()
	self.stage = 1
	self.startedAt = 0
	self.lastAction = 0
	self.m1Hit = 0
end

function Combo:Plan()
	local character = self.ctx.motor and self.ctx.motor.character
	local name = character and character:GetAttribute("Moveset")
	if type(name) ~= "string" then
		return {}
	end
	return PLANS[name] or PLANS[name:gsub("%s", "")] or {}
end

-- скилл из плана, иначе любой готовый
function Combo:PickSkill(target, distance)
	local combat = self.ctx.combat
	local moveset = self.ctx.moveset
	if not combat or not moveset then
		return nil
	end

	local wanted = self:Plan()
	if #wanted > 0 then
		for _, name in ipairs(wanted) do
			local key = normalize(name)
			for _, entry in ipairs(moveset:List()) do
				if normalize(entry.name):sub(1, #key) == key and moveset:Ready(entry) then
					local range = entry.item:GetAttribute("Range") or self.cfg.skillRange or 22
					if distance <= range and entry.item:GetAttribute("Service") then
						return entry
					end
				end
			end
		end
	end

	return combat:PickSkill(target, distance)
end

function Combo:Chain()
	local character = self.ctx.motor and self.ctx.motor.character
	if not character then
		return 0
	end
	local value = character:GetAttribute("CurrentM1")
	if typeof(value) ~= "number" then
		return self.m1Hit
	end
	return value
end

-- один шаг комбо; true = что-то сделали, движение не нужно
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
	if self.startedAt == 0 or (now - self.startedAt) > (cfg.comboTime or 4) then
		self.stage = 1
		self.startedAt = now
		self.m1Hit = 0
	end

	if distance > (cfg.meleeRange or 9) * 1.4 then
		return false
	end

	local chain = self:Chain()
	if chain > 0 then
		self.m1Hit = math.max(self.m1Hit, chain)
	end

	if self.stage == 1 then
		if self.m1Hit >= (cfg.m1Chain or 3) then
			self.stage = 2
			self.lastAction = now
			return true
		end
		if combat:Melee(target) then
			self.m1Hit += 1
			self.lastAction = now
			return true
		end
		return false
	end

	if self.stage == 2 then
		if now - self.lastAction < (cfg.skillDelay or 0.12) then
			return true
		end
		local skill = self:PickSkill(target, distance)
		if skill and combat:Skill(skill, target) then
			self.stage = 3
			self.lastAction = now
			return true
		end
		self.stage = 3
		return false
	end

	if self.stage == 3 then
		if now - self.lastAction < (cfg.m2Delay or 0.2) then
			return true
		end
		if combat:M2(target) then
			self.stage = 1
			self.m1Hit = 0
			self.startedAt = now
			self.lastAction = now
			return true
		end
		self.stage = 1
		self.m1Hit = 0
		self.startedAt = now
	end

	return false
end

Combo.PLANS = PLANS

return Combo
