-- Sharing brains as plain JSON files, and the first-run setting.
local Core = __require("modules/core")
local Brain = __require("modules/brain")

local function check(c, msg)
	if not c then error("ASSERT FAILED: " .. msg, 2) end
	print("PASS  " .. msg)
end

check(Core.Settings.introSeen == false, "the first-run card is shown until dismissed")

Brain.create("Shared game")
local id = Core.Brain.id
local before = #Brain.list()

local path, why = Brain.export(id)
check(path ~= nil, "export writes the loaded brain to a JSON file (" .. tostring(why) .. ")")
check(Core.Exec.isFile(path), "the exported file exists on disk")
local text = Core.Exec.read(path)

local newId, why2 = Brain.importText(text)
check(newId ~= nil and newId ~= id, "importing makes a NEW brain and never overwrites (" .. tostring(why2) .. ")")
check(#Brain.list() == before + 1, "the brain list grows by one after an import")

local bad, why3 = Brain.importText("this is not json")
check(bad == nil and type(why3) == "string", "a file that is not a brain is refused with a reason")

-- Dropping a file into AdaptivityAI/imports and tapping Import.
Core.Exec.write("AdaptivityAI/imports/friend.json", text)
local imported, skipped = Brain.importFolder()
check(imported == 1 and skipped == 0, "importFolder imports one brain file")
check(not Core.Exec.isFile("AdaptivityAI/imports/friend.json"), "the imported file is deleted, so it cannot import twice")
local again, againSkipped = Brain.importFolder()
check(again == 0 and againSkipped == 0, "a second import finds nothing new")

-- A broken file is skipped and kept, so the user can see and fix it.
Core.Exec.write("AdaptivityAI/imports/broken.json", "{oops")
local i2, s2 = Brain.importFolder()
check(i2 == 0 and s2 == 1, "a broken file is counted as skipped")
check(Core.Exec.isFile("AdaptivityAI/imports/broken.json"), "a skipped file is kept on disk")

print("ALL SHARE SCENARIOS PASSED")
