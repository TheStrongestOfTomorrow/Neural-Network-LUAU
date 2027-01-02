-- Minimal Roblox environment for running AdaptivityAI headlessly.
local function enumProxy()
	local root = {}
	return setmetatable(root, { __index = function(t, k)
		local sub = setmetatable({}, { __index = function(_, k2) return k .. "." .. k2 end })
		rawset(t, k, sub)
		return sub
	end })
end
Enum = enumProxy()

math.clamp = function(x, a, b) return math.min(math.max(x, a), b) end
tick = function() return os.time() end
collectgarbage = collectgarbage

-- Vector3 / CFrame / UDim / Color3 (values only)
local V3 = {}
V3.__index = V3
V3.__sub = function(a, b) return setmetatable({X=a.X-b.X, Y=a.Y-b.Y, Z=a.Z-b.Z}, V3) end
V3.__add = function(a, b) return setmetatable({X=a.X+b.X, Y=a.Y+b.Y, Z=a.Z+b.Z}, V3) end
V3.__mul = function(a, n) return setmetatable({X=a.X*n, Y=a.Y*n, Z=a.Z*n}, V3) end
V3.__index = function(t, k)
	if k == "Magnitude" then return math.sqrt(t.X*t.X + t.Y*t.Y + t.Z*t.Z) end
	return rawget(V3, k)
end
Vector3 = { new = function(x, y, z) return setmetatable({X=x or 0, Y=y or 0, Z=z or 0}, V3) end }
Vector3.zero = Vector3.new(0, 0, 0)
local CF = {}
CF.__index = CF
CF.__mul = function(a, b) -- a CFrame times anything keeps the left side's position
	return setmetatable({ Position = a.Position, LookVector = a.LookVector, X = a.X, Y = a.Y, Z = a.Z }, CF)
end
CFrame = { new = function(x, y, z)
	if type(x) == "table" then -- CFrame.new(Vector3)
		x, y, z = x.X, x.Y, x.Z
	end
	return setmetatable({ X=x or 0, Y=y or 0, Z=z or 0, Position = Vector3.new(x or 0, y or 0, z or 0), LookVector = Vector3.new(0, 0, -1) }, CF)
end,
	Angles = function() return {} end }
UDim = { new = function(s, o) return { Scale = s or 0, Offset = o or 0 } end }
UDim2 = { new = function(xs, xo, ys, yo)
	return { X = { Scale = xs or 0, Offset = xo or 0 }, Y = { Scale = ys or 0, Offset = yo or 0 } }
end }
UDim2.fromOffset = function(x, y) return UDim2.new(0, x, 0, y) end
Color3 = { fromRGB = function(r, g, b) return { r, g, b } end,
	new = function(r, g, b) return { r or 0, g or 0, b or 0 } end }
RaycastParams = { new = function() return {} end }

-- Instances: properties stored, children tracked, methods no-ops.
local GUI = { ScreenGui=1, Frame=1, TextButton=1, TextLabel=1, ScrollingFrame=1, UICorner=1,
	UIListLayout=1, UIGridLayout=1, UIPadding=1 }
local Inst = {}
Inst.__index = function(t, k)
	local props = rawget(t, "_props")
	if props[k] ~= nil then return props[k] end
	if k == "Parent" then return rawget(t, "_parent") end
	if k == "Connect" then return function(self, fn) return { Disconnect = function() end, fn = fn } end end
	if k == "Disconnect" or k == "Destroy" then
		return function(self)
			if k == "Destroy" then
				local p = rawget(self, "_parent")
				if p then
					for i, c in ipairs(rawget(p, "_children")) do
						if c == self then table.remove(rawget(p, "_children"), i) break end
					end
				end
				rawset(self, "_parent", nil)
			end
		end
	end
	if k == "CFrame" and rawget(t, "ClassName") == "Part" then
		-- A part's CFrame: a position and a look direction (facing +Z).
		local pos = props.Position or Vector3.zero
		return { Position = pos, LookVector = Vector3.new(0, 0, -1), X = pos.X, Y = pos.Y, Z = pos.Z }
	end
	if k == "PivotTo" then
		-- Moves a model's root part (logic stand-in for the real pivot).
		return function(self, cf)
			for _, c in ipairs(rawget(self, "_children")) do
				if c.Name == "HumanoidRootPart" then c.Position = cf.Position end
			end
		end
	end
	if k == "MoveTo" then
		-- Default humanoid MoveTo teleports the character's root (logic stand-in, not physics).
		return function(self, pos)
			local model = rawget(self, "_parent")
			if model then
				for _, c in ipairs(rawget(model, "_children")) do
					if c.Name == "HumanoidRootPart" then c.Position = pos end
				end
			end
		end
	end
	if k == "Clone" then
		-- Deep copy of properties and children (enough for the clone tests).
		return function(self)
			local c = Instance_new(rawget(self, "ClassName"))
			for pk, pv in pairs(rawget(self, "_props")) do
				c._props[pk] = pv
			end
			for _, child in ipairs(rawget(self, "_children")) do
				child:Clone().Parent = c
			end
			return c
		end
	end
	if k == "GetChildren" then
		return function(self) local o = {} for _, c in ipairs(rawget(self, "_children")) do o[#o+1] = c end return o end
	end
	if k == "GetDescendants" then
		return function(self)
			local o = {}
			local function walk(node)
				for _, c in ipairs(rawget(node, "_children")) do
					o[#o+1] = c
					walk(c)
				end
			end
			walk(self)
			return o
		end
	end
	if k == "GetGuiObjectsAtPosition" then
		-- Tests set __guiHits to the objects under the pointer (topmost first).
		return function() return __guiHits or {} end
	end
	if k == "IsA" then
		return function(self, cls)
			if cls == "GuiObject" then return GUI[self.ClassName] ~= nil end
			return self.ClassName == cls
		end
	end
	if k == "FindFirstChild" then
		return function(self, name)
			for _, c in ipairs(rawget(self, "_children")) do
				if c.Name == name then return c end
			end
			return nil
		end
	end
	if k == "FindFirstChildOfClass" or k == "FindFirstChildWhichIsA" then
		return function(self, cls)
			for _, c in ipairs(rawget(self, "_children")) do
				if c.ClassName == cls then return c end
			end
			return nil
		end
	end
	if k == "WaitForChild" then return function(self) return self end end
	if k == "GetPlayers" then return function() return {} end end
	if k == "Activated" then
		-- Tests fire tool swings through __activatedFns[tool]().
		return { name = k, owner = t, Connect = function(self, fn)
			__activatedFns = __activatedFns or {}
			__activatedFns[self.owner] = fn
			return { Disconnect = function() end }
		end }
	end
	if k == "Touched" then
		-- Tests fire touches through __touchFns[part](other).
		return { owner = t, Connect = function(self, fn)
			__touchFns = __touchFns or {}
			__touchFns[self.owner] = fn
			return { Disconnect = function() end }
		end }
	end
	if type(k) == "string" and (k:match("Click$") or k:match("Activated$") or k:match("Added$") or k:match("Removing$") or k:match("FocusLost$") or k:match("Began$") or k:match("Ended$")
		or k:match("Changed$") or k:match("Triggered$") or k:match("Chatted$")) then
		return { name = k, owner = t, Connect = function(self, fn)
			if k:match("^Descendant") then
				-- Tests fire these through __fireDescendant(owner, signalName, child).
				__signals = __signals or {}
				__signals[t] = __signals[t] or {}
				__signals[t][k] = __signals[t][k] or {}
				table.insert(__signals[t][k], fn)
			end
			return { Disconnect = function() end, fn = fn }
		end }
	end
	return nil
end
function __fireDescendant(owner, signal, child)
	for _, fn in ipairs((__signals and __signals[owner] and __signals[owner][signal]) or {}) do
		fn(child)
	end
end
Inst.__newindex = function(t, k, v)
	if k == "Parent" then
		local old = rawget(t, "_parent")
		if old and old ~= v then
			for i, c in ipairs(rawget(old, "_children")) do if c == t then table.remove(rawget(old, "_children"), i) break end end
		end
		rawset(t, "_parent", v)
		if v and type(v) == "table" and rawget(v, "_children") then table.insert(rawget(v, "_children"), t) end
	else
		rawget(t, "_props")[k] = v
	end
end
function Instance_new(cls, parent)
	local o = setmetatable({ ClassName = cls, _props = {}, _children = {} }, Inst)
	if parent then o.Parent = parent end
	return o
end
Instance = { new = Instance_new }

-- Services
local function makeService(name, extra)
	local s = setmetatable({ _props = {}, _children = {}, ClassName = name }, Inst)
	for k, v in pairs(extra or {}) do s._props[k] = v end
	return s
end
local localPlayer = makeService("Player", { UserId = 1, Name = "Tester" })
localPlayer._props.Character = nil
Players = makeService("Players", { LocalPlayer = localPlayer })
UserInput = makeService("UserInputService", { TouchEnabled = false, KeyboardEnabled = true })
UserInput.GetMouseLocation = function(self) return { X = 0, Y = 0 } end
UserInput.InputBegan = { Connect = function(self, fn)
	__inputBegan = __inputBegan or {}
	table.insert(__inputBegan, fn)
	return { Disconnect = function() end }
end }
local heartbeat = { Connect = function(self, fn) __heartbeat = fn return { Disconnect = function() end } end }
RunService = makeService("RunService", { Heartbeat = heartbeat })
local json = {}
HttpService = makeService("HttpService", {})
HttpService.JSONEncode = function(self, v) return __py_jsonenc(v) end
HttpService.JSONDecode = function(self, s) return __py_jsondec(s) end
HttpService.GenerateGUID = function(self) return __py_guid() end
MarketplaceService = makeService("MarketplaceService")
MarketplaceService.GetProductInfo = function(self, id) return { Name = "Test Game" } end
__activated = 0
local vim = makeService("VirtualInputManager")
vim.SendKeyEvent = function(self, down, code) table.insert(__keys, { down = down, code = code }) end
vim.SendMouseButtonEvent = function() end
local services = {
	VirtualInputManager = vim,
	Players = Players, RunService = RunService, UserInputService = UserInput,
	TweenService = makeService("TweenService"), HttpService = HttpService,
	PathfindingService = makeService("PathfindingService"), MarketplaceService = MarketplaceService,
	ReplicatedStorage = makeService("ReplicatedStorage"),
}
game = { PlaceId = 111, GetService = function(self, n) return services[n] end }
workspace = makeService("Workspace", { Name = "Workspace" })
workspace.Raycast = function() return nil end
Players.GetPlayers = function() return {} end

-- Task library
task = {
	delay = function(t, fn) __delayed = __delayed or {}; table.insert(__delayed, fn) end,
	wait = function() end,
	spawn = function(fn) fn() end,
}

-- Executor file API (backed by real files in the harness workspace)
readfile = __py_readfile
writefile = __py_writefile
isfile = __py_isfile
isfolder = __py_isfolder
makefolder = __py_makefolder
delfile = __py_delfile
listfiles = __py_listfiles
hookfunction = nil
gcinfo = nil
__fired = {}
__keys = {}
firesignal = function(sig)
	table.insert(__fired, { name = sig.name, owner = sig.owner })
end
