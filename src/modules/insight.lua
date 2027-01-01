-- insight.lua
-- Short-term awareness: action macros (bigrams), novelty anomalies,
-- urgency from danger signals, and goal inference from recent actions.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)

local Insight = { urgency = 0, goal = "explore", anomalies = {}, prev = nil }

local WINDOW = 15
local GOAL_OF = { move = "explore", sprint = "escape", ui_click = "interact", touch = "interact", jump = "combat", attack = "combat", hurt = "escape", foe = "combat" }

-- Called once per observed action (single funnel from the observer).
function Insight.onAction(act)
	local wm = Core.WM
	wm[#wm + 1] = { type = act, t = os.clock() }
	if #wm > WINDOW then
		table.remove(wm, 1)
	end

	local pl = Brain.ensurePlace()

	-- Macros: count consecutive action pairs (e.g. "move->jump") per place.
	if Insight.prev then
		local key = Insight.prev .. "->" .. act
		pl.macros[key] = (pl.macros[key] or 0) + 1
	end
	Insight.prev = act

	-- Anomaly: an action type never seen in earlier sessions of this place.
	if #pl.sess >= 2 and not pl.known[act] then
		Insight.anomalies[act] = (Insight.anomalies[act] or 0) + 1
		pl.known[act] = true
	end
end

function Insight.updateUrgency()
	local raw = 0
	local _, _, hum = Core.char()
	if hum and hum.Health < hum.MaxHealth * 0.4 then
		raw += 40
	end
	for _, p in ipairs(Core.Players:GetPlayers()) do
		if p ~= Core.LocalPlayer and p.Character then
			local h = p.Character:FindFirstChildOfClass("Humanoid")
			if h and h.WalkSpeed > 20 then
				raw += 15
			end
		end
	end
	Insight.urgency = math.min(100, Insight.urgency * 0.8 + raw * 0.2)
end

function Insight.inferGoal()
	local wm = Core.WM
	if #wm < 4 then
		return Insight.goal
	end
	local scores = { explore = 0, escape = 0, interact = 0, combat = 0 }
	for i = math.max(1, #wm - 5), #wm do
		local g = GOAL_OF[wm[i].type]
		if g then
			scores[g] += 1
		end
	end
	if Insight.urgency > 50 then
		scores.escape += 2
	end
	local best, bestScore = "idle", 0
	for g, s in pairs(scores) do
		if s > bestScore then
			best, bestScore = g, s
		end
	end
	Insight.goal = best
	return best
end

function Insight.tick()
	if not Core.thinking() then
		-- Thinking off: no urgency and no goal choice. The goal stays "explore".
		Insight.urgency = 0
		Insight.goal = "explore"
		return
	end
	Insight.updateUrgency()
	Insight.inferGoal()
end

return Insight
