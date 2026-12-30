-- observer.lua
-- Learns from the local player: movement, sprints, jumps, and UI clicks.
-- Every observed action goes through Observer.record, the single funnel.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Insight = require(script.Parent.insight)

local Observer = { active = false, sess = nil, lastPos = Vector3.zero, acc = 0, wasAir = false }

local T = Core.Tokens
local AI = Core.AI
local SAMPLE = 0.15 -- seconds between samples
local MOVE_MIN = 2 -- studs per sample that count as movement
local SPRINT_SPEED = 20 -- studs per second that count as a sprint

function Observer.start()
	if Observer.active then
		return
	end
	if not Brain.isActive() then
		Core.toast("🧠 Load or create a brain first (Brains tab)")
		return false
	end
	Observer.active = true
	AI.learning = true
	AI.mode = "observing"
	Observer.sess = Core.newSession("self")
	T.cur = T.max
	local _, hrp = Core.char()
	if hrp then
		Observer.lastPos = hrp.Position
	end
	Core.toast("👁 Observer ON (learning from you)")
end

function Observer.stop()
	if not Observer.active then
		return
	end
	Observer.active = false
	AI.learning = false
	if AI.mode == "observing" then
		AI.mode = "idle"
	end
	local pl = Brain.ensurePlace()
	if Observer.sess and #Observer.sess.actions > 2 then
		table.insert(pl.sess, Observer.sess)
	end
	Observer.sess = nil
	Brain.save()
	Core.toast("👁 Observer OFF | brain saved")
end

function Observer.toggle()
	if Observer.active then
		Observer.stop()
	else
		Observer.start()
	end
end

function Observer.record(act, pos, data)
	local s = Observer.sess
	if not s then
		return
	end
	if not Core.tokensSpend(T.cost.rec) then
		return
	end
	local d = data
	if not d and pos then
		d = { x = pos.X, y = pos.Y, z = pos.Z }
	end
	s.actions[#s.actions + 1] = { type = act, t = os.clock() - s.start, data = d }
	if act == "move" and pos then
		Brain.mark(pos, "visited")
	end
	Insight.onAction(act)
end

function Observer.tick(dt)
	if not Observer.active then
		return
	end
	Observer.acc += dt
	if Observer.acc < SAMPLE then
		return
	end
	Observer.acc = 0
	local _, hrp, hum = Core.char()
	if not hrp then
		return
	end
	local delta = (hrp.Position - Observer.lastPos).Magnitude
	if delta > MOVE_MIN then
		local speed = delta / SAMPLE
		Observer.lastPos = hrp.Position
		Observer.record("move", hrp.Position)
		if speed > SPRINT_SPEED then
			Observer.record("sprint", hrp.Position)
		end
	end
	if hum then
		local airborne = hum.FloorMaterial == Enum.Material.Air
		if airborne and not Observer.wasAir then
			Observer.record("jump", hrp.Position)
		end
		Observer.wasAir = airborne
	end
end

return Observer
