--!nonstrict
-- BloxFruits / core.Diagnose: авто-проверка уровня, квеста, статов и сервера

local Players = game:GetService("Players")
local Config = require(script.Parent.Config)
local Util = require(script.Parent.Util)

local Diagnose = {}
Diagnose.__index = Diagnose

function Diagnose.new()
	return setmetatable({ last = 0, state = {}, history = {} }, Diagnose)
end

local function dataValue(name)
	local data = Util.Player:FindFirstChild("Data")
	local value = data and data:FindFirstChild(name)
	return value and value.Value
end

function Diagnose:Level()
	return tonumber(dataValue("Level")) or 1
end

function Diagnose:Points()
	return tonumber(dataValue("Points")) or 0
end

function Diagnose:Stats()
	return {
		Melee = tonumber(dataValue("Melee")) or 0,
		Defense = tonumber(dataValue("Defense")) or 0,
		Sword = tonumber(dataValue("Sword")) or 0,
		Gun = tonumber(dataValue("Gun")) or 0,
		["Demon Fruit"] = tonumber(dataValue("Demon Fruit")) or 0,
	}
end

function Diagnose:Team()
	return tostring(dataValue("Team") or "")
end

function Diagnose:ActiveQuest()
	local info = Util.Invoke("getQuests")
	if type(info) ~= "table" then
		return nil
	end
	if info.QuestNumber == nil and info.QuestTitle == nil then
		return nil
	end
	return info
end

function Diagnose:Snapshot()
	local quest = self:ActiveQuest()
	local stats = self:Stats()
	return {
		sea = Util.Sea(),
		level = self:Level(),
		points = self:Points(),
		beli = tonumber(dataValue("Beli")) or 0,
		team = self:Team(),
		quest = quest and quest.QuestTitle or nil,
		questId = quest and quest.QuestNumber or nil,
		questBody = quest and quest.QuestBody or nil,
		melee = stats.Melee,
		defense = stats.Defense,
		alive = Util.Alive(),
		questGui = Util.QuestVisible(),
	}
end

function Diagnose:Report(force)
	local now = os.clock()
	if not force and now - self.last < Config.DiagnoseEvery then
		return self.state
	end
	self.last = now

	local snap = self:Snapshot()
	self.state = snap
	if Config.Log then
		Util.Log(string.format(
			"море %s | лвл %d | очки %d | Melee %d | Defense %d | команда %s | квест: %s",
			tostring(snap.sea), snap.level, snap.points, snap.melee, snap.defense,
			(snap.team ~= "" and snap.team or "-"),
			snap.quest and (snap.quest .. " (" .. tostring(snap.questId) .. ")") or "нет"
		))
	end
	return snap
end

function Diagnose:Online()
	local char = Util.Char()
	if not char then
		return false
	end
	return true
end

function Diagnose:Missing()
	local missing = {}
	if Util.Sea() == nil then
		missing[#missing + 1] = "место не похоже на Blox Fruits"
	end
	if not Util.Remotes() then
		missing[#missing + 1] = "нет ReplicatedStorage.Remotes.CommF_"
	end
	if not workspace:FindFirstChild("Enemies") then
		missing[#missing + 1] = "нет workspace.Enemies"
	end
	local data = Util.Player:FindFirstChild("Data")
	if not data or not data:FindFirstChild("Level") then
		missing[#missing + 1] = "нет Data.Level (не прогрузился персонаж)"
	end
	return missing
end

function Diagnose:Ready()
	local missing = self:Missing()
	for _, item in ipairs(missing) do
		if Config.Log then
			Util.Log("диагностика: " .. item)
		end
	end
	return #missing == 0
end

return Diagnose
