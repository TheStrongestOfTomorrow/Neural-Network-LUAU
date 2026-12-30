-- ui.lua
-- Draggable, resizable panel with live stats and controls. Light/dark themes.
-- The panel is rebuilt on theme change; all input connections are tracked
-- and disconnected on rebuild so nothing leaks.

local Core = require(script.Parent.core)
local Theme = require(script.Parent.theme)
local Brain = require(script.Parent.brain)
local Insight = require(script.Parent.insight)
local Observer = require(script.Parent.observer)
local Clone = require(script.Parent.clone)
local Ghost = require(script.Parent.ghost)
local Perf = require(script.Parent.perf)

local UI = { visible = true, screen = nil, frame = nil, mini = nil, labels = {}, buttons = {}, conns = {} }
local T = Core.Tokens
local AI = Core.AI

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do
		o[k] = v
	end
	if parent then
		o.Parent = parent
	end
	return o
end

local function corner(parent)
	return new("UICorner", {}, parent)
end

local function track(conn)
	table.insert(UI.conns, conn)
	return conn
end

local function button(parent, text, pos, size, color)
	local b = new("TextButton", {
		Text = text,
		Position = pos,
		Size = size,
		BackgroundColor3 = color or Theme.c.acc,
		TextColor3 = Theme.c.txt,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		BorderSizePixel = 0,
	}, parent)
	corner(b)
	return b
end

local function label(parent, text, pos, size, color, textSize, font)
	return new("TextLabel", {
		Text = text,
		Position = pos,
		Size = size,
		BackgroundTransparency = 1,
		TextColor3 = color or Theme.c.txt,
		TextSize = textSize or 11,
		Font = font or Enum.Font.Gotham,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, parent)
end

local function isPress(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end

local function isMove(i)
	return i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch
end

local function draggable(handle, target)
	local active, startInput, startPos = false, nil, nil
	track(handle.InputBegan:Connect(function(i)
		if isPress(i) then
			active = true
			startInput = i.Position
			startPos = target.Position
		end
	end))
	track(handle.InputEnded:Connect(function(i)
		if isPress(i) then
			active = false
		end
	end))
	track(Core.UserInput.InputChanged:Connect(function(i)
		if not active or not isMove(i) then
			return
		end
		local d = i.Position - startInput
		target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
	end))
end

local function resizable(handle, target)
	local active, startInput, startSize = false, nil, nil
	track(handle.InputBegan:Connect(function(i)
		if isPress(i) then
			active = true
			startInput = i.Position
			startSize = target.AbsoluteSize
		end
	end))
	track(handle.InputEnded:Connect(function(i)
		if isPress(i) then
			active = false
		end
	end))
	track(Core.UserInput.InputChanged:Connect(function(i)
		if not active or not isMove(i) then
			return
		end
		local d = i.Position - startInput
		local w = math.clamp(startSize.X + d.X, 300, 650)
		local h = math.clamp(startSize.Y + d.Y, 200, 520)
		target.Size = UDim2.new(0, w, 0, h)
	end))
end

function UI.toast(msg)
	if not UI.screen then
		print("[AdaptivityAI] " .. tostring(msg))
		return
	end
	local t = new("TextLabel", {
		Text = tostring(msg),
		Size = UDim2.new(0, 260, 0, 26),
		Position = UDim2.new(0.5, -130, 0, 52),
		BackgroundColor3 = Theme.c.panel,
		TextColor3 = Theme.c.txt,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		ZIndex = 90,
	}, UI.screen)
	corner(t)
	task.delay(2.2, function()
		if t.Parent then
			t:Destroy()
		end
	end)
end

function UI.toggle()
	UI.visible = not UI.visible
	if UI.frame then
		UI.frame.Visible = UI.visible
	end
	if UI.mini then
		UI.mini.Visible = not UI.visible
	end
end

function UI.build()
	-- Apply the saved theme before anything is drawn.
	Theme.set(Core.Brain.cfg.theme == "dark")
	for _, c in ipairs(UI.conns) do
		c:Disconnect()
	end
	UI.conns = {}
	if UI.screen then
		UI.screen:Destroy()
	end

	local sg = new("ScreenGui", { Name = "AdaptivityAIGUI", ResetOnSpawn = false }, Core.PlayerGui)
	UI.screen = sg

	local mini = button(sg, "🧠", UDim2.new(0, 10, 0.4, 0), UDim2.new(0, 42, 0, 42))
	track(mini.MouseButton1Click:Connect(UI.toggle))
	mini.Visible = not UI.visible
	UI.mini = mini

	local f = new("Frame", {
		Size = UDim2.new(0, 460, 0, 330),
		Position = UDim2.new(0, 10, 0.1, 0),
		BackgroundColor3 = Theme.c.bg,
		Visible = UI.visible,
		ClipsDescendants = true,
	}, sg)
	corner(f)
	UI.frame = f

	local bar = new("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = Theme.c.panel }, f)
	label(bar, "🧠 AdaptivityAI V1", UDim2.new(0.7, 0, 1, 0), UDim2.new(0, 8, 0, 0), Theme.c.txt, 12, Enum.Font.GothamBold)
	local close = button(bar, "✕", UDim2.new(1, -32, 0, 2), UDim2.new(0, 26, 0, 26), Theme.c.err)
	track(close.MouseButton1Click:Connect(UI.toggle))
	draggable(bar, f)

	local grip = button(f, "", UDim2.new(1, -16, 1, -16), UDim2.new(0, 16, 0, 16))
	resizable(grip, f)

	local body = new("ScrollingFrame", {
		Size = UDim2.new(1, -8, 1, -38),
		Position = UDim2.new(0, 4, 0, 34),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		CanvasSize = UDim2.new(0, 0, 0, 420),
	}, f)

	local L = {}
	local y = 0
	local function row(key, text, color, h, size)
		L[key] = label(body, text, UDim2.new(0, 4, 0, y), UDim2.new(1, -8, 0, h or 16), color, size)
		y += (h or 16) + 2
	end
	row("mode", "🧠 IDLE", Theme.c.acc, 20, 14)
	row("game", "Game: ...", Theme.c.dim, 14, 10)
	row("stats", "Sessions 0 · Actions 0", Theme.c.txt)
	row("tok", "🪙 0/0", Theme.c.warn)
	row("conf", "Move 0% · UI 0% · Seq 0%", Theme.c.ok)
	row("goal", "Goal: explore · Urgency 0%", Theme.c.dim)
	row("perf", "Perf tier · FPS", Theme.c.dim)
	y += 6

	local bObs = button(body, "👁 Observer", UDim2.new(0, 4, 0, y), UDim2.new(0.5, -6, 0, 26), Theme.c.ok)
	local bGhost = button(body, "👻 Ghost", UDim2.new(0.5, 2, 0, y), UDim2.new(0.5, -6, 0, 26))
	y += 30
	local bClone = button(body, "🫥 Clone (curious)", UDim2.new(0, 4, 0, y), UDim2.new(0.5, -6, 0, 26))
	local bLend = button(body, "🤖 Lend", UDim2.new(0.5, 2, 0, y), UDim2.new(0.5, -6, 0, 26), Theme.c.warn)
	y += 30
	local bSave = button(body, "💾 Save", UDim2.new(0, 4, 0, y), UDim2.new(0.5, -6, 0, 26), Theme.c.brd)
	local bTheme = button(body, "🌙 Theme", UDim2.new(0.5, 2, 0, y), UDim2.new(0.5, -6, 0, 26), Theme.c.brd)
	y += 30
	body.CanvasSize = UDim2.new(0, 0, 0, y + 10)

	UI.labels = L
	UI.buttons = { observer = bObs, ghost = bGhost, clone = bClone, lend = bLend }

	track(bObs.MouseButton1Click:Connect(function()
		Observer.toggle()
		UI.refresh()
	end))
	track(bGhost.MouseButton1Click:Connect(function()
		Ghost.toggle("ghost")
		UI.refresh()
	end))
	track(bClone.MouseButton1Click:Connect(function()
		Clone.toggle()
		UI.refresh()
	end))
	track(bLend.MouseButton1Click:Connect(function()
		Ghost.toggle("lend")
		UI.refresh()
	end))
	track(bSave.MouseButton1Click:Connect(function()
		Brain.save()
		UI.toast("💾 Saved")
	end))
	track(bTheme.MouseButton1Click:Connect(function()
		local dark = not Theme.isDark
		Theme.set(dark)
		Core.Brain.cfg.theme = dark and "dark" or "light"
		UI.build()
		UI.refresh()
	end))

	UI.refresh()
end

function UI.refresh()
	if not UI.screen or not UI.labels.mode then
		return
	end
	local L, B = UI.labels, UI.buttons
	local pl = Brain.ensurePlace()
	local mode = AI.mode
	if Clone.active then
		mode = "clone"
	end
	L.mode.Text = string.upper(mode) .. (AI.paused and "  ⏸ PAUSED" or "")
	L.game.Text = "Game: " .. tostring(pl.name)
	L.stats.Text = string.format("Sessions %d · Actions %d", #pl.sess, pl.totalActions or 0)
	L.tok.Text = string.format("🪙 %d/%d", math.floor(T.cur), T.max)
	L.conf.Text = string.format(
		"Move %d%% · UI %d%% · Seq %d%%",
		math.floor(pl.conf.move),
		math.floor(pl.conf.ui),
		math.floor(pl.conf.seq)
	)
	L.goal.Text = string.format("Goal: %s · Urgency %d%%", Insight.goal, math.floor(Insight.urgency))
	L.perf.Text = string.format("Perf tier %d · FPS %d · Mem %.0fMB", Perf.tier, math.floor(Perf.fps), Core.memMB())
	B.observer.Text = Observer.active and "⏹ Stop Observer" or "👁 Observer"
	B.ghost.Text = AI.mode == "ghost" and "⏹ Stop Ghost" or "👻 Ghost"
	B.clone.Text = Clone.active and "⏹ Stop Clone" or "🫥 Clone (curious)"
	B.lend.Text = AI.mode == "lend" and "🛑 Reclaim" or "🤖 Lend"
end

-- Route all toasts through the GUI once it exists.
Core.toast = UI.toast

return UI
