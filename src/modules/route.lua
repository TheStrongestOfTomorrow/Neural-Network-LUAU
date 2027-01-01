-- route.lua
-- Route markers (a start and an end per brain) and a raycast pathfinder for clones.
--
-- The planner is A* on a grid of cells. Walkability comes from an `env` with three
-- functions, so the same search runs on real raycasts (Route.worldEnv) and on test grids:
--   env.ground(x, z)     -> y of walkable floor in that column, or nil
--   env.clear(a, b)      -> true if a body can walk straight from a to b
--   env.jumpClear(a, b)  -> true if a jump arc from a to b is clear of walls
-- The search is resumable (Route.step with a budget), so it spreads over frames.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Hazard = require(script.Parent.hazard)

local Route = {}

Route.CELL = 4 -- studs per grid cell
Route.STEP = 3.5 -- walking up or down a height change up to this
Route.DROP = 12 -- falling down this far is allowed (it is costly)
Route.JUMP_UP = 7 -- a jump can gain this much height
Route.JUMP_RANGE = 9 -- and cover this much ground
Route.REACH = 2.5 -- studs: a waypoint counts as reached
Route.MAX_EXPAND = 1500 -- expansions before a search gives up
Route.BEHAVIORS = { "explore", "reach", "cautious" }
Route.BEHAVIOR_NAME = { explore = "Explore", reach = "Reach goal", cautious = "Cautious" }

local function flat(a, b)
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end
Route.flat = flat

-- ===== Binary heap (open list) ==============================================

local function heapPush(h, node)
	h.n += 1
	local i = h.n
	h[i] = node
	while i > 1 do
		local p = i // 2
		if h[p].f <= h[i].f then
			break
		end
		h[p], h[i] = h[i], h[p]
		i = p
	end
end

local function heapPop(h)
	local top = h[1]
	h[1] = h[h.n]
	h[h.n] = nil
	h.n -= 1
	local i = 1
	while true do
		local l, r, m = i * 2, i * 2 + 1, i
		if l <= h.n and h[l].f < h[m].f then
			m = l
		end
		if r <= h.n and h[r].f < h[m].f then
			m = r
		end
		if m == i then
			break
		end
		h[m], h[i] = h[i], h[m]
		i = m
	end
	return top
end

-- ===== Search ===============================================================

local OFFSETS = {}
for dx = -2, 2 do
	for dz = -2, 2 do
		if dx ~= 0 or dz ~= 0 then
			OFFSETS[#OFFSETS + 1] = { dx, dz, math.max(math.abs(dx), math.abs(dz)) == 1 }
		end
	end
end

-- A walk from a to b is only safe if there is floor all the way (a gap shorter than a
-- cell is still a gap). Checked every FLOOR_STEP studs. Environments without
-- floorAlong (tests) are trusted.
Route.FLOOR_STEP = 1.5
function Route.floorAlong(env, a, b)
	if not env.floorAlong then
		return true
	end
	return env.floorAlong(a, b, Route.FLOOR_STEP)
end

local function groundAt(s, ix, iz)
	local k = ix .. ":" .. iz
	local v = s.cache[k]
	if v == nil then
		local y = s.env.ground((ix + 0.5) * Route.CELL, (iz + 0.5) * Route.CELL)
		v = y or false
		s.cache[k] = v
	end
	return v or nil
end

-- Start a search from `from` (a floor-level or body position) to `to`.
function Route.newSearch(env, from, to)
	local s = {
		env = env,
		goal = to,
		open = { n = 0 },
		best = {},
		cache = {},
		closed = {},
		expanded = 0,
		status = "running",
	}
	local fy = env.ground(from.X, from.Z) or (from.Y - 3)
	local start = { x = from.X, y = fy, z = from.Z, g = 0, f = flat(from, to), isStart = true, k = "start" }
	s.best.start = start
	heapPush(s.open, start)
	return s
end

-- Nodes sit at cell centers, so "arrived" means within one cell of the goal. The exact
-- goal is appended to the path as its last waypoint.
local function arrived(s, node)
	local goal = s.goal
	return flat({ X = node.x, Z = node.z }, goal) <= Route.CELL and math.abs(node.y + 3 - goal.Y) <= Route.JUMP_UP
end

local function rebuild(s, node)
	local list = {}
	local cur = node
	while cur do
		table.insert(list, 1, { pos = Vector3.new(cur.x, cur.y + 3, cur.z), jump = cur.jump or false })
		cur = cur.parent
	end
	list[#list + 1] = { pos = s.goal, jump = false }
	-- A jump lands on the next waypoint, so the walker must jump from the one before it.
	for i = 2, #list do
		if list[i].jump then
			list[i - 1].launch = true
		end
	end
	return list
end

local function expand(s, cur)
	local env = s.env
	local here = Vector3.new(cur.x, cur.y, cur.z)
	local cx, cz = math.floor(cur.x / Route.CELL), math.floor(cur.z / Route.CELL)
	for _, o in ipairs(OFFSETS) do
		local nx, nz = cx + o[1], cz + o[2]
		local ny = groundAt(s, nx, nz)
		if ny then
			local center = Vector3.new((nx + 0.5) * Route.CELL, ny, (nz + 0.5) * Route.CELL)
			local dist = flat(here, center)
			local dy = ny - cur.y
			local cost, jump
			if o[3] and math.abs(dy) <= Route.STEP and env.clear(here, center) and Route.floorAlong(env, here, center) then
				cost = dist
			elseif o[3] and dy < -Route.STEP and dy >= -Route.DROP and env.clear(here, center) and Route.floorAlong(env, here, center) then
				cost = dist + 2
			elseif dy > Route.STEP and dy <= Route.JUMP_UP and dist <= Route.JUMP_RANGE and env.jumpClear(here, center) then
				cost = dist * 1.6 + 4
				jump = true
			elseif not o[3] and math.abs(dy) <= Route.STEP and dist <= Route.JUMP_RANGE and env.jumpClear(here, center) then
				-- A flat leap over a gap, within jump range.
				cost = dist * 1.6 + 4
				jump = true
			end
			if cost then
				local k = nx .. ":" .. nz
				local g = cur.g + cost
				local prev = s.best[k]
				if not prev or g < prev.g then
					local node = {
						x = center.X,
						y = ny,
						z = center.Z,
						g = g,
						f = g + flat(center, s.goal),
						parent = cur,
						jump = jump,
						k = k,
					}
					s.best[k] = node
					heapPush(s.open, node)
				end
			end
		end
	end
end

-- Advance the search by up to `budget` expansions. Returns "running", "found" or "failed".
function Route.step(s, budget)
	if s.status ~= "running" then
		return s.status
	end
	local n = 0
	while s.open.n > 0 and n < budget do
		local cur = heapPop(s.open)
		n += 1
		if not s.closed[cur.k] then
			s.closed[cur.k] = true
			if arrived(s, cur) then
				s.path = rebuild(s, cur)
				s.status = "found"
				return s.status
			end
			expand(s, cur)
			s.expanded += 1
			if s.expanded > Route.MAX_EXPAND then
				s.status = "failed"
				return s.status
			end
		end
	end
	if s.open.n == 0 then
		s.status = "failed"
	end
	return s.status
end

-- Run a search to its end (used by tests and by code that can afford the time).
function Route.run(env, from, to)
	local s = Route.newSearch(env, from, to)
	local st = "running"
	while st == "running" do
		st = Route.step(s, 200)
	end
	return st == "found" and s.path or nil, s
end

-- ===== Real world environment (raycasts) ====================================

-- The env for one clone. `exclude` is the clone itself, so its own body is ignored.
function Route.worldEnv(exclude, refY)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { exclude }
	local pl = Brain.isActive() and Brain.ensurePlace() or nil
	local env = {}
	function env.ground(x, z)
		local r = workspace:Raycast(Vector3.new(x, refY + 40, z), Vector3.new(0, -80, 0), params)
		if r and r.Normal and r.Normal.Y >= 0.6 then
			-- Known killers are not standable: the planner must jump over them or go around.
			if Hazard.verdict(pl, Hazard.keyOf(r.Instance)) == "deadly" then
				return nil
			end
			return r.Position.Y
		end
		return nil
	end
	function env.floorAlong(a, b, step)
		local d = flat(a, b)
		local n = math.max(1, math.ceil(d / step))
		for i = 1, n - 1 do
			local t = i / n
			if not env.ground(a.X + (b.X - a.X) * t, a.Z + (b.Z - a.Z) * t) then
				return false
			end
		end
		return true
	end
	function env.clear(a, b)
		-- Two heights: knee and body. Any wall in between blocks the walk.
		for _, h in ipairs({ 1.0, 2.8 }) do
			local o = Vector3.new(a.X, a.Y + h, a.Z)
			local target = Vector3.new(b.X, b.Y + h, b.Z)
			if workspace:Raycast(o, target - o, params) then
				return false
			end
		end
		return true
	end
	function env.jumpClear(a, b)
		local apex = Vector3.new((a.X + b.X) / 2, math.max(a.Y, b.Y) + Route.JUMP_UP * 0.8, (a.Z + b.Z) / 2)
		return env.clear(a, apex) and env.clear(apex, b)
	end
	return env
end

-- ===== Markers ==============================================================

local function toV(p)
	return p and Vector3.new(p.x, p.y, p.z) or nil
end

-- The route of a brain as Vector3 points (nil when not set).
function Route.get(pl)
	local r = (pl and pl.route) or {}
	return { start = toV(r.start), goal = toV(r.goal) }
end

-- One button, three presses: set start, set goal, clear.
function Route.mark()
	if not Brain.isActive() then
		return false, "Load a brain first (Brains tab)"
	end
	local _, hrp = Core.char()
	if not hrp then
		return false, "No character to mark from"
	end
	local pl = Brain.ensurePlace()
	pl.route = pl.route or {}
	local p = hrp.Position
	local msg
	if not pl.route.start then
		pl.route.start = { x = p.X, y = p.Y, z = p.Z }
		msg = "📍 Start set here. Walk to the end and press again."
	elseif not pl.route.goal then
		pl.route.goal = { x = p.X, y = p.Y, z = p.Z }
		msg = "🏁 Goal set here. Now call curious clones: they will try to reach it."
	else
		pl.route = {}
		msg = "🧹 Route cleared"
	end
	Brain.touch()
	Brain.save(true)
	return true, msg
end

function Route.describe(pl)
	local r = Route.get(pl)
	if r.start and r.goal then
		return "Route set: start and goal marked"
	elseif r.start then
		return "Start marked. Walk to the end and press the marker button again."
	end
	return "No route yet. Stand at the start and press the marker button."
end

return Route
