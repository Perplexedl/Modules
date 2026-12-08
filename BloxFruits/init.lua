--!nonstrict
-- BloxFruits: авто-фарм опыта по квестам, авто-статы, авто-коды. Без гуи.

local Players = game:GetService("Players")
local Config = require(script.core.Config)
local Util = require(script.core.Util)
local Diagnose = require(script.core.Diagnose)
local Codes = require(script.data.Codes)
local AutoFarm = require(script.game.AutoFarm)
local AutoStats = require(script.game.AutoStats)

local BloxFruits = {}
BloxFruits.__index = BloxFruits

local function log(...)
	if Config.Log then
		Util.Log(...)
	end
end

local function antiAfk()
	local VirtualUser = game:GetService("VirtualUser")
	Util.Player.Idled:Connect(function()
		VirtualUser:CaptureController()
		VirtualUser:Button2Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
		task.wait(1)
		VirtualUser:Button2Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
	end)
end

function BloxFruits.new()
	local self = setmetatable({ running = false }, BloxFruits)
	self.diagnose = Diagnose.new()
	self.farm = AutoFarm.new(self.diagnose)
	self.stats = AutoStats.new(self.diagnose)
	return self
end

function BloxFruits:WaitReady()
	for _ = 1, 60 do
		if self.diagnose:Ready() and Util.Alive() then
			return true
		end
		task.wait(1)
	end
	return false
end

function BloxFruits:Codes()
	if not Config.AutoCodes then
		return
	end
	task.wait(Config.RedeemDelay)
	local count = Codes.Redeem(log)
	log("кодов принято: " .. tostring(count))
end

function BloxFruits:Start()
	if self.running then
		return self
	end
	self.running = true
	if Config.Antiafk then
		antiAfk()
	end
	log("старт: море " .. tostring(Util.Sea()) .. ", лвл " .. tostring(self.diagnose:Level()))

	task.spawn(function()
		self:Codes()
	end)

	task.spawn(function()
		if not self:WaitReady() then
			log("не дождался загрузки, продолжаю как есть")
		end
		self.diagnose:Report(true)
		while self.running do
			local ok, err = pcall(function()
				self.stats:Tick()
				self.farm:Tick()
				self.diagnose:Report(false)
			end)
			if not ok then
				log("tick: " .. tostring(err))
			end
			task.wait(0.1)
		end
	end)

	return self
end

function BloxFruits:Stop()
	self.running = false
	Util.StopMove()
	log("стоп")
end

function BloxFruits:Status()
	return self.diagnose:Report(true)
end

function BloxFruits:Destroy()
	self:Stop()
	self.diagnose = nil
end

return BloxFruits
