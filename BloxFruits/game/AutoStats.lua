--!nonstrict
-- BloxFruits / game.AutoStats: Melee + Defense, по 1-2 очка сразу в две

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)

local AutoStats = {}
AutoStats.__index = AutoStats

function AutoStats.new(diagnose)
	return setmetatable({ diagnose = diagnose, last = 0, turn = 1 }, AutoStats)
end

function AutoStats:Put(stat, amount)
	return Util.Invoke("AddPoint", stat, amount)
end

function AutoStats:Tick()
	if not Config.AutoStats then
		return
	end
	if os.clock() - self.last < Config.StatsPause then
		return
	end
	self.last = os.clock()

	local points = self.diagnose:Points()
	if points < Config.StatsNeed then
		return
	end

	local free = math.min(points, Config.StatsSplit)
	for _, stat in ipairs(Config.Stats) do
		if free <= 0 then
			break
		end
		local before = self.diagnose:Points()
		self:Put(stat, free)
		task.wait(Config.StatsPause)
		local after = self.diagnose:Points()
		if after < before and Config.Log then
			Util.Log("стат " .. stat .. " +" .. tostring(before - after))
		end
	end
end

return AutoStats
