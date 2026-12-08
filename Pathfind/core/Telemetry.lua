--!nonstrict
-- pathfind: статистика и отладочная отрисовка

local Telemetry = {}
Telemetry.__index = Telemetry

function Telemetry.new(ctx)
	local self = setmetatable({}, Telemetry)
	self.ctx = ctx
	self.cfg = ctx.config
	self.startedAt = os.clock()
	self.frames = 0
	self.fpsTimer = 0
	self.fps = 60
	self.counters = {}
	self.folder = nil
	self.markers = {}
	self.label = nil
	self.labelText = nil
	return self
end

function Telemetry:Mark(name, amount)
	self.counters[name] = (self.counters[name] or 0) + (amount or 1)
end

function Telemetry:Get(name)
	return self.counters[name] or 0
end

function Telemetry:Update(dt)
	self.frames += 1
	self.fpsTimer += dt
	if self.fpsTimer >= 1 then
		self.fps = self.frames / self.fpsTimer
		self.frames = 0
		self.fpsTimer = 0
	end
end

-- Визуализация

function Telemetry:EnsureFolder()
	if self.folder and self.folder.Parent then
		return self.folder
	end
	local existing = workspace:FindFirstChild("PathfindDebug")
	if existing then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "PathfindDebug"
	folder.Parent = workspace
	self.folder = folder
	return folder
end

local function createMarker(parent)
	local part = Instance.new("Part")
	part.Name = "Waypoint"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.new(0.55, 0.55, 0.55)
	part.Material = Enum.Material.Neon
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

function Telemetry:ClearPath()
	for _, marker in ipairs(self.markers) do
		marker.Transparency = 1
	end
end

function Telemetry:DrawPath(waypoints, destination, currentIndex)
	if not self.cfg.debug.path then
		self:ClearPath()
		return
	end

	local folder = self:EnsureFolder()
	local count = #waypoints
	local used = 0

	for index = 1, count do
		local waypoint = waypoints[index]
		local marker = self.markers[index]
		if not marker or not marker.Parent then
			marker = createMarker(folder)
			self.markers[index] = marker
		end
		marker.Position = waypoint.Position + Vector3.new(0, 1.5, 0)
		marker.Transparency = 0.15
		if index == currentIndex then
			marker.Color = Color3.fromRGB(255, 210, 60)
			marker.Size = Vector3.new(0.9, 0.9, 0.9)
		elseif waypoint.Action == Enum.PathWaypointAction.Jump then
			marker.Color = Color3.fromRGB(255, 90, 90)
			marker.Size = Vector3.new(0.7, 0.7, 0.7)
		else
			marker.Color = Color3.fromRGB(70, 200, 255)
			marker.Size = Vector3.new(0.55, 0.55, 0.55)
		end
		used = index
	end

	for index = used + 1, #self.markers do
		self.markers[index].Transparency = 1
	end

	if destination then
		local destMarker = self.markers[used + 1]
		if not destMarker or not destMarker.Parent then
			destMarker = createMarker(folder)
			self.markers[used + 1] = destMarker
		end
		destMarker.Position = destination + Vector3.new(0, 2, 0)
		destMarker.Color = Color3.fromRGB(120, 255, 120)
		destMarker.Size = Vector3.new(1.2, 1.2, 1.2)
		destMarker.Transparency = 0.1
		for index = used + 2, #self.markers do
			self.markers[index].Transparency = 1
		end
	end
end

function Telemetry:SetLabel(text)
	if not self.cfg.debug.state then
		if self.label then
			self.label.Enabled = false
		end
		return
	end
	local motor = self.ctx.motor
	local root = motor and motor.root
	if not root then
		return
	end
	if not self.label or not self.label.Parent then
		local billboard = Instance.new("BillboardGui")
		billboard.Name = "PathfindState"
		billboard.Size = UDim2.fromOffset(240, 42)
		billboard.StudsOffset = Vector3.new(0, 3.2, 0)
		billboard.AlwaysOnTop = true
		billboard.Adornee = root
		billboard.Parent = root

		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.Code
		label.TextScaled = true
		label.TextColor3 = Color3.fromRGB(230, 240, 255)
		label.TextStrokeTransparency = 0.3
		label.Text = ""
		label.Parent = billboard
		self.label = label
	end
	if text ~= self.labelText then
		self.labelText = text
		self.label.Text = text
	end
end

-- Отчёт

function Telemetry:GetReport()
	local util = self.ctx.util
	local nav = self.ctx.navigator
	local brain = self.ctx.brain
	local perception = self.ctx.perception
	local navStats = nav and nav:GetStats() or {}

	local lines = {}
	lines[#lines + 1] = ("Pathfind %s | uptime %s | %.0f FPS"):format(
		self.ctx.version or "?",
		util.formatDuration(os.clock() - self.startedAt),
		self.fps
	)
	lines[#lines + 1] = ("state: %s (%s)  hp: %.0f%%  dps: %.1f"):format(
		tostring(brain and brain:GetState() or "?"),
		tostring(brain and brain:GetMode() or "?"),
		(perception and perception.self.hpRatio or 0) * 100,
		(perception and perception.self.dpsTaken or 0)
	)
	lines[#lines + 1] = ("paths: %d ok / %d fail | blocked: %d | stuck: %d"):format(
		navStats.computes or 0,
		navStats.failures or 0,
		navStats.blocked or 0,
		navStats.stuckEvents or 0
	)
	lines[#lines + 1] = ("waypoints: %d (idx %d) | dist: %.0f studs | jumps: %d"):format(
		navStats.pathLength or 0,
		navStats.index or 0,
		navStats.distance or 0,
		navStats.jumps or 0
	)
	return table.concat(lines, "\n")
end

function Telemetry:Stop()
	self:ClearPath()
	if self.folder then
		self.folder:Destroy()
		self.folder = nil
	end
	self.markers = {}
	if self.label then
		local billboard = self.label.Parent
		if billboard then
			billboard:Destroy()
		end
		self.label = nil
	end
end

return Telemetry
