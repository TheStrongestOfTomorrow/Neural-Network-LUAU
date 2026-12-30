-- GUI presses: what gets recorded, what the press did, and replaying it.
local Brain = __require("modules/brain")
local Core = __require("modules/core")
local Observer = __require("modules/observer")
local Ghost = __require("modules/ghost")
local Sense = __require("modules/sense")
local Commands = __require("modules/commands")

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

local function fireAll(i)
	for _, fn in ipairs(__inputBegan or {}) do
		fn(i, true) -- gameProcessed = true: the game handled this click
	end
end

local click = { UserInputType = Enum.UserInputType.MouseButton1, KeyCode = { Name = "Unknown" }, Position = { X = 0, Y = 0 } }

-- The player's character, so movement can be measured.
local hrp = make("Part", "HumanoidRootPart", nil, { Position = Vector3.new(0, 0, 0) })
local character = make("Model", "Tester", nil, {})
hrp.Parent = character
Core.LocalPlayer.Character = character

-- A game shop: a Buy button, a gold label, and a popup that starts hidden.
local shop = make("ScreenGui", "Shop", Core.PlayerGui, {})
local main = make("Frame", "Main", shop, { Visible = true })
local buy = make("TextButton", "Buy", main, { Visible = true, Text = "Buy" })
local gold = make("TextLabel", "Gold", main, { Visible = true, Text = "Gold: 10" })
local popup = make("Frame", "Popup", shop, { Visible = false })

-- Our own panel, which must never be learned.
local ours = make("ScreenGui", "AdaptivityAIGUI", Core.PlayerGui, {})
local ownBtn = make("TextButton", "Observe", ours, { Visible = true, Text = "Observe" })

Commands.bind()
check(__inputBegan and #__inputBegan >= 1, "input handlers are connected")

-- 1. Record a press. Not observing: nothing is recorded.
Brain.create("Shop game")
__guiHits = { buy }
fireAll(click)
check(#Core.Brain.data.sess == 0, "no press is recorded while not observing")

-- 2. Observe, press the game's button (even though the game handled it).
Observer.start()
fireAll(click)
check(Observer.pending ~= nil, "a press opens an effect watch")
check(Observer.pending.act.data.path == "Shop/Main/Buy", "the button is identified by its path")
check(Observer.pending.act.data.text == "Buy", "the button text is recorded")

-- 3. The press does things: a popup opens, gold changes, the player moves, a remote fires.
popup.Visible = true
gold.Text = "Gold: 20"
hrp.Position = Vector3.new(10, 0, 0)
Sense.Logic.learned["remote_BuyItem"] = { type = "remote", count = 1, lastSeen = os.clock() }

-- 4. Our own panel's buttons are ignored.
__guiHits = { ownBtn }
fireAll(click)
check(Observer.pending.act.data.path == "Shop/Main/Buy", "presses on our own panel are not learned")

-- 5. The effect is finished after the watch window, from the normal heartbeat.
local t = os.clock()
while os.clock() - t < 0.7 do end
__heartbeat(0.1)
check(Observer.pending == nil, "the effect watch closes after its window")

local act = Observer.sess.actions
local press
for _, a in ipairs(act) do
	if a.type == "ui_click" then press = a end
end
check(press ~= nil, "the press is in the session")
local ef = press.data.effect
check(ef ~= nil, "the press has an effect record")
check(ef.opened[1] == "Shop/Popup", "effect: the popup that opened is recorded")
check(ef.changed[1] == "Shop/Main/Gold -> Gold: 20", "effect: the changed text is recorded")
check(#ef.closed == 0, "effect: nothing closed")
check(ef.remotes[1] == "BuyItem", "effect: the remote that fired is recorded")
check(ef.moved == 10, "effect: how far the player moved is recorded")

-- 6. Stop observing: the session is saved with the press in it (sessions need more than 2 actions).
Observer.record("move", Vector3.new(11, 0, 0), nil)
Observer.record("move", Vector3.new(12, 0, 0), nil)
Observer.stop()
local saved = Core.Brain.data.sess[#Core.Brain.data.sess]
local found = false
for _, a in ipairs(saved.actions) do
	if a.type == "ui_click" and a.data.path == "Shop/Main/Buy" then found = true end
end
check(found, "the saved session keeps the button press")

-- 7. Replay: the same button is found again and pressed through the executor.
__fired = {}
Core.AI.mode = "ghost"
Ghost.replay = { sess = saved, idx = 1, clock = 0 }
Ghost.tick(1)
local pressedBuy = 0
for _, f in ipairs(__fired) do
	if f.owner == buy then pressedBuy += 1 end
end
check(pressedBuy >= 1, "replay presses the learned button")
check(#__fired >= 1 and __fired[1].owner ~= ownBtn, "replay never presses our own panel")

-- 8. If the button is gone, replay does nothing and does not error.
buy:Destroy()
__fired = {}
Ghost.replay = { sess = saved, idx = 1, clock = 0 }
Ghost.tick(1)
check(#__fired == 0, "a missing button is skipped without error")
Core.AI.mode = "idle"
Ghost.replay = nil

-- 9. Keys: a key press is learned, and its effect shows the stat it changed.
local ls = make("Folder", "leaderstats", Core.LocalPlayer, {})
local coins = make("IntValue", "Coins", ls, { Value = 0 })
Observer.start()
local keyInput = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = { Name = "E" } }
for _, fn in ipairs(__inputBegan) do
	fn(keyInput, false)
end
check(Observer.pending ~= nil and Observer.pending.act.type == "key", "a key press opens an effect watch")
check(Observer.pending.act.data.key == "E", "the key name is recorded")
coins.Value = 5
Observer.record("move", Vector3.new(20, 0, 0), nil)
Observer.record("move", Vector3.new(21, 0, 0), nil)
local t2 = os.clock()
while os.clock() - t2 < 0.7 do end
__heartbeat(0.1)
local keyAct
for _, a in ipairs(Observer.sess.actions) do
	if a.type == "key" then keyAct = a end
end
check(keyAct ~= nil and keyAct.data.effect ~= nil, "the key press has an effect record")
check(keyAct.data.effect.stats[1] == "Coins +5", "effect: the stat it changed is recorded (Coins +5)")
Observer.stop()

-- Hotkeys of this script are never learned as game keys.
Observer.start()
local hotkey = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = { Name = Core.Settings.keys.ghost } }
for _, fn in ipairs(__inputBegan) do
	fn(hotkey, false)
end
check(Observer.pending == nil, "our own hotkeys are not learned")
Observer.stop()

-- Keys replay only in lend mode (they drive the real character).
local keySess = Core.Brain.data.sess[#Core.Brain.data.sess]
__keys = {}
Core.AI.mode = "ghost"
Ghost.replay = { sess = keySess, idx = 1, clock = 0 }
Ghost.tick(1)
check(#__keys == 0, "keys do not replay in ghost mode")
Core.AI.mode = "lend"
Ghost.replay = { sess = keySess, idx = 1, clock = 0 }
Ghost.tick(1)
check(__keys[1] ~= nil and __keys[1].down == true and __keys[1].code == "KeyCode.E", "keys replay in lend mode (press E)")
check(__keys[2] ~= nil and __keys[2].down == false, "the key is released after the press")
Core.AI.mode = "idle"
Ghost.replay = nil

Brain.unload()
print("ALL UI TESTS PASSED")
