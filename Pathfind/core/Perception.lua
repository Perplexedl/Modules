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
