--!nonstrict
-- BloxFruits / game.Combat: удары, умения, haki

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)

local Combat = {}
Combat.__index = Combat

function Combat.new()
	return setmetatable({ hakiAt = 0, lastSkill = 0, skillIndex = 0 }, Combat)
end

function Combat:Prepare()
	Util.EquipMelee()
	if Config.AutoHaki and os.clock() - self.hakiAt > 8 then
		self.hakiAt = os.clock()
		pcall(function()
			Util.Haki()
		end)
		Util.EquipMelee()
	end
end

function Combat:Skills()
	if not Config.AutoSkill then
		return
	end
	if os.clock() - self.lastSkill < Config.SkillGap then
		return
	end
	self.lastSkill = os.clock()
	self.skillIndex = self.skillIndex % #Config.SkillKeys + 1
	pcall(function()
		Util.Press(Config.SkillKeys[self.skillIndex])
	end)
end

function Combat:Attack()
	Util.Click(1)
end

function Combat:Tick()
	self:Prepare()
	self:Attack()
	self:Skills()
end

return Combat
