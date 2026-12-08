--!nonstrict
-- pathfind dumper 1.0 — полная запись того, что происходит в игре и в самом Pathfind
--
-- запуск (executor):
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/Perplexedl/Modules/main/Pathfind/Dumper.lua"))()
-- или просто вставить этот файл в executor и выполнить.
--
-- что делает:
--   * 60 секунд (можно поменять DURATION) слушает игру и бота, пишет таймлайн в dump.txt
--   * ловит смену персонажа, смену мувсета, все атрибуты (CurrentM1, LastM1, M2_CD, Ragdoll,
--     Evade, Moveset, Toggled, ReadyAt/LastUse у скиллов), состояние Info (InSkill/Block/Emote/Stun)
--   * ловит какие скиллы ты реально жмёшь: по нажатиям клавиш и по изменениям LastUse/ReadyAt
--   * если executor умеет — перехватывает RemoteEvent:FireServer (какие события игры идут и с чем)
--   * ловит состояния врагов рядом (Info-флаги, блок, каст) — чтобы видеть телеграфы атак
--   * снимает состояние Pathfind: версия, режим, цель, план комбо, причины отказов, ошибки
--   * в конце — сводка: что нашлось, какие ошибки, что улучшать
--
-- после прогона: dump.txt лежит в папке воркспейса executor (writefile), и целиком
-- доступен как getgenv().PathfindDumpText — можно скопировать оттуда.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local CONFIG = {
	duration = 60, -- сколько секунд писать
	sample = 0.2, -- как часто проверять атрибуты (внутренний опрос)
	heartbeat = 5, -- как часто писать строку "жив-здоров" в дамп
	enemyRange = 60, -- радиус, в котором смотрим врагов
	enemyLimit = 4, -- сколько врагов описывать подробно
	fileName = "dump.txt",
	alsoConsole = true, -- дублировать важные строки в консоль
}

local env = (getgenv and getgenv() or _G) or {}
local startClock = os.clock()
local lines = {}
local counts = {}
local state = {
	stopped = false,
	lastFlush = 0,
	lastHeartbeat = 0,
	lastSample = 0,
	remoteHook = false,
	writeOk = nil,
}

local function bump(key, delta)
	counts[key] = (counts[key] or 0) + (delta or 1)
end

local function stamp()
	return string.format("%6.2f", os.clock() - startClock)
end

local function safe(value)
	if value == nil then
		return "nil"
	end
	return tostring(value)
end

-- пишем строку в дамп (и в консоль, если важная)
local function log(tag, text, toConsole)
	local line = ("[%s] %-14s %s"):format(stamp(), tostring(tag), tostring(text))
	lines[#lines + 1] = line
	bump("log." .. tostring(tag))
	if toConsole or CONFIG.alsoConsole then
		if #lines < 400 or tag == "ОШИБКА" or tag == "ПУТЬ" then
			print("[dump]", line)
		end
	end
end

local function section(title)
	lines[#lines + 1] = ""
	lines[#lines + 1] = "-------------------- " .. title .. " --------------------"
end

-- ---------------------------------------------------------------- файл

local function flush(force)
	local function writeAll()
		if not writefile then
			return false, "writefile нет"
		end
		local ok, err = pcall(function()
			writefile(CONFIG.fileName, table.concat(lines, "\n"))
		end)
		return ok, err
	end
	local ok, err = writeAll()
	state.writeOk = ok
	if not ok and force then
		log("ОШИБКА", "не смог записать " .. CONFIG.fileName .. ": " .. safe(err))
	end
	return ok
end

-- ---------------------------------------------------------------- снимок атрибутов

local function attributesOf(instance)
	local out = {}
	if not instance then
		return out
	end
	local ok, attrs = pcall(function()
		return instance:GetAttributes()
	end)
	if ok and attrs then
		for key, value in pairs(attrs) do
			out[key] = tostring(value)
		end
	end
	return out
end

local function diffTable(old, new)
	local added, changed, removed = {}, {}, {}
	for key, value in pairs(new) do
		local before = old[key]
		if before == nil then
			added[#added + 1] = key .. "=" .. value
		elseif before ~= value then
			changed[#changed + 1] = key .. " " .. before .. " -> " .. value
		end
	end
	for key in pairs(old) do
		if new[key] == nil then
			removed[#removed + 1] = key
		end
	end
	return added, changed, removed
end

local function childrenNames(folder)
	local out = {}
	if not folder then
		return out
	end
	local ok, children = pcall(function()
		return folder:GetChildren()
	end)
	if ok and children then
		for _, child in ipairs(children) do
			out[#out + 1] = child.Name
		end
	end
	table.sort(out)
	return out
end

local function listDiff(before, after)
	local set = {}
	for _, name in ipairs(before) do
		set[name] = (set[name] or 0) + 1
	end
	local added, removed = {}, {}
	for _, name in ipairs(after) do
		if (set[name] or 0) > 0 then
			set[name] = set[name] - 1
		else
			added[#added + 1] = name
		end
	end
	for name, count in pairs(set) do
		for _ = 1, count do
			removed[#removed + 1] = name
		end
	end
	return added, removed
end

-- ---------------------------------------------------------------- персонаж и мувсет

local player = Players.LocalPlayer
-- попадания: связываем рост LastUse у скилла и падение hp врага в пределах 1.5 с
local skillFires, skillHits = {}, {}
local pendingSkill = nil

local function noteSkillFire(name)
	local key = tostring(name or "?")
	skillFires[key] = (skillFires[key] or 0) + 1
	pendingSkill = { name = key, at = os.clock() }
end

local function noteDamage()
	if not pendingSkill then
		return nil
	end
	if os.clock() - pendingSkill.at > 1.5 then
		pendingSkill = nil
		return nil
	end
	skillHits[pendingSkill.name] = (skillHits[pendingSkill.name] or 0) + 1
	local name = pendingSkill.name
	pendingSkill = nil
	return name
end

local tracked = {
	character = nil,
	moveset = nil,
	attrs = {},
	info = {},
	skills = {},
	folders = {},
	humanoidConn = nil,
}

local function movesetOf(character)
	if not character then
		return nil
	end
	local ok, folder = pcall(function()
		return character:FindFirstChild("Moveset")
	end)
	if ok then
		return folder
	end
	return nil
end

local function skillSnapshot(folder)
	local out = {}
	if not folder then
		return out
	end
	local ok, children = pcall(function()
		return folder:GetChildren()
	end)
	if not ok or not children then
		return out
	end

	local function take(item, group)
		local entry = {
			name = item.Name,
			group = group,
			key = item:GetAttribute("Key"),
			service = item:GetAttribute("Service"),
			tip = item:GetAttribute("Tip"),
			lastUse = item:GetAttribute("LastUse"),
			readyAt = item:GetAttribute("ReadyAt"),
			range = item:GetAttribute("Range"),
			value = (item:IsA("ValueBase") and item.Value) or nil,
		}
		out[item] = entry
	end

	for _, child in ipairs(children) do
		if child:IsA("Folder") then
			local okNested, nested = pcall(function()
				return child:GetChildren()
			end)
			if okNested and nested then
				for _, inner in ipairs(nested) do
					take(inner, child.Name)
				end
			end
		else
			take(child, nil)
		end
	end
	return out
end

local function describeSkill(entry)
	return ("%s%s | key %s | сервис %s | tip %s"):format(
		tostring(entry.name),
		entry.group and (" [группа " .. tostring(entry.group) .. "]") or "",
		safe(entry.key),
		safe(entry.service),
		safe(entry.tip)
	)
end

local function onMovesetReplaced(reason)
	local character = player.Character
	local folder = movesetOf(character)
	if folder == tracked.moveset and character == tracked.character then
		return
	end

	section("СМЕНА ПЕРСОНАЖА/МУВСЕТА (" .. tostring(reason) .. ")")
	log("ПЕРСОНАЖ", ("%s | moveset %s | папка %s"):format(
		safe(character and character.Name),
		safe(character and character:GetAttribute("Moveset")),
		safe(folder and folder.Name)
	), true)

	tracked.character = character
	tracked.moveset = folder
	tracked.attrs = attributesOf(character)
	tracked.info = childrenNames(character and character:FindFirstChild("Info"))
	tracked.folders = childrenNames(folder)
	tracked.skills = skillSnapshot(folder)

	local ok, humanoid = pcall(function()
		return character and character:FindFirstChildOfClass("Humanoid")
	end)
	if ok and humanoid and tracked.humanoidConn then
		pcall(function()
			tracked.humanoidConn:Disconnect()
		end)
		tracked.humanoidConn = nil
	end
	if ok and humanoid then
		tracked.humanoidConn = humanoid.Died:Connect(function()
			log("СМЕРТЬ", "персонаж умер, hp = " .. safe(humanoid.Health), true)
		end)
	end

	for item, entry in pairs(tracked.skills) do
		log("СКИЛЛ", "найден: " .. describeSkill(entry))
	end
end

-- ---------------------------------------------------------------- перехват remote (если можно)

-- служебный флуд игры (античит-камера, телепорт-сервис, поток движения Рики):
-- считаем и печатаем раз в 5 секунд, иначе в логе тонет всё полезное
local NOISY = {
	["AntiCheatService"] = true,
	["Characters"] = true,
	["Rika"] = true,
	["Heartbeat"] = true,
}
local noise = {}

local function logNoisy(key, line)
	local entry = noise[key]
	if not entry then
		entry = { count = 0, last = -100, first = 0 }
		noise[key] = entry
	end
	entry.count += 1
	if entry.first < 2 then
		entry.first += 1
		log("REMOTE", line .. "  (шум, дальше считаю)")
		return
	end
	local now = os.clock()
	if now - entry.last >= 5 then
		entry.last = now
		log("ШУМ", ("%s x%d за 5 с — служебное, не действие бота"):format(key, entry.count))
		entry.count = 0
	end
end

local function hookRemotes()
	local ok = pcall(function()
		if not getrawmetatable or not setreadonly then
			error("нет getrawmetatable")
		end
		local mt = getrawmetatable(game)
		local old = mt.__namecall
		setreadonly(mt, false)
		mt.__namecall = newcclosure(function(self, ...)
			local method = getnamecallmethod()
			if method == "FireServer" and typeof(self) == "Instance" then
				local parent = nil
				pcall(function()
					parent = self.Parent and self.Parent.Parent and self.Parent.Parent.Name
				end)
				local args = table.pack(...)
				local pretty = {}
				for index = 1, math.min(args.n, 5) do
					local value = args[index]
					local kind = typeof(value)
					if kind == "Instance" then
						pretty[index] = "<" .. safe(value.Name) .. ">"
					elseif kind == "table" then
						pretty[index] = "<table>"
					elseif kind == "Vector3" then
						pretty[index] = "<Vector3>"
					else
						pretty[index] = safe(value)
					end
				end
				local line = ("%s.%s(%s)"):format(
					safe(parent),
					safe(self.Name),
					table.concat(pretty, ", ")
				)
				if NOISY[safe(parent)] then
					logNoisy(safe(parent) .. "." .. safe(self.Name), line)
				else
					log("REMOTE", line)
				end
				bump("remote." .. safe(self.Name))
			end
			return old(self, ...)
		end)
		setreadonly(mt, true)
	end)
	state.remoteHook = ok
	if ok then
		log("ХУК", "RemoteEvent:FireServer перехвачен — увидим все события игры", true)
	else
		log("ХУК", "перехват remote недоступен: работаем на атрибутах и клавишах", true)
	end
end

-- ---------------------------------------------------------------- клавиши

local keyLog = {}
local clickCount = 0
UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType and input.UserInputType.Name == "MouseButton1" then
		clickCount += 1
	end
	local key = input.KeyCode and input.KeyCode.Name or (input.UserInputType and input.UserInputType.Name or "?")
	keyLog[#keyLog + 1] = { key = key, at = os.clock() }
	log("КЛАВИША", key)
	bump("key." .. key)
	-- запоминаем клавишу, чтобы потом сопоставить со скиллом
	local skillByKey = {}
	for _, entry in pairs(tracked.skills) do
		if entry.key then
			skillByKey[tostring(entry.key)] = entry.name
		end
	end
	if skillByKey[key] then
		log("СОПОСТАВЛЕНИЕ", ("клавиша %s -> скилл %s"):format(key, skillByKey[key]), true)
	end
end)

-- ---------------------------------------------------------------- опрос

local remoteByKey = {}

local function sampleSelf()
	local character = player.Character
	if character ~= tracked.character then
		onMovesetReplaced("CharacterAdded/смена модели")
	end
	if not character then
		return
	end

	-- атрибуты персонажа
	local attrs = attributesOf(character)
	local added, changed, removed = diffTable(tracked.attrs, attrs)
	for _, text in ipairs(added) do
		log("АТРИБУТ", "+" .. text)
	end
	for _, text in ipairs(changed) do
		log("АТРИБУТ", text)
	end
	for _, text in ipairs(removed) do
		log("АТРИБУТ", "-" .. text)
	end
	tracked.attrs = attrs

	-- Info: флаги состояния (InSkill, Block, Emote, Stun...)
	local info = character:FindFirstChild("Info")
	local infoNames = childrenNames(info)
	local infoAdded, infoRemoved = listDiff(tracked.info, infoNames)
	for _, name in ipairs(infoAdded) do
		log("INFO", "+" .. name)
		bump("info+" .. name)
	end
	for _, name in ipairs(infoRemoved) do
		log("INFO", "-" .. name)
	end
	tracked.info = infoNames

	-- мувсет: папки и скиллы
	local folder = movesetOf(character)
	if folder ~= tracked.moveset then
		onMovesetReplaced("сменилась папка Moveset")
		folder = tracked.moveset
	end
	local folderNames = childrenNames(folder)
	local foldersAdded, foldersRemoved = listDiff(tracked.folders, folderNames)
	for _, name in ipairs(foldersAdded) do
		log("МУВСЕТ", "+папка " .. name, true)
	end
	for _, name in ipairs(foldersRemoved) do
		log("МУВСЕТ", "-папка " .. name, true)
	end
	tracked.folders = folderNames

	local snapshot = skillSnapshot(folder)
	local known = tracked.skills
	for item, entry in pairs(snapshot) do
		local before = known[item]
		if not before then
			log("СКИЛЛ", "появился: " .. describeSkill(entry), true)
		else
			if safe(before.lastUse) ~= safe(entry.lastUse) then
				log("СКИЛЛ", ("%s: LastUse %s -> %s"):format(entry.name, safe(before.lastUse), safe(entry.readyAt)), true)
				noteSkillFire(entry.name)
				bump("skill." .. entry.name)
				local key = tostring(entry.key)
				if entry.key then
					log("ИСПОЛЬЗОВАН", ("%s (key %s, сервис %s)"):format(entry.name, key, safe(entry.service)), true)
				end
			end
			if safe(before.readyAt) ~= safe(entry.readyAt) then
				log("КУЛДАУН", ("%s: ReadyAt %s -> %s"):format(entry.name, safe(before.readyAt), safe(entry.readyAt)))
			end
			if safe(before.key) ~= safe(entry.key) or safe(before.service) ~= safe(entry.service)
				or safe(before.tip) ~= safe(entry.tip) then
				log("СКИЛЛ", "изменился: " .. describeSkill(entry), true)
			end
		end
	end
	for item, entry in pairs(known) do
		if not snapshot[item] then
			log("СКИЛЛ", "пропал: " .. tostring(entry.name), true)
		end
	end
	tracked.skills = snapshot
end

local function describeEnemy(model)
	local out = {}
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	local info = model:FindFirstChild("Info")
	local attrs = attributesOf(model)
	out[#out + 1] = ("%s hp=%d"):format(model.Name, math.floor((humanoid and humanoid.Health) or 0))
	if root then
		local myRoot = tracked.character and tracked.character:FindFirstChild("HumanoidRootPart")
		if myRoot then
			out[#out + 1] = ("dist=%d"):format(math.floor((root.Position - myRoot.Position).Magnitude))
		end
		local velocity = root.AssemblyLinearVelocity
		out[#out + 1] = ("speed=%d"):format(math.floor(velocity and velocity.Magnitude or 0))
	end
	local infoNames = childrenNames(info)
	if #infoNames > 0 then
		out[#out + 1] = "Info[" .. table.concat(infoNames, ",") .. "]"
	end
	local attrList = {}
	for key, value in pairs(attrs) do
		attrList[#attrList + 1] = key .. "=" .. value
	end
	if #attrList > 0 then
		table.sort(attrList)
		out[#out + 1] = "attr{" .. table.concat(attrList, ",") .. "}"
	end
	return table.concat(out, " ")
end

local enemyState = {}

-- читаем атаки врага так, как их видит движок: анимации и летящие хитбоксы
local animState, hitboxState = {}, nil

local function sampleEnemyAttacks(bot)
	if not bot or not bot.perception then
		return
	end
	local lock = nil
	pcall(function()
		lock = bot.perception:GetTarget()
	end)
	local model = lock and lock.model
	if model and bot.perception.Tracks then
		local ok, tracks = pcall(function()
			return bot.perception:Tracks(model)
		end)
		if ok and type(tracks) == "table" then
			local names = {}
			for _, track in ipairs(tracks) do
				local name = ""
				pcall(function()
					name = (track.Animation and track.Animation.Name) or track.Name or ""
				end)
				if name ~= "" and name ~= "Idle" then
					names[#names + 1] = name
				end
			end
			local signature = table.concat(names, ", ")
			if signature ~= "" and animState[model] ~= signature then
				animState[model] = signature
				log("АНИМАЦИЯ", ("%s играет: %s"):format(model.Name, signature), true)
				bump("anim." .. signature)
			end
		end
	end

	if bot.perception.GetIncomingHitbox then
		local okHit, part = pcall(function()
			return bot.perception:GetIncomingHitbox()
		end)
		local name = okHit and part and part.Name or nil
		if name and name ~= hitboxState then
			hitboxState = name
			local size = 0
			pcall(function()
				size = math.max(part.Size.X, part.Size.Y, part.Size.Z)
			end)
			log("ХИТБОКС", ("летит: %s (%.1f студов)"):format(tostring(name), size), true)
			bump("hitbox." .. tostring(name))
		end
	end
end

local function sampleEnemies()
	local myRoot = tracked.character and tracked.character:FindFirstChild("HumanoidRootPart")
	if not myRoot then
		return
	end
	local found = 0
	local function visit(model)
		if found >= CONFIG.enemyLimit or model == tracked.character then
			return
		end
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = model:FindFirstChild("HumanoidRootPart")
		if not humanoid or humanoid.Health <= 0 or not root then
			return
		end
		local distance = (root.Position - myRoot.Position).Magnitude
		if distance > CONFIG.enemyRange then
			return
		end
		found += 1

		local infoNames = childrenNames(model:FindFirstChild("Info"))
		local signature = table.concat(infoNames, ",")
		local before = enemyState[model]
		if not before then
			enemyState[model] = { signature = signature, hp = humanoid.Health }
			log("ВРАГ", "рядом: " .. describeEnemy(model), true)
		elseif before.signature ~= signature then
			enemyState[model] = { signature = signature, hp = humanoid.Health }
			log("ВРАГ", ("%s Info: [%s] (было [%s]) -> %s"):format(model.Name, signature, before.signature, describeEnemy(model)), true)
			bump("enemy.info." .. (signature ~= "" and signature or "пусто"))
		elseif math.abs((before.hp or 0) - humanoid.Health) > 0.5 then
			enemyState[model] = { signature = signature, hp = humanoid.Health }
			local dealt = (before.hp or 0) - humanoid.Health
			if dealt > 0.5 then
				local bySkill = noteDamage()
				if bySkill then
					log("ПОПАДАНИЕ", ("%s <- %s (%.0f урона)"):format(model.Name, bySkill, dealt))
				end
			end
			log("ВРАГ", ("%s hp %d -> %d"):format(model.Name, math.floor(before.hp or 0), math.floor(humanoid.Health)))
		end
	end

	local characters = Workspace:FindFirstChild("Characters") or Workspace:FindFirstChild("characters")
	if characters then
		for _, child in ipairs(characters:GetChildren()) do
			if child:IsA("Model") then
				visit(child)
			end
		end
	end
	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player and other.Character then
			visit(other.Character)
		end
	end
	for _, child in ipairs(Workspace:GetChildren()) do
		if child:IsA("Model") and found < CONFIG.enemyLimit then
			visit(child)
		end
	end
end

-- ---------------------------------------------------------------- сам Pathfind

local hooks = {}

local function botInstance()
	local ok, bot = pcall(function()
		return env.Pathfind
	end)
	if ok and type(bot) == "table" and bot.GetStatus then
		return bot
	end
	return nil
end

local function safeCall(object, method, ...)
	if not object or type(object[method]) ~= "function" then
		return nil
	end
	local ok, value = pcall(object[method], object, ...)
	if ok then
		return value
	end
	return nil
end

local function capturePathfindEvents(bot)
	local events = {
		"started", "stopped", "targetChanged", "modeChanged", "engaged", "disengaged",
		"targetDead", "arrived", "arrivedStop", "died", "stuck", "motorStalled", "gaveUp",
		"dodged", "dodgedk", "summoned", "ultimate", "awaken", "blackFlash", "counter",
		"perfectBlock", "brokeblock", "punished", "chaseAttack", "goalChanged",
	}
	for _, name in ipairs(events) do
		if type(bot.On) == "function" then
			local ok, disconnect = pcall(function()
				return bot:On(name, function(...)
					local parts = {}
					for index = 1, select("#", ...) do
						local value = select(index, ...)
						local kind = typeof(value)
						if kind == "Instance" then
							parts[#parts + 1] = "<" .. safe(value.Name) .. ">"
						elseif kind == "table" then
							local name = value.name or value.Name
							parts[#parts + 1] = name and ("<" .. safe(name) .. ">") or "<table>"
						else
							parts[#parts + 1] = safe(value)
						end
					end
					log("ПУТЬ", ("%s(%s)"):format(name, table.concat(parts, ", ")), name == "targetDead" or name == "died")
				end)
			end)
			if ok and disconnect then
				hooks[#hooks + 1] = disconnect
			end
		end
	end
end

local pathState = {}

local function samplePathfind(bot)
	if not bot then
		return
	end
	local status = safeCall(bot, "GetStatus")
	if type(status) == "table" then
		local interesting = {
			state = status.state,
			mode = status.mode,
			target = status.target,
			hp = status.hp and math.floor(status.hp) or nil,
			hpRatio = status.hpRatio and string.format("%.2f", status.hpRatio) or nil,
			blocking = status.blocking,
			skill = status.skill,
			reason = status.reason,
		}
		for key, value in pairs(interesting) do
			if safe(pathState[key]) ~= safe(value) then
				log("PATHFIND", ("%s: %s -> %s"):format(key, safe(pathState[key]), safe(value)))
				pathState[key] = value
			end
		end
	end

	local combat = bot.combat
	if combat then
		local reason = safeCall(combat, "Status")
		if type(reason) == "table" then
			local signature = ("%s|%s|%s|%s|%s"):format(
				safe(reason.chain),
				safe(reason.exhausted),
				safe(reason.summoned),
				safe(safeCall(combat, "IsCasting")),
				safe(reason.evade)
			)
			if signature ~= pathState.combatSignature then
				pathState.combatSignature = signature
				log("БОЙ", ("цепочка %s | исчерпана %s | призван %s | каст %s | эвейд %s"):format(
					safe(reason.chain),
					safe(reason.exhausted),
					safe(reason.summoned),
					safe(safeCall(combat, "IsCasting")),
					safe(reason.evade)
				))
			end
		end
		local skillReason = combat.lastSkillReason
		local m1Reason = combat.lastReason
		if skillReason and skillReason ~= pathState.skillReason then
			pathState.skillReason = skillReason
			log("ОТКАЗ", "скилл: " .. safe(skillReason), true)
			bump("refusal." .. skillReason)
		elseif not skillReason then
			pathState.skillReason = nil
		end
		if m1Reason and m1Reason ~= pathState.m1Reason then
			pathState.m1Reason = m1Reason
			log("ОТКАЗ", "m1: " .. safe(m1Reason))
			bump("refusal.m1." .. m1Reason)
		elseif not m1Reason then
			pathState.m1Reason = nil
		end
		if combat.lastSummonReason then
			bump("summon." .. combat.lastSummonReason)
		end
	end

	local combo = bot.combo
	if combo then
		local plan = safeCall(combo, "Plan")
		if type(plan) == "table" then
			local text = table.concat(plan, " -> ")
			if text ~= pathState.plan then
				log("КОМБО", "план: " .. text, true)
				pathState.plan = text
			end
		end
		local profile = safeCall(combo, "Profile")
		if type(profile) == "table" then
			local text = ("ЧМ %s | каунтер %s | хил %s | добивание %s"):format(
				safe(profile.blackFlash), safe(profile.counter), safe(profile.heal), safe(profile.burst)
			)
			if text ~= pathState.profile then
				log("ПРОФИЛЬ", text, true)
				pathState.profile = text
			end
		end
	end

	local moveset = bot.moveset
	if moveset then
		local name = safeCall(moveset, "Name")
		if safe(name) ~= safe(pathState.movesetName) then
			log("PATHFIND", ("мувсет бота: %s -> %s"):format(safe(pathState.movesetName), safe(name)), true)
			pathState.movesetName = name
		end
	end
end

-- ---------------------------------------------------------------- перехват warn/print Pathfind

local consoleCapture = {}
local originals = {}

local function hookConsole()
	for _, name in ipairs({ "warn", "print" }) do
		local original = rawget(_G, name)
		if type(original) == "function" then
			originals[name] = original
			local ok = pcall(function()
				rawset(_G, name, function(...)
					local parts = {}
					for index = 1, select("#", ...) do
						parts[#parts + 1] = safe(select(index, ...))
					end
					local text = table.concat(parts, " ")
					if text:find("pathfind", 1, true) or text:find("Pathfind", 1, true) then
						consoleCapture[#consoleCapture + 1] = ("[%s] %s"):format(stamp(), text)
						bump("console." .. name)
					end
					return original(...)
				end)
			end)
			if not ok then
				originals[name] = nil
			end
		end
	end
	log("ХУК", "консоль pathfind перехвачена: " .. (originals.warn and "warn " or "") .. (originals.print and "print" or ""))
end

local function restoreConsole()
	for name, original in pairs(originals) do
		pcall(function()
			rawset(_G, name, original)
		end)
	end
end

-- ---------------------------------------------------------------- итоговая сводка

local function writeSummary(bot)
	section("ИТОГИ")

	local skillsUsed = {}
	for key, value in pairs(counts) do
		local name = key:match("^skill%.(.+)$")
		if name then
			skillsUsed[#skillsUsed + 1] = ("%s x%d"):format(name, value)
		end
	end
	table.sort(skillsUsed)
	log("ИТОГ", "скиллов применено (по LastUse): " .. (#skillsUsed > 0 and table.concat(skillsUsed, ", ") or "нет"))

	local remotes = {}
	for key, value in pairs(counts) do
		local name = key:match("^remote%.(.+)$")
		if name then
			remotes[#remotes + 1] = ("%s x%d"):format(name, value)
		end
	end
	table.sort(remotes)
	-- попадания скиллов: главный ответ на «скиллы не попадают»
	local firedTotal, hitTotal = 0, 0
	for _, count in pairs(skillFires) do
		firedTotal += count
	end
	for _, count in pairs(skillHits) do
		hitTotal += count
	end
	if firedTotal > 0 then
		log("ИТОГ", ("скиллы: отправлено %d, попало %d (%d%%)"):format(
			firedTotal, hitTotal, math.floor(hitTotal / firedTotal * 100)
		))
		local names = {}
		for name, count in pairs(skillFires) do
			names[#names + 1] = { name = name, cast = count, hit = skillHits[name] or 0 }
		end
		table.sort(names, function(a, b)
			return a.cast > b.cast
		end)
		for _, row in ipairs(names) do
			log("ИТОГ", ("  %s: %d кастов, %d попаданий"):format(row.name, row.cast, row.hit))
		end
	end

	if noise and next(noise) then
		local parts = {}
		for key, entry in pairs(noise) do
			parts[#parts + 1] = ("%s=%d"):format(key, entry.count)
		end
		table.sort(parts)
		log("ИТОГ", "служебный шум (не действия бота): " .. table.concat(parts, ", "))
	end
	log("ИТОГ", "события игры (FireServer): " .. (#remotes > 0 and table.concat(remotes, ", ") or "хук недоступен/не было"))

	local keys = {}
	for key, value in pairs(counts) do
		local name = key:match("^key%.(.+)$")
		if name then
			keys[#keys + 1] = ("%s x%d"):format(name, value)
		end
	end
	table.sort(keys)
	log("ИТОГ", "кликов мыши (m1 через ввод): " .. tostring(clickCount))
	log("ИТОГ", "нажатия клавиш: " .. (#keys > 0 and table.concat(keys, ", ") or "нет"))

	local refusals = {}
	for key, value in pairs(counts) do
		local name = key:match("^refusal%.(.+)$")
		if name then
			refusals[#refusals + 1] = ("%s x%d"):format(name, value)
		end
	end
	table.sort(refusals)
	log("ИТОГ", "причины отказов скиллов: " .. (#refusals > 0 and table.concat(refusals, ", ") or "нет"))

	local enemyStates = {}
	for key, value in pairs(counts) do
		local name = key:match("^enemy%.info%.(.+)$")
		if name then
			enemyStates[#enemyStates + 1] = ("[%s] x%d"):format(name, value)
		end
	end
	table.sort(enemyStates)
	log("ИТОГ", "Info врагов при атаках: " .. (#enemyStates > 0 and table.concat(enemyStates, ", ") or "не поймали"))

	log("ИТОГ", ("строк в дампе: %d | перехват remote: %s | запись файла: %s"):format(
		#lines,
		state.remoteHook and "да" or "нет",
		state.writeOk and "да" or "нет"
	))

	if bot then
		local version = safeCall(bot, "GetVersion")
		log("ИТОГ", "версия Pathfind: " .. safe(version))
		local combat = bot.combat
		if combat then
			local stats = combat.stats
			if type(stats) == "table" then
				log("ИТОГ", ("скилл: ok %s | промахов %s | залипших кастов %s | сервис угадан %s"):format(
					safe(stats.skill and stats.skill.ok),
					safe(stats.skill and stats.skill.misses),
					safe(stats.castStale),
					safe(stats.serviceGuessed)
				))
			end
			log("ИТОГ", ("призыв: попыток %s | причина %s"):format(
				safe(combat.summonTries),
				safe(combat.lastSummonReason)
			))
		end
	end

	if #consoleCapture > 0 then
		section("СТРОКИ PATHFIND В КОНСОЛИ")
		for _, text in ipairs(consoleCapture) do
			lines[#lines + 1] = text
		end
	end

	section("ЧТО ПРОВЕРИТЬ ДАЛЬШЕ")
	local advice = {}
	if not state.remoteHook then
		advice[#advice + 1] = "перехват remote не сработал: нужен executor с getrawmetatable — без него видно только атрибуты"
	end
	if (counts["refusal.идёт каст"] or 0) > 3 then
		advice[#advice + 1] = "много отказов «идёт каст»: Info.InSkill висит дольше castMax, стоит увеличить castMax или смотреть конкретный скилл"
	end
	if (counts["refusal.кулдаун скилла"] or 0) > 5 then
		advice[#advice + 1] = "скиллы часто на кулдауне: ReadyAt/Cooldown в игре больше, чем ждёт бот — нужно поднять skillLock"
	end
	if (counts["refusal.далеко для скилла"] or 0) > 5 then
		advice[#advice + 1] = "скиллы не уходят по дистанции: Range в атрибутах меньше реальной дальности, стоит поднять skillRange"
	end
	if #skillsUsed == 0 then
		advice[#advice + 1] = "за прогон не применилось ни одного скилла: проверь, что Z по игроку берёт цель и мувсет читается (в дампе «СМЕНА ПЕРСОНАЖА/МУВСЕТА»)"
	end
	if #enemyStates == 0 then
		advice[#advice + 1] = "Info врагов не менялся: возможно, игра не выставляет флаги на чужих персонажах — тогда каунтеры работают только по LastM1/скорости"
	end
	if #advice == 0 then
		advice[#advice + 1] = "явных проблем не поймано: смотри таймлайн, там вся история боя"
	end
	for index, text in ipairs(advice) do
		log("СОВЕТ", ("%d. %s"):format(index, text))
	end
end

-- ---------------------------------------------------------------- запуск

local function header(bot)
	section("ДАМПЕР PATHFIND")
	log("ДАМПЕР", ("старт %s | длительность %d с | шаг опроса %.2f с"):format(
		os.date("%Y-%m-%d %H:%M:%S"),
		CONFIG.duration,
		CONFIG.sample
	), true)
	log("ДАМПЕР", ("персонаж %s | moveset %s"):format(
		safe(player.Character and player.Character.Name),
		safe(player.Character and player.Character:GetAttribute("Moveset"))
	), true)

	if bot then
		log("ДАМПЕР", "Pathfind найден в getgenv(): версия " .. safe(safeCall(bot, "GetVersion")), true)
		-- какой ввод реально доступен: без него удары уходят в remote и не проходят
		local backend = "нет (только remote)"
		pcall(function()
			if bot and bot.input and bot.input.BackendName then
				backend = bot.input:BackendName()
			end
		end)
		log("ДАМПЕР", "ввод: " .. tostring(backend), true)
		pcall(function()
			local probe = bot.input and bot.input.probe
			if probe then
				log("ДАМПЕР", ("проба ввода: клавиши=%s клики=%s"):format(tostring(probe.key), tostring(probe.click)), true)
			end
		end)
		local status = safeCall(bot, "GetStatus")
		if type(status) == "table" then
			log("ДАМПЕР", ("режим %s | состояние %s | цель %s"):format(
				safe(status.mode), safe(status.state), safe(status.target)
			))
		end
		local cfg = bot.config
		if type(cfg) == "table" and type(cfg.combat) == "table" then
			local keys = {
				"meleeRange", "skillRange", "m1Chain", "m1Interval", "hitstunWindow",
				"blackFlashDelay", "blackFlashCooldown", "counterRange", "blockRange",
				"lockTime", "castMax", "followRange", "summonRange",
			}
			local parts = {}
			for _, key in ipairs(keys) do
				parts[#parts + 1] = key .. "=" .. safe(cfg.combat[key])
			end
			log("ДАМПЕР", "config.combat: " .. table.concat(parts, " "))
		end
		capturePathfindEvents(bot)
	else
		log("ДАМПЕР", "Pathfind НЕ найден в getgenv(): пишем только игру (запусти сборку до дампера)", true)
	end
end

local function finish(bot)
	state.stopped = true
	writeSummary(bot)
	flush(true)

	local text = table.concat(lines, "\n")
	env.PathfindDumpText = text
	env.PathfindDumpLines = lines

	restoreConsole()

	print((("[dump] готово: %d строк, %.1f КБ"):format(#lines, #text / 1024)))
	if state.writeOk then
		print("[dump] файл: " .. CONFIG.fileName .. " (папка воркспейса executor)")
	end
	print("[dump] полный текст также в getgenv().PathfindDumpText — скопируй оттуда, если файла нет")
end

local function start()
	local bot = botInstance()
	if not bot then
		log("ДАМПЕР", "бота нет: сначала запусти Pathfind (loader), потом дампер", true)
	end

	header(bot)
	hookConsole()
	hookRemotes()
	onMovesetReplaced("старт дампера")
	flush(true)

	local connection
	connection = RunService.Heartbeat:Connect(function()
		if state.stopped then
			return
		end

		local now = os.clock()
		if now - state.lastSample >= CONFIG.sample then
			state.lastSample = now
			local ok, err = pcall(sampleSelf)
			if not ok then
				log("ОШИБКА", "опрос персонажа: " .. safe(err), true)
				bump("error.sample")
			end
			local okEnemy, errEnemy = pcall(sampleEnemies)
			if not okEnemy then
				log("ОШИБКА", "опрос врагов: " .. safe(errEnemy))
			end
			local okAttacks, errAttacks = pcall(sampleEnemyAttacks, botInstance() or bot)
			if not okAttacks then
				log("ОШИБКА", "опрос атак: " .. safe(errAttacks))
			end
			local okPath, errPath = pcall(samplePathfind, botInstance() or bot)
			if not okPath then
				log("ОШИБКА", "опрос Pathfind: " .. safe(errPath), true)
				bump("error.pathfind")
			end
		end

		if now - state.lastHeartbeat >= CONFIG.heartbeat then
			state.lastHeartbeat = now
			local okBeat, beatError = pcall(function()
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				local velocity = root and root.AssemblyLinearVelocity
				local parts = {
					("hp %d"):format(math.floor((humanoid and humanoid.Health) or 0)),
					("позиция %d,%d,%d"):format(
						math.floor(root and root.Position.X or 0),
						math.floor(root and root.Position.Y or 0),
						math.floor(root and root.Position.Z or 0)
					),
					("скорость %d"):format(math.floor(velocity and velocity.Magnitude or 0)),
					("цепочка m1 %s"):format(safe(character and character:GetAttribute("CurrentM1"))),
				}
				local status = botInstance() and safeCall(botInstance(), "GetStatus")
				if type(status) == "table" then
					parts[#parts + 1] = ("режим %s"):format(safe(status.mode))
					parts[#parts + 1] = ("цель %s"):format(safe(status.target))
				end
				log("СОСТОЯНИЕ", table.concat(parts, " | "))
			end)
			if not okBeat then
				log("ОШИБКА", "heartbeat: " .. safe(beatError))
			end
		end

		if now - state.lastFlush >= 2 then
			state.lastFlush = now
			flush(false)
		end

		if now - startClock >= CONFIG.duration then
			if connection then
				connection:Disconnect()
			end
			finish(bot)
		end
	end)

	env.PathfindDumpStop = function()
		if state.stopped then
			return
		end
		if connection then
			connection:Disconnect()
		end
		finish(botInstance() or bot)
	end
end

start()
