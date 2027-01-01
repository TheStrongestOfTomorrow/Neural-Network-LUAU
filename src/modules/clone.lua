-- clone.lua
-- Curious clones: ghost bodies that explore the places the player has been, or
-- walk to a marked route's goal. Several clones run at once, each with its own
-- behavior. Crowd observation (other players' movement) feeds the mental map.
--
-- Behaviors:
--   explore   wanders to unvisited or well-spaced cells of the mental map
--   reach     plans a raycast path to the marked goal, and stops when it arrives
--   cautious  explores only ground the player has walked on at least twice

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Perf = require(script.Parent.perf)
local Learning = require(script.Parent.learning)
local Optimize = require(script.Parent.optimize)
local Route = require(script.Parent.route)
local Hazard = require(script.Parent.hazard)

local C = {
	active = false,
	curious = false,
	list = {}, -- one slot per clone
	reached = 0, -- clones that reached a marked goal this run
	crowdSess = nil,
	afk = 0,
	trackers = {},
	planCursor = 1,
}

local T = Core.Tokens
local AI = Core.AI
local CROWD_MIN_DIST = 3
local CROWD_AFK_FLUSH = 20
local SAMPLE = 0.5
local PLAN_EXPANSIONS = 4 -- planner expansions per frame, shared by all clones (raycasts are costly)
local SPEED = 16
local SLOT_SPACING = 2.5 -- studs between clones spawned at the same start point

-- Most clones a device tier allows (the typed setting is limited to this).
local TIER_CLONE_CAP = { [1] = 8, [2] = 8, [3] = 4, [4] = 2, [5] = 1 }

function C.cap()
	return math.min(Core.CLONES_MAX, TIER_CLONE_CAP[Perf.tier] or 1)
end

function C.count()
	return #C.list
end

local function behaviorOf(i)
	return Core.Settings.cloneBehaviors[i] or "explore"
end

local function slotHrp(slot)
	return slot.model and slot.model:FindFirstChild("HumanoidRootPart")
end

local function slotHum(slot)
	return slot.model and slot.model:FindFirstChildOfClass("Humanoid")
end

-- Other players' movement, recorded as crowd_move.
local function crowdTick(dt)
	C.afk += dt
	for _, p in ipairs(Core.Players:GetPlayers()) do
		if p ~= Core.LocalPlayer and p.Character then
			local h = p.Character:FindFirstChild("HumanoidRootPart")
			if h then
				local last = C.trackers[p.UserId]
				if not last then
					C.trackers[p.UserId] = h.Position
				elseif (h.Position - last).Magnitude > CROWD_MIN_DIST then
					C.trackers[p.UserId] = h.Position
					if Core.tokensSpend(T.cost.rec) then
						C.crowdSess = C.crowdSess or Core.newSession("crowd")
						local pos = h.Position
						C.crowdSess.actions[#C.crowdSess.actions + 1] = {
							type = "crowd_move",
							t = os.clock() - C.crowdSess.start,
							data = { x = pos.X, y = pos.Y, z = pos.Z },
						}
						Brain.mark(pos, "crowd_visited")
						Brain.touch()
						C.afk = 0
					end
				end
			end
		end
	end
	-- Quiet for a while: bank the crowd session so it is not lost.
	if C.crowdSess and C.afk > CROWD_AFK_FLUSH and #C.crowdSess.actions > 5 then
		table.insert(Brain.ensurePlace().sess, C.crowdSess)
		C.crowdSess = nil
		C.afk = 0
		Brain.save()
	end
end

-- Pick a waypoint for an exploring clone. "cautious" only takes well-walked cells.
-- Candidates are ranked first; the best few are checked for a known killer underfoot,
-- so a clone does not pick a target it would have to walk into.
local PICK_CHECKS = 6 -- how many top candidates get a floor check (one raycast each)

local function pickTarget(hrp, behavior, exclude)
	local pl = Brain.ensurePlace()
	local cands = {}
	local near, far = Perf.lodBands.near, Perf.lodBands.far
	for _, lm in pairs(pl.mental) do
		local pos = Vector3.new(lm.x, lm.y, lm.z)
		local dist = (hrp.Position - pos).Magnitude
		local visits = lm.visits or 0
		local allowed = behavior ~= "cautious" or visits >= 2
		if allowed and dist > near and dist < far then
			local score = (lm.tag == "danger" and -50 or 0)
				+ (lm.tag == "safe" and 10 or 0)
				+ (visits < 3 and 30 or 0)
				+ Learning.spatialInfluence(dist, 80) * 20
				+ Optimize.targetBonus(pl, lm)
			cands[#cands + 1] = { pos = pos, score = score }
		end
	end
	table.sort(cands, function(a, b)
		return a.score > b.score
	end)
	for i = 1, math.min(PICK_CHECKS, #cands) do
		if not Hazard.deadlyAt(cands[i].pos, exclude) then
			return cands[i].pos
		end
	end
	return hrp.CFrame.LookVector * 20 + hrp.Position
end
C.pickTarget = pickTarget

local function walkTo(slot, pos)
	local hum = slotHum(slot)
	if not hum then
		return
	end
	hum.WalkSpeed = SPEED
	hum:MoveTo(pos)
end

local LAUNCH_RANGE = 2.5 -- studs from a launch point where the jump is pressed
local CHECK_EVERY = 0.25 -- seconds between forward checks while following a path
local NO_ROUTE_WAIT = 3 -- seconds to wait before planning again after no route
local MOVE_MIN = 1.5 -- studs a clone must move before its next sample is recorded

-- Clone one step: choose a target, plan a raycast route (spread over frames),
-- follow it, and sample the movement into this clone's own session.
local function stepSlot(slot, dt, planning)
	local hrp = slotHrp(slot)
	if not hrp or slot.done then
		return
	end
	local pl = Brain.ensurePlace()
	local route = Route.get(pl)
	local behavior = slot.behavior
	if behavior == "reach" and not route.goal then
		if not slot.noGoalWarned then
			slot.noGoalWarned = true
			Core.toast("⚠️ Clone has no goal yet: mark a start and an end with the route button. Exploring instead.")
		end
		behavior = "explore"
	end

	-- Arrived at the marked goal.
	if behavior == "reach" and route.goal and Route.flat(hrp.Position, route.goal) < Route.REACH * 2 then
		slot.done = true
		slot.path = nil
		slot.search = nil
		C.reached += 1
		Core.toast("🏁 A clone reached the goal")
		return
	end

	-- Stuck while following a path: try a jump, then replan.
	if slot.path and (hrp.Position - slot.lastPos).Magnitude < 0.5 then
		slot.stuck += dt
		if slot.stuck > 1.5 and slot.stuck < 2.5 then
			local hum = slotHum(slot)
			if hum then
				hum.Jump = true
			end
		elseif slot.stuck >= 2.5 then
			slot.stuck = 0
			slot.path = nil
			slot.search = nil
		end
	else
		slot.stuck = 0
		slot.lastPos = hrp.Position
	end

	-- After no route, wait before trying again (the world may look different by then).
	if slot.wait and slot.wait > 0 then
		slot.wait -= dt
		if slot.wait > 0 then
			return
		end
		slot.wait = nil
	end

	-- Plan when there is no path left.
	if not slot.path or slot.idx > #slot.path then
		if not slot.search then
			local target = (behavior == "reach" and route.goal) or pickTarget(hrp, behavior, slot.model)
			slot.target = target
			slot.env = Route.worldEnv(slot.model, hrp.Position.Y)
			slot.search = Route.newSearch(slot.env, hrp.Position, target)
		end
		if planning then
			local st = Route.step(slot.search, PLAN_EXPANSIONS)
			if st == "found" then
				slot.path = slot.search.path
				slot.idx = 1 -- the start node is kept so a jump from the spot works
				slot.search = nil
				slot.fails = 0
			elseif st == "failed" then
				-- No safe route: do not walk at the target (it may cross a known killer).
				-- Wait, then plan again with what has been learned since.
				slot.fails += 1
				slot.search = nil
				slot.path = nil
				slot.wait = NO_ROUTE_WAIT
				if behavior == "reach" and slot.fails == 3 then
					Core.toast("⚠️ No safe route to the goal yet. The clone waits and tries again.")
				end
			end
		end
	end

	local wp = slot.path and slot.path[slot.idx]
	if wp then
		-- Launch point: press jump here, so the gap or ledge is cleared.
		if wp.launch and Route.flat(hrp.Position, wp.pos) <= LAUNCH_RANGE then
			local hum = slotHum(slot)
			if hum and hum.FloorMaterial ~= Enum.Material.Air then
				hum.Jump = true
			end
		end
		-- Forward check: a wall or a newly learned killer on a flat segment means replan.
		slot.checkAcc = (slot.checkAcc or 0) + dt
		if slot.checkAcc >= CHECK_EVERY and not wp.launch and slot.env and math.abs(wp.pos.Y - hrp.Position.Y) <= Route.STEP then
			slot.checkAcc = 0
			if not slot.env.clear(hrp.Position, wp.pos) or not Route.floorAlong(slot.env, hrp.Position, wp.pos) then
				slot.path = nil
				slot.search = nil
				wp = nil
			end
		end
	end
	if wp then
		walkTo(slot, wp.pos)
		if Route.flat(hrp.Position, wp.pos) < Route.REACH then
			slot.idx += 1
		end
	end

	-- Sample movement at a steady cadence, and only when the clone has really moved.
	-- A standing clone records nothing, so it does not spend tokens.
	slot.sampleAcc += dt
	if slot.sampleAcc >= SAMPLE then
		slot.sampleAcc = 0
		local pos = hrp.Position
		local moved = slot.lastRec and Route.flat(pos, slot.lastRec) or math.huge
		if moved >= MOVE_MIN and Core.tokensSpend(T.cost.rec) then
			slot.lastRec = pos
			slot.sess.actions[#slot.sess.actions + 1] = {
				type = "curious_move",
				t = os.clock() - slot.sess.start,
				data = { x = pos.X, y = pos.Y, z = pos.Z },
			}
		end
	end
end

local function newSlot(model, i)
	return {
		model = model,
		index = i,
		behavior = behaviorOf(i),
		sess = Core.newSession("curious"),
		path = nil,
		idx = 1,
		search = nil,
		stuck = 0,
		lastPos = Vector3.zero,
		sampleAcc = 0,
		fails = 0,
		done = false,
	}
end

function C.tick(dt)
	if not C.active then
		return
	end
	crowdTick(dt)
	-- Planning budget is shared: one round-robin pass over the clones per frame.
	local n = #C.list
	for k = 0, n - 1 do
		local idx = ((C.planCursor - 1 + k) % math.max(1, n)) + 1
		local slot = C.list[idx]
		if slot then
			stepSlot(slot, dt, k == 0)
		end
	end
	if n > 0 then
		C.planCursor = C.planCursor % n + 1
	end
end

-- Remove every clone, banking each one's session when it recorded something.
local function removeAll()
	for _, slot in ipairs(C.list) do
		if #slot.sess.actions > 2 then
			table.insert(Brain.ensurePlace().sess, slot.sess)
		end
		Core.destroy(slot.model)
	end
	C.list = {}
end

function C.start()
	if not Brain.isActive() then
		Core.toast("🧠 Load or create a brain first (Brains tab)")
		return false
	end
	local pl = Brain.ensurePlace()
	if #pl.sess == 0 then
		Core.toast("⚠️ Observe first!")
		return false
	end
	-- Low confidence does not block exploring: the clones wander the known map and
	-- learn, instead of copying a recording the brain is not yet sure of.
	local exploring = not Brain.gate(pl)
	if exploring then
		Core.toast(string.format(
			"🫥 Confidence %d%% is below %d%%: exploring on its own. Train longer for better copies.",
			math.floor(pl.conf.seq),
			pl.tune.minConf
		))
	end
	removeAll()
	local want = math.min(Core.Settings.clones or 1, C.cap())
	local route = Route.get(pl)
	for i = 1, want do
		local model = Core.makeGhost("AdaptivityAI_Clone" .. i)
		if not model then
			Core.toast("⚠️ No character to clone")
			break
		end
		local slot = newSlot(model, i)
		table.insert(C.list, slot)
		local hrp = slotHrp(slot)
		if route.start then
			-- Spawn at the marked start point, spread out a little.
			local offset = (i - 1) * SLOT_SPACING
			local at = route.start + Vector3.new(offset, 0, 0)
			model:PivotTo(CFrame.new(at))
			if hrp then
				slot.lastPos = at
			end
		elseif hrp then
			slot.lastPos = hrp.Position
		end
	end
	if #C.list == 0 then
		return false
	end
	C.active = true
	C.curious = true
	C.exploring = exploring
	C.reached = 0
	AI.mode = "curious_clone"
	local note = route.start and (route.goal and " from the marked start" or " from the marked start (no goal yet)") or ""
	Core.toast(string.format("👻 %d clone(s) spawned%s | curious learning ON", #C.list, note))
	return true
end

-- Change one clone's behavior. Takes effect at once, even while clones run.
function C.setBehavior(i, behavior)
	local valid = false
	for _, b in ipairs(Route.BEHAVIORS) do
		valid = valid or b == behavior
	end
	if not valid then
		return false
	end
	Core.Settings.cloneBehaviors[i] = behavior
	local slot = C.list[i]
	if slot then
		slot.behavior = behavior
		slot.path = nil
		slot.search = nil
		slot.done = false
		slot.noGoalWarned = false
	end
	return true
end

function C.stop()
	if not C.active then
		return
	end
	C.active = false
	C.curious = false
	removeAll()
	if C.crowdSess and #C.crowdSess.actions > 2 then
		table.insert(Brain.ensurePlace().sess, C.crowdSess)
	end
	C.crowdSess = nil
	if AI.mode == "curious_clone" then
		AI.mode = "idle"
	end
	Brain.save()
	Core.toast("🛑 Clones reclaimed")
end

function C.toggle()
	if C.active then
		C.stop()
	else
		C.start()
	end
end

return C
