-- Route markers, raycast pathfinding, and curious clones that reach a goal.
local Brain = __require("modules/brain")
local Core = __require("modules/core")
local Route = __require("modules/route")
local Clone = __require("modules/clone")
local Perf = __require("modules/perf")
local UI = __require("modules/ui")

local function check(c, msg)
	if not c then
		error("ASSERT FAILED: " .. msg, 2)
	end
	print("PASS  " .. msg)
end

local CELL = Route.CELL

-- ===== 1. Planner on small grids (pure: the env is a character grid) =========
-- Legend: '#' wall (blocks walking and jumping), '.' floor, '^' raised floor (6 studs),
-- ' ' hole (no floor; can be jumped if narrow).
local function gridEnv(rows)
	local function ch(x, z)
		local ix, iz = math.floor(x / CELL), math.floor(z / CELL)
		local row = rows[iz + 1]
		if not row or ix < 0 or ix >= #row then
			return nil
		end
		return row:sub(ix + 1, ix + 1)
	end
	local env = {}
	function env.ground(x, z)
		local c = ch(x, z)
		if c == "." then
			return 0
		elseif c == "^" then
			return 6
		end
		return nil
	end
	function env.clear(a, b)
		local d = math.max(Route.flat(a, b), 0.001)
		local steps = math.ceil(d)
		for i = 0, steps do
			local t = i / steps
			local x = a.X + (b.X - a.X) * t
			local z = a.Z + (b.Z - a.Z) * t
			if ch(x, z) == "#" then
				return false
			end
		end
		return true
	end
	env.jumpClear = env.clear
	return env
end

local function cellPos(col, row, y)
	return Vector3.new((col + 0.5) * CELL, y or 0, (row + 0.5) * CELL)
end

-- Walk around a wall that has a gap.
local mazeRows = {
	"...#....",
	"...#....",
	"...#....",
	"...#....",
	"........",
	"...#....",
}
local path1 = Route.run(gridEnv(mazeRows), cellPos(0, 0), cellPos(6, 0))
check(path1 ~= nil and #path1 > 2, "a route around a wall is found")
local wentThroughGap = false
for _, wp in ipairs(path1 or {}) do
	local col, row = math.floor(wp.pos.X / CELL), math.floor(wp.pos.Z / CELL)
	local c = mazeRows[row + 1] and mazeRows[row + 1]:sub(col + 1, col + 1) or "#"
	check(c ~= "#", "no waypoint stands inside a wall") -- printed per waypoint below
	if row == 4 then
		wentThroughGap = true
	end
end
check(wentThroughGap, "the route goes through the gap in the wall")

-- A one-cell hole is jumped; the waypoint is marked as a jump.
local holePath = Route.run(gridEnv({ ".. .." }), cellPos(0, 0), cellPos(4, 0))
check(holePath ~= nil, "a one-cell hole is crossed")
local jumped = false
for _, wp in ipairs(holePath or {}) do
	jumped = jumped or wp.jump
end
check(jumped, "crossing the hole uses a jump waypoint")

-- A two-cell hole is too wide to jump: no route.
local wideHole = Route.run(gridEnv({ ".  .." }), cellPos(0, 0), cellPos(4, 0))
check(wideHole == nil, "a gap too wide to jump has no route")

-- A wall that closes the way completely: no route.
local sealed = Route.run(gridEnv({
	"...#...",
	"...#...",
	"...#...",
}), cellPos(0, 1), cellPos(6, 1))
check(sealed == nil, "a sealed wall has no route (the search gives up)")

-- A raised platform (6 studs) needs a jump; it is not walked up.
local ledge = Route.run(gridEnv({ "..^^" }), cellPos(0, 0), cellPos(3, 0, 9)) -- goal on top of a 6-stud ledge
check(ledge ~= nil, "a raised platform is reachable")
local ledgeJump = false
for _, wp in ipairs(ledge or {}) do
	ledgeJump = ledgeJump or wp.jump
end
check(ledgeJump, "stepping onto a raised platform uses a jump")

-- The search can be paused and resumed, spread over frames.
local s = Route.newSearch(gridEnv(mazeRows), cellPos(0, 0), cellPos(6, 0))
local sawRunning, st = false, "running"
local frames = 0
while st == "running" do
	st = Route.step(s, 2)
	sawRunning = sawRunning or st == "running"
	frames += 1
end
check(sawRunning and frames > 2 and st == "found", "a search resumes across frames with a small budget")

-- ===== 2. Raycast environment (the real world, through workspace:Raycast) ====
local WALL_X = 11
local function fakeRaycast(self, origin, dir, params)
	if dir.Y < -0.5 and math.abs(dir.X) < 0.001 then
		-- A floor under anything we ask about.
		return { Position = Vector3.new(origin.X, 0, origin.Z), Normal = Vector3.new(0, 1, 0) }
	end
	-- A wall at X = 11 for Z between -30 and 30 (a gap beyond that).
	if math.abs(dir.X) > 0.0001 then
		local t = (WALL_X - origin.X) / dir.X
		if t > 0 and t < 1 then
			local z = origin.Z + dir.Z * t
			if z > -30 and z < 30 then
				return { Position = Vector3.new(WALL_X, origin.Y, z), Normal = Vector3.new(-1, 0, 0), Instance = nil }
			end
		end
	end
	if dir.Y < -0.5 then
		return { Position = Vector3.new(origin.X, 0, origin.Z), Normal = Vector3.new(0, 1, 0) }
	end
	return nil
end
workspace.Raycast = fakeRaycast

local env = Route.worldEnv({}, 0)
check(env.clear(Vector3.new(5, 0, 0), Vector3.new(9, 0, 0)) == true, "raycast: open ground is walkable")
check(env.clear(Vector3.new(5, 0, 0), Vector3.new(15, 0, 0)) == false, "raycast: a wall between two points blocks the walk")
check(env.ground(3, 3) ~= nil and math.abs(env.ground(3, 3)) < 0.01, "raycast: the floor under a point is found")

local wallPath = Route.run(env, Vector3.new(0, 0, 0), Vector3.new(20, 0, 0))
check(wallPath ~= nil, "raycast: a route around the wall is found")
local wentAround = false
for _, wp in ipairs(wallPath or {}) do
	wentAround = wentAround or math.abs(wp.pos.Z) > 28
end
check(wentAround, "raycast: the route detours beyond the wall's edge")

-- ===== 3. Markers: one button, three presses, saved with the brain ==========
local hero = Instance.new("Model")
hero.Name = "Tester"
local heroRoot = Instance.new("Part")
heroRoot.Name = "HumanoidRootPart"
heroRoot.Position = Vector3.new(0, 0, 0)
heroRoot.Parent = hero
local heroHum = Instance.new("Humanoid")
heroHum.Name = "Humanoid"
heroHum.Health = 100
heroHum.MaxHealth = 100
heroHum.Parent = hero
Core.LocalPlayer.Character = hero

Brain.create("Obby")
local pl = Core.Brain.data
Perf.tier = 3
check(Route.get(pl).start == nil, "a new brain has no route")
local ok1 = Route.mark()
check(ok1 and Route.get(pl).start ~= nil and Route.get(pl).goal == nil, "first press sets the start")
heroRoot.Position = Vector3.new(30, 0, 0)
Route.mark()
check(Route.get(pl).goal ~= nil and Route.get(pl).goal.X == 30, "second press sets the goal where you are standing")
Route.mark()
check(Route.get(pl).start == nil and Route.get(pl).goal == nil, "third press clears the route")
heroRoot.Position = Vector3.new(0, 0, 0)
Route.mark()
heroRoot.Position = Vector3.new(30, 0, 0)
Route.mark()
Brain.unload()
Brain.activate(Brain.list()[1].id)
pl = Core.Brain.data
check(Route.get(pl).start ~= nil and Route.get(pl).goal ~= nil, "the route is saved with the brain and comes back on load")
check(Route.describe(pl):find("Route set", 1, true) ~= nil, "the route status reads 'Route set'")

-- ===== 4. Curious clones reach the marked goal ===============================
pl.tune.minConf = 0
pl.sess = { { id = 1, type = "self", start = 0, actions = {
	{ type = "move", t = 0, data = { x = 1, y = 0, z = 1 } },
	{ type = "move", t = 1, data = { x = 2, y = 0, z = 1 } },
} } }
Brain.recalc(pl)
check(Route.get(Core.Brain.data).goal ~= nil, "the goal is still marked before the clones start")

Core.Settings.clones = 3
Core.Settings.cloneBehaviors = { "reach", "explore", "cautious" }
check(Clone.cap() == 4, "device tier 3 allows up to 4 clones")
check(Clone.start() == true and Clone.count() == 3, "3 clones spawn at once")
local cloneRoot = nil
for _, m in ipairs(workspace:GetChildren()) do
	if m.Name == "AdaptivityAI_Clone1" then
		cloneRoot = m
	end
end
check(cloneRoot ~= nil, "clones are named and placed in the world")
local ticks = 0
while Clone.reached == 0 and ticks < 4000 do
	Clone.tick(0.1)
	ticks += 1
end
check(Clone.reached >= 1, "a reach clone gets to the marked goal (" .. ticks .. " ticks)")

-- Only the reach clone counts as reaching; the others keep exploring.
check(Clone.list[1].done == true, "the reach clone stops at the goal")
check(Clone.list[2].done ~= true and Clone.list[3].done ~= true, "explore and cautious clones keep going")

-- Behavior changes apply at once.
check(Clone.setBehavior(2, "reach") == true and Clone.list[2].behavior == "reach", "a clone's behavior can be changed while running")
check(Clone.setBehavior(2, "flying") == false, "an unknown behavior is refused")

-- Stopping removes every clone and banks their sessions.
local sessBefore = #pl.sess
Clone.stop()
check(Clone.count() == 0 and not Clone.active, "stop removes every clone")
check(#pl.sess > sessBefore, "each clone's session is banked on stop")

-- The device tier caps the count.
Perf.tier = 5
check(Clone.cap() == 1, "a low-end device allows one clone")
Core.Settings.clones = 5
Clone.start()
check(Clone.count() == 1, "a requested 5 clones is cut to 1 on a low-end device")
Clone.stop()
Perf.tier = 3

-- ===== 5. Settings persist ================================================
Core.Settings.clones = 4
Core.Settings.cloneBehaviors = { "explore", "reach", "cautious" }
Brain.saveSettings()
Core.Settings.clones = 1
Core.Settings.cloneBehaviors = { "explore" }
Brain.loadSettings()
check(Core.Settings.clones == 4 and Core.Settings.cloneBehaviors[2] == "reach", "clone count and behaviors are saved and loaded")
Core.Settings.clones = 1
Core.Settings.cloneBehaviors = { "explore" }
Brain.saveSettings()

-- ===== 6. The panel renders the new controls ==============================
UI.refresh()
UI.showPage("settings")
UI.renderSettings()
UI.showPage("home")
UI.refresh()
check(UI.B and UI.B.theme and UI.B.route and UI.cloneRows ~= nil, "the settings and home pages were built (not skipped)")
UI.setClones("3")
check(Core.Settings.clones == 3 and #UI.cloneRows:GetChildren() >= 3, "typing 3 in the clone box shows 3 behavior buttons")
UI.setClones("0")
check(Core.Settings.clones == 3, "a clone count of 0 is refused")
UI.setClones("2.5")
check(Core.Settings.clones == 3, "a fractional clone count is refused")
UI.setClones("99")
check(Core.Settings.clones == 3, "a clone count above the max is refused")
UI.setClones("8")
check(Core.Settings.clones == Clone.cap(), "a count above the device cap is cut to the cap")
UI.setClones("2")
UI.cycleBehavior(1)
check(Core.Settings.cloneBehaviors[1] == "reach", "tapping a clone's button cycles explore -> reach")
UI.cycleBehavior(1)
check(Core.Settings.cloneBehaviors[1] == "cautious", "and then -> cautious")
UI.cycleBehavior(1)
check(Core.Settings.cloneBehaviors[1] == "explore", "and back to explore")
UI.setClones("1")
check(UI.B.route.Text ~= nil, "the route button shows its next action")
print("ALL ROUTE TESTS PASSED")
