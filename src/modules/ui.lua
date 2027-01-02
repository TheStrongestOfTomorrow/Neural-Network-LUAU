-- ui.lua
-- Panel with three tabs:
--   Home      live status, bars, and the main controls
--   Brains    every saved brain, with the game it belongs to; load / new / delete
--   Settings  theme, token cap, keybinds, unload
-- Draggable, resizable, light and dark. Rebuilt on theme change.

local Core = require(script.Parent.core)
local Theme = require(script.Parent.theme)
local Brain = require(script.Parent.brain)
local Insight = require(script.Parent.insight)
local Observer = require(script.Parent.observer)
local Clone = require(script.Parent.clone)
local Route = require(script.Parent.route)
local Ghost = require(script.Parent.ghost)
local Perf = require(script.Parent.perf)
local Optimize = require(script.Parent.optimize)
local Sense = require(script.Parent.sense)
local Layout = require(script.Parent.layout)

local UI = {
	visible = true,
	page = "home",
	screen = nil,
	frame = nil,
	mini = nil,
	subtitle = nil,
	tabs = {},
	pages = {},
	L = {},
	B = {},
	bars = {},
	conns = {},
	toasts = {},
	holder = nil,
	pending = nil,
}

local T = Core.Tokens
local AI = Core.AI
local order = 0

local function nextOrder()
	order += 1
	return order
end

-- ============================================================
-- Small helpers
-- ============================================================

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

local function corner(parent, r)
	return new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, parent)
end

local function track(conn)
	table.insert(UI.conns, conn)
	return conn
end

local function button(parent, text, size, color)
	size = size or UDim2.new(1, 0, 0, 28)
	local touch = Core.isMobile
	local b = new("TextButton", {
		Text = text,
		Size = touch and UDim2.new(size.X.Scale, size.X.Offset, size.Y.Scale, Layout.tapHeight(size.Y.Offset, true)) or size,
		BackgroundColor3 = color or Theme.c.acc,
		TextColor3 = Theme.c.txt,
		Font = Enum.Font.GothamBold,
		TextSize = touch and 12 or 11,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, parent)
	corner(b, 6)
	return b
end

local function label(parent, text, h, color, size, bold)
	return new("TextLabel", {
		Text = text,
		Size = UDim2.new(1, 0, 0, h),
		BackgroundTransparency = 1,
		TextColor3 = color or Theme.c.txt,
		TextSize = size or 11,
		Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		LayoutOrder = nextOrder(),
	}, parent)
end

local function pageFrame(parent, name)
	local sf = new("ScrollingFrame", {
		Name = name,
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		Visible = false,
	}, parent)
	new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, sf)
	new("UIPadding", {
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 8),
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 8),
	}, sf)
	return sf
end

local function isPress(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end

local function isMove(i)
	return i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch
end

-- Screen size in pixels. Falls back to a common size when no camera is ready yet.
local function viewport()
	local cam = workspace.CurrentCamera
	local v = cam and cam.ViewportSize
	if v and type(v.X) == "number" and type(v.Y) == "number" and v.X > 0 then
		return v.X, v.Y
	end
	return 1280, 720
end

-- Top-left of a GUI in pixels. Scale is resolved against the screen.
local function pixelPos(gui)
	local vw, vh = viewport()
	local p = gui.Position
	return p.X.Scale * vw + p.X.Offset, p.Y.Scale * vh + p.Y.Offset
end

-- Move a window, keeping it on screen. A press that never leaves its small
-- area counts as a tap (onTap). Release is read from the whole screen, so a
-- drag that ends off the handle still stops.
local function draggable(handle, target, onTap, onMoved)
	local active, startInput, startX, startY, moved = false, nil, 0, 0, false
	track(handle.InputBegan:Connect(function(i)
		if isPress(i) then
			active = true
			moved = false
			startInput = i.Position
			startX, startY = pixelPos(target)
		end
	end))
	track(Core.UserInput.InputEnded:Connect(function(i)
		if isPress(i) and active then
			active = false
			if not moved and onTap then
				onTap()
			elseif moved and onMoved then
				onMoved()
			end
		end
	end))
	track(Core.UserInput.InputChanged:Connect(function(i)
		if not active or not isMove(i) then
			return
		end
		local d = i.Position - startInput
		if not moved and Layout.isTap(d.X, d.Y) then
			return
		end
		moved = true
		local vw, vh = viewport()
		local x, y = Layout.clampPosition(startX + d.X, startY + d.Y, target.AbsoluteSize.X, target.AbsoluteSize.Y, vw, vh)
		target.Position = UDim2.fromOffset(x, y)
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
		local vw, vh = viewport()
		local w, h = Layout.fitSize(startSize.X + d.X, startSize.Y + d.Y, vw, vh, Layout.minWidth(Core.isMobile), Layout.MIN_H, 640, 560)
		target.Size = UDim2.fromOffset(w, h)
	end))
end

-- A labelled horizontal bar that fills from 0 to 100.
-- A rounded card with a small accent heading. Cards group related controls on a page.
local function card(page, title)
	local f = new("Frame", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Theme.c.panel,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, page)
	corner(f, 8)
	new("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		PaddingTop = UDim.new(0, 8),
		PaddingBottom = UDim.new(0, 10),
	}, f)
	new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, f)
	if title then
		new("TextLabel", {
			Text = title,
			Size = UDim2.new(1, 0, 0, 14),
			BackgroundTransparency = 1,
			TextColor3 = Theme.c.acc,
			TextSize = 10,
			Font = Enum.Font.GothamBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			LayoutOrder = 0,
		}, f)
	end
	return f
end

local function barRow(page, key, title, color)
	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(),
	}, page)
	new("TextLabel", {
		Text = title,
		Size = UDim2.new(0.24, 0, 1, 0),
		BackgroundTransparency = 1,
		TextColor3 = Theme.c.dim,
		TextSize = 10,
		Font = Enum.Font.Gotham,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, row)
	local bg = new("Frame", {
		Position = UDim2.new(0.26, 0, 0.2, 0),
		Size = UDim2.new(0.48, 0, 0.6, 0),
		BackgroundColor3 = Theme.c.brd,
		BorderSizePixel = 0,
	}, row)
	corner(bg, 4)
	local fill = new("Frame", {
		Size = UDim2.new(0, 0, 1, 0),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
	}, bg)
	corner(fill, 4)
	local txt = new("TextLabel", {
		Position = UDim2.new(0.76, 0, 0, 0),
		Size = UDim2.new(0.24, 0, 1, 0),
		BackgroundTransparency = 1,
		TextColor3 = Theme.c.txt,
		TextSize = 10,
		Font = Enum.Font.GothamBold,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "0%",
	}, row)
	UI.bars[key] = { fill = fill, txt = txt }
end

local function setBar(key, pct, text)
	local b = UI.bars[key]
	if not b then
		return
	end
	local p = math.clamp(pct, 0, 100)
	b.fill.Size = UDim2.new(p / 100, 0, 1, 0)
	b.txt.Text = text or (math.floor(p) .. "%")
end

local function modeColor(mode, active)
	if not active then
		return Theme.c.dim
	end
	if mode == "observing" then
		return Theme.c.ok
	end
	if mode == "ghost" or mode == "lend" then
		return Theme.c.acc
	end
	if mode == "clone" or mode == "curious_clone" then
		return Theme.c.warn
	end
	return Theme.c.txt
end

-- ============================================================
-- Toasts (stacked, never overlapping)
-- ============================================================

function UI.toast(msg)
	if not UI.screen then
		print("[AdaptivityAI] " .. tostring(msg))
		return
	end
	local t = new("TextLabel", {
		Text = tostring(msg),
		Size = UDim2.new(0, 330, 0, 26),
		Position = UDim2.new(0.5, -165, 0, 52 + #UI.toasts * 30),
		BackgroundColor3 = Theme.c.panel,
		TextColor3 = Theme.c.txt,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		ZIndex = 90,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, UI.screen)
	corner(t, 6)
	table.insert(UI.toasts, t)
	task.delay(2.4, function()
		for i, v in ipairs(UI.toasts) do
			if v == t then
				table.remove(UI.toasts, i)
				break
			end
		end
		Core.destroy(t)
		for i, v in ipairs(UI.toasts) do
			v.Position = UDim2.new(0.5, -165, 0, 52 + (i - 1) * 30)
		end
	end)
end

-- Fit the panel to the current screen and keep it on screen.
function UI.fit()
	local f = UI.frame
	if not f then
		return
	end
	local vw, vh = viewport()
	local w, h = Layout.fitSize(f.Size.X.Offset, f.Size.Y.Offset, vw, vh, Layout.minWidth(Core.isMobile), Layout.MIN_H, 640, 560)
	f.Size = UDim2.fromOffset(w, h)
	local px, py = pixelPos(f)
	local x, y = Layout.clampPosition(px, py, w, h, vw, vh)
	f.Position = UDim2.fromOffset(x, y)
end

-- Keep the 🧠 button on screen for the current screen size.
function UI.fitMini()
	local m = UI.mini
	if not m then
		return
	end
	local vw, vh = viewport()
	local px, py = pixelPos(m)
	local sz = m.AbsoluteSize
	local w = (sz and sz.X > 0) and sz.X or 42
	local h = (sz and sz.Y > 0) and sz.Y or 42
	local x, y = Layout.clampPosition(px, py, w, h, vw, vh)
	m.Position = UDim2.fromOffset(x, y)
	UI.miniPos = { x, y }
end

-- Put the 🧠 button and the panel back at their default spots.
function UI.resetLayout()
	UI.miniPos = nil
	UI.framePos = nil
	if UI.mini then
		UI.mini.Position = UDim2.new(0, 10, 0.4, 0)
	end
	if UI.frame then
		UI.frame.Size = UDim2.new(0, 480, 0, 400)
		UI.frame.Position = UDim2.new(0, 10, 0.1, 0)
	end
	UI.fit()
end

function UI.toggle()
	UI.visible = not UI.visible
	if UI.frame then
		UI.frame.Visible = UI.visible
		if UI.visible then
			UI.fit()
		end
	end
	if UI.mini then
		UI.mini.Visible = not UI.visible
	end
end

function UI.showPage(name)
	UI.page = name
	for k, p in pairs(UI.pages) do
		p.Visible = (k == name)
	end
	for k, t in pairs(UI.tabs) do
		t.BackgroundColor3 = (k == name) and Theme.c.acc or Theme.c.panel
		t.TextColor3 = (k == name) and Color3.new(1, 1, 1) or Theme.c.txt
	end
	if name == "brains" then
		UI.renderBrains()
	elseif name == "settings" then
		UI.renderSettings()
	elseif name == "tune" then
		UI.renderTune()
	end
end

-- ============================================================
-- Learning control (shared by every brain action)
-- ============================================================

function UI.stopLearning()
	Observer.stop()
	Clone.stop()
	Ghost.stop()
end

function UI.load(id)
	UI.stopLearning()
	local ok, err = Brain.activate(id)
	if ok then
		UI.toast("🧠 Loaded: " .. Core.Brain.name)
	else
		UI.toast("⚠️ " .. tostring(err))
	end
	UI.refresh()
	UI.renderBrains()
end

function UI.create()
	UI.stopLearning()
	Brain.create(nil)
	UI.toast("🧠 New brain for " .. Core.Brain.placeName)
	UI.refresh()
	UI.renderBrains()
end

function UI.delete(id)
	if Core.Brain.id == id then
		UI.stopLearning()
	end
	Brain.delete(id)
	UI.toast("🗑 Brain deleted")
	UI.refresh()
	UI.renderBrains()
end

-- Two taps to delete, so a stray tap cannot wipe a brain.
function UI.askDelete(id, btn)
	if UI.pending and UI.pending.id == id and os.clock() - UI.pending.t < 3 then
		UI.pending = nil
		UI.delete(id)
		return
	end
	UI.pending = { id = id, t = os.clock() }
	btn.Text = "Sure? Tap again"
	task.delay(3.1, function()
		if UI.pending and UI.pending.id == id then
			UI.pending = nil
		end
		if btn.Parent then
			btn.Text = "🗑 Delete"
		end
	end)
end

function UI.setCap(n)
	Core.Settings.tokens = math.clamp(n, 100, 2000)
	Core.Tokens.max = Core.Settings.tokens
	Core.Tokens.cur = math.min(Core.Tokens.cur, Core.Tokens.max)
	Brain.saveSettings()
	UI.renderSettings()
	UI.refresh()
end

function UI.toggleThinking()
	Core.Settings.thinking = not Core.thinking()
	Brain.saveSettings()
	UI.toast(Core.thinking() and "🧠 Thinking ON" or "⚡ Thinking OFF: fast, no budget or goal choices")
	UI.renderSettings()
	UI.refresh()
end

-- Step the replay speed through 1x, 2x, 4x.
function UI.cycleSpeed()
	local nextSpeed = Core.SPEEDS[1]
	for i, v in ipairs(Core.SPEEDS) do
		if v == Core.Settings.speed then
			nextSpeed = Core.SPEEDS[i % #Core.SPEEDS + 1]
		end
	end
	Core.Settings.speed = nextSpeed
	Brain.saveSettings()
	UI.renderSettings()
end

-- Typed or stepped ray count. Out-of-range input is refused with the limit.
function UI.setRays(text)
	local ok, info = Sense.Vision.setRays(text)
	if not ok then
		UI.toast("⚠️ " .. info)
	else
		local effective = Sense.Vision.rays()
		if effective < Core.Settings.rays then
			UI.toast(string.format("👁 Raycasts set to %d, but this device uses %d", Core.Settings.rays, effective))
		end
	end
	Brain.saveSettings()
	UI.renderSettings()
end

function UI.toggleTheme()
	Core.Settings.theme = Theme.isDark and "light" or "dark"
	Brain.saveSettings()
	UI.build()
end

-- ============================================================
-- Pages
-- ============================================================

local function buildHome(page)
	-- First-run card: says what the AI does, shown once until dismissed.
	if not Core.Settings.introSeen then
		local card = new("Frame", {
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.c.panel,
			BorderSizePixel = 0,
			LayoutOrder = nextOrder(),
		}, page)
		corner(card, 8)
		new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8) }, card)
		new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, card)
		new("TextLabel", {
			Text = "👋 How this works\n1. Load or create a brain (🧠 Brains).\n2. Observe (👁) while you play: it records what you do.\n3. Replay (👻 / 🤖) once confidence is high enough. Low confidence = train more.\nEverything is saved on this device. No internet, no keys.",
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			TextColor3 = Theme.c.txt,
			TextSize = 11,
			Font = Enum.Font.Gotham,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			LayoutOrder = 1,
		}, card)
		local gotIt = button(card, "Got it", UDim2.new(1, 0, 0, 26), Theme.c.ok)
		track(gotIt.MouseButton1Click:Connect(function()
			Core.Settings.introSeen = true
			Brain.saveSettings()
			card.Visible = false
		end))
	end

	local now = card(page, "NOW")
	UI.L.mode = label(now, "IDLE", 20, Theme.c.acc, 14, true)
	UI.L.goal = label(now, "", 14, Theme.c.dim, 10)
	UI.L.train = label(now, "", 30, Theme.c.warn, 10)
	UI.L.stats = label(now, "", 14, Theme.c.txt, 11)
	UI.L.perf = label(now, "", 14, Theme.c.dim, 10)

	local learning = card(page, "LEARNING")
	barRow(learning, "tok", "🪙 Tokens", Theme.c.warn)
	barRow(learning, "move", "🏃 Movement", Theme.c.ok)
	barRow(learning, "ui", "🖱 UI clicks", Theme.c.acc)
	barRow(learning, "seq", "🧩 Overall", Color3.fromRGB(160, 110, 255))

	local controls = card(page, "CONTROLS")
	local grid = new("Frame", {
		Size = UDim2.new(1, 0, 0, 110),
		BackgroundTransparency = 1,
		LayoutOrder = 1,
	}, controls)
	new("UIGridLayout", {
		CellSize = UDim2.new(0.5, -4, 0, 30),
		CellPadding = UDim2.new(0, 8, 0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)

	UI.B.observer = button(grid, "👁 Observe", nil, Theme.c.ok)
	UI.B.ghost = button(grid, "👻 Ghost replay", nil, Theme.c.acc)
	UI.B.clone = button(grid, "🫥 Clone (curious)", nil, Theme.c.acc)
	UI.B.route = button(grid, "📍 Set start", nil, Theme.c.warn)
	UI.B.lend = button(grid, "🤖 Lend", nil, Theme.c.warn)
	UI.B.save = button(grid, "💾 Save now", nil, Theme.c.brd)
	UI.B.pause = button(grid, "⏸ Pause", nil, Theme.c.brd)

	track(UI.B.observer.MouseButton1Click:Connect(function()
		Observer.toggle()
		UI.refresh()
	end))
	track(UI.B.ghost.MouseButton1Click:Connect(function()
		Ghost.toggle("ghost")
		UI.refresh()
	end))
	track(UI.B.clone.MouseButton1Click:Connect(function()
		Clone.toggle()
		UI.refresh()
	end))
	track(UI.B.route.MouseButton1Click:Connect(function()
		local ok, msg = Route.mark()
		UI.toast(ok and msg or ("⚠️ " .. msg))
		UI.refresh()
	end))
	track(UI.B.lend.MouseButton1Click:Connect(function()
		Ghost.toggle("lend")
		UI.refresh()
	end))
	track(UI.B.save.MouseButton1Click:Connect(function()
		if Brain.save(true) then
			UI.toast("💾 Saved " .. Core.Brain.name)
		else
			UI.toast("⚠️ Load a brain first (Brains tab)")
		end
	end))
	track(UI.B.pause.MouseButton1Click:Connect(function()
		AI.paused = not AI.paused
		UI.toast(AI.paused and "⏸ Paused" or "▶ Resumed")
		UI.refresh()
	end))

	label(page, "Keys: G observe · H ghost · K clone · F reclaim · J panel", 16, Theme.c.dim, 10)
end

local function buildBrains(page)
	local makeCard = card(page, "NEW")
	local newBtn = button(makeCard, "", UDim2.new(1, 0, 0, 30), Theme.c.ok)
	newBtn.Text = "＋ New brain for " .. Brain.placeName()
	track(newBtn.MouseButton1Click:Connect(UI.create))

	local saved = card(page, "SAVED BRAINS")
	label(
		saved,
		"Every brain is kept. Nothing loads by itself: tap Load on the one you want. A game can have many brains.",
		30,
		Theme.c.dim,
		10
	)

	-- Share: export the loaded brain as a plain JSON file, or import files you dropped in AdaptivityAI/imports.
	local shareCard = card(page, "SHARE")
	local shareRow = new("Frame", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
		LayoutOrder = 1,
	}, shareCard)
	local exportBtn = button(shareRow, "📤 Export loaded brain", UDim2.new(0.5, -3, 1, 0), Theme.c.acc)
	exportBtn.Position = UDim2.new(0, 0, 0, 0)
	track(exportBtn.MouseButton1Click:Connect(function()
		if not Brain.isActive() then
			UI.toast("Load a brain first")
			return
		end
		local path, why = Brain.export(Core.Brain.id)
		if path then
			UI.toast("📤 Saved to " .. path)
		else
			UI.toast("⚠️ Export failed: " .. tostring(why))
		end
	end))
	local importBtn = button(shareRow, "📥 Import brain files", UDim2.new(0.5, -3, 1, 0), Theme.c.acc)
	importBtn.Position = UDim2.new(0.5, 3, 0, 0)
	track(importBtn.MouseButton1Click:Connect(function()
		local imported, skipped = Brain.importFolder()
		if imported == 0 and skipped == 0 then
			UI.toast("No brain files in AdaptivityAI/imports")
		else
			UI.toast(string.format("📥 Imported %d brain(s)%s", imported, skipped > 0 and (", skipped " .. skipped) or ""))
		end
		UI.renderBrains()
	end))

	local holder = new("Frame", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		LayoutOrder = 2,
	}, saved)
	new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, holder)
	UI.holder = holder
end

local function buildSettings(page)
	local look = card(page, "LOOK & SPEED")
	UI.B.theme = button(look, "", UDim2.new(1, 0, 0, 30), Theme.c.brd)
	track(UI.B.theme.MouseButton1Click:Connect(UI.toggleTheme))

	UI.B.thinking = button(look, "", UDim2.new(1, 0, 0, 30), Theme.c.brd)
	track(UI.B.thinking.MouseButton1Click:Connect(UI.toggleThinking))
	label(look, "Thinking is the token budget and the goal choices. Turn it off for faster replay with no waiting or deciding.", 30, Theme.c.dim, 10)

	UI.B.speed = button(look, "", UDim2.new(1, 0, 0, 30), Theme.c.brd)
	track(UI.B.speed.MouseButton1Click:Connect(UI.cycleSpeed))

	local limits = card(page, "TOKENS, RAYS & CLONES")
	UI.L.cap = label(limits, "", 16, Theme.c.txt, 12, true)
	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(),
	}, limits)
	local minus = button(row, "−100", UDim2.new(0.5, -4, 1, 0), Theme.c.brd)
	minus.Position = UDim2.new(0, 0, 0, 0)
	local plus = button(row, "+100", UDim2.new(0.5, -4, 1, 0), Theme.c.brd)
	plus.Position = UDim2.new(0.5, 4, 0, 0)
	track(minus.MouseButton1Click:Connect(function()
		UI.setCap(Core.Settings.tokens - 100)
	end))
	track(plus.MouseButton1Click:Connect(function()
		UI.setCap(Core.Settings.tokens + 100)
	end))

	-- Raycasts: typed number, with steppers. The device tier can cap it lower.
	UI.L.rays = label(limits, "", 30, Theme.c.txt, 12, true)
	local rrow = new("Frame", {
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(),
	}, limits)
	local rminus = button(rrow, "−", UDim2.new(0, 34, 1, 0), Theme.c.brd)
	rminus.Position = UDim2.new(0, 0, 0, 0)
	local rplus = button(rrow, "+", UDim2.new(0, 34, 1, 0), Theme.c.brd)
	rplus.Position = UDim2.new(1, -34, 0, 0)
	UI.B.rayBox = new("TextBox", {
		Size = UDim2.new(1, -78, 1, 0),
		Position = UDim2.new(0, 38, 0, 0),
		BackgroundColor3 = Theme.c.panel,
		TextColor3 = Theme.c.txt,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		PlaceholderText = "1-" .. Core.RAYS_MAX,
		Text = "",
		ClearTextOnFocus = false,
		BorderSizePixel = 0,
	}, rrow)
	track(UI.B.rayBox.FocusLost:Connect(function()
		UI.setRays(UI.B.rayBox.Text)
	end))
	track(rminus.MouseButton1Click:Connect(function()
		UI.setRays(tostring(Core.Settings.rays - 1))
	end))
	track(rplus.MouseButton1Click:Connect(function()
		UI.setRays(tostring(Core.Settings.rays + 1))
	end))

	-- Curious clones at once: typed number, with steppers. The device tier caps it.
	UI.L.clones = label(limits, "", 30, Theme.c.txt, 12, true)
	local crow = new("Frame", {
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(),
	}, limits)
	local cminus = button(crow, "−", UDim2.new(0, 34, 1, 0), Theme.c.brd)
	cminus.Position = UDim2.new(0, 0, 0, 0)
	local cplus = button(crow, "+", UDim2.new(0, 34, 1, 0), Theme.c.brd)
	cplus.Position = UDim2.new(1, -34, 0, 0)
	UI.B.cloneBox = new("TextBox", {
		Size = UDim2.new(1, -78, 1, 0),
		Position = UDim2.new(0, 38, 0, 0),
		BackgroundColor3 = Theme.c.panel,
		TextColor3 = Theme.c.txt,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		PlaceholderText = "1-" .. Core.CLONES_MAX,
		Text = "",
		ClearTextOnFocus = false,
		BorderSizePixel = 0,
	}, crow)
	track(UI.B.cloneBox.FocusLost:Connect(function()
		UI.setClones(UI.B.cloneBox.Text)
	end))
	track(cminus.MouseButton1Click:Connect(function()
		UI.setClones(tostring(Core.Settings.clones - 1))
	end))
	track(cplus.MouseButton1Click:Connect(function()
		UI.setClones(tostring(Core.Settings.clones + 1))
	end))

	-- One behavior button per clone, for the clones in use.
	UI.cloneRows = new("Frame", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(),
	}, limits)
	new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, UI.cloneRows)
	UI.cloneKey = ""

	local data = card(page, "KEYS & DATA")
	UI.L.keys = label(data, "", 44, Theme.c.dim, 10)

	UI.B.unload = button(data, "", UDim2.new(1, 0, 0, 30), Theme.c.err)
	track(UI.B.unload.MouseButton1Click:Connect(function()
		if not Brain.isActive() then
			UI.toast("Nothing is loaded")
			return
		end
		local name = Core.Brain.name
		UI.stopLearning()
		Brain.unload()
		UI.toast("⏏ Unloaded " .. name .. " (saved)")
		UI.refresh()
		UI.renderSettings()
	end))

	-- Moves the 🧠 button and the panel back to their default spots (same as /adapt layout).
	local resetLayout = button(data, "🧭 Reset window positions", UDim2.new(1, 0, 0, 30), Theme.c.brd)
	track(resetLayout.MouseButton1Click:Connect(function()
		UI.resetLayout()
		UI.toast("🧭 Button and panel moved back")
	end))

	label(data, "Saved offline in AdaptivityAI/ (no internet, no API keys). Deleting a brain is the only thing that removes one.", 40, Theme.c.dim, 10)
end

-- Typed or stepped clone count. Refused when out of range; capped by device tier.
function UI.setClones(text)
	local n = tonumber(text)
	if not n or n ~= math.floor(n) or n < 1 or n > Core.CLONES_MAX then
		UI.toast(string.format("⚠️ Clones must be a whole number from 1 to %d", Core.CLONES_MAX))
	else
		local cap = Clone.cap()
		Core.Settings.clones = n
		if n > cap then
			Core.Settings.clones = cap
			UI.toast(string.format("🫥 This device allows %d clone(s) at once", cap))
		end
	end
	Brain.saveSettings()
	UI.renderSettings()
end

-- Cycle one clone slot's behavior: explore -> reach -> cautious.
function UI.cycleBehavior(i)
	local cur = Core.Settings.cloneBehaviors[i] or "explore"
	local nextB = Route.BEHAVIORS[1]
	for k, b in ipairs(Route.BEHAVIORS) do
		if b == cur then
			nextB = Route.BEHAVIORS[k % #Route.BEHAVIORS + 1]
		end
	end
	Clone.setBehavior(i, nextB)
	Brain.saveSettings()
	UI.renderSettings()
end

local function renderCloneRows()
	local key = tostring(Core.Settings.clones)
	for i = 1, Core.Settings.clones do
		key = key .. "," .. (Core.Settings.cloneBehaviors[i] or "explore")
	end
	if key == UI.cloneKey then
		return
	end
	UI.cloneKey = key
	for _, child in ipairs(UI.cloneRows:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
	for i = 1, Core.Settings.clones do
		local b = button(UI.cloneRows, "", UDim2.new(1, 0, 0, 28), Theme.c.acc)
		b.LayoutOrder = i
		b.Text = string.format("🫥 Clone %d: %s (tap to change)", i, Route.BEHAVIOR_NAME[Core.Settings.cloneBehaviors[i] or "explore"])
		track(b.MouseButton1Click:Connect(function()
			UI.cycleBehavior(i)
		end))
	end
end

function UI.renderSettings()
	if not UI.B.theme then
		return
	end
	UI.B.theme.Text = Theme.isDark and "☀️ Switch to light theme" or "🌙 Switch to dark theme"
	UI.B.thinking.Text = Core.thinking() and "🧠 Thinking: ON (token budget and goal choices)"
		or "⚡ Thinking: OFF (fast, no budget, no goal choices)"
	UI.B.speed.Text = "⏩ Replay speed: " .. Core.Settings.speed .. "x"
	UI.L.cap.Text = "🪙 Token cap: " .. Core.Settings.tokens
	UI.L.rays.Text = string.format(
		"👁 Raycasts: %d (this device allows %d, max %d)",
		Core.Settings.rays,
		Sense.Vision.raysAllowed(),
		Core.RAYS_MAX
	)
	UI.B.rayBox.Text = tostring(Core.Settings.rays)
	UI.L.clones.Text = string.format(
		"🫥 Curious clones at once: %d (this device allows %d, max %d)",
		Core.Settings.clones,
		Clone.cap(),
		Core.CLONES_MAX
	)
	UI.B.cloneBox.Text = tostring(Core.Settings.clones)
	renderCloneRows()
	local k = Core.Settings.keys
	UI.L.keys.Text = string.format(
		"Keys: observe %s · ghost %s · clone %s · reclaim %s · panel %s\n(edit in AdaptivityAI/settings.json)",
		k.observe,
		k.ghost,
		k.clone,
		k.reclaim,
		k.gui
	)
	UI.B.unload.Text = Brain.isActive() and ("⏏ Unload \"" .. Core.Brain.name .. "\"") or "⏏ Nothing loaded"
end

-- ============================================================
-- Tune page: optimizer and fine-tuning (per brain)
-- ============================================================

local TUNE_STEPS = {
	{ key = "lr", title = "Learning rate", step = 0.25, min = 0.25, max = 4, dec = 2 },
	{ key = "minConf", title = "Min confidence to replay", step = 5, min = 0, max = 90, dec = 0 },
	{ key = "maxSessions", title = "Max sessions kept", step = 10, min = 5, max = 500, dec = 0 },
	{ key = "budget", title = "Replay action budget", step = 100, min = 50, max = 2000, dec = 0 },
	{ key = "mentalCap", title = "Map cells cap", step = 500, min = 100, max = 10000, dec = 0 },
	{ key = "minVisits", title = "Min visits to keep a cell", step = 1, min = 1, max = 10, dec = 0 },
}
UI.TUNE_STEPS = TUNE_STEPS

local TUNE_HINT = "Standard uses everything. Effective replays a thinned session. MoE routes each replay to the expert that fits the goal. Compact merges map cells. Fine-tune cleans this brain with the values above."

local function needBrain()
	if Brain.isActive() then
		return true
	end
	UI.toast("🧠 Load a brain first (Brains tab)")
	return false
end

local function buildTune(page)
	local method = card(page, "OPTIMIZER")
	UI.L.method = label(method, "", 16, Theme.c.acc, 12, true)
	UI.L.methodDesc = label(method, "", 40, Theme.c.dim, 10)
	UI.B.method = button(method, "", UDim2.new(1, 0, 0, 30), Theme.c.acc)
	track(UI.B.method.MouseButton1Click:Connect(UI.cycleMethod))

	local steps = card(page, "SETTINGS")
	for _, def in ipairs(TUNE_STEPS) do
		local row = new("Frame", {
			Size = UDim2.new(1, 0, 0, 28),
			BackgroundTransparency = 1,
			LayoutOrder = nextOrder(),
		}, steps)
		new("TextLabel", {
			Text = def.title,
			Size = UDim2.new(0.5, 0, 1, 0),
			BackgroundTransparency = 1,
			TextColor3 = Theme.c.txt,
			TextSize = 11,
			Font = Enum.Font.Gotham,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local minus = button(row, "−", UDim2.new(0, 28, 0, 24), Theme.c.brd)
		minus.Position = UDim2.new(0.56, 0, 0, 2)
		UI.tuneVals[def.key] = new("TextLabel", {
			Position = UDim2.new(0.66, 0, 0, 2),
			Size = UDim2.new(0.2, 0, 0, 24),
			BackgroundTransparency = 1,
			TextColor3 = Theme.c.txt,
			TextSize = 11,
			Font = Enum.Font.GothamBold,
			Text = "",
		}, row)
		local plus = button(row, "+", UDim2.new(0, 28, 0, 24), Theme.c.brd)
		plus.Position = UDim2.new(0.86, 0, 0, 2)
		track(minus.MouseButton1Click:Connect(function()
			UI.stepTune(def, -1)
		end))
		track(plus.MouseButton1Click:Connect(function()
			UI.stepTune(def, 1)
		end))
	end

	local finetune = card(page, "FINE-TUNE")
	UI.B.finetune = button(finetune, "🎛 Fine-tune brain now", UDim2.new(1, 0, 0, 30), Theme.c.ok)
	track(UI.B.finetune.MouseButton1Click:Connect(UI.finetune))
	UI.L.tuneNote = label(finetune, TUNE_HINT, 56, Theme.c.dim, 10)
end

function UI.renderTune()
	if not UI.B.method then
		return
	end
	local t = Brain.tune()
	local info = Optimize.info(t.method)
	UI.L.method.Text = "Optimizer: " .. info.name .. (Brain.isActive() and "" or "  (load a brain to change)")
	UI.L.methodDesc.Text = info.desc
	UI.B.method.Text = "🔁 Next optimizer"
	for _, def in ipairs(TUNE_STEPS) do
		UI.tuneVals[def.key].Text = string.format("%." .. def.dec .. "f", t[def.key])
	end
	if UI.lastFinetune and UI.lastFinetune.brain == Core.Brain.id then
		UI.L.tuneNote.Text = UI.lastFinetune.text
	else
		UI.L.tuneNote.Text = TUNE_HINT
	end
end

function UI.cycleMethod()
	if not needBrain() then
		return
	end
	Brain.setTune("method", Optimize.next(Brain.tune().method))
	UI.toast("Optimizer: " .. Optimize.info(Brain.tune().method).name)
	UI.renderTune()
end

function UI.stepTune(def, dir)
	if not needBrain() then
		return
	end
	local v = math.clamp(Brain.tune()[def.key] + dir * def.step, def.min, def.max)
	if def.dec > 0 then
		v = math.floor(v * 100 + 0.5) / 100
	end
	Brain.setTune(def.key, v)
	UI.renderTune()
end

function UI.finetune()
	if not needBrain() then
		return
	end
	local r = Brain.finetune()
	UI.lastFinetune = {
		brain = Core.Brain.id,
		text = string.format(
			"Fine-tuned: removed %d session(s) and %d map cell(s). Kept %d session(s), %d cell(s).",
			r.removedSessions,
			r.removedCells,
			r.keptSessions,
			r.keptCells
		),
	}
	UI.toast("🎛 Fine-tuned " .. Core.Brain.name)
	UI.refresh()
	UI.renderTune()
end

local function brainCard(parent, m, isActive)
	local here = m.placeId == tostring(game.PlaceId)
	local card = new("Frame", {
		Size = UDim2.new(1, 0, 0, 64),
		BackgroundColor3 = isActive and Theme.c.acc or Theme.c.panel,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, parent)
	corner(card, 8)

	local fg = isActive and Color3.new(1, 1, 1) or Theme.c.txt
	local sub = isActive and Color3.new(1, 1, 1) or Theme.c.dim

	new("TextLabel", {
		Text = "🎮 " .. tostring(m.placeName) .. (here and "  · this game" or ""),
		Position = UDim2.new(0, 10, 0, 6),
		Size = UDim2.new(1, -118, 0, 14),
		BackgroundTransparency = 1,
		TextColor3 = sub,
		TextSize = 10,
		Font = Enum.Font.Gotham,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)
	new("TextLabel", {
		Text = "🧠 " .. tostring(m.name),
		Position = UDim2.new(0, 10, 0, 21),
		Size = UDim2.new(1, -118, 0, 16),
		BackgroundTransparency = 1,
		TextColor3 = fg,
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)
	new("TextLabel", {
		Text = string.format(
			"Sessions %d · Actions %d · Conf %d%% · %s",
			m.sessions or 0,
			m.actions or 0,
			m.conf or 0,
			os.date("%d %b %Y", m.updated or 0)
		),
		Position = UDim2.new(0, 10, 0, 42),
		Size = UDim2.new(1, -118, 0, 14),
		BackgroundTransparency = 1,
		TextColor3 = sub,
		TextSize = 10,
		Font = Enum.Font.Gotham,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local load = button(card, isActive and "✓ Active" or "Load", UDim2.new(0, 98, 0, 24), isActive and Theme.c.ok or Theme.c.acc)
	load.Position = UDim2.new(1, -106, 0, 6)
	if not isActive then
		track(load.MouseButton1Click:Connect(function()
			UI.load(m.id)
		end))
	end

	local del = button(card, "🗑 Delete", UDim2.new(0, 98, 0, 22), Theme.c.err)
	del.Position = UDim2.new(1, -106, 0, 36)
	del.TextSize = 10
	track(del.MouseButton1Click:Connect(function()
		UI.askDelete(m.id, del)
	end))
end

function UI.renderBrains()
	local holder = UI.holder
	if not holder then
		return
	end
	for _, c in ipairs(holder:GetChildren()) do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local list = Brain.list()
	if #list == 0 then
		label(holder, "No brains yet. Tap “New brain” above to start one for this game.", 30, Theme.c.dim, 10)
		return
	end
	for _, m in ipairs(list) do
		brainCard(holder, m, Brain.isActive() and Core.Brain.id == m.id)
	end
end

-- ============================================================
-- Frame
-- ============================================================

function UI.build()
	-- Finger-sized controls on touch devices; the mouse layout keeps its original sizes.
	local touch = Core.isMobile
	local CLOSE_H = touch and 34 or 26
	local TAB_H = touch and 34 or 28
	local GRIP = touch and 28 or 16
	Theme.set(Core.Settings.theme == "dark")
	for _, c in ipairs(UI.conns) do
		c:Disconnect()
	end
	UI.conns = {}
	UI.toasts = {}
	UI.bars = {}
	UI.L = {}
	UI.B = {}
	UI.tabs = {}
	UI.pages = {}
	UI.tuneVals = {}
	order = 0
	Core.destroy(UI.screen)

	local sg = new("ScreenGui", {
		Name = "AdaptivityAIGUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, Core.PlayerGui)
	UI.screen = sg

	local mini = new("TextButton", {
		Text = "🧠",
		Size = UDim2.new(0, 42, 0, 42),
		Position = UI.miniPos and UDim2.fromOffset(UI.miniPos[1], UI.miniPos[2]) or UDim2.new(0, 10, 0.4, 0),
		BackgroundColor3 = Theme.c.acc,
		TextColor3 = Color3.new(1, 1, 1),
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		BorderSizePixel = 0,
		Visible = not UI.visible,
	}, sg)
	corner(mini, 21)
	UI.mini = mini
	-- A tap opens or closes the panel; a drag moves the button and remembers where it went.
	draggable(mini, mini, UI.toggle, function()
		UI.miniPos = { mini.Position.X.Offset, mini.Position.Y.Offset }
	end)

	local f = new("Frame", {
		Size = UDim2.new(0, 480, 0, 400),
		Position = UI.framePos and UDim2.fromOffset(UI.framePos[1], UI.framePos[2]) or UDim2.new(0, 10, 0.1, 0),
		BackgroundColor3 = Theme.c.bg,
		BorderSizePixel = 0,
		Visible = UI.visible,
		ClipsDescendants = true,
	}, sg)
	corner(f, 10)
	UI.frame = f
	-- Rotating a phone or resizing the window must not strand the panel or the button off-screen.
	local cam = workspace.CurrentCamera
	if cam and cam.GetPropertyChangedSignal then
		local okSignal, sig = pcall(function()
			return cam:GetPropertyChangedSignal("ViewportSize")
		end)
		if okSignal and sig then
			track(sig:Connect(function()
				UI.fit()
				UI.fitMini()
			end))
		end
	end

	-- Header: title, active-brain line, close
	local header = new("Frame", {
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundColor3 = Theme.c.panel,
		BorderSizePixel = 0,
	}, f)
	new("TextLabel", {
		Text = "🧠 AdaptivityAI",
		Position = UDim2.new(0, 10, 0, 4),
		Size = UDim2.new(1, -50, 0, 20),
		BackgroundTransparency = 1,
		TextColor3 = Theme.c.txt,
		TextSize = 14,
		Font = Enum.Font.GothamBold,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, header)
	UI.subtitle = new("TextLabel", {
		Position = UDim2.new(0, 10, 0, 24),
		Size = UDim2.new(1, -50, 0, 16),
		BackgroundTransparency = 1,
		TextColor3 = Theme.c.dim,
		TextSize = 10,
		Font = Enum.Font.Gotham,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, header)
	local close = new("TextButton", {
		Text = "✕",
		Position = UDim2.new(1, -(CLOSE_H + 8), 0, (44 - CLOSE_H) / 2),
		Size = UDim2.new(0, CLOSE_H, 0, CLOSE_H),
		BackgroundColor3 = Theme.c.err,
		TextColor3 = Color3.new(1, 1, 1),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		BorderSizePixel = 0,
	}, header)
	corner(close, 6)
	track(close.MouseButton1Click:Connect(UI.toggle))
	draggable(header, f, nil, function()
		UI.framePos = { f.Position.X.Offset, f.Position.Y.Offset }
	end)

	-- Tabs
	local tabBar = new("Frame", {
		Position = UDim2.new(0, 0, 0, 46),
		Size = UDim2.new(1, 0, 0, TAB_H),
		BackgroundTransparency = 1,
	}, f)
	local defs = { { "home", "🏠 Home" }, { "brains", "🧠 Brains" }, { "tune", "🎛 Tune" }, { "settings", "⚙ Settings" } }
	for i, def in ipairs(defs) do
		local key = def[1]
		local b = new("TextButton", {
			Text = def[2],
			Position = UDim2.new((i - 1) / #defs, 4, 0, 0),
			Size = UDim2.new(1 / #defs, -8, 1, 0),
			BackgroundColor3 = Theme.c.panel,
			TextColor3 = Theme.c.txt,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			BorderSizePixel = 0,
		}, tabBar)
		corner(b, 6)
		UI.tabs[key] = b
		track(b.MouseButton1Click:Connect(function()
			UI.showPage(key)
		end))
	end

	-- Pages
	local container = new("Frame", {
		Position = UDim2.new(0, 0, 0, 46 + TAB_H + 6),
		Size = UDim2.new(1, 0, 1, -(46 + TAB_H + 6)),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
	}, f)
	local homePage = pageFrame(container, "home")
	buildHome(homePage)
	UI.pages.home = homePage
	local brainsPage = pageFrame(container, "brains")
	buildBrains(brainsPage)
	UI.pages.brains = brainsPage
	local tunePage = pageFrame(container, "tune")
	buildTune(tunePage)
	UI.pages.tune = tunePage
	local settingsPage = pageFrame(container, "settings")
	buildSettings(settingsPage)
	UI.pages.settings = settingsPage

	-- Resize grip
	local grip = new("TextButton", {
		Text = "",
		Position = UDim2.new(1, -GRIP, 1, -GRIP),
		Size = UDim2.new(0, GRIP, 0, GRIP),
		BackgroundColor3 = Theme.c.acc,
		BorderSizePixel = 0,
		AutoButtonColor = false,
	}, f)
	corner(grip, 4)
	resizable(grip, f)

	UI.showPage(UI.page)
	UI.refresh()
end

-- Write a label only when its text changed (avoids needless GUI updates every second).
local function setText(obj, text)
	if obj.Text ~= text then
		obj.Text = text
	end
end

-- Live numbers. Called about once a second by the main loop.
function UI.refresh()
	if not UI.screen or not UI.L.mode then
		return
	end
	local L, B = UI.L, UI.B
	local pl = Brain.ensurePlace()
	local active = Brain.isActive()

	if UI.subtitle then
		UI.subtitle.Text = active and ("🧠 " .. Core.Brain.name .. "  ·  🎮 " .. Core.Brain.placeName)
			or "No brain loaded: open the 🧠 Brains tab"
	end

	local mode = Clone.active and "clone" or AI.mode
	setText(L.mode, (active and "" or "⚠ ") .. string.upper(mode) .. (AI.paused and "  ⏸ PAUSED" or ""))
	L.mode.TextColor3 = modeColor(mode, active)
	L.goal.Text = Core.thinking() and string.format("Goal: %s · Urgency %d%%", Insight.goal, math.floor(Insight.urgency))
		or "Thinking off: no goal choices"
	local tr = Brain.training(pl)
	local mins = math.floor(tr.secs / 60)
	setText(L.train, string.format("🎓 Trained %dm %02ds over %d session(s). %s", mins, math.floor(tr.secs) % 60, tr.sessions, tr.msg))
	setText(L.stats, string.format("Sessions %d · Actions %d", #pl.sess, pl.totalActions or 0))
	setText(L.perf, string.format("Perf tier %d · %d FPS · %.0f MB", Perf.tier, math.floor(Perf.fps), Core.memMB()))

	setBar("tok", T.cur / T.max * 100, string.format("%d/%d", math.floor(T.cur), T.max))
	setBar("move", pl.conf.move)
	setBar("ui", pl.conf.ui)
	setBar("seq", pl.conf.seq)

	setText(B.observer, Observer.active and "⏹ Stop observing" or "👁 Observe")
	setText(B.ghost, AI.mode == "ghost" and "⏹ Stop ghost" or "👻 Ghost replay")
	setText(B.clone, Clone.active and "⏹ Stop clone" or "🫥 Clone (curious)")
	setText(B.lend, AI.mode == "lend" and "🛑 Reclaim" or "🤖 Lend")
	local r = Route.get(pl)
	setText(B.route, (r.start and r.goal) and "🧹 Clear route" or (r.start and "🏁 Set end here" or "📍 Set start here"))
	setText(B.pause, AI.paused and "▶ Resume" or "⏸ Pause")
	for _, key in ipairs({ "observer", "ghost", "clone", "route", "lend", "save", "pause" }) do
		B[key].BackgroundTransparency = active and 0 or 0.45
	end
	if UI.page == "tune" then
		UI.renderTune()
	end
end

-- Route all toasts through the GUI once it exists.
Core.toast = UI.toast

return UI
