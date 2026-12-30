local Brain = __require("modules/brain")
local Core = __require("modules/core")
local function check(c, msg)
	if not c then error("ASSERT FAILED: " .. msg, 2) end
	print("PASS  " .. msg)
end
local list = Brain.list()
check(#list == 2, "legacy file split into one brain per game (2 total)")
local names = {}
for _, m in ipairs(list) do names[m.name] = m end
check(names["Test Game (imported)"] ~= nil, "imported brain for this game is named")
check(names["Other Game (imported)"] ~= nil, "imported brain for the other game is kept too")
check(Core.Settings.theme == "dark" and Core.Settings.tokens == 800, "old theme and token cap carried over")
check(Brain.index.migrated == true, "migration marked done")
check(not Brain.isActive(), "imported brains are NOT auto-loaded")
check(__py_isfile("AdaptivityAI/brain_111.json"), "old file left untouched on disk")
Brain.activate(names["Test Game (imported)"].id)
check(Core.Brain.data.totalActions == 2, "imported memory (2 actions) loads intact")
Brain.init()  -- re-run startup: must not import again
check(#Brain.list() == 2, "second startup does not duplicate imports")
print("ALL LEGACY TESTS PASSED")
