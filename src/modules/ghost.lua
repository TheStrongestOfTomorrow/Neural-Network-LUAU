-- ghost.lua
-- Replay: confidence-gated playback of the best recorded session.
--   ghost = a neon ghost body replays the session next to you
--   lend  = your own character replays it (press F to take back control)
-- Actions replay at their recorded timing, not all at once.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Insight = require(script.Parent.insight)
local Optimize = require(script.Parent.optimize)

local G = { model = nil, replay = nil, origSpeed = nil, loop = true }
local AI = Core.AI
local MIN_CONF = 25

local function apply(a)
	if a.type == "hurt" then
		-- Taking damage is learned, not replayed: the game decides when you are hit.
		return
	end
	if a.type == "attack" then
		-- Swings use the real tool, so they replay in lend mode only.
		if AI.mode ~= "lend" then
			return
		end
		local char = Core.LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local tool = char and char:FindFirstChildOfClass("Tool")
		if not tool then
			return
		end
		local dist, _, _, enemyHrp = Core.nearestEnemy(15)
		if hum and enemyHrp then
			hum:MoveTo(enemyHrp.Position)
		end
		if dist and dist <= 8 then -- only swing when an enemy is in reach
			pcall(function()
				tool:Activate()
			end)
		end
		return
	end
	if a.type == "key" then
		-- Keys drive the real character, so they only replay in lend mode.
		if AI.mode == "lend" and a.data and a.data.key then
			Core.pressKey(a.data.key)
		end
		return
	end
	if a.type == "ui_click" then
		-- Press the same button again. Nothing happens if it is not on screen now.
		local btn = a.data and Core.findButton(a.data.path)
		if btn then
			Core.pressButton(btn)
		end
		return
	end
	if not a.data then
		return
	end
	local char
	if AI.mode == "ghost" then
		char = G.model
	else
		char = Core.LocalPlayer.Character
	end
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum then
		return
	end
	if a.type == "touch" then
		-- Walk to the part (or where it was) so the game's own Touched event fires.
		local part = Core.findWorld(a.data.path)
		local target = (part and part.Position) or Vector3.new(a.data.x, a.data.y, a.data.z)
		hum:MoveTo(target)
		return
	end
	local target = Vector3.new(a.data.x, a.data.y, a.data.z)
	if a.type == "move" or a.type == "sprint" then
		local speed = a.type == "sprint" and 24 or 16
		if AI.persona == "Aggressive" then
			speed += 4
		end
		hum.WalkSpeed = speed
		hum:MoveTo(target)
	elseif a.type == "jump" then
		hum.Jump = true
		hum:MoveTo(target)
	end
end

function G.start(mode)
	if not Brain.isActive() then
		Core.toast("🧠 Load or create a brain first (Brains tab)")
		return false
	end
	local pl = Brain.ensurePlace()
	if not Brain.gate(pl) then
		Core.toast(string.format("⚠️ Confidence %d%% < %d%%. Train more.", math.floor(pl.conf.seq), pl.tune.minConf))
		return false
	end
	local sess, expert = Optimize.selectSession(pl, Insight.goal)
	if not sess or #sess.actions == 0 then
		Core.toast(expert and ("⚠️ No " .. expert .. " actions learned yet") or "⚠️ Train AI first")
		return false
	end
	local _, _, hum = Core.char()
	if mode == "lend" then
		if not hum then
			return false
		end
		G.origSpeed = hum.WalkSpeed
	else
		Core.destroy(G.model)
		G.model = Core.makeGhost("AdaptivityAI_Ghost")
		if not G.model then
			Core.toast("⚠️ No character to clone")
			return false
		end
	end
	G.replay = { sess = sess, idx = 1, clock = 0 }
	AI.mode = mode
	Core.toast(mode == "ghost" and "👻 Ghost replay ON" or "🤖 Lend ON (F to reclaim)")
	return true
end

function G.stop(msg)
	if not G.replay and not G.model then
		return
	end
	if AI.mode == "lend" and G.origSpeed then
		local _, _, hum = Core.char()
		if hum then
			hum.WalkSpeed = G.origSpeed
		end
	end
	G.origSpeed = nil
	if AI.mode == "ghost" or AI.mode == "lend" then
		AI.mode = "idle"
	end
	G.replay = nil
	Core.destroy(G.model)
	G.model = nil
	Core.toast(msg or "🛑 Control reclaimed")
end

function G.toggle(mode)
	if G.replay and AI.mode == mode then
		G.stop("🛑 " .. mode .. " OFF")
		return
	end
	if G.replay then
		G.stop()
	end
	G.start(mode)
end

function G.tick(dt)
	local R = G.replay
	if not R or AI.paused then
		return
	end
	local acts = R.sess.actions
	local n = #acts
	if n == 0 then
		G.stop("⚠️ Empty replay")
		return
	end
	R.clock += dt
	while R.idx <= n and acts[R.idx].t <= R.clock do
		apply(acts[R.idx])
		R.idx += 1
	end
	if R.idx > n then
		if G.loop then
			R.idx = 1
			R.clock = 0
		else
			G.stop("✅ Replay finished")
		end
	end
end

return G
