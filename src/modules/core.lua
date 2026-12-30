-- core.lua
-- Shared runtime state for AdaptivityAI. This is a leaf module: it requires
-- nothing else, so every other module can depend on it without cycles.

local Players = game:GetService("Players")
local UserInput = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")

local Core = {}

Core.VERSION = "1.0"
Core.Players = Players
Core.LocalPlayer = Players.LocalPlayer
Core.RunService = game:GetService("RunService")
Core.UserInput = UserInput
Core.TweenService = game:GetService("TweenService")
Core.HttpService = HttpService
Core.Pathfinding = game:GetService("PathfindingService")
Core.PlayerGui = Core.LocalPlayer:WaitForChild("PlayerGui")
Core.isMobile = UserInput.TouchEnabled and not UserInput.KeyboardEnabled

-- Token economy: every learning write costs tokens, regen is slow.
Core.Tokens = {
	cur = 0,
	max = 500,
	rate = 0.8,
	cost = { rec = 0.4, save = 5 },
}

-- Shared AI state read by every module and by the GUI.
Core.AI = { mode = "idle", learning = false, paused = false, persona = "Mirror" }

-- Recent action window (short-term memory used by goal inference).
Core.WM = {}

-- Global settings (survive every brain). Saved to AdaptivityAI/settings.json.
Core.Settings = {
	theme = "light",
	tokens = 500,
	keys = { observe = "G", ghost = "H", clone = "K", reclaim = "F", gui = "J" },
}

-- The active brain. Brain.lua owns this table; it is inactive until the user
-- loads or creates one. Nothing is learned or saved while inactive.
Core.Brain = {
	active = false,
	id = nil,
	name = "",
	placeId = tostring(game.PlaceId),
	placeName = "",
	created = 0,
	updated = 0,
	data = {},
}

-- Replaced by the UI module once the GUI exists. Until then, print.
Core.toast = function(msg)
	print("[AdaptivityAI] " .. tostring(msg))
end

function Core.tokensRegen(dt)
	local T = Core.Tokens
	T.cur = math.min(T.max, T.cur + T.rate * dt)
end

function Core.tokensSpend(n)
	local T = Core.Tokens
	if T.cur < n then
		return false
	end
	T.cur -= n
	return true
end

-- Memory in megabytes (collectgarbage("count") reports kilobytes).
function Core.memMB()
	local ok, kb = pcall(collectgarbage, "count")
	if ok and type(kb) == "number" then
		return kb / 1024
	end
	return 0
end

-- Plain split: no dependency on string.split (missing on some executors).
function Core.split(s, sep)
	local out, start = {}, 1
	while true do
		local i, j = string.find(s, sep, start, true)
		if not i then
			out[#out + 1] = string.sub(s, start)
			return out
		end
		out[#out + 1] = string.sub(s, start, i - 1)
		start = j + 1
	end
end

-- Current character, root part, humanoid (any may be nil).
function Core.char()
	local c = Core.LocalPlayer.Character
	if not c then
		return nil, nil, nil
	end
	return c, c:FindFirstChild("HumanoidRootPart"), c:FindFirstChildOfClass("Humanoid")
end

function Core.destroy(inst)
	if inst then
		pcall(function()
			inst:Destroy()
		end)
	end
end

function Core.newSession(kind)
	return { id = os.time(), type = kind, actions = {}, start = os.clock() }
end

-- Clone of the local character, styled as a translucent neon ghost.
function Core.makeGhost(name)
	local c = Core.LocalPlayer.Character
	if not c then
		return nil
	end
	local prevArchivable = c.Archivable
	c.Archivable = true
	local ok, g = pcall(function()
		return c:Clone()
	end)
	c.Archivable = prevArchivable
	if not ok or not g then
		return nil
	end
	g.Name = name
	for _, v in ipairs(g:GetDescendants()) do
		if v:IsA("Script") or v:IsA("LocalScript") then
			v:Destroy()
		end
	end
	for _, p in ipairs(g:GetDescendants()) do
		if p:IsA("BasePart") then
			p.Transparency = 0.55
			p.CanCollide = false
			p.Color = Color3.fromRGB(120, 170, 255)
			p.Material = Enum.Material.Neon
		end
	end
	local hrp, gr = c:FindFirstChild("HumanoidRootPart"), g:FindFirstChild("HumanoidRootPart")
	if hrp and gr then
		gr.CFrame = hrp.CFrame * CFrame.new(3, 0, 0)
	end
	g.Parent = workspace
	return g
end

-- Executor file API wrappers. Every call is safe on executors that lack them.
Core.Exec = {}

function Core.Exec.read(path)
	if readfile then
		local ok, data = pcall(readfile, path)
		if ok then
			return data
		end
	end
	return nil
end

function Core.Exec.write(path, data)
	if writefile then
		return (pcall(writefile, path, data))
	end
	return false
end

function Core.Exec.isFile(path)
	if isfile then
		local ok, r = pcall(isfile, path)
		return ok and r == true
	end
	return false
end

function Core.Exec.isDir(path)
	if isfolder then
		local ok, r = pcall(isfolder, path)
		return ok and r == true
	end
	return false
end

function Core.Exec.makeDir(path)
	if makefolder and not Core.Exec.isDir(path) then
		pcall(makefolder, path)
	end
end

function Core.Exec.delete(path)
	if delfile then
		if Core.Exec.isFile(path) then pcall(delfile, path) end
	elseif writefile then
		pcall(writefile, path, "")
	end
end

return Core
