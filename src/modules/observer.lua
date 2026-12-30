-- observer.lua
-- Learns from the local player: movement, sprints, jumps, and UI clicks.
-- Every observed action goes through Observer.record, the single funnel.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Insight = require(script.Parent.insight)
local Sense = require(script.Parent.sense)

local Observer = { active = false, sess = nil, lastPos = Vector3.zero, acc = 0, wasAir = false }

local T = Core.Tokens
local AI = Core.AI
local SAMPLE = 0.15 -- seconds between samples
local MOVE_MIN = 2 -- studs per sample that count as movement
local SPRINT_SPEED = 20 -- studs per second that count as a sprint
local EFFECT_WINDOW = 0.6 -- seconds after a press to watch what it changed
local LIST_CAP = 8 -- max entries kept per effect list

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
	Observer.finishEffect()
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
	local entry = { type = act, t = os.clock() - s.start, data = d }
	s.actions[#s.actions + 1] = entry
	if act == "move" and pos then
		Brain.mark(pos, "visited")
	end
	Insight.onAction(act)
	return entry
end
-- A GUI button was pressed. Record the press, then (after EFFECT_WINDOW) what it
-- did: panels that opened or closed, text that changed, remotes that fired, and
-- how far the player moved while it happened.
function Observer.recordPress(btn)
	if not Observer.sess then
		return
	end
	Observer.finishEffect() -- close out the previous press first
	local entry = Observer.record("ui_click", nil, { path = Core.instPath(btn), text = btn.Text or "" })
	if not entry then
		return
	end
	local _, hrp = Core.char()
	Observer.pending = {
		act = entry,
		before = Core.guiSnapshot(),
		pos = hrp and hrp.Position or nil,
		t0 = os.clock(),
	}
end

function Observer.finishEffect()
	local p = Observer.pending
	if not p then
		return
	end
	Observer.pending = nil
	local d = Core.guiDiff(p.before, Core.guiSnapshot())
	local _, hrp = Core.char()
	local moved = 0
	if hrp and p.pos then
		moved = math.floor((hrp.Position - p.pos).Magnitude + 0.5)
	end
	local remotes = {}
	for key, e in pairs(Sense.Logic.learned) do
		if key:sub(1, 7) == "remote_" and e.lastSeen and e.lastSeen >= p.t0 then
			table.insert(remotes, key:sub(8))
		end
	end
	table.sort(remotes)
	local function cap(list)
		local out = {}
		for i = 1, math.min(#list, LIST_CAP) do
			out[i] = list[i]
		end
		return out
	end
	p.act.data.effect = {
		opened = cap(d.opened),
		closed = cap(d.closed),
		changed = cap(d.changed),
		remotes = cap(remotes),
		moved = moved,
	}
end

function Observer.tick(dt)
	if not Observer.active then
		return
	end
	if Observer.pending and os.clock() - Observer.pending.t0 >= EFFECT_WINDOW then
		Observer.finishEffect()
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
