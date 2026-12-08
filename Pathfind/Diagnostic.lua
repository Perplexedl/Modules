--!nonstrict
-- pathfind diagnostic: полный дамп боевых и моторных событий игры

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local humanoid = character:FindFirstChildOfClass("Humanoid")

local function line(...)
	print("[diag]", ...)
end

local function names(folder)
	local out = {}
	if not folder then
		return out
	end
	for _, child in ipairs(folder:GetChildren()) do
		out[#out + 1] = child.Name .. " (" .. child.ClassName .. ")"
	end
	table.sort(out)
	return out
end

local function attributes(instance, prefix)
	local out = {}
	for key, value in pairs(instance:GetAttributes()) do
		out[#out + 1] = ("%s%s = %s"):format(prefix or "", key, tostring(value))
	end
	table.sort(out)
	return out
end

line("== персонаж ==")
line("имя:", character.Name, "| humanoid:", tostring(humanoid ~= nil))
line("moveset:", tostring(character:GetAttribute("Moveset")))
for _, entry in ipairs(attributes(character)) do
	line("attr", entry)
end

if humanoid then
	line("walkspeed:", humanoid.WalkSpeed, "| состояние:", tostring(humanoid:GetState()))
	line("пол:", tostring(humanoid.FloorMaterial), "| move:", tostring(humanoid.MoveDirection))
	line("камера:", tostring(workspace.CurrentCamera and workspace.CurrentCamera.CFrame.LookVector))
end

local moveset = character:FindFirstChild("Moveset")
line("== moveset (" .. tostring(moveset and #moveset:GetChildren() or 0) .. ") ==")
if moveset then
	for _, item in ipairs(moveset:GetChildren()) do
		local attrs = table.concat(attributes(item, ""), ", ")
		local ok, value = pcall(function()
			return item.Value
		end)
		line(("  %s [%s] value=%s | %s"):format(item.Name, item.ClassName, tostring(ok and value or "-"), attrs))
	end
end

local info = character:FindFirstChild("Info")
line("== info ==")
line("дочери:", table.concat(names(info), ", "))
for _, entry in ipairs(attributes(info or character, "info.")) do
	line("attr", entry)
end

line("== domain ==")
local domains = workspace:FindFirstChild("Domains")
line("domains:", tostring(domains ~= nil), domains and #domains:GetChildren() or 0)

line("== knit ==")
local knitFolder = ReplicatedStorage:FindFirstChild("Knit")
local knitModule = knitFolder and knitFolder:FindFirstChild("Knit")
local services = knitModule and knitModule:FindFirstChild("Services")
line("knit:", tostring(knitFolder ~= nil), "| module:", tostring(knitModule ~= nil), "| services:", tostring(services ~= nil))

local knit = select(2, pcall(require, knitModule))
line("knit подключён:", type(knit) == "table")

if services then
	line("== сервисы и их события ==")
	for _, service in ipairs(services:GetChildren()) do
		local re = service:FindFirstChild("RE")
		local rf = service:FindFirstChild("RF")
		local events = names(re)
		local functions = names(rf)
		if #events > 0 or #functions > 0 then
			line(("  %s | RE: %s | RF: %s"):format(
				service.Name,
				#events > 0 and table.concat(events, ", ") or "-",
				#functions > 0 and table.concat(functions, ", ") or "-"
			))
		else
			line("  " .. service.Name .. " | событий нет")
		end
	end
end

line("== контроллеры ==")
if type(knit) == "table" then
	local probes = {
		"ToolController", "MovementController", "CombatController", "CameraController",
		"BlockController", "FXController", "DebugController", "ItemController", "SkillController",
	}
	for _, name in ipairs(probes) do
		local ok, controller = pcall(function()
			return knit:GetController(name)
		end)
		if ok and type(controller) == "table" then
			local methods = {}
			for key, value in pairs(controller) do
				if type(value) == "function" then
					methods[#methods + 1] = key
				end
			end
			table.sort(methods)
			line(("  %s ✔ методы: %s"):format(name, table.concat(methods, ", ")))
		end
	end
end

line("== сигнатуры (из твоих логов) ==")
line("  m1         ", "<Moveset>Service.RE.Activated:FireServer(false, nil), пауза по LastM1")
line("  m2         ", "<Moveset>Service.RE.RightActivated (фолбэк: Activated(true, nil))")
line("  dash       ", "MovementService.RE.Dash:FireServer('Left'|'Right'|'Back')")
line("  chase      ", "<Moveset>Service.RE.Chase:FireServer(false, 'Front', target)")
line("  block      ", "BlockService.RE.Activated / Deactivated")
line("  tip TARGET ", "Service.RE.Activated:FireServer(moveset[name], target)")
line("  tip DIR    ", "Service.RE.Activated:FireServer(moveset[name], Vector3)")
line("  tip AGAIN  ", "Service.RE.Activated:FireServer(moveset[name], {false, nil, Vector3, Vector3})")
line("  tip HOLD   ", "Service.RE.Activated:FireServer(moveset[name], nil)")

line("== pathfind ==")
local env = getgenv and getgenv() or _G
local bot = env and env.Pathfind

local function attempt(label, fn)
	local ok, err = pcall(fn)
	if not ok then
		line("  ошибка в " .. label .. ": " .. tostring(err))
	end
end

if not bot then
	line("бот не запущен: сначала загрузи сборку")
else
	line("версия:", tostring(bot.VERSION), "| режим:", tostring(bot.GetMode and bot:GetMode()))
	line("адаптер:", tostring(bot.adapterName))

	if not bot.combat or not bot.combat.MovesetService then
		line("бот старой сборки: перезапусти Pathfind_Executor.lua")
	else
		attempt("сервис мувсета", function()
			local skillService = bot.combat:MovesetService()
			line("moveset-сервис:", tostring(skillService))
			if skillService and services then
				local service = services:FindFirstChild(skillService)
				line("события боя:", service and table.concat(names(service:FindFirstChild("RE")), ", ") or "нет сервиса")
			end
		end)

		attempt("цель", function()
			local target = bot.perception and bot.perception:GetTarget()
			line("цель:", tostring(target and target.name), "| дистанция:", tostring(target and math.floor(target.distance)))
			line("лок:", tostring(bot.perception:GetLock()),
				"| держим бой:", tostring(bot._engagedTarget ~= nil),
				"| режим:", tostring(bot:GetMode()),
				"| lockTime:", tostring(bot.config.combat.lockTime))
			line("домен:", tostring(bot:InDomain()))
		end)

		attempt("каталог игры", function()
			line("сервисов в каталоге:", tostring(bot.combat:KnownServiceCount()))
			line("версия бота:", tostring(bot:GetVersion()))
			line("сервис угадан по имени:", tostring(bot.combat.stats and bot.combat.stats.serviceGuessed or 0))
		end)

		attempt("скиллы", function()
			local base = bot.moveset:Folder()
			line("мувсет:", tostring(character and character:GetAttribute("Moveset")),
				"| у бота:", tostring(bot.moveset:Name()),
				"| персонаж бота:", tostring(bot.motor.character and bot.motor.character.Name),
				"| скиллов:", tostring(#bot:GetSkills()))
			for _, skill in ipairs(bot:GetSkills()) do
				local group = bot.moveset:GroupOf(skill)
				local where = (group and group ~= base) and (" [" .. tostring(group.Name) .. "]") or ""
				local resolved = bot.combat:ServiceOf(skill) or "-"
				line(("  %s%s | key %s | %s | tip %s | активен %s | готов %s | lastUse %s | сервис %s"):format(
					skill.name,
					where,
					tostring(skill.key),
					tostring(skill.service),
					tostring(skill.tip),
					tostring(bot.moveset:Active(skill)),
					tostring(bot.moveset:Ready(skill)),
					tostring(skill.lastUse),
					tostring(resolved)
				))
			end
		end)

		attempt("комбо", function()
			local plan = bot.combo and bot.combo:Plan() or {}
			line("план комбо:", table.concat(plan, " -> "))
			line("стадия:", tostring(bot.combo and bot.combo.stage), "| m1 в цепочке:", tostring(bot.combo and bot.combo.hits))
			local okProfile, profile = pcall(function()
				return bot.combo:Profile()
			end)
			if okProfile and profile then
				line("чёрная молния:", tostring(profile.blackFlash),
					"| каунтер:", tostring(profile.counter),
					"| хил:", tostring(profile.heal),
					"| добивание:", tostring(profile.burst))
			end
		end)

		attempt("удары", function()
			local chain = bot.combat:Chain()
			local lastM1 = bot.combat:LastM1()
			line("цепочка m1:", tostring(chain), "| исчерпана:", tostring(bot.combat:ChainExhausted()),
				"| с последнего удара:", ("%.2f"):format(math.min(bot.combat:Since(lastM1), 99)))
			line("окно хитстана:", tostring(bot.combat:HitWindow()), "| дальность m1:", tostring(bot.combat:Reach()))
			line("идёт каст:", tostring(bot.combat:IsCasting()), "| залипших кастов:", tostring(bot.combat.stats and bot.combat.stats.castStale or 0))
			line("почему не бьём:", tostring(bot.combat.lastReason or "-"))
			line("почему скилл не ушёл:", tostring(bot.combat.lastSkillReason or "-"))
			line("эвейд:", tostring(bot.combat:Evade()))
		end)

		attempt("призыв и ввод", function()
			local folder = bot.combat:SummonFolder()
			local toggled = folder and folder:GetAttribute("Toggled")
			line("напарник призван:", tostring(bot.combat:IsSummoned()),
				"| папка:", tostring(folder and folder.Name), "| Toggled:", tostring(toggled))
			line("почему R не ушёл:", tostring(bot.combat.lastSummonReason or "-"))
			line("попыток R:", tostring(bot.combat.summonTries or 0),
				"| пауза после призыва:", tostring(bot.combat.leftSettle ~= nil and bot.combat:Now() < bot.combat.leftSettle))
			line("совет: дамп до и после R показывает, какие скиллы игра реально даёт")
			local input = bot.ctx and bot.ctx.input
			line("клавиши доступны:", tostring(input ~= nil and input:Available() ~= false))
			local skillStats = bot.combat.stats and bot.combat.stats.skill
			line("скиллы шлём через:", tostring(skillStats and skillStats.method or "-"),
				"| промахов:", tostring(skillStats and skillStats.misses or 0))
		end)

		attempt("прицел", function()
			local camera = workspace.CurrentCamera
			local look = camera and camera.CFrame.LookVector
			line("камера:", look and ("%.2f, %.2f, %.2f"):format(look.X, look.Y, look.Z) or "-")
		end)

		attempt("hp и края", function()
			local me = bot.perception and bot.perception.self
			local target = bot.perception and bot.perception:GetTarget()
			line("своё hp:", me and ("%d%%"):format(math.floor((me.hpRatio or 0) * 100)) or "-",
				"| hp цели:", target and ("%d%%"):format(math.floor((target.hpRatio or 0) * 100)) or "-")
			local brain = bot.brain
			line("иду в обрыв (заблокировано):", tostring(brain and brain.voidBlocked))
			local agent = bot.agent
			line("режим hp:", tostring(agent and agent:LowHealth()))
		end)

		attempt("тело", function()
			line("движение:", tostring(bot.motor:IsMoving()), "| застой:", tostring(bot.motor.stalled),
				"| управление держим:", tostring(bot.motor.controlsHeld))
			line("блок:", tostring(bot.combat:IsBlocking()), "| держим скилл:", tostring(bot.combat:IsHolding()))
		end)
	end
end
