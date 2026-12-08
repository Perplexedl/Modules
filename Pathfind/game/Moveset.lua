--!nonstrict
-- pathfind: чтение скиллов персонажа (character.Moveset)

local Moveset = {}
Moveset.__index = Moveset

function Moveset.new(ctx)
	return setmetatable({ ctx = ctx, cache = {}, stamp = 0 }, Moveset)
end

-- персонаж берём живой: при смене персонажа/респавне модель пересоздаётся
function Moveset:Character()
	local combat = self.ctx.combat
	if combat and combat.Character then
		local ok, character = pcall(function()
			return combat:Character()
		end)
		if ok and character then
			return character
		end
	end
	return self.ctx.motor and self.ctx.motor.character
end

function Moveset:Name()
	local character = self:Character()
	if not character then
		return nil
	end
	local ok, name = pcall(function()
		return character:GetAttribute("Moveset")
	end)
	if ok and type(name) == "string" and name ~= "" then
		return name
	end
	return nil
end

function Moveset:Folder()
	local character = self:Character()
	if not character then
		return nil
	end
	local folder = character:FindFirstChild("Moveset")
	-- мувсет заменили (смена персонажа): локальные защёлки старого уже не нужны
	if folder ~= self.folderRef then
		self.folderRef = folder
		self.cache = {}
		self.stamp = (self.stamp or 0) + 1
	end
	return folder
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

-- вложенная папка мувсета (Рика у Yuta и подобные): активна, если Toggled ~= false
function Moveset:GroupOf(skill)
	local item = type(skill) == "table" and (skill.item or skill) or skill
	if not item then
		return nil
	end
	local ok, group = pcall(function()
		local parent = item.Parent
		if parent and parent:IsA("Folder") then
			return parent
		end
		return nil
	end)
	if ok then
		return group
	end
	return nil
end

-- можно ли вообще применять скилл: у выключенной группы (Рика не призвана) — нет
function Moveset:Active(skill)
	local group = self:GroupOf(skill)
	if not group then
		return true
	end
	local folder = self:Folder()
	if folder and group == folder then
		return true
	end
	local ok, toggled = pcall(function()
		return group:GetAttribute("Toggled")
	end)
	if ok and toggled == false then
		return false
	end
	return true
end

-- список скиллов с атрибутами (key / service / tip / readyAt), включая вложенные группы
function Moveset:List()
	local folder = self:Folder()
	local list = {}
	if not folder then
		return list
	end

	local items = {}
	local okChildren, children = pcall(function()
		return folder:GetChildren()
	end)
	if okChildren and children then
		for _, child in ipairs(children) do
			items[#items + 1] = child
			-- папка-группа (Рика): её скиллы тоже наши, но только пока группа включена
			if child:IsA("Folder") then
				local okToggled, toggled = pcall(function()
					return child:GetAttribute("Toggled")
				end)
				if okToggled and toggled ~= false then
					local okNested, nested = pcall(function()
						return child:GetChildren()
					end)
					if okNested and nested then
						for _, inner in ipairs(nested) do
							items[#items + 1] = inner
						end
					end
				end
			end
		end
	end

	for _, item in ipairs(items) do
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

-- принимаем и entry-таблицу, и сам инстанс скилла, и имя/клавишу
function Moveset:Entry(skill)
	if skill == nil then
		return nil
	end
	if type(skill) == "string" or type(skill) == "number" then
		return self:Find(skill)
	end
	if type(skill) == "table" and skill.item == nil then
		return self:Find(skill)
	end
	return skill
end

function Moveset:Ready(skill)
	skill = self:Entry(skill)
	if not skill or not skill.item.Parent then
		return false
	end
	if not self:Active(skill) then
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
	skill = self:Entry(skill)
	if not skill then
		return
	end
	self.cache[skill.name] = self:Now() + (seconds or 0.4)
end

function Moveset:Count()
	return #self:List()
end

return Moveset
