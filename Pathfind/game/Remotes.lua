--!nonstrict
-- pathfind: доступ к knit-remotes игры

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = {}
Remotes.__index = Remotes

function Remotes.new(ctx)
	return setmetatable({
		ctx = ctx,
		events = {},
		services = nil,
		warned = {},
		calls = 0,
	}, Remotes)
end

function Remotes:Root()
	local cachedServices = self.services
	if cachedServices and cachedServices.Parent then
		return cachedServices
	end

	local knit = ReplicatedStorage:FindFirstChild("Knit")
	local knitModule = knit and knit:FindFirstChild("Knit")
	local services = knitModule and knitModule:FindFirstChild("Services")
	self.services = services
	return services
end

function Remotes:Service(name)
	local root = self:Root()
	if not root then
		return nil
	end
	local service = root:FindFirstChild(name)
	if not service then
		return nil
	end
	return service:FindFirstChild("RE") or service:FindFirstChild("RF") or service
end

function Remotes:Event(serviceName, action)
	local key = tostring(serviceName) .. "/" .. tostring(action)
	local cached = self.events[key]
	if cached and cached.Parent then
		return cached
	end

	local folder = self:Service(serviceName)
	local event = folder and (folder:FindFirstChild(action) or folder:FindFirstChild(action .. "Event"))
	self.events[key] = event
	return event
end

function Remotes:WarnMissing(name)
	if self.warned[name] or not self.ctx.config.log then
		return
	end
	self.warned[name] = true
	warn("[pathfind] remote не найден: " .. name)
end

-- fire с любым числом аргументов, ошибки не всплывают
function Remotes:Fire(serviceName, action, ...)
	local event = self:Event(serviceName, action)
	if not event then
		self:WarnMissing(serviceName .. "." .. action)
		return false
	end

	local args = table.pack(...)
	local ok = pcall(function()
		if event:IsA("RemoteEvent") or event:IsA("UnreliableRemoteEvent") then
			event:FireServer(table.unpack(args, 1, args.n))
		elseif event:IsA("BindableEvent") then
			event:Fire(table.unpack(args, 1, args.n))
		elseif event:IsA("RemoteFunction") then
			event:InvokeServer(table.unpack(args, 1, args.n))
		else
			error("неизвестный тип remote")
		end
	end)

	if ok then
		self.calls += 1
	end
	return ok
end

function Remotes:Invoke(serviceName, action, ...)
	local event = self:Event(serviceName, action)
	if not event or not event:IsA("RemoteFunction") then
		return nil
	end
	local args = table.pack(...)
	local ok, result = pcall(function()
		return event:InvokeServer(table.unpack(args, 1, args.n))
	end)
	if not ok then
		return nil
	end
	return result
end

-- доступ к knit-контроллерам/сервисам игры (как в её родных скриптах)
function Remotes:Knit()
	if self.knit ~= nil then
		return self.knit or nil
	end

	local knit = ReplicatedStorage:FindFirstChild("Knit")
	local module = knit and knit:FindFirstChild("Knit")
	if not module then
		self.knit = false
		return nil
	end

	local ok, result = pcall(require, module)
	self.knit = (ok and type(result) == "table") and result or false
	return self.knit or nil
end

function Remotes:GetController(name)
	local knit = self:Knit()
	if not knit then
		return nil
	end
	local ok, controller = pcall(function()
		return knit:GetController(name)
	end)
	if ok and type(controller) == "table" then
		return controller
	end
	return nil
end

function Remotes:GetService(name)
	local knit = self:Knit()
	if not knit then
		return nil
	end
	local ok, service = pcall(function()
		return knit:GetService(name)
	end)
	if ok and type(service) == "table" then
		return service
	end
	return nil
end

-- список контроллеров игры (Knit/Controllers)
function Remotes:Controllers()
	local knit = ReplicatedStorage:FindFirstChild("Knit")
	local module = knit and knit:FindFirstChild("Knit")
	local folder = module and module:FindFirstChild("Controllers")
	if not folder then
		return {}
	end
	return folder:GetChildren()
end

-- вызвать родной контроллер игры: это тот же код, что работает при нажатии клавиши
function Remotes:CallController(pattern, method, ...)
	local needle = tostring(pattern):lower()
	local args = table.pack(...)
	for _, child in ipairs(self:Controllers()) do
		local name = tostring(child.Name):lower()
		if name:find(needle, 1, true) then
			local controller = self:GetController(child.Name)
			local fn = controller and controller[method]
			if type(fn) == "function" then
				local ok = pcall(fn, controller, table.unpack(args, 1, args.n))
				if ok then
					return true
				end
			end
		end
	end
	return false
end

function Remotes:Has(serviceName, action)
	return self:Event(serviceName, action) ~= nil
end

return Remotes
