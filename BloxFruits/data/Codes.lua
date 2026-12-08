--!nonstrict
-- BloxFruits / data.Codes: коды, которые вводятся при старте

local Codes = {
	"EASTEREXP",
	"KITT_RESET",
	"SUB2GAMERROBOT_EXP1",
	"SUB2GAMERROBOT_RESET1",
	"Sub2UncleKizaru",
	"Axiore",
	"Bluxxy",
	"Enyu_is_Pro",
	"JCWK",
	"Kittgaming",
	"Magicbus",
	"Starcodeheo",
	"StrawHatMaine",
	"Sub2CaptainMaui",
	"Sub2Daigrock",
	"Sub2Fer999",
	"Sub2NoobMaster123",
	"Sub2OfficialNoobie",
	"TantaiGaming",
	"TheGreatAce",
	"Bignews",
	"Fudd10",
	"Fudd10_v2",
	"Chandler",
}

function Codes.Redeem(log)
	local Remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
	if not Remotes then
		return 0
	end
	local remote = Remotes:FindFirstChild("Redeem") or Remotes:FindFirstChild("CommF_")
	if not remote then
		return 0
	end

	local ok = 0
	for _, code in ipairs(Codes) do
		local fine, result = pcall(function()
			return remote:InvokeServer(code)
		end)
		if fine and result then
			ok = ok + 1
			log("код " .. code .. ": ok")
		elseif not fine then
			log("код " .. code .. ": ремоут не ответил")
			break
		end
		task.wait(0.25)
	end
	return ok
end

return Codes
