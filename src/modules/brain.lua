-- brain.lua
-- Brain manager. A brain is one saved memory. A game can have many brains,
-- and every brain is kept until you delete it. Nothing loads automatically:
-- you pick a brain in the Brains tab. Learning and replay need a loaded brain.
--
-- Disk layout (executor workspace, offline):
--   AdaptivityAI/settings.json      theme, token cap, keybinds
--   AdaptivityAI/index.json         brain list (metadata shown in the UI)
--   AdaptivityAI/brains/<id>.json   one brain's full memory

local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")

local Core = require(script.Parent.core)
local Learning = require(script.Parent.learning)
local Perf = require(script.Parent.perf)
local Optimize = require(script.Parent.optimize)

local Brain = {}

local ROOT = "AdaptivityAI"
local DIR = ROOT .. "/brains"
local INDEX = ROOT .. "/index.json"
local SETTINGS = ROOT .. "/settings.json"
local EXPORTS = ROOT .. "/exports" -- brains written out as plain JSON to share
local IMPORTS = ROOT .. "/imports" -- drop a brain JSON here, then use Import in the Brains tab
-- Per-brain tuning. Every brain keeps its own values.
local TUNE_DEFAULTS = {
	method = "standard", -- standard | effective | moe | compact
	lr = 1.0, -- learning rate: how fast confidence grows (0.25 .. 4)
	minConf = 25, -- confidence needed before Clone / Ghost / Lend start
	maxSessions = 50, -- newest sessions kept by fine-tune
	budget = 400, -- actions per replay for the effective method
	mentalCap = 2000, -- max mental-map cells kept
	minVisits = 1, -- fine-tune drops map cells visited fewer times
}

local function copyTune(src)
	local t = {}
	for k, v in pairs(TUNE_DEFAULTS) do
		t[k] = v
	end
	for k, v in pairs(src or {}) do
		if TUNE_DEFAULTS[k] ~= nil then
			t[k] = v
		end
	end
	return t
end
local PID = tostring(game.PlaceId)

-- ============================================================
-- Helpers
-- ============================================================

local function encode(v)
	local ok, s = pcall(HttpService.JSONEncode, HttpService, v)
	if ok then
		return s
	end
	return nil
end

local function decode(s)
	if type(s) ~= "string" or s == "" then
		return nil
	end
	local ok, v = pcall(HttpService.JSONDecode, HttpService, s)
	if ok and type(v) == "table" then
		return v
	end
	return nil
end

local function readJson(path)
	if not Core.Exec.isFile(path) then
		return nil
	end
	return decode(Core.Exec.read(path))
end

local function writeJson(path, v)
	local s = encode(v)
	if s then
		Core.Exec.write(path, s)
		return true
	end
	return false
end

local function newId()
	local ok, g = pcall(function()
		return HttpService:GenerateGUID(false)
	end)
	if ok and type(g) == "string" then
		return (string.gsub(g, "[^%w]", ""))
	end
	return "b" .. tostring(os.time()) .. tostring(math.random(100000, 999999))
end

-- Place name is fetched once, during init (yielding is only safe there).
local placeNameCache = nil
function Brain.placeName()
	if placeNameCache then
		return placeNameCache
	end
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(game.PlaceId)
	end)
	if ok and info and info.Name then
		placeNameCache = info.Name
		return placeNameCache
	end
	return "Place " .. PID
end

local function newData()
	return {
		sess = {},
		mental = {},
		macros = {},
		known = {},
		route = {},
		hazards = {},
		conf = { move = 0, ui = 0, seq = 0 },
		totalActions = 0,
		tune = copyTune(),
		cooldowns = {}, -- key -> seconds between successful uses
		platforms = {}, -- world path -> learned speed and direction
		foes = {}, -- enemy name -> learned behavior
		updated = os.time(),
	}
end

-- Fill any missing field so older saves keep working.
local function normalize(d)
	d = d or {}
	d.sess = d.sess or {}
	d.mental = d.mental or {}
	d.macros = d.macros or {}
	d.known = d.known or {}
	d.cooldowns = d.cooldowns or {}
	d.platforms = d.platforms or {}
	d.foes = d.foes or {}
	d.route = d.route or {} -- { start = {x,y,z}, goal = {x,y,z} } set by the route marker
	d.hazards = d.hazards or {} -- [part path] = { hurt, dead, safe, lastDmg }: what hurt the player
	d.conf = d.conf or {}
	d.conf.move = d.conf.move or 0
	d.conf.ui = d.conf.ui or 0
	d.conf.seq = d.conf.seq or 0
	d.totalActions = d.totalActions or 0
	d.updated = d.updated or os.time()
	d.tune = copyTune(d.tune)
	return d
end

-- Normalize, then derive totals from the sessions. Returns the same table.
local function derived(d)
	d = normalize(d)
	Brain.recalc(d)
	return d
end

local function blankActive()
	return {
		active = false,
		id = nil,
		name = "",
		placeId = PID,
		placeName = placeNameCache or ("Place " .. PID),
		created = 0,
		updated = 0,
		data = newData(),
	}
end

Core.Brain = blankActive()

-- ============================================================
-- Index (list of brains) and files
-- ============================================================

Brain.index = { migrated = false, brains = {} }

local function saveIndex()
	writeJson(INDEX, Brain.index)
end

local function findMeta(id)
	for i, m in ipairs(Brain.index.brains) do
		if m.id == id then
			return m, i
		end
	end
	return nil, nil
end

local function metaOf(b)
	local d = b.data
	return {
		id = b.id,
		name = b.name,
		placeId = b.placeId,
		placeName = b.placeName,
		created = b.created,
		updated = b.updated,
		sessions = #d.sess,
		actions = d.totalActions or 0,
		conf = math.floor(d.conf.seq or 0),
	}
end

local function upsertMeta(b)
	local _, i = findMeta(b.id)
	local meta = metaOf(b)
	if i then
		Brain.index.brains[i] = meta
	else
		table.insert(Brain.index.brains, meta)
	end
end

local function brainPath(id)
	return DIR .. "/" .. id .. ".json"
end

local function writeBrain(b)
	return writeJson(brainPath(b.id), {
		id = b.id,
		name = b.name,
		placeId = b.placeId,
		placeName = b.placeName,
		created = b.created,
		updated = b.updated,
		data = b.data,
	})
end

-- ============================================================
-- Settings
-- ============================================================

function Brain.loadSettings()
	local s = readJson(SETTINGS)
	if not s then
		return
	end
	if type(s.theme) == "string" then
		Core.Settings.theme = s.theme
	end
	if type(s.tokens) == "number" then
		Core.Settings.tokens = math.clamp(s.tokens, 100, 2000)
	end
	if type(s.thinking) == "boolean" then
		Core.Settings.thinking = s.thinking
	end
	if type(s.speed) == "number" then
		Core.Settings.speed = math.clamp(s.speed, 1, 4)
	end
	if type(s.clones) == "number" then
		Core.Settings.clones = math.clamp(math.floor(s.clones), 1, Core.CLONES_MAX)
	end
	if type(s.cloneBehaviors) == "table" then
		for i = 1, Core.CLONES_MAX do
			local b = s.cloneBehaviors[i]
			if type(b) == "string" then
				Core.Settings.cloneBehaviors[i] = b
			end
		end
	end
	if type(s.rays) == "number" then
		Core.Settings.rays = math.clamp(math.floor(s.rays), 1, Core.RAYS_MAX)
	end
	if type(s.introSeen) == "boolean" then
		Core.Settings.introSeen = s.introSeen
	end
	if type(s.keys) == "table" then
		for k in pairs(Core.Settings.keys) do
			if type(s.keys[k]) == "string" then
				Core.Settings.keys[k] = s.keys[k]
			end
		end
	end
end

function Brain.saveSettings()
	writeJson(SETTINGS, Core.Settings)
end

-- ============================================================
-- Migration: older single-file brains (brain_<placeId>.json)
-- Imported once as separate brains. Old files are left on disk untouched.
-- ============================================================

local function importLegacy()
	if Brain.index.migrated then
		return 0
	end
	local files = {}
	if listfiles then
		local ok, list = pcall(listfiles, ROOT)
		if ok and type(list) == "table" then
			for _, p in ipairs(list) do
				if type(p) == "string" and string.match(p, "brain_%d+%.json$") then
					table.insert(files, p)
				end
			end
		end
	end
	local single = ROOT .. "/brain_" .. PID .. ".json"
	if #files == 0 and Core.Exec.isFile(single) then
		table.insert(files, single)
	end

	local count = 0
	for _, path in ipairs(files) do
		local raw = readJson(path)
		if raw then
			if type(raw.cfg) == "table" then
				if type(raw.cfg.theme) == "string" then
					Core.Settings.theme = raw.cfg.theme
				end
				if type(raw.cfg.tokens) == "number" then
					Core.Settings.tokens = math.clamp(raw.cfg.tokens, 100, 2000)
				end
			end
			if type(raw.places) == "table" then
				for pid, pl in pairs(raw.places) do
					if type(pl) == "table" then
						local name = pl.name or ("Place " .. tostring(pid))
						local now = os.time()
						local b = {
							id = newId(),
							name = name .. " (imported)",
							placeId = tostring(pid),
							placeName = name,
							created = now,
							updated = pl.updated or now,
							data = derived(pl),
						}
						writeBrain(b)
						upsertMeta(b)
						count += 1
					end
				end
			end
		end
	end
	Brain.index.migrated = true
	saveIndex()
	return count
end

-- ============================================================
-- Public API
-- ============================================================

-- Call once at startup. Loads settings and the index. Loads NO brain.
function Brain.init()
	Core.Exec.makeDir(ROOT)
	Core.Exec.makeDir(DIR)
	Brain.placeName() -- resolve the game name while yielding is allowed
	Core.Brain = blankActive()

	Brain.loadSettings()
	local idx = readJson(INDEX)
	if idx and type(idx.brains) == "table" then
		idx.migrated = idx.migrated and true or false
		Brain.index = idx
	end
	local imported = importLegacy()
	Brain.saveSettings()
	return imported
end

function Brain.isActive()
	return Core.Brain.active == true
end

-- Brains for the list. This game first, then most recently used.
function Brain.list()
	local out = {}
	for _, m in ipairs(Brain.index.brains) do
		table.insert(out, m)
	end
	table.sort(out, function(a, b)
		local ah, bh = a.placeId == PID, b.placeId == PID
		if ah ~= bh then
			return ah
		end
		return (a.updated or 0) > (b.updated or 0)
	end)
	return out
end

-- Create a new brain for the current game and make it active.
-- Existing brains are kept. The current brain is saved first.
function Brain.create(name)
	if Brain.isActive() then
		Brain.save()
	end
	local now = os.time()
	local count = 0
	for _, m in ipairs(Brain.index.brains) do
		if m.placeId == PID then
			count += 1
		end
	end
	local b = {
		id = newId(),
		name = (name and name ~= "") and name or ("Brain #" .. (count + 1)),
		placeId = PID,
		placeName = Brain.placeName(),
		created = now,
		updated = now,
		data = newData(),
	}
	writeBrain(b)
	upsertMeta(b)
	saveIndex()
	Core.Brain = {
		active = true,
		id = b.id,
		name = b.name,
		placeId = b.placeId,
		placeName = b.placeName,
		created = b.created,
		updated = b.updated,
		data = b.data,
	}
	return b.id
end

-- Load a saved brain by id. Saves the current brain first.
function Brain.activate(id)
	local meta = findMeta(id)
	if not meta then
		return false, "that brain no longer exists"
	end
	local raw = readJson(brainPath(id))
	if not raw or type(raw.data) ~= "table" then
		return false, "brain file is missing or damaged"
	end
	if Brain.isActive() then
		Brain.save(true)
	end
	Core.Brain = {
		active = true,
		id = id,
		name = raw.name or meta.name,
		placeId = raw.placeId or meta.placeId,
		placeName = raw.placeName or meta.placeName,
		created = raw.created or meta.created,
		updated = raw.updated or meta.updated,
		-- Totals are derived from the sessions, so never trust stored counters.
		data = derived(raw.data),
	}
	Brain.clearSummaries()
	Brain.touch()
	return true
end

-- Save and deactivate. Nothing is learned until another brain is loaded.
function Brain.unload()
	if Brain.isActive() then
		Brain.save(true)
	end
	Core.Brain = blankActive()
end

-- Delete a brain file and its index entry (unloads it first if active).
function Brain.delete(id)
	if Brain.isActive() and Core.Brain.id == id then
		Brain.unload()
	end
	local _, i = findMeta(id)
	if i then
		table.remove(Brain.index.brains, i)
	end
	Core.Exec.delete(brainPath(id))
	saveIndex()
end

-- The data table the learning modules write into. Always a table, even when
-- inactive; the inactive one is never saved and learning is blocked.
function Brain.ensurePlace()
	return Core.Brain.data
end

-- Per-session summary, cached outside the saved data (weak keys, never written
-- to JSON). A session only grows by appending, so its action count is a valid key.
local sumCache = setmetatable({}, { __mode = "k" })

local function summarize(s)
	local acts = s.actions or {}
	local n = #acts
	local c = sumCache[s]
	if c and c.n == n then
		return c
	end
	c = { n = n, move = 0, ui = 0, known = {}, secs = 0 }
	for _, a in ipairs(acts) do
		local t = a.type
		c.known[t] = true
		if t == "move" or t == "crowd_move" or t == "curious_move" then
			c.move += 1
		elseif t == "ui_click" then
			c.ui += 1
		end
	end
	if n > 0 then
		c.secs = acts[n].t or 0
	end
	sumCache[s] = c
	return c
end

-- Forget cached summaries (after sessions are rewritten, e.g. by fine-tune).
function Brain.clearSummaries()
	sumCache = setmetatable({}, { __mode = "k" })
end

-- Confidence and known action types, recomputed from recorded sessions.
-- Confidence gates Clone and Ghost, so it must reflect real data. Cheap when
-- nothing changed: each session's summary is reused.
function Brain.recalc(pl)
	pl = pl or Brain.ensurePlace()
	local moveN, uiN, totalN = 0, 0, 0
	local known = {}
	for _, s in ipairs(pl.sess) do
		local c = summarize(s)
		totalN += c.n
		moveN += c.move
		uiN += c.ui
		for t in pairs(c.known) do
			known[t] = true
		end
	end
	pl.known = known
	pl.totalActions = totalN
	local lr = (pl.tune and pl.tune.lr) or 1
	local sessions = math.max(1, #pl.sess)
	pl.conf.move = Learning.confidence(moveN, sessions, lr)
	pl.conf.ui = Learning.confidence(uiN, sessions, lr)
	pl.conf.seq = Learning.confidence(totalN, sessions, lr)
	return pl.conf.seq
end

-- Training so far: total recorded seconds and session count, with a plain-words level.
-- The AI copies what it recorded, so a short or single-session brain is worth a warning.
local TRAIN_SHORT = 120 -- 2 minutes: the first useful result
local TRAIN_GOOD = 600 -- 10 minutes: much better than a short session

function Brain.training(pl)
	pl = pl or Brain.ensurePlace()
	local secs, nonEmpty = 0, 0
	for _, s in ipairs(pl.sess) do
		local c = summarize(s)
		secs += c.secs
		if c.n > 0 then
			nonEmpty += 1
		end
	end
	local level, msg
	if nonEmpty == 0 then
		level, msg = "none", "Nothing recorded yet. Press Observe and play."
	elseif secs < TRAIN_SHORT then
		level = "short"
		msg = "Just started. The AI copies what it saw. 2 minutes gives a first result; 10 minutes is much better."
	elseif secs < TRAIN_GOOD then
		level = "learning"
		msg = "Learning. The AI gets better the longer you train. 10 minutes is a solid base."
	else
		level = "trained"
		msg = "Well trained. Keep recording for more variety."
	end
	if nonEmpty == 1 and level ~= "none" then
		msg = msg .. " Only one session so far, so the AI repeats it."
	end
	return { secs = secs, sessions = nonEmpty, level = level, msg = msg }
end

-- Mark the brain as changed, so the next save writes it.
Brain.rev = 0
function Brain.touch()
	Brain.rev += 1
end

-- Mental map: where the player has been (spatially hashed).
function Brain.mark(pos, tag)
	local pl = Brain.ensurePlace()
	Brain.touch()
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
	local cap = (pl.tune and pl.tune.mentalCap) or TUNE_DEFAULTS.mentalCap
	local n = 0
	for _ in pairs(pl.mental) do
		n += 1
	end
	if n <= cap then
		return
	end
	for k, v in pairs(pl.mental) do
		if (v.visits or 0) <= 1 then
			pl.mental[k] = nil
			n -= 1
			if n <= cap then
				break
			end
		end
	end
end

Brain.SAVE_EVERY = 300 -- seconds: a full write even when nothing was marked changed
local savedRev, savedAt, savedTune = -1, -1000, ""

-- Tuning is a few values, so it is compared directly instead of relying on touch.
local function tuneKey(t)
	local keys = {}
	for k in pairs(TUNE_DEFAULTS) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		parts[#parts + 1] = tostring(t and t[k])
	end
	return table.concat(parts, "|")
end
Brain.writes = 0 -- how many brain files were written this session (for tests and tuning)

-- Save the active brain. Does nothing when no brain is loaded. Skips the write
-- when nothing changed since the last save (see Brain.touch).
function Brain.save(force)
	local B = Core.Brain
	if not B.active then
		return false
	end
	local now = os.clock()
	local tk = tuneKey(B.data.tune)
	if not force and Brain.rev == savedRev and tk == savedTune and now - savedAt < Brain.SAVE_EVERY then
		return true
	end
	local T = Core.Tokens
	local pl = B.data
	pl.updated = os.time()
	B.updated = pl.updated
	Brain.recalc(pl)
	-- Low tokens: trim only sessions above this brain's maxSessions, keeping the
	-- richest ones. Never drops sessions while the brain is within its cap.
	local limit = pl.tune.maxSessions
	if T.cur < T.max * 0.2 and #pl.sess > limit then
		table.sort(pl.sess, function(a, b)
			return #(a.actions or {}) > #(b.actions or {})
		end)
		for i = #pl.sess, limit + 1, -1 do
			table.remove(pl.sess, i)
		end
		T.cur = math.min(T.max, T.cur + 50)
	end
	capMental(pl)
	Core.tokensSpend(T.cost.save)
	writeBrain(B)
	upsertMeta(B)
	saveIndex()
	savedRev, savedAt, savedTune = Brain.rev, now, tk
	Brain.writes += 1
	return true
end

local function countKeys(t)
	local n = 0
	for _ in pairs(t) do
		n += 1
	end
	return n
end

-- The active brain's tuning table.
function Brain.tune()
	return Core.Brain.data.tune
end

-- Set one tuning value and save. Unknown keys are rejected.
function Brain.setTune(key, value)
	if TUNE_DEFAULTS[key] == nil or not Brain.isActive() then
		return false
	end
	Core.Brain.data.tune[key] = value
	Brain.touch()
	return Brain.save()
end

-- Confidence gate for Clone / Ghost / Lend, from this brain's minConf.
function Brain.gate(pl)
	pl = pl or Brain.ensurePlace()
	Brain.recalc(pl)
	return pl.conf.seq >= pl.tune.minConf
end

-- Fine-tune the active brain with its current settings: drop noisy sessions,
-- keep the newest ones, prune weak map cells, compact (if chosen), then
-- recompute every derived number. Returns a summary, or nil with no brain.
function Brain.finetune()
	if not Brain.isActive() then
		return nil
	end
	local pl = Core.Brain.data
	local t = pl.tune
	local sessBefore, cellsBefore = #pl.sess, countKeys(pl.mental)

	local kept = {}
	for _, s in ipairs(pl.sess) do
		if #(s.actions or {}) >= 3 then
			table.insert(kept, s)
		end
	end
	table.sort(kept, function(a, b)
		return (a.id or 0) > (b.id or 0)
	end)
	local limit = t.maxSessions
	if t.method == "compact" then
		limit = math.min(limit, 25)
	end
	while #kept > limit do
		table.remove(kept)
	end
	pl.sess = kept

	if t.minVisits > 1 then
		for k, m in pairs(pl.mental) do
			if (m.visits or 0) < t.minVisits then
				pl.mental[k] = nil
			end
		end
	end
	if t.method == "compact" then
		Optimize.compactMental(pl, 32)
	end
	capMental(pl)
	Brain.clearSummaries()
	Brain.touch()
	Brain.save(true) -- recalculates every derived number

	return {
		removedSessions = sessBefore - #pl.sess,
		removedCells = cellsBefore - countKeys(pl.mental),
		keptSessions = #pl.sess,
		keptCells = countKeys(pl.mental),
	}
end

-- ============================================================
-- Sharing: export a brain as a plain JSON file, import one as a NEW brain.
-- Nothing is overwritten: an import always gets a fresh id.
-- ============================================================

-- Write one brain to AdaptivityAI/exports/<id>.json. Returns the path, or nil and a reason.
function Brain.export(id)
	if not findMeta(id) then
		return nil, "that brain no longer exists"
	end
	if Brain.isActive() and Core.Brain.id == id then
		Brain.save(true)
	end
	local raw = readJson(brainPath(id))
	if not raw or type(raw.data) ~= "table" then
		return nil, "brain file is missing or damaged"
	end
	Core.Exec.makeDir(EXPORTS)
	local path = EXPORTS .. "/" .. id .. ".json"
	writeJson(path, raw)
	return path
end

-- Turn a brain JSON string into a new saved brain. Returns the new id, or nil and a reason.
function Brain.importText(text)
	local raw = decode(text)
	if not raw or type(raw.data) ~= "table" or type(raw.data.sess) ~= "table" then
		return nil, "not an AdaptivityAI brain file"
	end
	local now = os.time()
	local base = (type(raw.name) == "string" and raw.name ~= "") and raw.name or "Imported brain"
	local b = {
		id = newId(),
		name = base .. " (imported)",
		placeId = PID,
		placeName = Brain.placeName(),
		created = now,
		updated = now,
		data = derived(raw.data),
	}
	writeBrain(b)
	upsertMeta(b)
	saveIndex()
	return b.id
end

-- Import every .json file in AdaptivityAI/imports as a new brain, then delete each file
-- so tapping Import twice cannot duplicate a brain. Returns imported count, skipped count.
function Brain.importFolder()
	local ok, list = pcall(function()
		return listfiles and listfiles(IMPORTS) or {}
	end)
	if not ok or type(list) ~= "table" then
		return 0, 0
	end
	local imported, skipped = 0, 0
	for _, path in ipairs(list) do
		if type(path) == "string" and string.match(path, "%.json$") then
			local id = Brain.importText(Core.Exec.read(path))
			if id then
				imported += 1
				Core.Exec.delete(path)
			else
				skipped += 1
			end
		end
	end
	return imported, skipped
end

return Brain
