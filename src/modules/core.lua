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
	-- Thinking: the token budget and goal decisions. Off = no budget, no goal choice.
	thinking = true,
	-- Replay speed multiplier (1, 2 or 4). Scales how fast a replay plays back.
	speed = 1,
	-- Raycasts used for vision. Clamped to Core.RAYS_MAX and to the perf tier cap.
	rays = 5,
	-- Curious clones spawned at once, and each clone slot's behavior (explore, reach, cautious).
	clones = 1,
	cloneBehaviors = { "explore" },
	keys = { observe = "G", ghost = "H", clone = "K", reclaim = "F", gui = "J" },
	-- The first-run card on Home. Dismissed once; stays dismissed.
	introSeen = false,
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

-- Hard limits for user settings (also the typed-input limits in the UI).
Core.RAYS_MAX = 20
Core.CLONES_MAX = 8
Core.SPEEDS = { 1, 2, 4 }

function Core.thinking()
	return Core.Settings.thinking ~= false
end

function Core.tokensSpend(n)
	local T = Core.Tokens
	if not Core.thinking() then
		return true -- thinking off: recording is not budgeted
	end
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

-- ============================================================
-- GUI buttons: find, identify, and press any button the game shows.
-- A button is identified by its path from PlayerGui ("Shop/Main/Buy"),
-- so the same button can be found again in a later session.
-- ============================================================

local OWN_GUI = "AdaptivityAIGUI"

-- True when the instance sits inside this script's own panel.
function Core.isOwnGui(inst)
	local cur = inst
	while cur do
		if cur.Name == OWN_GUI then
			return true
		end
		cur = cur.Parent
	end
	return false
end

-- "Shop/Main/Buy" from PlayerGui down to the instance.
function Core.instPath(inst)
	local parts = {}
	local cur = inst
	while cur and cur ~= Core.PlayerGui do
		table.insert(parts, 1, cur.Name)
		cur = cur.Parent
	end
	return table.concat(parts, "/")
end

-- The button at the path, or nil. Only buttons are returned.
function Core.findButton(path)
	if type(path) ~= "string" or path == "" then
		return nil
	end
	local cur = Core.PlayerGui
	for seg in string.gmatch(path, "[^/]+") do
		cur = cur and cur:FindFirstChild(seg)
	end
	if cur and (cur:IsA("TextButton") or cur:IsA("ImageButton")) then
		return cur
	end
	return nil
end

-- The topmost visible game button under a screen point, ignoring this panel.
function Core.guiButtonAt(x, y)
	local ok, list = pcall(function()
		return Core.PlayerGui:GetGuiObjectsAtPosition(x, y)
	end)
	if not ok or type(list) ~= "table" then
		return nil
	end
	for _, g in ipairs(list) do
		if (g:IsA("TextButton") or g:IsA("ImageButton")) and g.Visible and not Core.isOwnGui(g) then
			return g
		end
	end
	return nil
end

-- Press a button the way a player would. Prefers the executor's firesignal,
-- which runs the game's own click handlers. Falls back to a real mouse click
-- at the button's centre when firesignal is not available.
function Core.pressButton(btn)
	if not btn then
		return false
	end
	if type(firesignal) == "function" then
		local fired = false
		for _, name in ipairs({ "MouseButton1Click", "Activated" }) do
			local ok, sig = pcall(function()
				return btn[name]
			end)
			if ok and sig and pcall(firesignal, sig) then
				fired = true
			end
		end
		if fired then
			return true
		end
	end
	local ok = pcall(function()
		local vim = game:GetService("VirtualInputManager")
		local x = btn.AbsolutePosition.X + btn.AbsoluteSize.X / 2
		local y = btn.AbsolutePosition.Y + btn.AbsoluteSize.Y / 2
		vim:SendMouseButtonEvent(x, y, 0, true, game, 0)
		task.spawn(function()
			task.wait(0.05)
			vim:SendMouseButtonEvent(x, y, 0, false, game, 0)
		end)
	end)
	return ok
end

-- Snapshot of what the player can see: path -> text ("" for non-text objects).
-- Capped so one snapshot stays cheap even in very large UIs.
function Core.guiSnapshot()
	local snap, n = {}, 0
	local ok, list = pcall(function()
		return Core.PlayerGui:GetDescendants()
	end)
	if not ok or type(list) ~= "table" then
		return snap
	end
	for _, g in ipairs(list) do
		if n >= 400 then
			break
		end
		if g:IsA("GuiObject") and g.Visible and not Core.isOwnGui(g) then
			n += 1
			local text = ""
			if g:IsA("TextLabel") or g:IsA("TextButton") then
				text = g.Text or ""
			end
			snap[Core.instPath(g)] = text
		end
	end
	return snap
end

-- What changed between two snapshots: panels that opened or closed, and text that changed.
function Core.guiDiff(before, after)
	local d = { opened = {}, closed = {}, changed = {} }
	for p, t in pairs(after) do
		local was = before[p]
		if was == nil then
			table.insert(d.opened, p)
		elseif was ~= t and t ~= "" then
			table.insert(d.changed, p .. " -> " .. t)
		end
	end
	for p in pairs(before) do
		if after[p] == nil then
			table.insert(d.closed, p)
		end
	end
	table.sort(d.opened)
	table.sort(d.closed)
	table.sort(d.changed)
	return d
end

-- Numeric leaderstats (coins, XP, ...): name -> value. Most games show progress here.
function Core.statSnapshot()
	local out = {}
	local ls = Core.LocalPlayer:FindFirstChild("leaderstats")
	if not ls then
		return out
	end
	for _, v in ipairs(ls:GetChildren()) do
		if v:IsA("IntValue") or v:IsA("NumberValue") then
			out[v.Name] = v.Value
		end
	end
	return out
end

-- Press and release a keyboard key. Uses the executor's VirtualInputManager.
function Core.pressKey(name)
	return pcall(function()
		local vim = game:GetService("VirtualInputManager")
		local code = Enum.KeyCode[name]
		vim:SendKeyEvent(true, code, false, game)
		task.spawn(function()
			task.wait(0.05)
			vim:SendKeyEvent(false, code, false, game)
		end)
	end)
end

-- "Workspace/Coins/Coin1" from the game root down to the instance.
function Core.worldPath(inst)
	local parts = {}
	local cur = inst
	while cur and cur ~= game do
		table.insert(parts, 1, cur.Name)
		cur = cur.Parent
	end
	return table.concat(parts, "/")
end

-- The world instance at a path made by worldPath, or nil if it is gone.
function Core.findWorld(path)
	local segs = {}
	for seg in string.gmatch(path or "", "[^/]+") do
		table.insert(segs, seg)
	end
	if #segs == 0 then
		return nil
	end
	local cur = workspace
	for i, seg in ipairs(segs) do
		if not (i == 1 and seg == "Workspace") then
			cur = cur and cur:FindFirstChild(seg)
		end
	end
	if cur == workspace then
		return nil
	end
	return cur
end

-- Enemies: a Model with a Humanoid and a root part, not our character and not
-- another player's character. The list is cached: rebuilt at most every
-- FOE_REFRESH seconds, or sooner when the world changes (DescendantAdded/Removing).
-- Scanning GetDescendants every frame is the slow pattern this avoids.
local FOE_REFRESH = 0.5
Core.foeCache = { list = {}, at = -math.huge }
Core.foesDirty = true

local function refreshFoes()
	local now = os.clock()
	if not Core.foesDirty and now - Core.foeCache.at < FOE_REFRESH then
		return Core.foeCache.list
	end
	local me = Core.LocalPlayer.Character
	local players = {}
	for _, pl in ipairs(Core.Players:GetPlayers()) do
		if pl.Character then
			players[pl.Character] = true
		end
	end
	local list = {}
	for _, d in ipairs(workspace:GetDescendants()) do
		if d:IsA("Humanoid") then
			local m = d.Parent
			if m and m ~= me and not players[m] then
				table.insert(list, d)
			end
		end
	end
	Core.foeCache = { list = list, at = now }
	Core.foesDirty = false
	return list
end

pcall(function()
	workspace.DescendantAdded:Connect(function()
		Core.foesDirty = true
	end)
	workspace.DescendantRemoving:Connect(function()
		Core.foesDirty = true
	end)
end)

-- The nearest living enemy within maxDist. Returns distance, model, humanoid, root part.
function Core.nearestEnemy(maxDist)
	local _, myHrp = Core.char()
	if not myHrp then
		return nil
	end
	local bestD, bestModel, bestHum, bestHrp = nil, nil, nil, nil
	for _, d in ipairs(refreshFoes()) do
		if d.Health > 0 then
			local m = d.Parent
			local hrp = m and m:FindFirstChild("HumanoidRootPart")
			if hrp then
				local dist = (hrp.Position - myHrp.Position).Magnitude
				if dist <= maxDist and (bestD == nil or dist < bestD) then
					bestD, bestModel, bestHum, bestHrp = dist, m, d, hrp
				end
			end
		end
	end
	return bestD, bestModel, bestHum, bestHrp
end

return Core
