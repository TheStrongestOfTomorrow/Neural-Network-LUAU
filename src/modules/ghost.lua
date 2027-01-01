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
local LEAD = 0.6 -- seconds ahead to aim when walking to a moving platform
local SWING_MIN = 8 -- studs: default swing reach
local SWING_MAX = 20 -- studs: how far we look for an enemy to swing at

-- The cooldown key of an action, matching the keys Observer learns cooldowns under.
local function cooldownKey(a)
	if a.type == "attack" then
		return "tool:" .. ((a.data and a.data.tool) or "")
	end
	if a.type == "ui_click" and a.data then
		return "ui:" .. (a.data.path or "")
	end
	return nil
end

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
		local dist, model, _, enemyHrp = Core.nearestEnemy(SWING_MAX)
		local prof = model and Core.Brain.data.foes[model.Name]
		local reach = math.max(SWING_MIN, prof and prof.range or 0)
		if hum and enemyHrp then
			hum:MoveTo(enemyHrp.Position)
		end
		if dist and dist <= reach then -- only swing when an enemy is in reach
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
		local plat = part and Core.Brain.data.platforms[a.data.path]
		if plat and plat.speed >= 0.5 then
			-- A learned platform keeps moving: aim where it will be when we arrive.
			target = target + Vector3.new(plat.dir.x, plat.dir.y, plat.dir.z) * (plat.speed * LEAD)
		end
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
	local sess, expert = Optimize.selectSession(pl, Insight.goal, not Core.thinking())
	if not sess or #sess.actions == 0 then
		Core.toast(expert and ("⚠️ No " .. expert .. " actions learned yet") or "⚠️ Train AI first")
		return false
	end
	local tr = Brain.training(pl)
	if tr.level == "short" or tr.level == "none" or tr.sessions == 1 then
		Core.toast("⚠️ " .. tr.msg .. " Clone (curious) explores on its own meanwhile.")
	end
	local _, _, hum = Core.char()
	if mode == "lend" then
		if not hum then
			Core.toast("⚠️ Lend needs your character. Wait for it to spawn, then try again.")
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
	-- Without an expert gate, a looping replay rotates through the other sessions.
	local pool = (not expert) and Optimize.rotation(pl) or nil
	local pi = 1
	for i, s2 in ipairs(pool or {}) do
		if s2 == sess then
			pi = i
		end
	end
	G.replay = {
		sess = sess,
		idx = 1,
		clock = 0,
		last = {},
		pool = pool,
		pi = pi,
		method = pl.tune.method,
		tune = pl.tune,
	}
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
	R.clock += dt * math.clamp(Core.Settings.speed or 1, 1, 4)
	while R.idx <= n and acts[R.idx].t <= R.clock do
		local a = acts[R.idx]
		local key = cooldownKey(a)
		local cd = key and Core.Brain.data.cooldowns[key]
		local last = R.last and key and R.last[key]
		if not (cd and last and R.clock - last < cd) then
			apply(a)
			if key and R.last then
				R.last[key] = R.clock
			end
		end
		R.idx += 1
	end
	if R.idx > n then
		if G.loop then
			R.idx = 1
			R.clock = 0
			R.last = {} -- cooldown times belong to the previous loop's clock
			if R.pool and #R.pool > 1 then
				R.pi = R.pi % #R.pool + 1
				R.sess = Optimize.prepare(R.pool[R.pi], R.method, R.tune)
			end
		else
			G.stop("✅ Replay finished")
		end
	end
end

return G
