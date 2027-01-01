-- Combat: swings, the enemy they hit, damage taken, and replaying swings.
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

local function window()
	local t = os.clock()
	while os.clock() - t < 0.7 do end
	__heartbeat(0.1)
end

-- The player: character, humanoid, and an equipped tool that records Activate.
local hrp = make("Part", "HumanoidRootPart", nil, { Position = Vector3.new(0, 0, 0) })
local character = make("Model", "Tester", nil, {})
hrp.Parent = character
local hum = make("Humanoid", "Humanoid", character, { Health = 100 })
hum.MoveTo = function(self, pos) __moves = pos end
local tool = make("Tool", "Sword", character, {})
tool.Activate = function(self) __activated = __activated + 1 end
Core.LocalPlayer.Character = character
__moves = nil

local function goblin(name, pos, health)
	Core.foesDirty = true -- the real game sets this from DescendantAdded
	local m = make("Model", name, workspace, {})
	local h = make("Humanoid", "Humanoid", m, { Health = health })
	make("Part", "HumanoidRootPart", m, { Position = pos })
	return h
end

Brain.create("Combat")
local g1h = goblin("Goblin", Vector3.new(5, 0, 0), 50)
Observer.start()
check(__activatedFns and __activatedFns[tool] ~= nil, "the equipped tool's Activated event is bound")

-- 1. A swing at an enemy 5 studs away is recorded with the enemy it targets.
__activatedFns[tool]()
local swing = Observer.pending.act
check(swing.type == "attack", "a swing opens an attack watch")
check(swing.data.tool == "Sword" and swing.data.dist == 5, "the attack records the tool and the enemy's distance")
check(swing.data.target == "Workspace/Goblin", "the attack records the enemy's path")

-- 2. The swing hits: the enemy loses 20 health.
g1h.Health = 30
window()
local hit = Observer.sess.actions[#Observer.sess.actions]
check(hit.data.effect.enemyHealth == -20, "effect: the enemy lost 20 health")
check(hit.data.effect.killed == nil, "effect: a hit that does not kill is not 'killed'")

-- 3. A swing that kills: the enemy dies and the effect says so.
__activatedFns[tool]()
g1h.Health = 0
window()
local kill = Observer.sess.actions[#Observer.sess.actions]
check(kill.data.effect.killed == true, "effect: the enemy was killed")

-- 4. Damage taken: health drops from 100 to 80 with a live enemy 3 studs away.
goblin("Wolf", Vector3.new(3, 0, 0), 50)
__heartbeat(0.2) -- first sample sets the health baseline
hum.Health = 80
__heartbeat(0.2)
local hurt
for _, a in ipairs(Observer.sess.actions) do
	if a.type == "hurt" then hurt = a end
end
check(hurt ~= nil and hurt.data.dmg == 20, "damage taken is learned (20)")
check(hurt.data.near == 3, "damage taken records how near the nearest enemy was (3 studs)")

-- 5. Save the session with the swings and the damage.
Observer.record("move", Vector3.new(1, 0, 0), nil)
Observer.record("move", Vector3.new(2, 0, 0), nil)
Observer.stop()
local saved = Core.Brain.data.sess[#Core.Brain.data.sess]
local swings = {}
local hurtAct
for _, a in ipairs(saved.actions) do
	if a.type == "attack" then table.insert(swings, a) end
	if a.type == "hurt" then hurtAct = a end
end
check(#swings == 2 and hurtAct ~= nil, "the saved session keeps the swings and the damage")

-- 6. Damage is never replayed.
__activated = 0
__moves = nil
Core.AI.mode = "lend"
Ghost.replay = { sess = { actions = { hurtAct } }, idx = 1, clock = 0 }
Ghost.tick(1)
check(__activated == 0 and __moves == nil, "damage taken is learned but never replayed")

-- 7. Swings replay in lend mode: walk to the enemy in reach, then swing.
Ghost.replay = { sess = { actions = { swings[1] } }, idx = 1, clock = 0 }
Ghost.tick(1)
check(__activated == 1, "a learned swing replays in lend mode when an enemy is in reach")
check(__moves ~= nil and __moves.X == 3, "the replay walks to the nearest living enemy (the wolf, 3 studs away)")

-- 8. Swings never replay in ghost mode (they would use the real tool).
Core.AI.mode = "ghost"
__activated = 0
Ghost.replay = { sess = { actions = { swings[1] } }, idx = 1, clock = 0 }
Ghost.tick(1)
check(__activated == 0, "swings do not replay in ghost mode")

-- 9. No enemy in reach: no swing.
Core.AI.mode = "lend"
for _, m in ipairs(workspace:GetChildren()) do
	if m.Name == "Wolf" then m:Destroy() end
end
Core.foesDirty = true
__activated = 0
Ghost.replay = { sess = { actions = { swings[1] } }, idx = 1, clock = 0 }
Ghost.tick(1)
check(__activated == 0, "no swing when no enemy is in reach")

Core.AI.mode = "idle"
Ghost.replay = nil
Brain.unload()
print("ALL COMBAT TESTS PASSED")
