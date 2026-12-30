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

local function reclaimAll()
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
		reclaimAll()
	elseif cmd == "pause" then
		AI.paused = not AI.paused
		Core.toast(AI.paused and "⏸ Paused" or "▶ Resumed")
	elseif cmd == "save" then
		Brain.save()
		Core.toast("💾 Saved")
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
	elseif cmd == "status" then
		local pl = Brain.ensurePlace()
		Core.toast(string.format("📊 %s · sess %d · conf %d%%", AI.mode, #pl.sess, math.floor(pl.conf.seq)))
	else
		Core.toast("📖 /adapt observe|stop|clone|ghost|lend|reclaim|pause|save|tokens|scan|triggers|status")
	end
end

function Commands.bind()
	local keys = Core.Brain.cfg.keys

	-- Chat commands (legacy chat). Pcall: the event may not exist on every game.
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
				reclaimAll()
			elseif k == keys.gui then
				UI.toggle()
			end
		end)
	end

	-- UI clicks while observing feed the ui_click learner.
	Core.UserInput.InputBegan:Connect(function(i, gp)
		if not gp or not Observer.active then
			return
		end
		if i.UserInputType ~= Enum.UserInputType.MouseButton1 and i.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local _, hrp = Core.char()
		if hrp then
			Observer.record("ui_click", hrp.Position)
		end
	end)
end

return Commands
