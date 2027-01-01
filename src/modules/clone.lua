-- clone.lua
-- Curious clone: a ghost body that explores the places the player has been,
-- plus crowd observation (other players' movement feeds the mental map).

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Perf = require(script.Parent.perf)
local Learning = require(script.Parent.learning)
local Optimize = require(script.Parent.optimize)

local C = {
	active = false,
	curious = false,
	model = nil,
	sess = nil,
	afk = 0,
	path = nil,
	stepIdx = 1,
	stuck = 0,
	lastPos = Vector3.zero,
	sampleAcc = 0,
	trackers = {},
}

local T = Core.Tokens
local AI = Core.AI
local CROWD_MIN_DIST = 3
local CROWD_AFK_FLUSH = 20
local SAMPLE = 0.5
local SPEED = { walk_fwd = 16, jump = 16, sprint = 24, crouch = 8, flee = 26 }

local function move(name, target)
	local hum = C.model and C.model:FindFirstChildOfClass("Humanoid")
	if not hum then
		return
	end
	hum.WalkSpeed = SPEED[name] or 16
	if target then
		hum:MoveTo(target)
	end
	if name == "jump" then
		hum.Jump = true
	end
end

-- Other players' movement, recorded as crowd_move.
local function crowdTick(dt)
	C.afk += dt
	for _, p in ipairs(Core.Players:GetPlayers()) do
		if p ~= Core.LocalPlayer and p.Character then
			local h = p.Character:FindFirstChild("HumanoidRootPart")
			if h then
				local last = C.trackers[p.UserId]
				if not last then
					C.trackers[p.UserId] = h.Position
				elseif (h.Position - last).Magnitude > CROWD_MIN_DIST then
					C.trackers[p.UserId] = h.Position
					if Core.tokensSpend(T.cost.rec) then
						local pos = h.Position
						C.sess.actions[#C.sess.actions + 1] = {
							type = "crowd_move",
							t = os.clock() - C.sess.start,
							data = { x = pos.X, y = pos.Y, z = pos.Z },
						}
						Brain.mark(pos, "crowd_visited")
						Brain.touch()
						C.afk = 0
					end
				end
			end
		end
	end
	-- Quiet for a while: bank the crowd session so it is not lost.
	if C.afk > CROWD_AFK_FLUSH and #C.sess.actions > 5 then
		table.insert(Brain.ensurePlace().sess, C.sess)
		C.sess = Core.newSession("crowd")
		C.afk = 0
		Brain.save()
	end
end

-- Pick a waypoint: prefer unvisited cells at a comfortable distance.
local function pickTarget(hrp)
	local pl = Brain.ensurePlace()
	local best, bestScore = nil, -math.huge
	local near, far = Perf.lodBands.near, Perf.lodBands.far
	for _, lm in pairs(pl.mental) do
		local pos = Vector3.new(lm.x, lm.y, lm.z)
		local dist = (hrp.Position - pos).Magnitude
		if dist > near and dist < far then
			local visits = lm.visits or 0
			local score = (lm.tag == "danger" and -50 or 0)
				+ (lm.tag == "safe" and 10 or 0)
				+ (visits < 3 and 30 or 0)
				+ Learning.spatialInfluence(dist, 80) * 20
				+ Optimize.targetBonus(pl, lm)
			if score > bestScore then
				bestScore, best = score, pos
			end
		end
	end
	return best or (hrp.CFrame.LookVector * 20 + hrp.Position)
end

local function makePath(from, to)
	local ok, path = pcall(function()
		local p = Core.Pathfinding:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
		p:ComputeAsync(from, to)
		return p
	end)
	if ok and path and path.Status == Enum.PathStatus.Success then
		return path
	end
	return nil
end

local function stepCurious(dt)
	local hrp = C.model and C.model:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return
	end

	-- Stuck detection: if barely moving for 1.5s, try a jump.
	if (hrp.Position - C.lastPos).Magnitude < 0.5 then
		C.stuck += dt
		if C.stuck > 1.5 then
			move("jump")
			C.stuck = 0
		end
	else
		C.stuck = 0
		C.lastPos = hrp.Position
	end

	-- Replan when the current path is used up.
	if not C.path or C.stepIdx > #C.path then
		local target = pickTarget(hrp)
		local path = makePath(hrp.Position, target)
		if path then
			C.path = path:GetWaypoints()
			C.stepIdx = 2
		else
			C.path = { { Position = target } }
			C.stepIdx = 1
		end
	end

	local wp = C.path[C.stepIdx]
	if wp then
		move("walk_fwd", wp.Position)
		if (hrp.Position - wp.Position).Magnitude < 3 then
			C.stepIdx += 1
		end
	end

	-- Sample curious movement at a steady cadence (not every frame).
	C.sampleAcc += dt
	if C.sampleAcc >= SAMPLE then
		C.sampleAcc = 0
		if Core.tokensSpend(T.cost.rec) then
			local pos = hrp.Position
			C.sess.actions[#C.sess.actions + 1] = {
				type = "curious_move",
				t = os.clock() - C.sess.start,
				data = { x = pos.X, y = pos.Y, z = pos.Z },
			}
		end
	end
end

function C.tick(dt)
	if not C.active then
		return
	end
	crowdTick(dt)
	if C.curious then
		stepCurious(dt)
	end
end

function C.start()
	if not Brain.isActive() then
		Core.toast("🧠 Load or create a brain first (Brains tab)")
		return false
	end
	local pl = Brain.ensurePlace()
	if #pl.sess == 0 then
		Core.toast("⚠️ Observe first!")
		return false
	end
	-- Low confidence does not block exploring: the clone wanders the known map and
	-- learns, instead of copying a recording the brain is not yet sure of.
	local exploring = not Brain.gate(pl)
	if exploring then
		Core.toast(string.format(
			"🫥 Confidence %d%% is below %d%%: exploring on its own. Train longer for better copies.",
			math.floor(pl.conf.seq),
			pl.tune.minConf
		))
	end
	Core.destroy(C.model)
	C.model = Core.makeGhost("AdaptivityAI_Clone")
	if not C.model then
		Core.toast("⚠️ No character to clone")
		return false
	end
	C.active = true
	C.curious = true
	C.exploring = exploring
	C.sess = Core.newSession("curious")
	C.stepIdx = 1
	C.stuck = 0
	C.path = nil
	local hrp = C.model:FindFirstChild("HumanoidRootPart")
	C.lastPos = hrp and hrp.Position or Vector3.zero
	AI.mode = "curious_clone"
	Core.toast("👻 Clone spawned | curious learning ON")
	return true
end

function C.stop()
	if not C.active then
		return
	end
	C.active = false
	C.curious = false
	C.path = nil
	if C.sess and #C.sess.actions > 2 then
		table.insert(Brain.ensurePlace().sess, C.sess)
	end
	C.sess = nil
	Core.destroy(C.model)
	C.model = nil
	if AI.mode == "curious_clone" then
		AI.mode = "idle"
	end
	Brain.save()
	Core.toast("🛑 Clone reclaimed")
end

function C.toggle()
	if C.active then
		C.stop()
	else
		C.start()
	end
end

return C
