-- brain.lua
-- Persistent memory: one JSON brain per place, stored through executor file APIs.
-- Offline by design: no HTTP, no keys, nothing leaves the machine.

local Core = require(script.Parent.core)
local Learning = require(script.Parent.learning)
local Perf = require(script.Parent.perf)

local Brain = {}

local DIR = "AdaptivityAI"
local MENTAL_CAP = 2000 -- max mental-map cells kept per place
local pid = tostring(game.PlaceId)
Brain.pid = pid

local function placeName()
	local ok, info = pcall(function()
		return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId)
	end)
	if ok and info and info.Name then
		return info.Name
	end
	return "Unknown"
end

-- Fill any missing field so older saves keep working after upgrades.
local function normalizePlace(pl)
	pl.name = pl.name or placeName()
	pl.sess = pl.sess or {}
	pl.mental = pl.mental or {}
	pl.macros = pl.macros or {}
	pl.known = pl.known or {}
	pl.conf = pl.conf or { move = 0, ui = 0, seq = 0 }
	pl.totalActions = pl.totalActions or 0
	pl.updated = pl.updated or os.time()
	return pl
end

function Brain.ensurePlace()
	local db = Core.Brain
	local pl = db.places[pid]
	if not pl then
		pl = {}
		db.places[pid] = pl
	end
	return normalizePlace(pl)
end

-- Recompute confidence and the set of known action types from recorded sessions.
-- Confidence gates Clone and Ghost, so it must reflect real data (not stay at 0).
function Brain.recalc(pl)
	pl = pl or Brain.ensurePlace()
	local moveN, uiN, totalN = 0, 0, 0
	local known = {}
	for _, s in ipairs(pl.sess) do
		for _, a in ipairs(s.actions or {}) do
			totalN += 1
			local t = a.type
			known[t] = true
			if t == "move" or t == "crowd_move" or t == "curious_move" then
				moveN += 1
			elseif t == "ui_click" then
				uiN += 1
			end
		end
	end
	pl.known = known
	pl.totalActions = totalN
	local sessions = math.max(1, #pl.sess)
	pl.conf.move = Learning.confidence(moveN, sessions)
	pl.conf.ui = Learning.confidence(uiN, sessions)
	pl.conf.seq = Learning.confidence(totalN, sessions)
	return pl.conf.seq
end

-- Mental map: remember where the player has been (spatially hashed).
function Brain.mark(pos, tag)
	local pl = Brain.ensurePlace()
	local k = Perf.spatialHash(pos)
	local m = pl.mental[k]
	if not m then
		pl.mental[k] = { x = pos.X, y = pos.Y, z = pos.Z, visits = 1, tag = tag }
	else
		m.visits = (m.visits or 0) + 1
		if m.visits > 5 then
			m.tag = "safe"
		end
	end
end

-- Drop single-visit cells until the map fits the cap.
local function capMental(pl)
	local n = 0
	for _ in pairs(pl.mental) do
		n += 1
	end
	if n <= MENTAL_CAP then
		return
	end
	for k, v in pairs(pl.mental) do
		if (v.visits or 0) <= 1 then
			pl.mental[k] = nil
			n -= 1
			if n <= MENTAL_CAP then
				break
			end
		end
	end
end

function Brain.load()
	Core.Exec.makeDir(DIR)
	local path = DIR .. "/brain_" .. pid .. ".json"
	local raw = Core.Exec.isFile(path) and Core.Exec.read(path)
	if not raw then
		return false
	end
	local ok, data = pcall(Core.HttpService.JSONDecode, Core.HttpService, raw)
	if not ok or type(data) ~= "table" then
		return false
	end
	data.places = data.places or {}
	data.cfg = data.cfg or {}
	-- Merge defaults so newly added settings exist in old saves.
	local defaults = Core.Brain.cfg
	for k, v in pairs(defaults) do
		if data.cfg[k] == nil then
			data.cfg[k] = v
		end
	end
	data.cfg.keys = data.cfg.keys or {}
	for k, v in pairs(defaults.keys) do
		if data.cfg.keys[k] == nil then
			data.cfg.keys[k] = v
		end
	end
	Core.Brain = data
	return true
end

function Brain.save()
	local T = Core.Tokens
	local pl = Brain.ensurePlace()
	pl.updated = os.time()
	Brain.recalc(pl)
	-- Low tokens: compact memory, keeping the richest sessions.
	if T.cur < T.max * 0.2 then
		table.sort(pl.sess, function(a, b)
			return #(a.actions or {}) > #(b.actions or {})
		end)
		local keep = math.max(3, math.floor(#pl.sess * 0.7))
		for i = #pl.sess, keep + 1, -1 do
			table.remove(pl.sess, i)
		end
		T.cur = math.min(T.max, T.cur + 50)
	end
	capMental(pl)
	Core.tokensSpend(T.cost.save)
	local ok, encoded = pcall(Core.HttpService.JSONEncode, Core.HttpService, Core.Brain)
	if ok then
		Core.Exec.write(DIR .. "/brain_" .. pid .. ".json", encoded)
	end
end

return Brain
