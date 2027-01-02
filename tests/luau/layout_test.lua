-- Runs in the real Luau VM (no Roblox stubs): luau tests/luau/layout_test.lua
local Layout = require("../../src/modules/layout")

local failures = 0
local function check(cond, msg)
	if cond then
		print("PASS  " .. msg)
	else
		failures += 1
		print("FAIL  " .. msg)
	end
end

local function near(a, b)
	return math.abs(a - b) < 0.001
end

-- Clamp: a window stays inside the screen with the margin.
local x, y = Layout.clampPosition(-50, -50, 480, 400, 1280, 720)
check(x == Layout.MARGIN and y == Layout.MARGIN, "off the top-left is pulled back to the margin")
x, y = Layout.clampPosition(5000, 5000, 480, 400, 1280, 720)
check(near(x, 1280 - 480 - Layout.MARGIN) and near(y, 720 - 400 - Layout.MARGIN), "off the bottom-right is pulled back inside")
x, y = Layout.clampPosition(100, 120, 480, 400, 1280, 720)
check(x == 100 and y == 120, "an on-screen position is left alone")
x, y = Layout.clampPosition(300, 300, 900, 900, 600, 400)
check(x == Layout.MARGIN and y == Layout.MARGIN, "a window bigger than the screen pins to the top-left")

-- Fit: a phone-sized screen narrows the panel; a big one keeps the requested size.
local w, h = Layout.fitSize(480, 400, 360, 640, 280, 300, 640, 560)
check(w <= 360 - 2 * Layout.MARGIN, "panel width fits a 360px phone screen (" .. w .. ")")
check(h == 400, "panel height is kept when it fits")
w, h = Layout.fitSize(480, 400, 1920, 1080, 380, 300, 640, 560)
check(w == 480 and h == 400, "panel keeps its size on a large screen")
w, h = Layout.fitSize(2000, 2000, 1920, 1080, 380, 300, 640, 560)
check(w == 640 and h == 560, "panel never exceeds its maximum size")
w, h = Layout.fitSize(100, 100, 1920, 1080, 380, 300, 640, 560)
check(w == 380 and h == 300, "panel never goes below its minimum size")

-- Touch gets a narrower minimum than mouse.
check(Layout.minWidth(true) < Layout.minWidth(false), "touch allows a narrower panel than mouse")

-- Tap vs drag: a small wobble is a tap, a real move is a drag.
check(Layout.isTap(0, 0), "no movement is a tap")
check(Layout.isTap(3, 4), "a 5px wobble is still a tap")
check(not Layout.isTap(10, 0), "a 10px move is a drag, not a tap")

-- Touch targets: short buttons grow to a finger-sized height, mouse buttons do not.
check(Layout.tapHeight(24, true) == Layout.TOUCH_TARGET, "a 24px button grows to the touch target on touch")
check(Layout.tapHeight(24, false) == 24, "a 24px button stays 24px with a mouse")
check(Layout.tapHeight(40, true) == 40, "a tall button is not shrunk on touch")
check(Layout.tapHeight(0, true) == 0, "a zero-height element is left alone")

if failures > 0 then
	error(failures .. " layout check(s) failed")
end
print("ALL LAYOUT TESTS PASSED")
