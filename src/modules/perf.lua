-- perf.lua
-- Performance governor: measured FPS -> quality tier, per-frame budget,
-- spatial hashing for the mental map, and periodic memory housekeeping.

local Core = require(script.Parent.core)

local Perf = {
	budgetMs = 2.0, -- optional per-frame work stops after this many ms
	tier = 3, -- 1 = high ... 5 = nuclear (low-end)
	fps = 60,
	cellSize = 16,
	lodBands = { near = 20, mid = 50, far = 100 },
	memThresholdMB = 500,
	_frames = 0,
	_time = 0,
	_gcTimer = 0,
}

-- Rolling FPS measured from real frame deltas (not a guess).
function Perf.sample(dt)
	Perf._frames += 1
	Perf._time += dt
	if Perf._time >= 1 then
		Perf.fps = Perf._frames / Perf._time
		Perf._frames = 0
		Perf._time = 0
	end
end

-- Pick a tier from FPS and memory, then size the spatial grid and LOD bands.
function Perf.profile()
	local fps, mem = Perf.fps, Core.memMB()
	local t
	if fps > 50 and mem < 200 then
		t = 1
	elseif fps > 40 and mem < 350 then
		t = 2
	elseif fps > 25 and mem < 500 then
		t = 3
	elseif fps > 15 and mem < 700 then
		t = 4
	else
		t = 5
	end
	Perf.tier = t
	Perf.cellSize = (t <= 2 and 8) or (t == 3 and 16) or 32
	Perf.lodBands = (t <= 2) and { near = 30, mid = 60, far = 120 } or { near = 15, mid = 35, far = 70 }
	return t
end

-- Cell key for the mental map. Strings keep it JSON-safe.
function Perf.spatialHash(pos)
	return tostring(math.floor(pos.X / Perf.cellSize)) .. ":" .. tostring(math.floor(pos.Z / Perf.cellSize))
end

-- True while the current frame still has budget for optional work.
function Perf.budgetOk(startClock)
	return (os.clock() - startClock) * 1000 < Perf.budgetMs
end

-- Collect garbage only when memory is actually high, at most every 10s.
function Perf.memoryGuard(dt)
	Perf._gcTimer += dt
	if Perf._gcTimer >= 10 then
		Perf._gcTimer = 0
		if Core.memMB() > Perf.memThresholdMB then
			collectgarbage("collect")
		end
	end
end

return Perf
