--!nonstrict
-- pathfind: ввод как у игрока — виртуальные клавиши/мышь (то, что делает сам игрок)

local Input = {}
Input.__index = Input

local KEYCODES = {
	[1] = Enum.KeyCode.One,
	[2] = Enum.KeyCode.Two,
	[3] = Enum.KeyCode.Three,
	[4] = Enum.KeyCode.Four,
	[5] = Enum.KeyCode.Five,
}

function Input.new(ctx)
	return setmetatable({
		ctx = ctx,
		vim = nil,
		checked = false,
		held = {},
		lastKey = nil,
		lastAt = 0,
	}, Input)
end

function Input:Now()
	return os.clock()
end

-- бэкенд ввода: VirtualInputManager (лучший случай) или функции экзекьютора
-- (keypress/mouse1click), иначе остаётся только remote — а он в этой игре удары не проводит
function Input:Executor()
	if self.executor ~= nil then
		return self.executor or nil
	end
	local env = getgenv and getgenv() or _G
	if not env then
		self.executor = false
		return nil
	end
	local api = {}
	local function pick(...)
		for _, name in ipairs({ ... }) do
			if type(env[name]) == "function" then
				api[name] = env[name]
				return true
			end
		end
		return false
	end
	local hasKeys = pick("keypress", "key_press") and true or false
	local hasClick = pick("mouse1click", "mouse1press", "mouse1release") and true or false
	if not hasKeys and not hasClick then
		self.executor = false
		return nil
	end
	api.hasKeys = hasKeys
	api.hasClick = hasClick
	self.executor = api
	return api
end

function Input:BackendName()
	if self:Vim() then
		return "vim"
	end
	local api = self:Executor()
	if api then
		return "executor"
	end
	return "remote"
end

function Input:Vim()
	if self.checked then
		return self.vim
	end
	self.checked = true
	local ok, service = pcall(function()
		return game:GetService("VirtualInputManager")
	end)
	if ok and service and service.SendKeyEvent then
		self.vim = service
	else
		self.vim = false
	end
	return self.vim or nil
end

function Input:Available()
	return self:Vim() ~= nil
end

-- клавиша по атрибуту Key (1..5) или по имени
function Input:KeyOf(entry)
	if not entry then
		return nil
	end
	local key = entry.key
	if typeof(key) == "number" or type(key) == "number" then
		return KEYCODES[key]
	end
	if type(key) == "string" and key ~= "" then
		local ok, code = pcall(function()
			return Enum.KeyCode[key]
		end)
		if ok and code then
			return code
		end
	end
	local name = entry.name or entry
	if type(name) == "string" then
		local ok, code = pcall(function()
			return Enum.KeyCode[name]
		end)
		if ok and code then
			return code
		end
	end
	return nil
end

local function keyName(code)
	if not code then
		return "?"
	end
	local ok, name = pcall(function()
		return code.Name
	end)
	if ok and type(name) == "string" then
		return name
	end
	return tostring(code)
end

function Input:KeyDown(code)
	if not code then
		return false
	end
	local vim = self:Vim()
	if not vim then
		local api = self:Executor()
		if not api or not api.hasKeys then
			return false
		end
		local fn = api.keypress or api.key_press
		-- разные экзекьюторы ждут Enum.KeyCode или строку
		local ok = pcall(fn, code)
		if not ok then
			ok = pcall(fn, keyName(code))
		end
		if ok then
			self.held[keyName(code)] = true
			self.lastKey = code
			self.lastAt = self:Now()
		end
		return ok
	end
	local ok = pcall(function()
		vim:SendKeyEvent(true, code, false, game)
	end)
	if ok then
		self.held[keyName(code)] = true
		self.lastKey = code
		self.lastAt = self:Now()
	end
	return ok
end

function Input:KeyUp(code)
	if not code then
		return false
	end
	local vim = self:Vim()
	if not vim then
		local api = self:Executor()
		self.held[keyName(code)] = nil
		if not api or not api.hasKeys then
			return false
		end
		local release = api.keyrelease or api.key_release
		if release then
			pcall(release, code)
		end
		return true
	end
	local ok = pcall(function()
		vim:SendKeyEvent(false, code, false, game)
	end)
	self.held[keyName(code)] = nil
	return ok
end

-- нажатие с отпусканием через delay (игра видит обычный тап)
function Input:Tap(code, hold)
	if not self:KeyDown(code) then
		return false
	end
	local seconds = hold or 0.06
	task.delay(seconds, function()
		pcall(function()
			self:KeyUp(code)
		end)
	end)
	return true
end

function Input:ReleaseAll()
	for index, code in pairs(KEYCODES) do
		if self.held[keyName(code)] then
			self:KeyUp(KEYCODES[index])
		end
	end
	self.held = {}
end

-- клик мышью по центру экрана (запасной путь для m1)
function Input:Click(button)
	local vim = self:Vim()
	if not vim or not vim.SendMouseButtonEvent then
		local api = self:Executor()
		if api and api.hasClick then
			if api.mouse1click then
				return (pcall(api.mouse1click))
			end
			local downOk = pcall(api.mouse1press)
			task.delay(0.06, function()
				pcall(api.mouse1release)
			end)
			return downOk
		end
		return false
	end
	local camera = workspace.CurrentCamera
	local size = camera and (camera.ViewportSize or nil) or nil
	local x = size and math.floor(size.X / 2) or 400
	local y = size and math.floor(size.Y / 2) or 300

	local which = button or 1
	local ok = pcall(function()
		vim:SendMouseButtonEvent(x, y, which, true, game, 1)
	end)
	if ok then
		task.delay(0.06, function()
			pcall(function()
				vim:SendMouseButtonEvent(x, y, which, false, game, 1)
			end)
		end)
	elseif which ~= 0 then
		-- часть экзекьюторов ждёт 0 вместо 1
		ok = pcall(function()
			vim:SendMouseButtonEvent(x, y, 0, true, game, 1)
		end)
		if ok then
			task.delay(0.06, function()
				pcall(function()
					vim:SendMouseButtonEvent(x, y, 0, false, game, 1)
				end)
			end)
		end
	end
	return ok
end

-- правый клик (M2/тяжёлый) — реальный ввод, как у игрока
function Input:RightClick()
	local vim = self:Vim()
	if not vim or not vim.SendMouseButtonEvent then
		local api = self:Executor()
		if api and api.hasClick then
			local fn = api.mouse2click
			if type(fn) == "function" then
				return (pcall(fn))
			end
		end
		return false
	end
	local camera = workspace.CurrentCamera
	local size = camera and camera.ViewportSize or nil
	local x = size and math.floor(size.X / 2) or 400
	local y = size and math.floor(size.Y / 2) or 300
	local ok = pcall(function()
		vim:SendMouseButtonEvent(x, y, 2, true, game, 1)
	end)
	if ok then
		task.delay(0.06, function()
			pcall(function()
				vim:SendMouseButtonEvent(x, y, 2, false, game, 1)
			end)
		end)
	end
	return ok
end

return Input
