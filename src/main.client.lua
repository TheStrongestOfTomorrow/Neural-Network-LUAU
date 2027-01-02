--[[
	AdaptivityAI V1 - self-learning Roblox companion (executor build)

	Source is modular: src/main.client.lua + src/modules/*.lua.
	Build the single executor file with:  python tools/bundle.py
	Output:  executor/AdaptivityAI.lua  (run it in any executor)

	Offline by design: no HTTP, no API key. Brains are saved per game
	through the executor's file API.

	Keys (PC):  G observe | H ghost replay | K clone (curious) | F reclaim | J panel
	Chat:       /adapt observe|stop|clone|ghost|lend|reclaim|pause|save|brain|brains|unload|tokens|scan|triggers|layout|status|help

	Brains: every game can have many brains. Load one in the Brains tab; nothing loads automatically.
]]

local Core = require(script.Parent.modules.core)
local Perf = require(script.Parent.modules.perf)
local Brain = require(script.Parent.modules.brain)
local Observer = require(script.Parent.modules.observer)
local Insight = require(script.Parent.modules.insight)
local Clone = require(script.Parent.modules.clone)
local Ghost = require(script.Parent.modules.ghost)
local Sense = require(script.Parent.modules.sense)
local UI = require(script.Parent.modules.ui)
local Commands = require(script.Parent.modules.commands)

local acc = { vision = 0, insight = 0, save = 0, profile = 0 }

local function init()
	-- Settings + brain list only. No brain is loaded automatically.
	local imported = Brain.init()
	Perf.profile()
	Sense.Scanner.init()
	Core.Tokens.max = Core.Settings.tokens
	Core.Tokens.cur = Core.Tokens.max -- start each session with a full token budget
	UI.build()
	Commands.bind()
	task.wait(0.4)
	if imported > 0 then
		UI.toast("📥 Imported " .. imported .. " brain(s) from the older version")
	end
	if not Brain.isActive() then
		UI.showPage("brains")
	end
	Core.toast("AdaptivityAI V1 · " .. #Brain.list() .. " brain(s) saved")
	print("[AdaptivityAI] Ready. Load a brain in the Brains tab, or type /adapt help")
end

Core.RunService.Heartbeat:Connect(function(dt)
	local start = os.clock()

	-- Always-on bookkeeping (cheap).
	Perf.sample(dt)
	Core.tokensRegen(dt)
	Perf.memoryGuard(dt)
	acc.profile += dt
	if acc.profile >= 30 then
		acc.profile = 0
		Perf.profile()
	end

	-- Learning and replay.
	Observer.tick(dt)
	Clone.tick(dt)
	Ghost.tick(dt)

	-- Perception: only when the frame still has budget left.
	acc.vision += dt
	if acc.vision >= Sense.Vision.interval and Perf.budgetOk(start) then
		acc.vision = 0
		local _, hrp = Core.char()
		local cam = workspace.CurrentCamera
		if hrp and cam then
			Sense.Vision.scan(hrp.Position + Vector3.new(0, 2, 0), cam.CFrame)
		end
		Sense.Scanner.scan()
		if Perf.budgetOk(start) then
			Sense.Logic.hookRemotes()
			Sense.Logic.hookPrompts()
		end
	end

	acc.insight += dt
	if acc.insight >= 1 then
		acc.insight = 0
		Insight.tick()
		UI.refresh()
	end

	acc.save += dt
	if acc.save >= 40 then
		acc.save = 0
		Brain.save()
	end
end)

init()
