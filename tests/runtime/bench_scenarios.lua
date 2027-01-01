-- Timing of the hot paths, on growing worlds and brains. Prints "BENCH" lines.
-- Numbers are for the Lua runtime that runs these tests, not Luau on a device.
local Brain = __require("modules/brain")
local Core = __require("modules/core")
local Observer = __require("modules/observer")
local Ghost = __require("modules/ghost")

local function per(reps, f)
	local t = os.clock()
	for _ = 1, reps do
		f()
	end
	return (os.clock() - t) * 1000 / reps
end

local function report(name, n, ms)
	print(string.format("BENCH %-30s n=%-6d %.3f ms", name, n, ms))
end

-- The player.
local hrp = Instance.new("Part")
hrp.Name = "HumanoidRootPart"
hrp.Position = Vector3.new(0, 0, 0)
local character = Instance.new("Model")
character.Name = "Tester"
hrp.Parent = character
local hum = Instance.new("Humanoid")
hum.Name = "Humanoid"
hum.Health = 100
hum.MaxHealth = 100
hum.MoveTo = function() end
hum.Parent = character
Core.LocalPlayer.Character = character

-- 1. GUI snapshot (runs on every press while observing), for growing UIs.
for _, n in ipairs({ 100, 500, 2000 }) do
	local sg = Instance.new("ScreenGui")
	sg.Name = "BenchGui" .. n
	sg.Parent = Core.PlayerGui
	for i = 1, n do
		local b = Instance.new("TextButton")
		b.Name = "B" .. i
		b.Visible = true
		b.Text = "x"
		b.Parent = sg
	end
	report("GUI snapshot", n, per(5, function()
		Core.guiSnapshot()
	end))
	sg:Destroy()
end

-- 2. Enemy scan: cached list (the common case) and a forced rebuild (after a world change).
for _, m in ipairs({ 20, 100, 400 }) do
	local folder = Instance.new("Folder")
	folder.Name = "Foes" .. m
	folder.Parent = workspace
	for i = 1, m do
		local model = Instance.new("Model")
		model.Name = "Foe" .. i
		local h = Instance.new("Humanoid")
		h.Name = "Humanoid"
		h.Health = 50
		h.MaxHealth = 50
		h.Parent = model
		local r = Instance.new("Part")
		r.Name = "HumanoidRootPart"
		r.Position = Vector3.new(i % 40, 0, math.floor(i / 40) * 2 + 30)
		r.Parent = model
		model.Parent = folder
	end
	Core.foesDirty = true
	Core.nearestEnemy(20)
	report("nearest enemy (cached)", m, per(200, function()
		Core.nearestEnemy(20)
	end))
	report("nearest enemy (rebuild)", m, per(10, function()
		Core.foesDirty = true
		Core.nearestEnemy(20)
	end))
	folder:Destroy()
end

-- 3. Saving a brain (runs on every save and on observer stop), for growing memory.
Brain.create("Bench")
for _, sessions in ipairs({ 10, 50 }) do
	local pl = Core.Brain.data
	pl.sess = {}
	for s = 1, sessions do
		local acts = {}
		for i = 1, 200 do
			acts[i] = { type = "move", t = i * 0.15, data = { x = i, y = 0, z = s } }
		end
		pl.sess[s] = { id = s, type = "self", start = 0, actions = acts }
	end
	report("brain save, changed (200/session)", sessions, per(3, function()
		Brain.touch()
		Brain.save()
	end))
	report("brain save, unchanged (skipped)", sessions, per(50, function()
		Brain.save()
	end))
end

-- 4. Replay tick: a long session, stepped the way the heartbeat does.
local long = {}
for i = 1, 2000 do
	long[i] = { type = "move", t = i * 0.01, data = { x = i, y = 0, z = 0 } }
end
Core.AI.mode = "lend"
Ghost.replay = { sess = { actions = long }, idx = 1, clock = 0, last = {} }
report("replay tick (2000 actions)", 2000, per(100, function()
	Ghost.tick(0.02)
	if Ghost.replay.idx > 2000 then
		Ghost.replay.idx = 1
		Ghost.replay.clock = 0
	end
end))
Ghost.replay = nil
Core.AI.mode = "idle"

-- 5. Observer sampling: the per-sample work while observing.
Observer.start()
report("observer tick (observing)", 1, per(500, function()
	Observer.tick(0.15)
end))
Observer.stop()
Brain.unload()
print("BENCH done")
