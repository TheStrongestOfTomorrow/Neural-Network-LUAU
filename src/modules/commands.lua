-- commands.lua
-- Input layer: PC hotkeys, /adapt chat commands, and UI-click learning.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Observer = require(script.Parent.observer)
local Clone = require(script.Parent.clone)
local Ghost = require(script.Parent.ghost)
local Sense = require(script.Parent.sense)
local UI = require(script.Parent.ui)

local Commands = {}
local AI = Core.AI

local function stopLearning()
	Observer.stop()
	Clone.stop()
	Ghost.stop()
end

local function countKeys(t)
	local n = 0
	for _ in pairs(t) do
		n += 1
	end
	return n
end

local function handle(text)
	local p = Core.split(string.lower(text), " ")
	if p[1] ~= "/adapt" then
		return
	end
	local cmd = p[2] or "help"
	if cmd == "observe" then
		Observer.start()
	elseif cmd == "stop" then
		Observer.stop()
	elseif cmd == "clone" then
		Clone.toggle()
	elseif cmd == "ghost" then
		Ghost.toggle("ghost")
	elseif cmd == "lend" then
		Ghost.toggle("lend")
	elseif cmd == "reclaim" then
		stopLearning()
	elseif cmd == "pause" then
		AI.paused = not AI.paused
		Core.toast(AI.paused and "⏸ Paused" or "▶ Resumed")
	elseif cmd == "save" then
		if Brain.save(true) then
			Core.toast("💾 Saved " .. Core.Brain.name)
		else
			Core.toast("⚠️ Load a brain first (Brains tab)")
		end
	elseif cmd == "brain" then
		if Brain.isActive() then
			Core.toast("🧠 " .. Core.Brain.name .. " (" .. Core.Brain.placeName .. ")")
		else
			Core.toast("No brain loaded. Open the 🧠 Brains tab.")
		end
	elseif cmd == "brains" then
		Core.toast(#Brain.list() .. " brain(s) saved · open the 🧠 Brains tab")
	elseif cmd == "unload" then
		stopLearning()
		Brain.unload()
		Core.toast("⏏ Unloaded (saved)")
	elseif cmd == "tokens" then
		Core.toast(string.format("🪙 %d / %d", math.floor(Core.Tokens.cur), Core.Tokens.max))
	elseif cmd == "scan" then
		Sense.Scanner.scan(true)
		local hooked = Sense.Logic.hookRemotes()
		Sense.Logic.hookPrompts()
		Core.toast(
			string.format(
				"🔍 %d prompts · %d remotes · %d newly hooked",
				countKeys(Sense.Scanner.prompts),
				countKeys(Sense.Scanner.remotes),
				hooked
			)
		)
	elseif cmd == "triggers" then
		Core.toast("📦 Learned triggers: " .. Sense.Logic.count())
	elseif cmd == "layout" then
		UI.resetLayout()
		Core.toast("🧭 Button and panel moved back to their default spots")
	elseif cmd == "status" then
		local pl = Brain.ensurePlace()
		Core.toast(string.format("📊 %s · sess %d · conf %d%%", AI.mode, #pl.sess, math.floor(pl.conf.seq)))
	else
		Core.toast("📖 /adapt observe|stop|clone|ghost|lend|reclaim|pause|save|brain|brains|unload|tokens|scan|triggers|layout|status")
	end
end

function Commands.bind()
	local keys = Core.Settings.keys

	-- Chat commands. pcall: the event may not exist in every experience.
	pcall(function()
		Core.LocalPlayer.Chatted:Connect(handle)
	end)

	-- PC hotkeys.
	if not Core.isMobile then
		Core.UserInput.InputBegan:Connect(function(i, gp)
			if gp then
				return
			end
			local k = i.KeyCode.Name
			if k == keys.observe then
				Observer.toggle()
			elseif k == keys.ghost then
				Ghost.toggle("ghost")
			elseif k == keys.clone then
				Clone.toggle()
			elseif k == keys.reclaim then
				stopLearning()
			elseif k == keys.gui then
				UI.toggle()
			end
		end)
	end

	-- Keyboard presses while observing. Our own hotkeys and typing (gameProcessed) are skipped.
	Core.UserInput.InputBegan:Connect(function(i, gp)
		if gp or not Observer.active then
			return
		end
		if i.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		local name = i.KeyCode.Name
		for _, ours in pairs(Core.Settings.keys) do
			if ours == name then
				return
			end
		end
		Observer.recordKey(name)
	end)

	-- GUI presses while observing: any game button under the pointer is learned.
	-- gameProcessed is ignored on purpose: a button press is usually "handled" by the
	-- game, and that handled press is exactly the one we want to learn.
	Core.UserInput.InputBegan:Connect(function(i)
		if not Observer.active then
			return
		end
		if i.UserInputType ~= Enum.UserInputType.MouseButton1 and i.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local m = Core.UserInput:GetMouseLocation()
		local btn = Core.guiButtonAt(m.X, m.Y)
		if btn then
			Observer.recordPress(btn)
		end
	end)
end

return Commands
