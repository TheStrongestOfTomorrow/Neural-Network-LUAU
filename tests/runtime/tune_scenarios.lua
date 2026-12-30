local Brain = __require("modules/brain")
local Opt = __require("modules/optimize")
local Core = __require("modules/core")
local Ghost = __require("modules/ghost")
local UI = __require("modules/ui")
local P = __require("modules/perf")
local function check(c, msg)
	if not c then error("ASSERT FAILED: " .. msg, 2) end
	print("PASS  " .. msg)
end
local function act(t, ty) return { type = ty, t = t, data = { x = t, y = 0, z = 0 } } end

-- 1. Catalogue
check(#Opt.METHODS == 4, "four optimizers available")
check(Opt.info("moe").name == "Mixture of experts", "moe is named")
check(Opt.next("compact") == "standard", "optimizer cycle wraps around")

-- 2. A brain with three sessions of different character
check(Brain.create("Tuning") ~= nil, "create tuning brain")
local D = Core.Brain.data
check(D.tune.method == "standard" and D.tune.lr == 1 and D.tune.minConf == 25, "new brains start on defaults")
table.insert(D.sess, { id = 100, type = "self", start = 0, actions = {
	act(0, "move"), act(1, "move"), act(2, "jump"), act(3, "ui_click") } })
table.insert(D.sess, { id = 101, type = "self", start = 0, actions = {
	act(0, "ui_click"), act(1, "ui_click"), act(2, "ui_click"), act(3, "move"), act(4, "ui_click") } })
table.insert(D.sess, { id = 102, type = "crowd", start = 0, actions = {
	act(0, "curious_move"), act(1, "curious_move"), act(2, "curious_move"), act(3, "curious_move") } })
Brain.recalc(D)

-- 3. Standard: longest session, untouched
local s = Opt.selectSession(D, "explore")
check(#s.actions == 5, "standard replays the longest session as recorded")

-- 4. Mixture of experts: the gate follows the goal
D.tune.method = "moe"
local s2, e2 = Opt.selectSession(D, "interact")
check(e2 == "interact", "moe routes an interact goal to the interact expert")
local onlyClicks = true
for _, a in ipairs(s2.actions) do
	if a.type ~= "ui_click" then onlyClicks = false end
end
check(onlyClicks and #s2.actions == 4, "moe replays only that expert's actions (4 clicks)")
local s3, e3 = Opt.selectSession(D, "explore")
check(e3 == "explore" and #s3.actions == 4, "moe routes an explore goal to the explore expert")
local _, w = Opt.gate(D, "explore")
local sum = 0
for _, v in pairs(w) do sum += v end
check(math.abs(sum - 1) < 1e-9, "gate weights form a distribution (sum to 1)")

-- 5. Effective: thinned to the budget, timing kept
D.tune.method = "effective"
D.tune.budget = 2
local s4 = Opt.selectSession(D, "explore")
check(#s4.actions <= 2 and #s4.actions >= 1, "effective thins the replay to the action budget")
check(s4.actions[1].t == 0, "effective keeps the original timing of the kept actions")
D.tune.budget = 400
check(#Opt.selectSession(D, "explore").actions == 5, "effective leaves short replays alone")

-- 6. Fine-tune: keep the newest sessions only
D.tune.method = "compact"
D.tune.maxSessions = 2
for i = 1, 6 do
	D.mental["k" .. i] = { x = i * 4, y = 0, z = i * 4, visits = 1, tag = "visited" }
end
local r = Brain.finetune()
check(r.removedSessions == 1 and r.keptSessions == 2, "fine-tune keeps only maxSessions (drops the oldest)")
check(D.sess[1].id == 102 and D.sess[2].id == 101, "exactly the two newest sessions survive, newest first")
check(r.removedCells >= 5 and r.keptCells == 1, "compact merges nearby map cells")

-- 7. Fine-tune drops noisy sessions (under 3 actions)
table.insert(D.sess, { id = 200, type = "self", start = 0, actions = { act(0, "move") } })
D.tune.maxSessions = 50
D.tune.method = "standard"
local r2 = Brain.finetune()
check(r2.removedSessions == 1 and r2.keptSessions == 2, "fine-tune drops a one-action noisy session")

-- 8. Learning rate changes confidence
D.tune.lr = 1
Brain.recalc(D)
local c1 = D.conf.seq
D.tune.lr = 2
Brain.recalc(D)
check(D.conf.seq > c1, "a higher learning rate raises confidence")

-- 9. Confidence gate uses the brain's minConf
D.tune.minConf = 95
check(Brain.gate(D) == false, "gate blocks below minConf")
check(Ghost.start("ghost") == false, "ghost refuses while below minConf")
D.tune.minConf = 0
check(Brain.gate(D) == true, "gate passes at minConf 0")
D.tune.minConf = 25

-- 10. Settings persist per brain and survive switching
D.tune.method = "moe"
D.tune.lr = 1.5
Brain.save()
local other = Brain.create("Other")
check(Core.Brain.data.tune.method == "standard", "a different brain keeps its own tuning")
Brain.activate(Brain.list()[1].id ~= other and Brain.list()[1].id or Brain.list()[2].id)
local tuned = Brain.tune()
check(tuned.method == "moe" and tuned.lr == 1.5, "tuning comes back after switching brains")
check(Brain.setTune("budget", 123) and Brain.tune().budget == 123, "setTune writes and saves")
check(Brain.setTune("nonsense", 1) == false, "setTune rejects unknown keys")

-- 11. Tune tab controls
UI.showPage("tune")
local step = UI.TUNE_STEPS[1]
local before = Brain.tune().lr
UI.stepTune(step, 1)
check(math.abs(Brain.tune().lr - (before + 0.25)) < 1e-9, "learning-rate stepper moves by 0.25")
local m0 = Brain.tune().method
UI.cycleMethod()
check(Brain.tune().method == Opt.next(m0), "optimizer button cycles methods")
UI.finetune()
check(UI.lastFinetune ~= nil and UI.lastFinetune.brain == Core.Brain.id, "fine-tune button reports a result")
for _ = 1, 50 do __heartbeat(0.1) end
check(P.fps ~= nil, "main loop runs with a tuned brain")

-- 11b. Regression: low tokens must not drop sessions while under the cap
Brain.create("Regression")
local R = Core.Brain.data
for i = 1, 40 do
	table.insert(R.sess, { id = i, type = "self", start = 0, actions = { act(0, "move"), act(1, "move"), act(2, "move") } })
end
Core.Tokens.cur = 0
Brain.save()
check(#Core.Brain.data.sess == 40, "low tokens do not drop sessions while under maxSessions")
Core.Tokens.cur = Core.Tokens.max
Brain.unload()

-- 12. No brain loaded: tuning refuses cleanly
Brain.unload()
UI.stepTune(step, 1)
UI.cycleMethod()
check(Brain.finetune() == nil, "fine-tune with no brain returns nil")
check(Brain.setTune("lr", 2) == false, "setTune refuses with no brain loaded")
print("ALL TUNE TESTS PASSED")
