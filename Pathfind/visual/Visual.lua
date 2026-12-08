--!nonstrict
-- pathfind: визуализатор — пунктирные beams, трейл, аура состояния

local Workspace = game:GetService("Workspace")

local Visual = {}
Visual.__index = Visual

local COLORS = {
	idle = Color3.fromRGB(120, 140, 170),
	path = Color3.fromRGB(90, 175, 255),
	roam = Color3.fromRGB(90, 175, 255),
	chase = Color3.fromRGB(80, 230, 255),
	engage = Color3.fromRGB(255, 170, 70),
	flee = Color3.fromRGB(255, 80, 80),
	guard = Color3.fromRGB(120, 255, 160),
	stalk = Color3.fromRGB(190, 130, 255),
}

local FOLDER_NAME = "pathfind_visual"

local TRANS_CACHE = {}
local function transparency(value)
	local key = math.floor(value * 20 + 0.5) / 20
	local sequence = TRANS_CACHE[key]
	if not sequence then
		sequence = NumberSequence.new(key)
		TRANS_CACHE[key] = sequence
	end
	return sequence
end

local COLOR_CACHE = {}
local function colorSequence(color)
	local key = tostring(color)
	local sequence = COLOR_CACHE[key]
	if not sequence then
		sequence = ColorSequence.new(color)
		COLOR_CACHE[key] = sequence
	end
	return sequence
end

local function makeAttachment(parent, name)
	local attachment = Instance.new("Attachment")
	attachment.Name = name
	attachment.Parent = parent
	return attachment
end

local function makeBeam(parent, a0, a1, texture, color, width, textureLength, textureSpeed)
	local beam = Instance.new("Beam")
	beam.Name = "dash"
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.Texture = texture
	beam.TextureMode = Enum.TextureMode.Wrap
	beam.TextureLength = textureLength
	beam.TextureSpeed = textureSpeed
	beam.FaceCamera = true
	beam.Segments = 1
	beam.Width0 = width
	beam.Width1 = width
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Color = ColorSequence.new(color)
	beam.Transparency = NumberSequence.new(0.15)
	beam.Enabled = false
	beam.Parent = parent
	return beam
end

function Visual.new(ctx)
	local self = setmetatable({}, Visual)
	self.ctx = ctx
	self.cfg = ctx.config.visual
	self.color = COLORS.idle
	self.state = "idle"
	self.folder = nil
	self.anchor = nil
	self.pools = {}
	self.trail = {}
	self.trailTimer = 0
	self.character = nil
	self.visible = self.cfg.enabled ~= false
	return self
end

function Visual:Ensure()
	if self.folder and self.folder.Parent then
		return true
	end

	local old = Workspace:FindFirstChild(FOLDER_NAME)
	if old then
		old:Destroy()
	end

	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = Workspace

	local anchor = Instance.new("Part")
	anchor.Name = "anchor"
	anchor.Size = Vector3.new(0.05, 0.05, 0.05)
	anchor.Transparency = 1
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.CFrame = CFrame.new()
	anchor.Parent = folder

	self.folder = folder
	self.anchor = anchor

	local cfg = self.cfg
	self.pools.path = self:_pool("path", cfg.maxSegments, cfg.texture, cfg.width, cfg.textureLength, cfg.textureSpeed)
	self.pools.pillar = self:_pool("pillar", 7, cfg.dotTexture, 0.28, 1.6, 0.9)
	self.pools.aura = self:_pool("aura", 8, cfg.stripeTexture, 0.2, 0.9, 2.2)
	self.pools.ring = self:_pool("ring", 10, cfg.texture, 0.22, 1.1, 1.2)
	self.pools.trail = self:_pool("trail", cfg.trailSamples, cfg.stripeTexture, 0.5, 1.2, 0)
	self.pools.focus = self:_pool("focus", 1, cfg.dotTexture, 0.14, 2.0, 3.2)

	self:_applyColor()
	return true
end

function Visual:_pool(name, count, texture, width, textureLength, textureSpeed)
	local list = {}
	for index = 1, count do
		local a0 = makeAttachment(self.anchor, name .. "_a" .. index)
		local a1 = makeAttachment(self.anchor, name .. "_b" .. index)
		local beam = makeBeam(self.folder, a0, a1, texture, self.color, width, textureLength, textureSpeed)
		list[index] = { a0 = a0, a1 = a1, beam = beam, width = width }
	end
	return list
end

function Visual:_applyColor()
	local sequence = colorSequence(self.color)
	for _, pool in pairs(self.pools) do
		for _, item in ipairs(pool) do
			item.beam.Color = sequence
		end
	end
end

function Visual:_segment(item, fromPos, toPos, width, alpha, enabled)
	if not enabled then
		if item.beam.Enabled then
			item.beam.Enabled = false
		end
		return
	end
	local length = (toPos - fromPos).Magnitude
	if length < 0.08 then
		if item.beam.Enabled then
			item.beam.Enabled = false
		end
		return
	end

	item.a0.Position = fromPos
	item.a1.Position = toPos
	item.beam.Enabled = true

	if item.beam.Width0 ~= width then
		item.beam.Width0 = width
		item.beam.Width1 = width
	end

	local sequence = transparency(alpha)
	if item.beam.Transparency ~= sequence then
		item.beam.Transparency = sequence
	end
end

function Visual:_hidePool(name)
	local pool = self.pools[name]
	if not pool then
		return
	end
	for _, item in ipairs(pool) do
		if item.beam.Enabled then
			item.beam.Enabled = false
		end
	end
end

function Visual:SetState(state)
	if not state or state == self.state then
		return
	end
	self.state = state
	self.color = COLORS[state] or COLORS.idle
	if self.folder then
		self:_applyColor()
	end
end

function Visual:SetCharacter(character)
	self.character = character
	self.trail = {}
end

function Visual:SetVisible(visible)
	self.visible = visible == true
	if not self.visible then
		self:Hide()
	end
	return self.visible
end

--=====================================================================
-- кадр
--=====================================================================

function Visual:Render(dt)
	if not self.visible or not self.cfg.enabled then
		return
	end

	local motor = self.ctx.motor
	if not motor or not motor:IsValid() then
		self:Hide()
		return
	end
	if not self:Ensure() then
		return
	end

	local cfg = self.cfg
	local root = motor.root
	local position = root.Position
	local now = os.clock()
	local pulse = 0.5 + 0.5 * math.sin(now * 3.4)

	self:RenderPath(position, pulse)
	self:RenderAura(position, now, pulse)
	self:RenderTrail(position, dt, root)
	self:RenderFocus(position, pulse)
end

function Visual:RenderPath(position, pulse)
	local cfg = self.cfg
	local navigator = self.ctx.navigator
	local pool = self.pools.path

	if not cfg.path or not navigator then
		self:_hidePool("path")
		self:_hidePool("pillar")
		self:_hidePool("ring")
		return
	end

	local waypoints = navigator:GetWaypoints()
	local destination = navigator:GetDestination()
	local startIndex = math.max(navigator.index or 1, 1)

	local points = { position + Vector3.new(0, 1.4, 0) }
	local limit = math.min(#waypoints, startIndex + cfg.maxSegments - 2)
	for index = startIndex, limit do
		points[#points + 1] = waypoints[index].Position + Vector3.new(0, 1.4, 0)
	end
	if destination then
		points[#points + 1] = destination + Vector3.new(0, 1.4, 0)
	end

	local segments = math.min(#points - 1, #pool)
	for index = 1, #pool do
		local item = pool[index]
		if index <= segments then
			local alpha = 0.05 + index / (segments + 1) * 0.25
			self:_segment(item, points[index], points[index + 1], cfg.width, alpha, true)
		elseif item.beam.Enabled then
			item.beam.Enabled = false
		end
	end

	-- световые столбы на вейпоинтах
	local pillar = self.pools.pillar
	local used = 0
	for index = 2, #points - 1 do
		if used >= #pillar then
			break
		end
		used += 1
		local item = pillar[used]
		local base = points[index] - Vector3.new(0, 1.4, 0)
		self:_segment(item, base, base + Vector3.new(0, cfg.pillarHeight, 0), 0.26, 0.35 + pulse * 0.2, true)
	end
	for index = used + 1, #pillar do
		if pillar[index].beam.Enabled then
			pillar[index].beam.Enabled = false
		end
	end

	-- кольцо на цели
	local ring = self.pools.ring
	if cfg.destination and destination then
		local radius = 2.2
		for index = 1, #ring do
			local angle0 = (index - 1) / #ring * math.pi * 2 + os.clock() * 0.9
			local angle1 = angle0 + (math.pi * 2 / #ring) * 0.62
			local from = destination + Vector3.new(math.cos(angle0), 0.15, math.sin(angle0)) * radius
			local to = destination + Vector3.new(math.cos(angle1), 0.15, math.sin(angle1)) * radius
			self:_segment(ring[index], from, to, 0.2, 0.2 + pulse * 0.25, true)
		end
	else
		self:_hidePool("ring")
	end
end

function Visual:RenderAura(position, now, pulse)
	if not self.cfg.aura then
		self:_hidePool("aura")
		return
	end
	local aura = self.pools.aura
	local navigator = self.ctx.navigator
	local recovering = navigator and navigator:IsRecovering()
	local spin = now * (self.state == "flee" and 4.5 or (recovering and 6.5 or 1.6))
	local radius = 1.5 + pulse * 0.18 + (recovering and 0.35 or 0)
	local feet = position + Vector3.new(0, 0.25, 0)

	for index = 1, #aura do
		local angle0 = (index - 1) / #aura * math.pi * 2 + spin
		local angle1 = angle0 + (math.pi * 2 / #aura) * 0.55
		local from = feet + Vector3.new(math.cos(angle0), 0, math.sin(angle0)) * radius
		local to = feet + Vector3.new(math.cos(angle1), 0, math.sin(angle1)) * radius
		self:_segment(aura[index], from, to, 0.16, 0.25 + pulse * 0.3, true)
	end
end

function Visual:RenderTrail(position, dt, root)
	if not self.cfg.trail then
		self:_hidePool("trail")
		return
	end

	self.trailTimer += dt
	if self.trailTimer >= 0.045 then
		self.trailTimer = 0
		table.insert(self.trail, 1, position + Vector3.new(0, 0.6, 0))
		while #self.trail > self.cfg.trailSamples + 1 do
			table.remove(self.trail)
		end
	end

	local pool = self.pools.trail
	for index = 1, #pool do
		local from = self.trail[index]
		local to = self.trail[index + 1]
		local item = pool[index]
		if from and to then
			local taper = 1 - (index - 1) / #pool
			self:_segment(item, from, to, 0.42 * taper, 0.55 + (1 - taper) * 0.4, true)
		elseif item.beam.Enabled then
			item.beam.Enabled = false
		end
	end
end

function Visual:RenderFocus(position, pulse)
	local perception = self.ctx.perception
	local target = perception and perception:GetTarget()
	local pool = self.pools.focus

	if not self.cfg.focus or not target or not target.root then
		self:_hidePool("focus")
		return
	end
	if not target.visible then
		self:_hidePool("focus")
		return
	end

	local from = position + Vector3.new(0, 2.2, 0)
	local to = target.root.Position + Vector3.new(0, 1.4, 0)
	self:_segment(pool[1], from, to, 0.13, 0.55 - pulse * 0.15, true)
end

function Visual:Hide()
	if not self.folder then
		return
	end
	for _, pool in pairs(self.pools) do
		for _, item in ipairs(pool) do
			item.beam.Enabled = false
		end
	end
end

function Visual:Destroy()
	self.trail = {}
	self.pools = {}
	if self.folder then
		self.folder:Destroy()
		self.folder = nil
		self.anchor = nil
	end
end

return Visual
