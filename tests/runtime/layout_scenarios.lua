-- The panel and the 🧠 button: positions survive a rebuild, reset works, and the panel fits the screen.
local Core = __require("modules/core")
local Brain = __require("modules/brain")
local UI = __require("modules/ui")

local function check(c, msg)
	if not c then error("ASSERT FAILED: " .. msg, 2) end
	print("PASS  " .. msg)
end

Brain.create("Layout game")
UI.build()
check(UI.mini ~= nil and UI.frame ~= nil, "the panel and the 🧠 button are built")

-- A dragged button and panel keep their spot when the UI is rebuilt (theme switch).
UI.miniPos = { 500, 300 }
UI.framePos = { 50, 60 }
UI.build()
check(UI.mini.Position.X.Offset == 500 and UI.mini.Position.Y.Offset == 300, "the 🧠 button keeps its dragged position after a rebuild")
check(UI.frame.Position.X.Offset == 50 and UI.frame.Position.Y.Offset == 60, "the panel keeps its position after a rebuild")

-- The fit keeps a huge panel inside the screen and within its maximum size.
UI.frame.Size = UDim2.new(0, 2000, 0, 2000)
UI.fit()
check(UI.frame.Size.X.Offset <= 640 and UI.frame.Size.Y.Offset <= 560, "an oversized panel is fitted down to its maximum")

-- Off-screen positions are pulled back on screen.
UI.frame.Position = UDim2.fromOffset(9000, 9000)
UI.fit()
check(UI.frame.Position.X.Offset < 9000 and UI.frame.Position.Y.Offset < 9000, "an off-screen panel is pulled back on screen")

-- /adapt layout: reset both positions to the defaults.
UI.resetLayout()
check(UI.miniPos == nil and UI.framePos == nil, "resetLayout forgets both saved positions")
check(UI.mini.Position.Y.Scale == 0.4, "the 🧠 button returns to its default spot")

-- Toggling the panel closed and open still works with the new tap path.
UI.toggle()
check(UI.visible == false and UI.mini.Visible == true, "the panel closes and the 🧠 button shows")
UI.toggle()
check(UI.visible == true and UI.mini.Visible == false, "the panel opens again and the 🧠 button hides")

-- A screen that shrinks (phone rotated) pulls the 🧠 button back on screen.
UI.miniPos = { 5000, 5000 }
UI.mini.Position = UDim2.fromOffset(5000, 5000)
UI.fitMini()
check(UI.mini.Position.X.Offset < 5000 and UI.mini.Position.Y.Offset < 5000, "the 🧠 button is pulled back on screen after a screen change")
check(UI.miniPos ~= nil, "the pulled-back position is remembered")

print("ALL LAYOUT SCENARIOS PASSED")
