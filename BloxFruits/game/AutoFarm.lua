--!nonstrict
-- BloxFruits / game.AutoFarm: сам берёт квест, таскает мобов, бьёт и берёт следующий

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)
local Quests = require(script.Parent.Parent.data.Quests)
local Combat = require(script.Parent.Combat)
local Bring = require(script.Parent.Bring)
local Travel = require(script.Parent.Parent.core.Travel)

local AutoFarm = {}
AutoFarm.__index = AutoFarm

function AutoFarm.new(diagnose)
	return setmetatable({
		diagnose = diagnose,
		combat = Combat.new(),
		bring = Bring.new(),
		travel = Travel.new(),
		quest = nil,
		state = "idle",
		fails = 0,
		lastPick = 0,
	}, AutoFarm)
end

function AutoFarm:Pick(level)
	local sea = Util.Sea()
	if not sea then
		return nil
	end
	local quest = Quests.ForLevel(sea, level)
	local tries = 0
	while quest and (Config.Blacklist[quest.quest .. quest.num] or Config.Blacklist[quest.quest]) and tries < 8 do
		local list = Quests[sea]
		local index = 1
		for i, q in ipairs(list) do
			if q == quest then
				index = i
				break
			end
		end
		quest = list[math.max(1, index - 1)]
		tries = tries + 1
	end
	return quest
end

function AutoFarm:Current()
	local info = self.diagnose:ActiveQuest()
	if not info then
		return nil, nil
	end
	local title = info.QuestTitle or ""
	local mob = info.QuestBody
	if not mob then
		local known = self:Pick(self.diagnose:Level())
		if known and known.mob and title:find(known.mob, 1, true) then
			mob = known.mob
		end
	end
	return title, mob
end

function AutoFarm:StartQuest(quest)
	if not quest then
		return false
	end
	if self.state ~= "walk:giver" then
		self.state = "walk:giver"
		if Config.Log then
			Util.Log("квест " .. quest.quest .. " #" .. tostring(quest.num) .. " → иду к выдающему")
		end
		self.travel:Move(quest.giver.Position)
	end
	if not Util.Alive() then
		return false
	end
	local root = Util.Root()
	if root and (root.Position - quest.giver.Position).Magnitude > 45 then
		self.travel:Move(quest.giver.Position)
		return false
	end
	local result = Util.Invoke("StartQuest", quest.quest, quest.num)
	task.wait(0.4)
	if result or self.diagnose:ActiveQuest() then
		self.fails = 0
		self.state = "farm"
		self.bring:Reset()
		if Config.Log then
			Util.Log("квест взят: " .. quest.mob)
		end
		return true
	end
	self.fails = self.fails + 1
	if self.fails >= 3 then
		Config.Blacklist[quest.quest] = true
		if Config.Log then
			Util.Log("квест не даётся, в блэклист: " .. quest.quest)
		end
		self.fails = 0
	end
	return false
end

function AutoFarm:NearestMob(name)
	local root = Util.Root()
	if not root then
		return nil
	end
	local best, bestDist = nil, math.huge
	for _, model in ipairs(Util.Enemies()) do
		if not name or model.Name == name or model.Name:find(name, 1, true) then
			local hum = model:FindFirstChildOfClass("Humanoid")
			local part = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
			if hum and part and hum.Health > 0 then
				local dist = (part.Position - root.Position).Magnitude
				if dist < bestDist and dist <= Config.AttackRadius then
					best, bestDist = model, dist
				end
			end
		end
	end
	return best, bestDist
end

function AutoFarm:Farm(mobName, fallback)
	self.state = "farm"
	local model, dist = self:NearestMob(mobName)
	if not model and fallback then
		model, dist = self:NearestMob(nil)
	end
	if not model then
		if Config.Log and os.clock() - self.lastPick > 6 then
			self.lastPick = os.clock()
			Util.Log("мобов рядом нет, иду к точке спавна")
		end
		local quest = self:Pick(self.diagnose:Level())
		if quest then
			self.travel:Move(quest.spot.Position)
		end
		return
	end

	local part = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if not part then
		return
	end
	local root = Util.Root()
	if not root then
		return
	end

	if Config.BringMobs then
		self.bring:Run(model.Name)
	end

	if dist > Config.MobDistance then
		local offset = (root.Position - part.Position).Unit * Config.MobDistance
		self.travel:Move(part.Position + offset)
		return
	end
	self.combat:Tick()
end

function AutoFarm:Tick()
	if not Config.Farm then
		self.state = "off"
		return
	end
	if not Util.Alive() then
		self.state = "respawn"
		Util.StopMove()
		return
	end

	local level = self.diagnose:Level()
	local title, mob = self:Current()

	if title and mob then
		self:Farm(mob, false)
		return
	end

	if title and not mob then
		local known = self:Pick(level)
		if known then
			self:Farm(known.mob, true)
			return
		end
	end

	self.fails = 0
	self:StartQuest(self:Pick(level))
end

return AutoFarm
