--!nonstrict
-- pathfind как module-скрипт: положи папку pathfind в replicatedstorage

local Pathfind = require(game.ReplicatedStorage.Pathfind)

local bot = Pathfind.new({
	brain = { mode = "path" },
	visual = { enabled = true },
	combat = { enabled = true },
})

bot:Start()
bot:GoTo(Vector3.new(0, 5, 40))

-- нужен в другом скрипте — просто require ещё раз, модуль кэшируется
return bot
