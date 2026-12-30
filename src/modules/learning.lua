-- learning.lua
-- The learning math. Pure functions, no state, no Roblox calls.

local Learning = {}

-- Pattern reinforcement: weight grows with the square of repetitions.
function Learning.reinforce(base, count, mult)
	return base + count * count * (mult or 0.5)
end

-- Spatial influence: falls off with the square of distance.
function Learning.spatialInfluence(dist, scale)
	return 1 / (1 + (dist * dist) / (scale or 100))
end

-- Confidence (0..100): grows with recorded actions and sessions.
-- `lr` is the brain's learning rate (1 = default; higher learns faster).
function Learning.confidence(actions, sessions, lr)
	local rate = lr or 1
	local raw = actions * actions * 0.015 * rate + sessions * 8
	return math.min(100, math.max(0, raw))
end

return Learning
