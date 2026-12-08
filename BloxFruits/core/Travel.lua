--!nonstrict
-- BloxFruits / core.Travel: рывки по точкам без гуи

local Config = require(script.Parent.Config)
local Util = require(script.Parent.Util)

local Travel = {}
Travel.__index = Travel

function Travel.new()
	return setmetatable({ busy = false }, Travel)
end

function Travel:Move(position)
	if not position then
		return false
	end
	local root = Util.Root()
	if not root then
		return false
	end
	local goal = Util.Horizontal(position)
	Util.GoTo(goal, Config.TweenSpeed)
	local target = Vector3.new(goal.X, goal.Y, goal.Z)
	for _ = 1, 90 do
		root = Util.Root()
		if not root or not Util.Alive() then
			return false
		end
		if (root.Position - target).Magnitude < 14 then
			return true
		end
		task.wait(0.1)
	end
	return true
end

function Travel:Portal(sea)
	local Quests = require(script.Parent.Parent.data.Quests)
	local spot = Quests.Portals[sea]
	if not spot then
		return false
	end
	if Config.Log then
		Util.Log("иду к порталу моря " .. tostring(sea))
	end
	self:Move(spot)
	Util.Invoke("requestEntrance", spot)
	task.wait(1.5)
	return true
end

return Travel
