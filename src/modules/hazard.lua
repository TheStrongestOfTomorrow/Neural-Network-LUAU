-- hazard.lua
-- What the player learned about world parts that hurt: kill bricks, spikes, lava.
-- Evidence comes from observation (observer.lua): health dropped while standing on or
-- touching a part with no enemy near, or the character died there. A part the player
-- walked on with no damage counts as safe.
--
-- Verdicts (per part, kept per place in pl.hazards):
--   "deadly"  the part hurt or killed the player, and the brain has no strong proof it is safe
--   "safe"    the player walked on it at least SAFE_MIN times and it never hurt them
--   nil       no evidence either way (the planner treats it as ordinary ground)
--
-- Falls are not hazards: a long drop that ends in damage is skipped by the observer.
-- Pure functions over the memory table, plus a raycast helper to find the floor.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)

local Hazard = {}

Hazard.SAFE_MIN = 2 -- safe walk-overs needed before a part counts as safe
Hazard.SAFE_RATIO = 3 -- safe walk-overs per recorded hurt needed to overrule the hurt
Hazard.DEATH_WEIGHT = 2 -- one death counts as this many hurts
Hazard.CAP = 300 -- parts remembered per place; the weakest evidence is dropped first

local keyCache = setmetatable({}, { __mode = "k" })

-- A stable key for a part: its world path. Cached per instance.
function Hazard.keyOf(part)
	if not part then
		return nil
	end
	local k = keyCache[part]
	if not k then
		k = Core.worldPath(part)
		keyCache[part] = k
	end
	return k
end

-- The part under the player's feet, or nil. Excludes the character.
function Hazard.floorPart(hrp)
	if not hrp then
		return nil
	end
	local char = Core.LocalPlayer.Character
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char }
	local r = workspace:Raycast(hrp.Position + Vector3.new(0, 1, 0), Vector3.new(0, -7, 0), params)
	return r and r.Instance or nil
end

-- Is the floor under a point a known killer? One raycast, used to check a few targets.
function Hazard.deadlyAt(pos, exclude)
	local pl = Brain.isActive() and Brain.ensurePlace() or nil
	if not pl or not pl.hazards or next(pl.hazards) == nil then
		return false -- nothing learned yet: no raycast needed
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { exclude, Core.LocalPlayer.Character }
	local r = workspace:Raycast(pos + Vector3.new(0, 3, 0), Vector3.new(0, -8, 0), params)
	return r ~= nil and Hazard.verdict(pl, Hazard.keyOf(r.Instance)) == "deadly"
end

-- Pure verdict from the evidence counts.
function Hazard.verdictOf(e)
	if not e then
		return nil
	end
	local bad = (e.hurt or 0) + Hazard.DEATH_WEIGHT * (e.dead or 0)
	local safe = e.safe or 0
	if bad == 0 then
		return (safe >= Hazard.SAFE_MIN) and "safe" or nil
	end
	if safe >= Hazard.SAFE_RATIO * bad and safe >= Hazard.SAFE_MIN then
		return "safe"
	end
	return "deadly"
end

function Hazard.verdict(pl, key)
	if not pl or not pl.hazards or not key then
		return nil
	end
	return Hazard.verdictOf(pl.hazards[key])
end

-- Is this part known to hurt? The planner avoids standing on these.
function Hazard.isDeadly(part)
	local pl = Brain.isActive() and Brain.ensurePlace() or nil
	return Hazard.verdict(pl, Hazard.keyOf(part)) == "deadly"
end

-- Keep the memory bounded: drop the entry with the least evidence when over the cap.
local function trim(pl)
	local n, weakest, weakKey = 0, math.huge, nil
	for k, e in pairs(pl.hazards) do
		n += 1
		local w = (e.hurt or 0) + (e.dead or 0) * Hazard.DEATH_WEIGHT + (e.safe or 0)
		if w < weakest then
			weakest, weakKey = w, k
		end
	end
	if n > Hazard.CAP and weakKey then
		pl.hazards[weakKey] = nil
	end
end

local function entry(pl, key)
	pl.hazards = pl.hazards or {}
	local e = pl.hazards[key]
	if not e then
		e = { hurt = 0, dead = 0, safe = 0, lastDmg = 0 }
		pl.hazards[key] = e
		trim(pl)
	end
	return e
end

-- The part hurt the player by `dmg` with no enemy near.
function Hazard.recordHurt(pl, key, dmg)
	if not pl or not key then
		return
	end
	local e = entry(pl, key)
	e.hurt = e.hurt + 1
	e.lastDmg = dmg or 0
	Brain.touch()
end

-- The part killed the player.
function Hazard.recordDeath(pl, key)
	if not pl or not key then
		return
	end
	local e = entry(pl, key)
	e.dead = e.dead + 1
	Brain.touch()
end

-- The player stood on the part and took no damage.
-- Only parts already in memory count: a part that never hurt needs no proof of safety,
-- and recording every touched part would grow the brain and force saves.
function Hazard.recordSafe(pl, key)
	if not pl or not key or not pl.hazards or not pl.hazards[key] then
		return
	end
	local e = pl.hazards[key]
	e.safe = e.safe + 1
	Brain.touch()
end

return Hazard
