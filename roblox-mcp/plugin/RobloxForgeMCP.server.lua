--!nocheck
-- RobloxForgeMCP Studio plugin.
-- Connects Studio to the local roblox-forge MCP server so Claude Code can
-- build GUIs and scripts in your open place.

local HttpService = game:GetService("HttpService")
local ChangeHistoryService = game:GetService("ChangeHistoryService")
local Selection = game:GetService("Selection")

local PORT = 44755
local BASE = "http://127.0.0.1:" .. PORT

local toolbar = plugin:CreateToolbar("Roblox Forge MCP")
local button = toolbar:CreateButton("Connect", "Connect Studio to Claude Code", "rbxassetid://4458901886")
button.ClickableWhenViewportHidden = true

local connected = false

---------------------------------------------------------------- paths
local function resolve(path)
	if path == nil or path == "" or path == "game" then
		return game
	end
	local parts = string.split(path, ".")
	local start = 1
	if parts[1] == "game" then
		start = 2
	end
	local current = game
	for i = start, #parts do
		local name = parts[i]
		local nextInst
		if current == game then
			local ok, svc = pcall(function()
				return game:GetService(name)
			end)
			nextInst = ok and svc or game:FindFirstChild(name)
		else
			nextInst = current:FindFirstChild(name)
		end
		if not nextInst then
			error("Path not found: " .. path .. " (missing '" .. name .. "')")
		end
		current = nextInst
	end
	return current
end

local function pathOf(inst)
	if inst == game then
		return "game"
	end
	return inst:GetFullName()
end

---------------------------------------------------------------- values
local function decode(v)
	if type(v) == "string" then
		if string.sub(v, 1, 5) == "Enum." then
			local p = string.split(v, ".")
			local ok, e = pcall(function()
				return Enum[p[2]][p[3]]
			end)
			if ok then
				return e
			end
		end
		return v
	end
	if type(v) ~= "table" or v.type == nil then
		return v
	end
	local t, a = v.type, v.value
	if t == "UDim2" then
		return UDim2.new(a[1], a[2], a[3], a[4])
	elseif t == "UDim" then
		return UDim.new(a[1], a[2])
	elseif t == "Vector2" then
		return Vector2.new(a[1], a[2])
	elseif t == "Vector3" then
		return Vector3.new(a[1], a[2], a[3])
	elseif t == "Color3" then
		return Color3.fromRGB(a[1], a[2], a[3])
	elseif t == "CFrame" then
		return CFrame.new(a[1], a[2], a[3])
	elseif t == "NumberRange" then
		return NumberRange.new(a[1], a[2] or a[1])
	elseif t == "NumberSequence" then
		return NumberSequence.new(a[1], a[2] or a[1])
	elseif t == "ColorSequence" then
		local c1 = Color3.fromRGB(a[1][1], a[1][2], a[1][3])
		local c2 = a[2] and Color3.fromRGB(a[2][1], a[2][2], a[2][3]) or c1
		return ColorSequence.new(c1, c2)
	elseif t == "Enum" then
		local p = string.split(a, ".")
		return Enum[p[2]][p[3]]
	elseif t == "Instance" then
		return resolve(a)
	end
	error("Unknown value type: " .. tostring(t))
end

local function encode(v)
	local t = typeof(v)
	if t == "UDim2" then
		return { type = t, value = { v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset } }
	elseif t == "UDim" then
		return { type = t, value = { v.Scale, v.Offset } }
	elseif t == "Vector2" then
		return { type = t, value = { v.X, v.Y } }
	elseif t == "Vector3" then
		return { type = t, value = { v.X, v.Y, v.Z } }
	elseif t == "Color3" then
		return { type = t, value = { math.round(v.R * 255), math.round(v.G * 255), math.round(v.B * 255) } }
	elseif t == "CFrame" then
		return { type = t, value = { v.X, v.Y, v.Z } }
	elseif t == "EnumItem" then
		return tostring(v)
	elseif t == "Instance" then
		return pathOf(v)
	elseif t == "number" or t == "string" or t == "boolean" or t == "nil" then
		return v
	end
	return tostring(v)
end

local function applyProps(inst, props)
	local errors = {}
	for k, v in pairs(props or {}) do
		local ok, err = pcall(function()
			inst[k] = decode(v)
		end)
		if not ok then
			table.insert(errors, k .. ": " .. tostring(err))
		end
	end
	return errors
end

local COMMON_PROPS = {
	"Name", "ClassName", "Parent", "Size", "Position", "AnchorPoint", "BackgroundColor3",
	"BackgroundTransparency", "BorderSizePixel", "Visible", "ZIndex", "LayoutOrder", "Text",
	"TextColor3", "TextSize", "TextScaled", "Font", "Image", "ImageColor3", "CornerRadius",
	"Color", "Thickness", "Enabled", "ResetOnSpawn", "ZIndexBehavior", "Anchored", "CanCollide",
	"Transparency", "Material", "CFrame", "Padding", "FillDirection", "Rotation", "ClipsDescendants",
}

---------------------------------------------------------------- undo helper
local function recorded(name, fn)
	local id = ChangeHistoryService:TryBeginRecording(name)
	local ok, res = pcall(fn)
	if id then
		ChangeHistoryService:FinishRecording(id, ok and Enum.FinishRecordingOperation.Commit or Enum.FinishRecordingOperation.Cancel)
	end
	if not ok then
		error(res, 0)
	end
	return res
end

---------------------------------------------------------------- actions
local actions = {}

function actions.status()
	local sel = {}
	for _, s in ipairs(Selection:Get()) do
		table.insert(sel, pathOf(s))
	end
	return { connected = true, place = game.Name, placeId = game.PlaceId, selection = sel }
end

function actions.get_tree(args)
	local root = resolve(args.path)
	local maxDepth = args.depth or 2
	local function walk(inst, depth)
		local node = { name = inst.Name, className = inst.ClassName }
		local kids = inst:GetChildren()
		if depth < maxDepth then
			if #kids > 0 then
				node.children = {}
				for i, c in ipairs(kids) do
					if i > 200 then
						table.insert(node.children, { name = "... " .. (#kids - 200) .. " more" })
						break
					end
					table.insert(node.children, walk(c, depth + 1))
				end
			end
		elseif #kids > 0 then
			node.childCount = #kids
		end
		return node
	end
	return walk(root, 0)
end

function actions.get_properties(args)
	local inst = resolve(args.path)
	local out = {}
	for _, p in ipairs(COMMON_PROPS) do
		local ok, v = pcall(function()
			return inst[p]
		end)
		if ok then
			out[p] = encode(v)
		end
	end
	if inst:IsA("LuaSourceContainer") then
		out.Source = inst.Source
	end
	return out
end

local function buildNode(node, parent, errors)
	local inst = Instance.new(node.className)
	if node.name then
		inst.Name = node.name
	end
	for _, e in ipairs(applyProps(inst, node.properties)) do
		table.insert(errors, inst.Name .. "." .. e)
	end
	if node.source and inst:IsA("LuaSourceContainer") then
		inst.Source = node.source
	end
	for _, child in ipairs(node.children or {}) do
		buildNode(child, inst, errors)
	end
	inst.Parent = parent
	return inst
end

function actions.build(args)
	return recorded("Claude: build " .. (args.node.name or args.node.className), function()
		local parent = resolve(args.parent)
		if args.replaceExisting and args.node.name then
			local old = parent:FindFirstChild(args.node.name)
			if old then
				old:Destroy()
			end
		end
		local errors = {}
		local inst = buildNode(args.node, parent, errors)
		Selection:Set({ inst })
		return { created = pathOf(inst), propertyErrors = errors }
	end)
end

function actions.set_properties(args)
	return recorded("Claude: set properties", function()
		local inst = resolve(args.path)
		return { path = pathOf(inst), errors = applyProps(inst, args.properties) }
	end)
end

function actions.write_script(args)
	return recorded("Claude: write " .. args.name, function()
		local parent = resolve(args.parent)
		local s = parent:FindFirstChild(args.name)
		if s and s.ClassName ~= args.className then
			s:Destroy()
			s = nil
		end
		if not s then
			s = Instance.new(args.className)
			s.Name = args.name
			s.Parent = parent
		end
		s.Source = args.source
		return { path = pathOf(s), className = s.ClassName }
	end)
end

function actions.delete(args)
	return recorded("Claude: delete", function()
		local inst = resolve(args.path)
		local p = pathOf(inst)
		inst:Destroy()
		return { deleted = p }
	end)
end

function actions.run_luau(args)
	return recorded("Claude: run Luau", function()
		local logs = {}
		local mod = Instance.new("ModuleScript")
		mod.Name = "ClaudeRun"
		mod.Source = "return function(print, warn)\n" .. args.code .. "\nend"
		local ok, fn = pcall(require, mod)
		mod:Destroy()
		if not ok then
			error("Compile error: " .. tostring(fn), 0)
		end
		local function cap(prefix)
			return function(...)
				local parts = {}
				for i = 1, select("#", ...) do
					parts[i] = tostring((select(i, ...)))
				end
				table.insert(logs, prefix .. table.concat(parts, " "))
			end
		end
		local r = table.pack(pcall(fn, cap(""), cap("[warn] ")))
		if not r[1] then
			error(tostring(r[2]) .. "\nOutput:\n" .. table.concat(logs, "\n"), 0)
		end
		local returned = {}
		for i = 2, r.n do
			returned[i - 1] = encode(r[i])
		end
		return { output = logs, returned = returned }
	end)
end

---------------------------------------------------------------- loop
local function post(payload)
	pcall(function()
		HttpService:PostAsync(BASE .. "/result", HttpService:JSONEncode(payload), Enum.HttpContentType.ApplicationJson)
	end)
end

local function handle(cmd)
	local fn = actions[cmd.action]
	if not fn then
		post({ id = cmd.id, ok = false, error = "Unknown action " .. tostring(cmd.action) })
		return
	end
	local ok, res = pcall(fn, cmd.args or {})
	if ok then
		post({ id = cmd.id, ok = true, result = res })
	else
		post({ id = cmd.id, ok = false, error = tostring(res) })
	end
end

local function loop()
	local failures = 0
	while connected do
		local ok, body = pcall(function()
			return HttpService:GetAsync(BASE .. "/poll", true)
		end)
		if ok then
			failures = 0
			local data = HttpService:JSONDecode(body)
			for _, cmd in ipairs(data.commands or {}) do
				task.spawn(handle, cmd)
			end
		else
			failures += 1
			if failures == 1 then
				warn("[RobloxForgeMCP] Can't reach MCP server on port " .. PORT .. ". Is Claude Code running? Retrying...")
			end
			task.wait(math.min(5, failures))
		end
	end
end

button.Click:Connect(function()
	connected = not connected
	button:SetActive(connected)
	if connected then
		print("[RobloxForgeMCP] Connecting to Claude Code on port " .. PORT)
		task.spawn(loop)
	else
		print("[RobloxForgeMCP] Disconnected")
	end
end)
