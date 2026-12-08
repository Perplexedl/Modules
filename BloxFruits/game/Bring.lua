--!nonstrict
-- BloxFruits / game.Bring: стаскивает мобов в одну точку к игроку

local Config = require(script.Parent.Parent.core.Config)
local Util = require(script.Parent.Parent.core.Util)

local Bring = {}
Bring.__index = Bring

function Bring.new()
	return setmetatable({ mark = nil, count = 0 }, Bring)
end

function Bring:Reset()
	self.mark = Util.Root() and Util.Root().Position or nil
	self.count = 0
end

function Bring:Run(mobName)
	if not Config.BringMobs then
		return
	end
	local root = Util.Root()
	if not root then
		return
	end
	if not self.mark or (self.mark - root.Position).Magnitude > 40 then
		self.mark = root.Position
	end
	local center = CFrame.new(self.mark)
	local moved = 0
	for _, model in ipairs(Util.Enemies()) do
		if moved >= Config.BringLimit then
			break
		end
		local same = mobName == nil or model.Name == mobName
		local hum = model:FindFirstChildOfClass("Humanoid")
		local part = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
		if same and hum and part and hum.Health > 0 and (part.Position - root.Position).Magnitude <= Config.BringRadius then
			pcall(function()
				part.CFrame = center * CFrame.new(math.random(-6, 6), 0, math.random(-6, 6))
			end)
			moved = moved + 1
		end
	end
	self.count = moved
end

return Bring
