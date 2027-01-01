-- Hazards (kill bricks), tight gaps, launch jumps, and what the observer learns from hurt.
local Brain = __require("modules/brain")
local Core = __require("modules/core")
local Route = __require("modules/route")
local Hazard = __require("modules/hazard")
local Clone = __require("modules/clone")
local Observer = __require("modules/observer")
local Perf = __require("modules/perf")

local function check(c, msg)
	if not c then
		error("ASSERT FAILED: " .. msg, 2)
	end
	print("PASS  " .. msg)
end

local function make(cls, name, parent, props)
	local o = Instance.new(cls)
	o.Name = name
	for k, v in pairs(props or {}) do
		o[k] = v
	end
	o.Parent = parent
	return o
end

-- ===== 1. Evidence rules (pure) ==============================================
check(Hazard.verdictOf(nil) == nil, "no evidence means no verdict")
check(Hazard.verdictOf({ hurt = 1, dead = 0, safe = 0 }) == "deadly", "one hurt with no safe walks is deadly")
check(Hazard.verdictOf({ hurt = 0, dead = 1, safe = 0 }) == "deadly", "one death is deadly")
check(Hazard.verdictOf({ hurt = 0, dead = 0, safe = 1 }) == nil, "one safe walk is not yet enough to call it safe")
check(Hazard.verdictOf({ hurt = 0, dead = 0, safe = 2 }) == "safe", "two safe walks with no hurt: safe")
check(Hazard.verdictOf({ hurt = 1, dead = 0, safe = 2 }) == "deadly", "two safe walks do not overrule one hurt")
check(Hazard.verdictOf({ hurt = 1, dead = 0, safe = 3 }) == "safe", "three safe walks overrule one hurt")
check(Hazard.verdictOf({ hurt = 0, dead = 1, safe = 4 }) == "deadly", "a death (weight 2) needs six safe walks to overrule")

-- ===== 2. Memory per place ===================================================
Brain.create("HazardTests")
local pl = Brain.ensurePlace()
check(pl.hazards ~= nil, "a place has a hazard memory")
Hazard.recordSafe(pl, "Workspace/Floor") -- never hurt: not recorded
check(pl.hazards["Workspace/Floor"] == nil, "a safe walk on a part that never hurt is not stored")
Hazard.recordHurt(pl, "Workspace/KillBrick", 30)
check(Hazard.verdict(pl, "Workspace/KillBrick") == "deadly", "a hurt part is deadly in the place memory")
check(pl.hazards["Workspace/KillBrick"].lastDmg == 30, "the hurt amount is kept")
Hazard.recordDeath(pl, "Workspace/Spikes")
check(Hazard.verdict(pl, "Workspace/Spikes") == "deadly", "a death is deadly")

-- The cap: the least-evidenced part is dropped, never the deadly ones.
for i = 1, Hazard.CAP + 20 do
	Hazard.recordHurt(pl, "Workspace/Bulk" .. i, 1)
end
local count = 0
for _ in pairs(pl.hazards) do
	count += 1
end
check(count <= Hazard.CAP, "the hazard memory stays within its cap")
check(Hazard.verdict(pl, "Workspace/KillBrick") == "deadly", "the cap keeps the strongest evidence")

-- ===== 3. Planner on 1-stud maps ============================================
-- Legend: '.' floor, '#' wall, '!' a known killer (no floor for the planner unless safe),
-- ' ' no floor at all. One character is one stud.
local function mapEnv(lines, opts)
	opts = opts or {}
	local function ch(x, z)
		local ix, iz = math.floor(x) + 1, math.floor(z) + 1
		local row = lines[iz]
		if not row or ix < 1 or ix > #row then
			return nil
		end
		return row:sub(ix, ix)
	end
	local env = {}
	function env.ground(x, z)
		local c = ch(x, z)
		if c == "." then
			return 0
		elseif c == "!" then
			if opts.safe then
				return 0
			end
			return nil
		end
		return nil
	end
	function env.clear(a, b)
		local d = math.max(Route.flat(a, b), 0.001)
		local n = math.ceil(d * 2)
		for i = 0, n do
			local t = i / n
			if ch(a.X + (b.X - a.X) * t, a.Z + (b.Z - a.Z) * t) == "#" then
				return false
			end
		end
		return true
	end
	env.jumpClear = env.clear
	if opts.noFloorCheck then
		return env
	end
	function env.floorAlong(a, b, step)
		local d = Route.flat(a, b)
		local n = math.max(1, math.ceil(d / step))
		for i = 1, n - 1 do
			local t = i / n
			if not env.ground(a.X + (b.X - a.X) * t, a.Z + (b.Z - a.Z) * t) then
				return false
			end
		end
		return true
	end
	return env
end

local function hasLaunch(path)
	for _, wp in ipairs(path or {}) do
		if wp.launch then
			return true
		end
	end
	return false
end

local function stands(path, pred)
	for _, wp in ipairs(path or {}) do
		if pred(wp.pos.X, wp.pos.Z) then
			return true
		end
	end
	return false
end

local function rows(...)
	return { ... }
end

-- Detour: a killer strip blocks the direct way, but there is a way round it.
local detourMap = {}
for z = 1, 12 do
	local line = string.rep(".", 32)
	if z <= 6 then
		line = line:sub(1, 11) .. "!!!!" .. line:sub(16)
	end
	detourMap[z] = line
end
local detour = Route.run(mapEnv(detourMap), Vector3.new(2, 0, 2), Vector3.new(28, 0, 2))
check(detour ~= nil, "a route round a killer strip is found")
check(not stands(detour, function(x, z) return x >= 11 and x < 15 and z < 6 end), "the route never stands on the killer strip")
check(not hasLaunch(detour), "with a safe way round, the route does not jump")

-- One killer cell across the way, no detour: jump over it, never stand on it.
local leapMap = {}
for z = 1, 8 do
	leapMap[z] = string.rep(".", 10) .. "!!!!" .. string.rep(".", 14)
end
local leap = Route.run(mapEnv(leapMap), Vector3.new(2, 0, 4), Vector3.new(26, 0, 4))
check(leap ~= nil, "a one-cell killer with no detour is jumped over")
check(hasLaunch(leap), "the route launches a jump before the killer")
check(not stands(leap, function(x) return x >= 10 and x < 14 end), "the route never stands on the killer")

-- Three killer cells: too wide to jump, so there is no safe route at all.
local wideMap = {}
for z = 1, 8 do
	wideMap[z] = string.rep(".", 10) .. string.rep("!", 12) .. string.rep(".", 10)
end
local wide = Route.run(mapEnv(wideMap), Vector3.new(2, 0, 4), Vector3.new(30, 0, 4))
check(wide == nil, "a killer too wide to jump over gives no route (the clone waits, it does not walk in)")

-- The same one-cell killer, but the brain knows it is safe: walk over it, no jump.
local safeWalk = Route.run(mapEnv(leapMap, { safe = true }), Vector3.new(2, 0, 4), Vector3.new(26, 0, 4))
check(safeWalk ~= nil, "a part known to be safe can be walked over")
check(not hasLaunch(safeWalk), "a known-safe part needs no jump")

-- Tight gap: 2 studs of nothing between two floors. Both cell centers are floor, but the
-- walk between them crosses the gap, so the planner must jump it instead of walking.
local gapMap = {}
for z = 1, 8 do
	gapMap[z] = string.rep(".", 20) .. "  " .. string.rep(".", 12)
end
local gap = Route.run(mapEnv(gapMap), Vector3.new(2, 0, 4), Vector3.new(30, 0, 4))
check(gap ~= nil and hasLaunch(gap), "a 2-stud gap is jumped, not walked into")
local gapNoCheck = Route.run(mapEnv(gapMap, { noFloorCheck = true }), Vector3.new(2, 0, 4), Vector3.new(30, 0, 4))
check(gapNoCheck ~= nil and not hasLaunch(gapNoCheck), "without the floor check the planner would walk into the gap (the check matters)")

-- ===== 4. A clone in a fake world: gap, killer strip, and launch points ======
-- The world: floor everywhere except a gap and/or a killer strip along x. No walls.
local killPart = make("Part", "KillBrick", workspace, { Position = Vector3.new(22, 0, 0) })
__world = { gap = nil, kill = nil }
workspace.Raycast = function(self, origin, dir, params)
	-- Only straight-down rays are floor probes. Sloped rays (a jump arc) see no walls here.
	if dir.Y < -0.5 and math.abs(dir.X) < 0.001 and math.abs(dir.Z) < 0.001 then
		local x = origin.X
		local w = __world
		if w.gap and x >= w.gap[1] and x < w.gap[2] then
			return nil
		end
		if w.kill and x >= w.kill[1] and x < w.kill[2] then
			return { Position = Vector3.new(x, 0, origin.Z), Normal = Vector3.new(0, 1, 0), Instance = killPart }
		end
		return { Position = Vector3.new(x, 0, origin.Z), Normal = Vector3.new(0, 1, 0), Instance = workspace }
	end
	return nil
end

local hero = make("Model", "Tester", nil, {})
local heroRoot = make("Part", "HumanoidRootPart", hero, { Position = Vector3.new(0, 0, 0) })
make("Humanoid", "Humanoid", hero, { Health = 100, MaxHealth = 100 })
Core.LocalPlayer.Character = hero
Perf.tier = 3

-- Runs one reach clone from x=0 to x=40 and returns where it jumped and where it went.
local function walkClone(label, prep)
	Brain.create(label)
	local p = Brain.ensurePlace()
	p.tune.minConf = 0
	p.sess = { { id = 1, type = "self", start = 0, actions = { { type = "move", t = 0, data = { x = 1, y = 0, z = 1 } } } } }
	Brain.recalc(p)
	if prep then
		prep(p) -- set up this brain's hazards, after it exists
	end
	Core.Settings.clones = 1
	Core.Settings.cloneBehaviors = { "reach" }
	p.route = {}
	heroRoot.Position = Vector3.new(0, 0, 0)
	Route.mark()
	heroRoot.Position = Vector3.new(40, 0, 0)
	Route.mark()
	check(Clone.start() == true, label .. ": the clone starts")
	local jumps, xs = {}, {}
	local slot = Clone.list[1]
	local model = slot.model
	local hum = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	for _ = 1, 4000 do
		Clone.tick(0.1)
		if hum.Jump then
			table.insert(jumps, root.Position.X)
			hum.Jump = false
		end
		table.insert(xs, root.Position.X)
		if Clone.reached > 0 then
			break
		end
	end
	return jumps, xs, Clone.reached, slot
end

-- 4a. A one-stud-wide gap in the floor: the clone jumps at the launch point and lands past it.
__world = { gap = { 20, 24 }, kill = nil }
local jumps, xs, reached = walkClone("gap")
check(reached >= 1, "a clone crosses a 4-stud gap to the goal")
check(#jumps >= 1 and jumps[1] >= 14 and jumps[1] <= 20, "the jump is pressed at the launch point before the gap (x = " .. tostring(jumps[1]) .. ")")
local inGap = false
for _, x in ipairs(xs) do
	if x >= 20 and x < 24 then
		inGap = true
	end
end
check(not inGap, "the clone never stands in the gap")
Clone.stop()

-- 4b. A learned killer strip across the way: the clone jumps over it, never on it.
__world = { gap = nil, kill = { 20, 24 } }
jumps, xs, reached = walkClone("killer", function(p)
	Hazard.recordHurt(p, Hazard.keyOf(killPart), 100)
end)
check(reached >= 1, "a clone crosses a learned killer strip to the goal")
check(#jumps >= 1, "the clone jumps over the killer instead of walking on it")
local onKiller = false
for _, x in ipairs(xs) do
	if x >= 20 and x < 24 then
		onKiller = true
	end
end
check(not onKiller, "the clone never stands on the learned killer")
Clone.stop()

-- 4c. The same strip, but the brain has proven it safe: walk over, no jump needed.
jumps, xs, reached = walkClone("safe", function(p)
	p.hazards = { [Hazard.keyOf(killPart)] = { hurt = 1, dead = 0, safe = 3, lastDmg = 0 } }
end)
check(reached >= 1, "a clone walks over a part proven safe")
check(#jumps == 0, "a part proven safe is not jumped over")
Clone.stop()

-- 4d. A killer strip too wide to jump: the clone waits and does not walk in.
__world = { gap = nil, kill = { 20, 40 } }
jumps, xs, reached = walkClone("wide", function(p)
	Hazard.recordHurt(p, Hazard.keyOf(killPart), 100)
end)
local walkedIn = false
for _, x in ipairs(xs) do
	if x >= 20 then
		walkedIn = true
	end
end
check(reached == 0 and not walkedIn, "with no safe route the clone waits and never walks into the killer")
check(Clone.list[1].fails >= 1, "the clone tried to plan, found no safe route, and waited to try again")
Clone.stop()
__world = { gap = nil, kill = nil }

-- ===== 5. The observer learns from hurt, death, falls, and safe walk-overs ==
Brain.create("HazardObserver")
local op = Brain.ensurePlace()
Observer.start()
check(Observer.active, "the observer is running")

-- 5a. Touch the killer, lose health with no enemy near: the part is learned as deadly.
heroRoot.Position = Vector3.new(21, 0, 0)
Observer.lastTouch[killPart] = nil
Observer.onTouch(killPart)
local hkey = Hazard.keyOf(killPart)
local hurtBefore = op.hazards and op.hazards[hkey] and op.hazards[hkey].hurt or 0
Observer.onHurt(25)
check(op.hazards[hkey] ~= nil and op.hazards[hkey].hurt == hurtBefore + 1, "a hurt right after touching a part, no enemy near, is learned as a hazard")
check(Hazard.verdict(op, hkey) == "deadly", "the learned hurt makes the part deadly")

-- 5b. A death on a touched part counts as a death.
Observer.lastTouch[killPart] = nil
Observer.onTouch(killPart)
Observer.onDeath()
check(op.hazards[hkey].dead == 1, "a death on a touched part is recorded as a death")

-- 5c. A fall is not a hazard: a long fall that ends in damage teaches nothing.
local beforeFall = op.hazards[hkey].hurt
Observer.lastFall = true
Observer.lastLandAt = os.clock()
Observer.lastTouch[killPart] = nil
Observer.onTouch(killPart)
Observer.onHurt(10)
check(op.hazards[hkey].hurt == beforeFall, "damage right after a long fall is not learned as a hazard")
Observer.lastFall = nil

-- 5d. Walking on a known part with no damage counts as a safe walk.
local safeBefore = op.hazards[hkey].safe
Observer.pending = nil
Observer.lastTouch[killPart] = nil
Observer.onTouch(killPart)
Observer.finishEffect()
check(op.hazards[hkey].safe == safeBefore + 1, "a touch with no damage counts as a safe walk-over for a known part")
Observer.stop()

-- ===== 6. Standing still costs nothing; explore skips known killers ==========
-- 6a. A clone whose walk is stopped records one sample, then nothing (no token drain).
__world = { gap = nil, kill = nil }
Brain.create("IdleTokens")
local ip = Brain.ensurePlace()
ip.tune.minConf = 0
ip.sess = { { id = 1, type = "self", start = 0, actions = { { type = "move", t = 0, data = { x = 1, y = 0, z = 1 } } } } }
Brain.recalc(ip)
ip.route = {}
Core.Settings.clones = 1
Core.Settings.cloneBehaviors = { "reach" }
heroRoot.Position = Vector3.new(0, 0, 0)
Route.mark()
heroRoot.Position = Vector3.new(40, 0, 0)
Route.mark()
Core.Settings.thinking = true
Core.Tokens.max = 500
Core.Tokens.cur = 500
check(Clone.start() == true, "idle test: a clone starts with a route")
local idleSlot = Clone.list[1]
local idleHum = idleSlot.model:FindFirstChildOfClass("Humanoid")
idleHum.MoveTo = function() end -- the clone is held in place: it has a path but does not walk
local before = Core.Tokens.cur
for _ = 1, 600 do
	Clone.tick(0.1)
end
local spent = before - Core.Tokens.cur
check(spent <= 0.41, "a clone standing still for 60 s spends at most one sample (" .. string.format("%.2f", spent) .. " tokens)")
Clone.stop()

-- 6b. Explore never picks a cell whose floor is a known killer, even if it scores highest.
__world = { gap = nil, kill = { 20, 24 } }
local ep = Brain.ensurePlace()
Hazard.recordHurt(ep, Hazard.keyOf(killPart), 100)
ep.mental = {
	killerCell = { x = 22, y = 0, z = 0, visits = 1, tag = "safe" }, -- best score, but on the killer
	floorCell = { x = 26, y = 0, z = 0, visits = 1, tag = "safe" }, -- safe floor, a little lower
}
heroRoot.Position = Vector3.new(-40, 0, 0)
local pick = Clone.pickTarget(heroRoot, "explore", nil)
check(pick.X == 26, "explore skips the killer cell and picks the safe floor (picked x = " .. tostring(pick.X) .. ")")
__world = { gap = nil, kill = nil }

print("ALL HAZARD TESTS PASSED")
