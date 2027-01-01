-- optimize.lua
-- Optimizers: how a brain uses its memory when it replays or picks a target.
-- Each brain chooses one method (stored in brain.tune.method).
--
--   standard   use all memory as-is. Most accurate, most work.
--   effective  replay the longest session thinned to an action budget.
--              Less work per replay. Clone prefers well-visited places.
--   moe        mixture of experts. Actions are split into three experts
--              (movement, interact, explore). A gate picks the expert that
--              fits the current goal, and only that expert's actions replay.
--   compact    merge nearby map cells and keep only the newest sessions.
--              Lowest memory use.
--
-- Pure functions over a brain's data table. No Roblox calls and no requires,
-- so they are easy to test.

local Optimize = {}

Optimize.METHODS = {
	{ id = "standard", name = "Standard", desc = "Uses all memory as-is. Most accurate, most work. No shortcuts." },
	{
		id = "effective",
		name = "Effective params",
		desc = "Replays the longest session, thinned to an action budget. Less work per replay. Clone prefers well-visited places.",
	},
	{
		id = "moe",
		name = "Mixture of experts",
		desc = "Splits actions into movement, interact, explore and combat experts. Each replay follows the expert that fits the current goal.",
	},
	{
		id = "compact",
		name = "Compact memory",
		desc = "Merges nearby map cells and keeps only the newest sessions. Lowest memory use.",
	},
}

-- Expert membership by action type. Order is fixed so ties resolve the same way.
Optimize.EXPERT_ORDER = { "movement", "interact", "explore", "combat" }
Optimize.EXPERTS = {
	movement = { move = true, sprint = true, jump = true },
	interact = { ui_click = true, touch = true },
	explore = { curious_move = true, crowd_move = true },
	combat = { attack = true, hurt = true, foe = true },
}

-- Which expert a goal asks for.
local GOAL_EXPERT = {
	explore = "explore",
	escape = "movement",
	interact = "interact",
	combat = "combat",
	idle = "explore",
}

function Optimize.info(id)
	for _, m in ipairs(Optimize.METHODS) do
		if m.id == id then
			return m
		end
	end
	return Optimize.METHODS[1]
end

-- The next method in the cycle (used by the Tune tab button).
function Optimize.next(id)
	for i, m in ipairs(Optimize.METHODS) do
		if m.id == id then
			return Optimize.METHODS[i % #Optimize.METHODS + 1].id
		end
	end
	return Optimize.METHODS[1].id
end

function Optimize.expertOf(actType)
	for _, name in ipairs(Optimize.EXPERT_ORDER) do
		if Optimize.EXPERTS[name][actType] then
			return name
		end
	end
	return nil
end

-- Gate: each expert's share of memory, plus a bonus for the expert the goal
-- asks for. Returns the winning expert and softmax weights (for display).
function Optimize.gate(pl, goal)
	local counts, total = {}, 0
	for _, name in ipairs(Optimize.EXPERT_ORDER) do
		counts[name] = 0
	end
	for _, s in ipairs(pl.sess) do
		for _, a in ipairs(s.actions or {}) do
			local e = Optimize.expertOf(a.type)
			if e then
				counts[e] = counts[e] + 1
				total = total + 1
			end
		end
	end
	local want = GOAL_EXPERT[goal or "explore"] or "explore"
	local scores, sum, best, bestScore = {}, 0, Optimize.EXPERT_ORDER[1], -math.huge
	for _, name in ipairs(Optimize.EXPERT_ORDER) do
		local share = total > 0 and counts[name] / total or 0
		local s = share + (name == want and 0.5 or 0)
		scores[name] = s
		if s > bestScore then
			best, bestScore = name, s
		end
	end
	local weights = {}
	for _, name in ipairs(Optimize.EXPERT_ORDER) do
		weights[name] = math.exp(3 * scores[name])
		sum = sum + weights[name]
	end
	for _, name in ipairs(Optimize.EXPERT_ORDER) do
		weights[name] = weights[name] / sum
	end
	return best, weights
end

local function longest(sessions)
	local best = nil
	for _, s in ipairs(sessions) do
		if not best or #(s.actions or {}) > #(best.actions or {}) then
			best = s
		end
	end
	return best
end

-- The session a replay plays, shaped by the method. "effective" keeps every
-- stride-th action (timing is kept, so the replay lasts as long as the original).
function Optimize.prepare(s, method, t)
	if method ~= "effective" or not s then
		return s
	end
	local budget = math.max(1, (t and t.budget) or 400)
	local n = #s.actions
	local stride = math.max(1, math.ceil(n / budget))
	if stride <= 1 then
		return s
	end
	local thin = {}
	for i, a in ipairs(s.actions) do
		if (i - 1) % stride == 0 then
			table.insert(thin, a)
		end
	end
	return { id = s.id, type = s.type, actions = thin }
end

-- Every non-empty session, longest first, up to the brain's kept limit. A replay
-- that loops moves to the next one, so it does not copy a single recording forever.
function Optimize.rotation(pl)
	local list = {}
	for _, s in ipairs(pl.sess) do
		if #(s.actions or {}) >= 3 then
			table.insert(list, s)
		end
	end
	table.sort(list, function(a, b)
		return #a.actions > #b.actions
	end)
	local limit = (pl.tune and pl.tune.maxSessions) or #list
	while #list > limit do
		table.remove(list)
	end
	return list
end

-- Pick what a replay should play. Returns the session (with `actions`) and,
-- for moe, the expert that was chosen. Returns nil when there is nothing to play.
-- plain = true (thinking off) skips the expert gate and plays the standard choice.
function Optimize.selectSession(pl, goal, plain)
	local t = pl.tune or {}
	local method = t.method or "standard"
	if plain and method == "moe" then
		method = "standard"
	end
	if #pl.sess == 0 then
		return nil
	end

	if method == "moe" then
		local expert, weights = Optimize.gate(pl, goal)
		local best, bestN = nil, -1
		for _, s in ipairs(pl.sess) do
			local n = 0
			for _, a in ipairs(s.actions or {}) do
				if Optimize.expertOf(a.type) == expert then
					n = n + 1
				end
			end
			if n > bestN then
				best, bestN = s, n
			end
		end
		if not best or bestN == 0 then
			return nil, expert
		end
		local acts = {}
		for _, a in ipairs(best.actions) do
			if Optimize.expertOf(a.type) == expert then
				table.insert(acts, a)
			end
		end
		return { id = best.id, type = best.type, expert = expert, weights = weights, actions = acts }, expert
	end

	return Optimize.prepare(longest(pl.sess), method, t)
end

-- Clone targeting: score adjustment for a map cell.
function Optimize.targetBonus(pl, lm)
	local method = pl.tune and pl.tune.method or "standard"
	if method == "effective" and (lm.visits or 0) < 2 then
		return -100
	end
	return 0
end

-- Merge map cells into coarser cells. Returns how many were merged away.
function Optimize.compactMental(pl, cell)
	local size = cell or 32
	local merged, removed = {}, 0
	for _, m in pairs(pl.mental) do
		local key = tostring(math.floor(m.x / size)) .. ":" .. tostring(math.floor(m.z / size))
		local g = merged[key]
		if g then
			g.visits = (g.visits or 1) + (m.visits or 1)
			removed = removed + 1
		else
			merged[key] = { x = m.x, y = m.y, z = m.z, visits = m.visits or 1, tag = m.tag }
		end
	end
	pl.mental = merged
	return removed
end

return Optimize
