--!nonstrict
-- pathfind: бой через родные события/клавиши игры с проверкой по атрибутам

local Services = require(script.Parent.Services)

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
