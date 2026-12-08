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
		self.moveDir = flat.Magnitude > 1e-4 and flat.Unit or Vector3.zero
	else
		self.moveDir = Vector3.zero
	end
	self.wantSprint = sprint == true
end

function Motor:Stop()
	self.moveDir = Vector3.zero
	self.wantSprint = false
	self.moving = false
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

-- Кадровый шаг

function Motor:Step(dt)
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
	if canMove then
		local wants = self.moveDir.Magnitude > 0.01
		if wants then
			humanoid:Move(self.moveDir, false)
			self.moving = true
		elseif self.moving then
			humanoid:Move(Vector3.zero, false)
			self.moving = false
		end
		self:ApplySprint(self.wantSprint and wants)
	else
		humanoid:Move(Vector3.zero, false)
		self:ApplySprint(false)
	end

	self:UpdateFacing(dt)

	-- статистика пройденного расстояния
	local pos = root.Position
	if self._lastPos then
		local d = (pos - self._lastPos).Magnitude
		if d < 60 then
			self.stats.distance += d
		end
	end
	self._lastPos = pos
end

return Motor
