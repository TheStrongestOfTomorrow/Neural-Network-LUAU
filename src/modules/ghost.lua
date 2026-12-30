-- ghost.lua
-- Replay: confidence-gated playback of the best recorded session.
--   ghost = a neon ghost body replays the session next to you
--   lend  = your own character replays it (press F to take back control)
-- Actions replay at their recorded timing, not all at once.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)

local G = { model = nil, replay = nil, origSpeed = nil, loop = true }
local AI = Core.AI
local MIN_CONF = 25

-- Longest recorded session is the most informative one to replay.
local function bestSession(pl)
	local best = nil
	for _, s in ipairs(pl.sess) do
		if not best or #s.actions > #best.actions then
			best = s
		end
	end
	return best
end

local function apply(a)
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
	local sess = bestSession(pl)
	if not sess or #sess.actions == 0 then
		Core.toast("⚠️ Train AI first")
		return false
	end
	Brain.recalc(pl)
	if pl.conf.seq < MIN_CONF then
		Core.toast("⚠️ Confidence <25%. Train more.")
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
