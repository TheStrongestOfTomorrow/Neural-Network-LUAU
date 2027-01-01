-- Training, variety, thinking, speed, raycasts, and scanner events.
local Brain = __require("modules/brain")
local Core = __require("modules/core")
local Ghost = __require("modules/ghost")
local Optimize = __require("modules/optimize")
local Insight = __require("modules/insight")
local Sense = __require("modules/sense")
local Perf = __require("modules/perf")
local UI = __require("modules/ui")

local function check(c, msg)
	if not c then
		error("ASSERT FAILED: " .. msg, 2)
	end
	print("PASS  " .. msg)
end

local function session(id, n, secs)
	local acts = {}
	for i = 1, n do
		acts[i] = { type = (i % 2 == 0) and "jump" or "move", t = (i - 1) * (secs / math.max(1, n - 1)), data = { x = i, y = 0, z = id } }
	end
	return { id = id, type = "self", start = 0, actions = acts }
end

-- A character for lend mode (it needs a Humanoid and a root part).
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
heroHum.MoveTo = function() end
heroHum.Parent = hero
Core.LocalPlayer.Character = hero

Brain.create("Trainer")
local pl = Core.Brain.data

-- 1. Saving: an unchanged brain is not written again; a change or a forced save is.
Brain.save(true)
local w0 = Brain.writes
Brain.save()
check(Brain.writes == w0, "a save with nothing changed writes nothing")
Brain.touch()
Brain.save()
check(Brain.writes == w0 + 1, "a touched brain is written on the next save")
Brain.save(true)
check(Brain.writes == w0 + 2, "a forced save always writes")
pl.tune.method = "standard"
Brain.save()
check(Brain.writes == w0 + 2, "an unchanged tuning value writes nothing")
pl.tune.minConf = 20
Brain.save()
check(Brain.writes == w0 + 3, "a tuning change is written on the next normal save")

-- 2. The summary cache stays exact as sessions grow.
local s1 = session(1, 40, 60)
table.insert(pl.sess, s1)
Brain.recalc(pl)
check(pl.totalActions == 40, "totals count the new session's actions")
for i = 41, 60 do
	s1.actions[i] = { type = "move", t = 60 + (i - 40) * 0.5, data = { x = i, y = 0, z = 1 } }
end
Brain.recalc(pl)
check(pl.totalActions == 60, "totals follow actions appended to an existing session (cache is exact)")
check(math.abs(Brain.training(pl).secs - 70) < 0.01, "training seconds come from the last action's time")

-- 3. Training level and the warning text.
Brain.clearSummaries()
pl.sess = {}
check(Brain.training(pl).level == "none", "nothing recorded: level none")
pl.sess = { session(1, 20, 90) }
local t1 = Brain.training(pl)
check(t1.level == "short" and t1.sessions == 1, "90 seconds is short")
check(string.find(t1.msg, "Only one session", 1, true) ~= nil, "a single session is called out (the AI repeats it)")
pl.sess = { session(1, 20, 90), session(2, 20, 90) }
check(Brain.training(pl).level == "learning" and Brain.training(pl).sessions == 2, "two sessions of 90 s (180 s in total) count as learning")
pl.sess = { session(1, 60, 400) }
check(Brain.training(pl).level == "learning", "400 seconds is learning")
pl.sess = { session(1, 90, 700), session(2, 90, 700) }
check(Brain.training(pl).level == "trained", "700 seconds is trained")

-- 4. Rotation: a looping replay plays the next session instead of copying one forever.
pl.sess = { session(1, 30, 30), session(2, 50, 30), session(3, 40, 30) }
pl.tune.method = "standard"
Brain.clearSummaries()
Core.AI.mode = "lend"
pl.tune.minConf = 0 -- this check is about variety, not the confidence gate
check(Ghost.start("lend") == true, "lend starts with several sessions")
pl.tune.minConf = 25
local R = Ghost.replay
local first = R.sess
check(#R.pool == 3 and R.pool[1] == first, "the replay pool holds every session, longest first")
local seen = {}
for _ = 1, 3 do
	R.clock = 1e9 -- jump past the end so the loop wraps now
	Ghost.tick(0) -- the while loop finishes, then wraps
	seen[#seen + 1] = R.sess.id
end
check(seen[1] ~= first.id and seen[1] ~= seen[2] and seen[2] ~= seen[3], "each loop plays a different session, in turn")
Ghost.stop("done")
Core.AI.mode = "idle"

-- 5. Thinking off: no token budget, no goal choice, and MoE plays the plain standard choice.
Core.Settings.thinking = false
local tok = Core.Tokens.cur
for _ = 1, 50 do
	Core.tokensSpend(100)
end
check(Core.Tokens.cur == tok, "thinking off: tokens are never spent")
Core.Brain.data.tune.method = "moe"
Insight.goal = "combat"
Insight.tick()
check(Insight.goal == "explore" and Insight.urgency == 0, "thinking off: the goal stays explore and urgency is zero")
local sess, expert = Optimize.selectSession(pl, "combat", true)
check(expert == nil and sess ~= nil, "thinking off: MoE replays the plain standard session (no expert gate)")
Core.Settings.thinking = true
Core.Tokens.cur = Core.Tokens.max
local _, expertOn = Optimize.selectSession(pl, "combat", false)
check(type(expertOn) == "string", "thinking on: MoE still routes through its expert gate")
Core.Brain.data.tune.method = "standard"

-- 6. Replay speed scales the clock: at 2x, an action at 1.0 s plays after 0.5 s.
Core.AI.mode = "lend"
local ticks = 0
local function replayAt(speed)
	Core.Settings.speed = speed
	Ghost.replay = { sess = { actions = { { type = "move", t = 1.0, data = { x = 9, y = 0, z = 0 } } } }, idx = 1, clock = 0, last = {} }
	Ghost.loop = false
	local spent = 0
	while Ghost.replay and Ghost.replay.idx == 1 and spent < 3 do
		Ghost.tick(0.05)
		spent += 0.05
	end
	return spent
end
local at1 = replayAt(1)
local at2 = replayAt(2)
local at4 = replayAt(4)
check(at1 > 0.95 and at1 < 1.1, "at 1x the action at 1.0 s plays after about 1 s")
check(at2 > 0.45 and at2 < 0.6, "at 2x it plays after about 0.5 s")
check(at4 > 0.2 and at4 < 0.35, "at 4x it plays after about 0.25 s")
Ghost.stop("done")
Core.Settings.speed = 1
Core.AI.mode = "idle"

-- 7. Raycasts: typed input is checked; the device tier caps the count.
local ok1, msg1 = Sense.Vision.setRays("abc")
check(not ok1 and string.find(msg1, "whole number", 1, true) ~= nil, "a non-number is refused with a hint")
local ok2, msg2 = Sense.Vision.setRays("50")
check(not ok2 and string.find(msg2, "20", 1, true) ~= nil, "a number above the limit is refused and the limit is shown")
local ok3 = Sense.Vision.setRays("0")
check(ok3 == false, "zero is refused")
check(Sense.Vision.setRays("8") and Core.Settings.rays == 8, "8 rays is accepted")
Perf.tier = 1
check(Sense.Vision.rays() == 8, "a fast device uses the rays asked for")
Perf.tier = 5
check(Sense.Vision.rays() == 3 and Sense.Vision.raysAllowed() == 3, "a low-end device is capped to 3 rays")
Perf.tier = 3
check(Sense.Vision.rays() == 8, "a mid device keeps 8 rays (cap 12)")
Core.Settings.rays = 5

-- 8. Prompts are tracked by events, not by scanning the workspace each time.
local Scanner = Sense.Scanner
Scanner.init()
local prompt = Instance.new("ProximityPrompt")
prompt.ActionText = "Open"
prompt.Parent = workspace
__fireDescendant(workspace, "DescendantAdded", prompt)
check(Scanner.prompts[prompt] ~= nil, "a prompt added to the world is tracked at once")
__fireDescendant(workspace, "DescendantRemoving", prompt)
check(Scanner.prompts[prompt] == nil, "a prompt removed from the world is forgotten at once")

-- 9. Settings survive a restart (saved and loaded back).
Core.Settings.thinking = false
Core.Settings.speed = 4
Core.Settings.rays = 12
Brain.saveSettings()
Core.Settings.thinking = true
Core.Settings.speed = 1
Core.Settings.rays = 5
Brain.loadSettings()
check(Core.Settings.thinking == false and Core.Settings.speed == 4 and Core.Settings.rays == 12, "thinking, speed and rays are saved and loaded")
Core.Settings.thinking = true
Core.Settings.speed = 1
Core.Settings.rays = 5
Brain.saveSettings()

-- 10. Low confidence: the clone explores on its own instead of refusing.
local Clone = __require("modules/clone")
pl.tune.minConf = 90
pl.sess = { session(1, 20, 60) }
check(Clone.start() == true and Clone.active and Clone.exploring == true, "below the confidence gate the clone explores on its own")
Clone.stop()
pl.tune.minConf = 0 -- the gate always passes: a normal, non-exploring clone
check(Clone.start() == true and Clone.exploring == false and Clone.active, "at full confidence the clone runs normally (not exploring)")
Clone.stop()

UI.refresh()
UI.showPage("settings")
UI.renderSettings()
check(true, "settings page renders with the new controls")
print("ALL TRAINING TESTS PASSED")
