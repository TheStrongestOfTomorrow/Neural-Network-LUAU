-- theme.lua
-- Light and dark palettes for the GUI.

local Theme = { isDark = false }

local LIGHT = {
	bg = Color3.fromRGB(245, 247, 250),
	panel = Color3.fromRGB(255, 255, 255),
	txt = Color3.fromRGB(30, 30, 40),
	dim = Color3.fromRGB(120, 125, 140),
	acc = Color3.fromRGB(60, 120, 255),
	ok = Color3.fromRGB(40, 180, 100),
	warn = Color3.fromRGB(240, 180, 40),
	err = Color3.fromRGB(220, 60, 60),
	brd = Color3.fromRGB(210, 215, 225),
}

local DARK = {
	bg = Color3.fromRGB(18, 20, 28),
	panel = Color3.fromRGB(24, 26, 36),
	txt = Color3.fromRGB(225, 225, 235),
	dim = Color3.fromRGB(130, 135, 150),
	acc = Color3.fromRGB(80, 140, 255),
	ok = Color3.fromRGB(50, 200, 120),
	warn = Color3.fromRGB(245, 195, 60),
	err = Color3.fromRGB(230, 75, 75),
	brd = Color3.fromRGB(40, 45, 60),
}

Theme.c = LIGHT

function Theme.set(dark)
	Theme.isDark = dark and true or false
	Theme.c = Theme.isDark and DARK or LIGHT
end

return Theme
