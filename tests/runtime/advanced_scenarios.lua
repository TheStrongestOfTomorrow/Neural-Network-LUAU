-- Moving platforms, learned cooldowns, and enemy behavior.
local Brain = __require("modules/brain")
local Core = __require("modules/core")
local Observer = __require("modules/observer")
local Ghost = __require("modules/ghost")

local function check(c, msg)
	if not c then error("ASSERT FAILED: " .. msg, 2) end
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

local function busy(sec)
	local t = os.clock()
	while os.clock() - t < sec do end
end

local function goblin(name, pos, health)
	Core.foesDirty = true
	local m = make("Model", name, workspace, {})
	local h = make("Humanoid", "Humanoid", m, { Health = health, MaxHealth = health })
	local root = make("Part", "HumanoidRootPart", m, { Position = pos })
	return h, root
end

-- The player.
local hrp = make("Part", "HumanoidRootPart", nil, { Position = Vector3.new(0, 0, 0) })
local character = make("Model", "Tester", nil, {})
hrp.Parent = character
local hum = make("Humanoid", "Humanoid", character, { Health = 100, MaxHealth = 100 })
hum.MoveTo = function(self, pos) __moves = pos end
local tool = make("Tool", "Sword", character, {})
tool.Activate = function(self) __activated = __activated + 1 end
Core.LocalPlayer.Character = character
local ls = make("Folder", "leaderstats", Core.LocalPlayer, {})
local coins = make("IntValue", "Coins", ls, { Value = 0 })

Brain.create("Advanced")
Observer.start()

-- 1. A moving platform: its speed and direction are learned from position samples.
local lift = make("Part", "Lift", workspace, { Position = Vector3.new(10, 0, 0), Anchored = true })
__touchFns[hrp](lift)
for i = 1, 6 do
	lift.Position = Vector3.new(10 + i * 2, 0, 0)
	__heartbeat(0.15)
end
local plat = Core.Brain.data.platforms["Workspace/Lift"]
check(plat ~= nil, "a touched moving platform is learned")
check(plat.speed > 12 and plat.speed < 14, "the platform's speed is learned from samples (about 13.3 studs/s)")
check(plat.dir.x > 0.99 and math.abs(plat.dir.z) < 0.01, "the platform's direction is learned")
busy(0.7)
__heartbeat(0.1)

-- Replay aims where the platform will be, not where it is now.
Core.AI.mode = "lend"
__moves = nil
Ghost.replay = { sess = { actions = { { type = "touch", t = 0, data = { path = "Workspace/Lift", x = 22, y = 0, z = 0 } } } }, idx = 1, clock = 0 }
Ghost.tick(0.1)
check(__moves ~= nil and __moves.X > lift.Position.X + 5, "replay leads a moving platform (walks ahead of it)")

-- A static part is not stored as a platform.
local floor = make("Part", "Floor", workspace, { Position = Vector3.new(0, -5, 0), Anchored = true })
__touchFns[hrp](floor)
__heartbeat(0.15)
__heartbeat(0.15)
check(Core.Brain.data.platforms["Workspace/Floor"] == nil, "a part that never moves is not stored as a platform")
busy(0.7)
__heartbeat(0.1)

-- 2. Cooldowns: effective uses set the gap; replay skips a swing that is still cooling down.
local dummyH = goblin("Dummy", Vector3.new(3, 0, 0), 50)
__activated = 0
for i = 1, 2 do
	__activatedFns[tool]()
	coins.Value += 1 -- the swing's effect: a coin, during its window
	busy(0.7)
	__heartbeat(0.1)
	busy(0.25)
end
local cd = Core.Brain.data.cooldowns["tool:Sword"]
check(cd ~= nil and cd > 0.5 and cd < 1.5, "a cooldown is learned from the gap between effective swings")

__activated = 0
Core.AI.mode = "lend"
local swings = {
	{ type = "attack", t = 0.0, data = { tool = "Sword" } },
	{ type = "attack", t = 0.1, data = { tool = "Sword" } },
	{ type = "attack", t = 1.2, data = { tool = "Sword" } },
}
-- One pass only (no loop): swing 1 plays, swing 2 is inside the cooldown, and
-- swing 3 plays only when the learned cooldown has passed by then.
local wasLoop = Ghost.loop
Ghost.loop = false
Ghost.replay = { sess = { actions = swings }, idx = 1, clock = 0, last = {} }
for _ = 1, 26 do
	Ghost.tick(0.05)
end
check(__activated == (1.15 >= cd and 2 or 1), "replay skips the swing still cooling down")

-- A restarted loop is not blocked by cooldown times from the previous pass.
-- A one-swing recording wraps every tick; with a 0.5 s cooldown, the second
-- pass must still swing (the bug kept the old time and blocked it).
__activated = 0
Core.AI.mode = "lend" -- the one-pass replay above ended and set the mode back to idle
local wolfH = goblin("Wolf", Vector3.new(3, 0, 0), 500) -- a swing needs an enemy in reach
Core.foesDirty = true
Core.Brain.data.cooldowns["tool:Sword"] = 0.5
Ghost.loop = true
Ghost.replay = { sess = { actions = { { type = "attack", t = 0.0, data = { tool = "Sword" } } } }, idx = 1, clock = 0, last = {} }
Ghost.tick(0.05)
Ghost.tick(0.05)
check(__activated == 2, "a restarted loop is not blocked by the previous pass's cooldown")
Core.Brain.data.cooldowns["tool:Sword"] = cd
wolfH.Health = 0
Core.foesDirty = true
Ghost.loop = wasLoop
dummyH.Health = 0
Core.foesDirty = true

-- 3. Enemy behavior: approaching and retreating are learned, and recorded as actions.
local orcH, orcRoot = goblin("Orc", Vector3.new(10, 0, 0), 50)
Observer.scanFoes(1.0)
orcRoot.Position = Vector3.new(7, 0, 0)
Observer.scanFoes(1.0)
local foe = Core.Brain.data.foes["Orc"]
check(foe ~= nil and foe.approach > 0, "an enemy closing in is learned as approaching")
orcRoot.Position = Vector3.new(9, 0, 0)
Observer.scanFoes(1.0)
check(foe.retreat > 0, "an enemy backing off is learned as retreating")
local states = {}
for _, a in ipairs(Observer.sess.actions) do
	if a.type == "foe" then table.insert(states, a.data.state) end
end
check(states[1] == "approach" and states[2] == "retreat", "the behavior changes are recorded as foe actions")

-- 4. Range: the enemy hits us from 11 studs, so its learned reach is 11.
orcRoot.Position = Vector3.new(11, 0, 0)
__heartbeat(0.2)
hum.Health = 80
__heartbeat(0.2)
check(Core.Brain.data.foes["Orc"].range >= 10.9, "the enemy's engagement range is learned from damage taken")

-- 5. Replay swings reach as far as that enemy's learned range (11 studs > the default 8).
__activated = 0
Ghost.replay = { sess = { actions = { { type = "attack", t = 0, data = { tool = "Sword" } } } }, idx = 1, clock = 0, last = {} }
Ghost.tick(0.1)
check(__activated == 1, "a swing reaches an enemy at its learned range (11 studs)")

-- Save: the session holds the new kinds of action.
Observer.record("move", Vector3.new(1, 0, 0), nil)
Observer.record("move", Vector3.new(2, 0, 0), nil)
Observer.stop()
local saved = Core.Brain.data.sess[#Core.Brain.data.sess]
local kinds = {}
for _, a in ipairs(saved.actions) do
	kinds[a.type] = true
end
check(kinds.touch and kinds.attack and kinds.hurt and kinds.foe, "the saved session holds touches, swings, damage and enemy behavior")

Core.AI.mode = "idle"
Ghost.replay = nil
Brain.unload()
print("ALL ADVANCED TESTS PASSED")
