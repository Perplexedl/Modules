--!nonstrict
-- pathfind: домейны — где мы внутри и куда бежать

local Domain = {}
Domain.__index = Domain

local function distanceFlat(a, b)
	local flat = Vector3.new(a.X - b.X, 0, a.Z - b.Z)
	return flat.Magnitude
end

function Domain.new(ctx)
	return setmetatable({ ctx = ctx, cached = nil, cachedAt = 0 }, Domain)
end

function Domain:Position()
	local root = self.ctx.motor and self.ctx.motor.root
	return root and root.Position or nil
end

local function modelCenter(model)
	if model:IsA("Model") then
		local primary = model.PrimaryPart
		if primary then
			return primary.Position
		end
		local ok, pivot = pcall(function()
			return model:GetPivot().Position
		end)
		if ok and pivot then
			return pivot
		end
		local okExtents, size = pcall(function()
			return model:GetExtentsSize()
		end)
		if okExtents and size then
			local okBox, box = pcall(function()
				return model:GetBoundingBox()
			end)
			if okBox and box then
				return box.Position
			end
		end
	end
	return model.Position
end

local function modelRadius(model)
	if model:IsA("BasePart") then
		return model.Size.Y / 2
	end
	local ok, size = pcall(function()
		return model:GetExtentsSize()
	end)
	if ok and size then
		return math.max(size.X, size.Z, size.Y * 0.75) / 2
	end
	return 60
end

-- домейн, внутри которого мы находимся
function Domain:Get()
	local position = self:Position()
	local folders = workspace:FindFirstChild("Domains")
	if not position or not folders then
		return nil
	end

	local now = os.clock()
	if self.cached and (now - self.cachedAt) < 0.2 then
		return self.cached
	end

	local inside = nil
	for _, model in ipairs(folders:GetChildren()) do
		if model:IsA("Model") or model:IsA("BasePart") then
			local center = modelCenter(model)
			if center then
				local distance = (position - center).Magnitude
				local radius = modelRadius(model)
				if distance <= radius then
					inside = { model = model, center = center, radius = radius, distance = distance }
					break
				end
			end
		end
	end

	self.cached = inside
	self.cachedAt = now
	return inside
end

function Domain:IsInside()
	return self:Get() ~= nil
end

-- точка снаружи купола, ближайшая к нам
function Domain:GetEscapePoint()
	local domain = self:Get()
	local position = self:Position()
	if not domain or not position then
		return nil
	end

	local world = self.ctx.navWorld
	local outward = position - domain.center
	outward = Vector3.new(outward.X, 0, outward.Z)
	if outward.Magnitude < 1 then
		outward = Vector3.new(1, 0, 0)
	end
	outward = outward.Unit

	local distance = domain.radius * 1.25 + 6
	local candidates = {
		domain.center + outward * distance,
		domain.center + (CFrame.Angles(0, math.rad(45), 0) * outward) * distance,
		domain.center + (CFrame.Angles(0, math.rad(-45), 0) * outward) * distance,
		domain.center + (CFrame.Angles(0, math.rad(90), 0) * outward) * distance,
		domain.center + (CFrame.Angles(0, math.rad(-90), 0) * outward) * distance,
	}

	local best, bestScore = nil, math.huge
	for _, point in ipairs(candidates) do
		local ground = world and world:ground(point, 30, 90) or nil
		if ground then
			local target = ground.Position + Vector3.new(0, 3, 0)
			local score = distanceFlat(position, target)
			if score < bestScore then
				best, bestScore = target, score
			end
		end
	end

	return best or (domain.center + outward * distance + Vector3.new(0, 3, 0))
end

return Domain
