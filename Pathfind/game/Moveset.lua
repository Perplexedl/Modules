--!nonstrict
-- pathfind: чтение скиллов персонажа (character.Moveset)

local Moveset = {}
Moveset.__index = Moveset

function Moveset.new(ctx)
	return setmetatable({ ctx = ctx, cache = {}, stamp = 0 }, Moveset)
end

function Moveset:Folder()
	local character = self.ctx.motor and self.ctx.motor.character
	if not character then
		return nil
	end
	return character:FindFirstChild("Moveset")
end

function Moveset:Now()
	local ok, value = pcall(function()
		return workspace:GetServerTimeNow()
	end)
	if ok and typeof(value) == "number" then
		return value
	end
	return os.clock()
end

-- список скиллов с атрибутами (key / service / tip / readyAt)
function Moveset:List()
	local folder = self:Folder()
	local list = {}
	if not folder then
		return list
	end

	for _, item in ipairs(folder:GetChildren()) do
		if item:IsA("ValueBase") then
			list[#list + 1] = {
				item = item,
				name = item.Name,
				value = item.Value,
				key = item:GetAttribute("Key"),
				service = item:GetAttribute("Service"),
				tip = item:GetAttribute("Tip"),
				lastUse = item:GetAttribute("LastUse"),
				readyAt = item:GetAttribute("ReadyAt"),
				awake = item:GetAttribute("AWK"),
				awake2 = item:GetAttribute("AWK2"),
			}
		end
	end

	return list
end

function Moveset:Find(query)
	if query == nil then
		return nil
	end

	for _, skill in ipairs(self:List()) do
		if skill.item == query then
			return skill
		end
		if type(query) == "string" then
			if skill.name == query or string.lower(skill.name) == string.lower(query) then
				return skill
			end
		elseif type(query) == "number" and skill.key == query then
			return skill
		end
	end

	return nil
end

function Moveset:ByKey(key)
	for _, skill in ipairs(self:List()) do
		if skill.key == key then
			return skill
		end
	end
	return nil
end

function Moveset:Ready(skill)
	if type(skill) == "string" or type(skill) == "number" then
		skill = self:Find(skill)
	end
	if not skill or not skill.item.Parent then
		return false
	end

	local readyAt = skill.item:GetAttribute("ReadyAt")
	if typeof(readyAt) == "number" and readyAt > 0 then
		return self:Now() >= readyAt
	end

	local lastUse = skill.item:GetAttribute("LastUse")
	if typeof(lastUse) == "number" and lastUse > 0 then
		local cooldown = skill.item:GetAttribute("Cooldown") or skill.item:GetAttribute("CD")
		if typeof(cooldown) == "number" and cooldown > 0 then
			return (self:Now() - lastUse) >= cooldown
		end
	end

	local localUntil = self.cache[skill.name]
	if localUntil and self:Now() < localUntil then
		return false
	end

	return true
end

-- локальная защёлка, чтобы не спамить один и тот же скилл
function Moveset:MarkUsed(skill, seconds)
	if type(skill) ~= "table" then
		skill = self:Find(skill)
	end
	if not skill then
		return
	end
	self.cache[skill.name] = self:Now() + (seconds or 0.4)
end

function Moveset:Count()
	return #self:List()
end

return Moveset
