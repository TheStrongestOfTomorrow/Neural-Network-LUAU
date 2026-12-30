-- Touching world parts: what gets learned, what touching did, and walking back to it.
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

-- The player: a character with a root part and a humanoid that records MoveTo.
local hrp = make("Part", "HumanoidRootPart", nil, { Position = Vector3.new(0, 0, 0) })
local character = make("Model", "Tester", nil, {})
hrp.Parent = character
local hum = make("Humanoid", "Humanoid", character, {})
hum.MoveTo = function(self, pos) __moves = pos end
Core.LocalPlayer.Character = character
__moves = nil

local ls = make("Folder", "leaderstats", Core.LocalPlayer, {})
local coins = make("IntValue", "Coins", ls, { Value = 0 })

Brain.create("World")
Observer.start()
check(__touchFns and __touchFns[hrp] ~= nil, "the character's Touched event is bound")

-- 1. Pickup: touching a coin records the touch; the coin disappears and coins go up.
local coin = make("Part", "Coin", workspace, { Position = Vector3.new(5, 0, 0), Transparency = 0, CanCollide = false })
__touchFns[hrp](coin)
check(Observer.pending ~= nil and Observer.pending.act.type == "touch", "touching a part opens a touch watch")
check(Observer.pending.act.data.path == "Workspace/Coin", "the touched part is identified by its world path")
check(Observer.pending.act.data.x == 5, "the touched part's position is recorded")
coin:Destroy()
coins.Value = 1
window()
local touchAct = Observer.sess.actions[#Observer.sess.actions]
check(touchAct.type == "touch", "the touch is in the session")
check(touchAct.data.effect.part and touchAct.data.effect.part.gone == true, "effect: the part disappeared (picked up)")
check(touchAct.data.effect.stats[1] == "Coins +1", "effect: the stat it changed (Coins +1)")

-- 2. Door: touching it, then it stops colliding and moves up.
local door = make("Part", "Door", workspace, { Position = Vector3.new(0, 0, 0), Transparency = 0, CanCollide = true })
__touchFns[hrp](door)
door.CanCollide = false
door.Position = Vector3.new(0, 10, 0)
window()
local doorAct = Observer.sess.actions[#Observer.sess.actions]
check(doorAct.data.effect.part.canCollide == "true -> false", "effect: the door stopped colliding")
check(doorAct.data.effect.part.moved == 10, "effect: the door moved 10 studs")
check(doorAct.data.effect.part.gone == nil, "effect: a door that is still there is not 'gone'")

-- 3. The character's own parts are never learned.
local before = #Observer.sess.actions
__touchFns[hrp](hrp)
check(Observer.pending == nil and #Observer.sess.actions == before, "the character's own parts are ignored")

-- 4. A part touched again straight away is not learned twice (cooldown).
__touchFns[hrp](door)
local n1 = #Observer.sess.actions
__touchFns[hrp](door)
check(#Observer.sess.actions == n1, "the same part within the cooldown is not learned twice")
Observer.pending = nil

-- 5. Stop: the touches are saved with the session.
Observer.record("move", Vector3.new(1, 0, 0), nil)
Observer.record("move", Vector3.new(2, 0, 0), nil)
Observer.stop()
local saved = Core.Brain.data.sess[#Core.Brain.data.sess]
local touches = 0
for _, a in ipairs(saved.actions) do
	if a.type == "touch" then touches += 1 end
end
check(touches >= 2, "the saved session keeps the touches")

-- 6. Replay: walk to the coin's recorded spot (it is gone), then to a part that is back.
local coinAct
for _, a in ipairs(saved.actions) do
	if a.type == "touch" and a.data.path == "Workspace/Coin" then coinAct = a end
end
Core.AI.mode = "lend"
__moves = nil
Ghost.replay = { sess = { actions = { coinAct } }, idx = 1, clock = 0 }
Ghost.tick(1)
check(__moves ~= nil and __moves.X == 5, "replay walks to the recorded spot when the part is gone")

local coin2 = make("Part", "Coin", workspace, { Position = Vector3.new(7, 0, 0) })
__moves = nil
Ghost.replay = { sess = { actions = { coinAct } }, idx = 1, clock = 0 }
Ghost.tick(1)
check(__moves ~= nil and __moves.X == 7, "replay walks to the part where it is now, when it is there")
Core.AI.mode = "idle"
Ghost.replay = nil

Brain.unload()
print("ALL WORLD TESTS PASSED")
