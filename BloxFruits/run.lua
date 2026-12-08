--!nonstrict
-- BloxFruits / run: папка залита локально (ReplicatedStorage.BloxFruits), запасной вариант для require

local Folder = game:GetService("ReplicatedStorage"):FindFirstChild("BloxFruits")
if not Folder then
	warn("[BloxFruits] нет ReplicatedStorage.BloxFruits")
	return
end

local BloxFruits = require(Folder)
BloxFruits.new():Start()
