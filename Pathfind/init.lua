--!nonstrict
-- pathfind: главный модуль — запуск, остановка, api

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local PathfindingService = game:GetService("PathfindingService")

local Util = require(script.Parent.core.Util)
local Config = require(script.Parent.core.Config)
local Motor = require(script.Parent.core.Motor)
local Perception = require(script.Parent.core.Perception)
local Navigator = require(script.Parent.core.Navigator)
local Brain = require(script.Parent.core.Brain)
local Telemetry = require(script.Parent.core.Telemetry)
local Visual = require(script.Parent.visual.Visual)
local GenericAdapter = require(script.Parent.adapters.Generic)
local JJKAdapter = require(script.Parent.adapters.JJK)
local Remotes = require(script.Parent.game.Remotes)
local Input = require(script.Parent.game.Input)
local Moveset = require(script.Parent.game.Moveset)
local Combat = require(script.Parent.game.Combat)
local Domain = require(script.Parent.game.Domain)
local Agent = require(script.Parent.game.Agent)
local Combo = require(script.Parent.game.Combo)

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
