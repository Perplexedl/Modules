--!nonstrict
-- pathfind: панель управления

local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local UI = {}
UI.__index = UI

local THEME = {
	bg = Color3.fromRGB(18, 20, 26),
	panel = Color3.fromRGB(26, 29, 38),
	accent = Color3.fromRGB(90, 170, 255),
	accent2 = Color3.fromRGB(120, 255, 170),
	warn = Color3.fromRGB(255, 170, 70),
	bad = Color3.fromRGB(255, 90, 90),
	text = Color3.fromRGB(226, 232, 240),
	dim = Color3.fromRGB(140, 150, 165),
}

local MODES = { "auto", "path", "chase", "engage", "flee", "roam", "guard", "stalk", "idle" }

local function make(className, properties)
	local instance = Instance.new(className)
	for key, value in pairs(properties or {}) do
		instance[key] = value
	end
	return instance
end

local function corner(instance, radius)
	local cornerInstance = Instance.new("UICorner")
	cornerInstance.CornerRadius = UDim.new(0, radius or 6)
	cornerInstance.Parent = instance
	return cornerInstance
end

function UI.new(bot)
	local self = setmetatable({}, UI)
	self.bot = bot
	self.modeIndex = 1
	self._conns = {}

	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = make("ScreenGui", {
		Name = "PathfindUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	gui.Parent = playerGui
	self.gui = gui

	-- Окно
	local frame = make("Frame", {
		Name = "Main",
		Size = UDim2.fromOffset(268, 268),
		Position = UDim2.new(0, 18, 0, 18),
		BackgroundColor3 = THEME.bg,
		BackgroundTransparency = 0.06,
		BorderSizePixel = 0,
		Active = true,
	})
	corner(frame, 10)
	frame.Parent = gui
	self.frame = frame

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(60, 68, 85)
	stroke.Thickness = 1
	stroke.Parent = frame

	local title = make("TextLabel", {
		Name = "Title",
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		Text = "  Pathfind  " .. (bot and bot.VERSION or ""),
		TextColor3 = THEME.text,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	title.Parent = frame

	local adapterLabel = make("TextLabel", {
		Size = UDim2.new(1, -14, 0, 16),
		Position = UDim2.new(0, 14, 0, 30),
		BackgroundTransparency = 1,
		Font = Enum.Font.Code,
		Text = "adapter: " .. tostring(bot and bot.adapterName or "?"),
		TextColor3 = THEME.dim,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	adapterLabel.Parent = frame

	local status = make("TextLabel", {
		Name = "Status",
		Size = UDim2.new(1, -20, 0, 76),
		Position = UDim2.new(0, 10, 0, 48),
		BackgroundColor3 = THEME.panel,
		BackgroundTransparency = 0.2,
		Font = Enum.Font.Code,
		TextColor3 = THEME.text,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		Text = "ожидание...",
	})
	corner(status, 6)
	status.Parent = frame
	self.status = status

	-- Кнопки
	local function button(text, position, size, color)
		local instance = make("TextButton", {
			Size = size,
			Position = position,
			BackgroundColor3 = color or THEME.panel,
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
			AutoButtonColor = true,
			Font = Enum.Font.GothamSemibold,
			Text = text,
			TextColor3 = THEME.text,
			TextSize = 12,
		})
		corner(instance, 6)
		instance.Parent = frame
		return instance
	end

	local toggle = button("СТАРТ", UDim2.new(0, 10, 0, 130), UDim2.fromOffset(122, 32), Color3.fromRGB(32, 74, 54))
	self.toggle = toggle

	local modeButton = button("РЕЖИМ: auto", UDim2.new(0, 136, 0, 130), UDim2.fromOffset(122, 32))
	self.modeButton = modeButton

	local aggroMinus = button("-", UDim2.new(0, 10, 0, 168), UDim2.fromOffset(38, 30))
	local aggroLabel = make("TextLabel", {
		Size = UDim2.fromOffset(160, 30),
		Position = UDim2.new(0, 54, 0, 168),
		BackgroundTransparency = 1,
		Font = Enum.Font.Code,
		TextColor3 = THEME.dim,
		TextSize = 11,
		Text = "агрессия: 0.6",
	})
	aggroLabel.Parent = frame
	self.aggroLabel = aggroLabel
	local aggroPlus = button("+", UDim2.new(0, 220, 0, 168), UDim2.fromOffset(38, 30))

	local pathToggle = button("ПУТЬ: выкл", UDim2.new(0, 10, 0, 204), UDim2.fromOffset(174, 28))
	self.pathToggle = pathToggle

	local reportButton = button("ЛОГ", UDim2.new(0, 190, 0, 204), UDim2.fromOffset(68, 28))

	local closeButton = make("TextButton", {
		Size = UDim2.fromOffset(22, 22),
		Position = UDim2.new(1, -28, 0, 8),
		BackgroundColor3 = Color3.fromRGB(60, 26, 30),
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "x",
		TextColor3 = THEME.text,
		TextSize = 12,
	})
	corner(closeButton, 5)
	closeButton.Parent = frame
	self.closeButton = closeButton

	-- Перетаскивание
	local dragging = false
	local dragStart = Vector2.zero
	local startPosition = UDim2.new(0, 0, 0, 0)

	self._conns[#self._conns + 1] = title.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = Vector2.new(input.Position.X, input.Position.Y)
			startPosition = frame.Position
		end
	end)
	self._conns[#self._conns + 1] = UserInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStart
			frame.Position = UDim2.new(
				startPosition.X.Scale,
				startPosition.X.Offset + delta.X,
				startPosition.Y.Scale,
				startPosition.Y.Offset + delta.Y
			)
		end
	end)
	self._conns[#self._conns + 1] = UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	-- Обработчики
	self._conns[#self._conns + 1] = toggle.MouseButton1Click:Connect(function()
		self:RefreshToggle(true)
	end)

	self._conns[#self._conns + 1] = modeButton.MouseButton1Click:Connect(function()
		self.modeIndex = self.modeIndex % #MODES + 1
		local mode = MODES[self.modeIndex]
		bot:SetMode(mode)
		modeButton.Text = "РЕЖИМ: " .. mode
	end)

	self._conns[#self._conns + 1] = aggroMinus.MouseButton1Click:Connect(function()
		bot:SetAggression((bot.config.brain.aggression or 0.5) - 0.1)
		self:RefreshAggro()
	end)
	self._conns[#self._conns + 1] = aggroPlus.MouseButton1Click:Connect(function()
		bot:SetAggression((bot.config.brain.aggression or 0.5) + 0.1)
		self:RefreshAggro()
	end)

	self._conns[#self._conns + 1] = pathToggle.MouseButton1Click:Connect(function()
		bot.config.debug.path = not bot.config.debug.path
		pathToggle.Text = bot.config.debug.path and "ПУТЬ: вкл" or "ПУТЬ: выкл"
		pathToggle.BackgroundColor3 = bot.config.debug.path and Color3.fromRGB(32, 60, 74) or THEME.panel
	end)

	self._conns[#self._conns + 1] = reportButton.MouseButton1Click:Connect(function()
		print(bot:GetReport())
	end)

	self._conns[#self._conns + 1] = closeButton.MouseButton1Click:Connect(function()
		frame.Visible = false
	end)

	-- Обновление статуса
	local accumulator = 0
	self._conns[#self._conns + 1] = RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator < 0.2 then
			return
		end
		accumulator = 0
		self:RefreshStatus()
	end)

	self:RefreshAggro()
	self:RefreshToggle(false)
	return self
end

function UI:RefreshAggro()
	local aggression = self.bot.config.brain.aggression or 0.5
	self.aggroLabel.Text = ("агрессия: %.1f"):format(aggression)
end

function UI:RefreshToggle(flip)
	if flip then
		if self.bot:IsRunning() then
			self.bot:Stop()
		else
			self.bot:Start()
		end
	end
	local running = self.bot:IsRunning()
	self.toggle.Text = running and "СТОП" or "СТАРТ"
	self.toggle.BackgroundColor3 = running and Color3.fromRGB(72, 32, 34) or Color3.fromRGB(32, 74, 54)
end

function UI:RefreshStatus()
	local status = self.bot:GetStatus()
	local stateColor = THEME.accent2
	if status.state == "flee" then
		stateColor = THEME.bad
	elseif status.state == "engage" or status.state == "chase" then
		stateColor = THEME.warn
	end

	local targetText = status.target
		and ("%s %.0f%%%s"):format(status.target, (status.targetDistance or 0), status.targetVisible and " 👁" or " ?")
		or "нет"

	local lines = {
		("состояние: %s | hp: %.0f%%"):format(status.state, (status.hpRatio or 0) * 100),
		("цель: %s"):format(targetText),
		("dps: %.1f | fps: %.0f"):format(status.dpsTaken or 0, status.fps or 0),
		("пути: %d/%d | wpt: %d | stuck: %d"):format(
			status.navigator.computes or 0,
			status.navigator.failures or 0,
			status.navigator.pathLength or 0,
			status.navigator.stuckEvents or 0
		),
		("оглушён: %s"):format(status.stunned and "да" or "нет"),
	}
	self.status.Text = table.concat(lines, "\n")
	self.status.TextColor3 = status.hpRatio and status.hpRatio < 0.3 and THEME.bad or THEME.text
	self.stateColor = stateColor
end

function UI:Destroy()
	for _, connection in ipairs(self._conns) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	self._conns = {}
	if self.gui then
		self.gui:Destroy()
		self.gui = nil
	end
end

return UI
