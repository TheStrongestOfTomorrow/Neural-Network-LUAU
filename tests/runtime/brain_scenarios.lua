local Brain = __require("modules/brain")
local Observer = __require("modules/observer")
local Ghost = __require("modules/ghost")
local Clone = __require("modules/clone")
local UI = __require("modules/ui")
local Core = __require("modules/core")
local P = __require("modules/perf")
local function check(c, msg)
	if not c then error("ASSERT FAILED: " .. msg, 2) end
	print("PASS  " .. msg)
end

-- 1. Fresh state: nothing loaded automatically
check(not Brain.isActive(), "no brain auto-loaded at boot")
check(#Brain.list() == 0, "fresh install lists zero brains")
check(Observer.start() == false and not Observer.active, "observer refuses without a loaded brain")
check(Ghost.start("ghost") == false, "ghost refuses without a loaded brain")
check(Clone.start() == false and not Clone.active, "clone refuses without a loaded brain")
check(Brain.save() == false, "save is a no-op without a brain (no stray file)")
UI.refresh(); UI.renderBrains(); UI.showPage("settings"); UI.refresh(); UI.showPage("brains")

-- 2. Create brain #1 and teach it something
local id1 = Brain.create("Speedrun")
check(Brain.isActive() and Core.Brain.name == "Speedrun", "create activates the new brain")
check(__py_isfile("AdaptivityAI/brains/" .. id1 .. ".json"), "brain file written to brains/<id>.json")
local d = Core.Brain.data
table.insert(d.sess, { id = 1, type = "self", start = 0, actions = {
	{ type = "move", t = 0, data = { x = 1, y = 0, z = 2 } },
	{ type = "jump", t = 1, data = { x = 1, y = 2, z = 2 } } } })
Brain.save()
check(Core.Brain.data.totalActions == 2, "action totals recalculated")
check(Core.Brain.data.conf.seq > 0, "confidence computed from data (not pinned at 0)")

-- 3. Create brain #2 for the same game: old one is kept
local id2 = Brain.create()
check(Core.Brain.name == "Brain #2", "second brain for same game gets a default name")
check(Core.Brain.data.totalActions == 0, "new brain starts empty")
check(#Brain.list() == 2, "both brains listed")
check(__py_isfile("AdaptivityAI/brains/" .. id1 .. ".json"), "old brain file still on disk")

-- 4. Load the old brain again: its memory comes back
Brain.unload()
check(not Brain.isActive(), "unload deactivates")
local ok = Brain.activate(id1)
check(ok and Core.Brain.name == "Speedrun" and Core.Brain.data.totalActions == 2, "load restores old brain memory")

-- 5. Switching saves the one you leave
Brain.activate(id2)
Brain.activate(id1)
check(Core.Brain.data.totalActions == 2, "memory survives switching brains")

-- 6. Lists are per game and sorted (this game first)
local list = Brain.list()
check(list[1].placeName == "Test Game" and list[2].placeName == "Test Game", "list shows the game name per brain")

-- 7. Delete one brain; the other stays loaded
Brain.delete(id2)
check(#Brain.list() == 1, "delete removes only that brain")
check(not __py_isfile("AdaptivityAI/brains/" .. id2 .. ".json"), "delete removes its file")
check(Brain.isActive() and Core.Brain.id == id1, "deleting another brain keeps the active one")

-- 8. Activate a missing brain fails cleanly
local okm, err = Brain.activate("does-not-exist")
check(okm == false and err ~= nil, "loading a missing brain fails without crashing")

-- 9. Learning works only while loaded
check(Observer.start() ~= false and Observer.active, "observer starts with a loaded brain")
Observer.record("ui_click", Vector3.new(1, 2, 3))
check(#Observer.sess.actions == 1, "observer records into the loaded brain")
Observer.stop()
check(not Observer.active and Core.Brain.data.totalActions >= 1, "observer stop saves the session")

-- 10. UI actions
UI.create()
local id3 = Core.Brain.id
check(#Brain.list() == 2 and Core.Brain.name == "Brain #2", "UI new-brain adds a brain and loads it")
UI.load(id1)
check(Core.Brain.id == id1, "UI load switches brains")
UI.delete(id3)
check(#Brain.list() == 1, "UI delete removes the brain")
UI.setCap(900)
check(Core.Settings.tokens == 900 and Core.Tokens.max == 900, "token cap changes and clamps")
UI.setCap(50)
check(Core.Settings.tokens == 100, "token cap clamps to minimum 100")
UI.setCap(900)
UI.toggleTheme()
check(Core.Settings.theme == "dark" and UI.screen ~= nil, "theme toggles and the panel rebuilds")
check(__py_isfile("AdaptivityAI/settings.json"), "settings persisted")
UI.showPage("settings"); UI.showPage("home"); UI.showPage("brains")
UI.toggle(); UI.toggle()
check(UI.visible == true, "toggle panel twice returns visible")

-- 11. Main loop runs for a while without errors (heartbeat)
for i = 1, 200 do __heartbeat(0.1) end
check(P.fps ~= nil, "heartbeat loop runs 200 frames cleanly")

-- 12. Unload from settings, then loop still fine
UI.stopLearning(); Brain.unload(); UI.refresh(); UI.renderSettings()
check(not Brain.isActive(), "unload leaves no active brain")
__heartbeat(0.1)
check(Brain.save() == false, "autosave does nothing with no brain loaded")
print("ALL BRAIN TESTS PASSED")
