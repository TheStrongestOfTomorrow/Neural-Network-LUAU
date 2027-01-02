-- layout.lua
-- Pure screen-layout math for the panel and the 🧠 button: where a window may sit,
-- how big it may be, and whether a press was a tap or a drag. No Roblox globals,
-- so tests/luau/layout_test.lua runs it in the real Luau VM.

local Layout = {}

Layout.MARGIN = 6 -- pixels kept between a window and the screen edge
Layout.TAP_SLOP = 8 -- pixels a press may travel and still count as a tap
Layout.MIN_W_MOUSE = 380 -- narrowest panel with a mouse
Layout.MIN_W_TOUCH = 280 -- narrowest panel on a phone or tablet
Layout.MIN_H = 300
Layout.TOUCH_TARGET = 34 -- shortest tappable height on touch (a finger needs more than a mouse)

-- Keep a window of size (w, h) fully on screen at top-left (x, y).
-- A window larger than the screen is pinned to the top-left margin.
function Layout.clampPosition(x, y, w, h, vw, vh)
	local m = Layout.MARGIN
	local maxX = vw - w - m
	local maxY = vh - h - m
	local nx = math.max(m, math.min(x, maxX))
	local ny = math.max(m, math.min(y, maxY))
	return nx, ny
end

-- Fit a panel size to the screen. Width and height never go past the screen
-- (minus margins), and never below the minimum, unless the screen is smaller
-- than the minimum, in which case the screen wins.
function Layout.fitSize(w, h, vw, vh, minW, minH, maxW, maxH)
	local room = vw - 2 * Layout.MARGIN
	local roomH = vh - 2 * Layout.MARGIN
	local nw = math.min(math.max(w, minW), maxW or math.huge)
	local nh = math.min(math.max(h, minH), maxH or math.huge)
	nw = math.min(nw, room)
	nh = math.min(nh, roomH)
	return math.max(1, nw), math.max(1, nh)
end

-- Narrowest allowed panel for the input device.
function Layout.minWidth(isTouch)
	return isTouch and Layout.MIN_W_TOUCH or Layout.MIN_W_MOUSE
end

-- Height of a button: short buttons grow to a finger-sized target on touch.
function Layout.tapHeight(h, isTouch)
	if isTouch and h > 0 and h < Layout.TOUCH_TARGET then
		return Layout.TOUCH_TARGET
	end
	return h
end

-- True when a press moved so little that it should count as a tap.
function Layout.isTap(dx, dy)
	return math.sqrt(dx * dx + dy * dy) <= Layout.TAP_SLOP
end

return Layout
