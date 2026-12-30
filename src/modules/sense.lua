-- sense.lua
-- Perception: raycast vision, workspace scanner (prompts + remotes), and
-- the logic learner that records which triggers the player uses.

local Core = require(script.Parent.core)
local Learning = require(script.Parent.learning)

local Sense = {}

-- Vision: a fan of rays from the head, along the camera's look direction.
local Vision = { range = 40, fov = 50, rays = 5, interval = 0.5, hits = {} }
local vparams = RaycastParams.new()
vparams.FilterType = Enum.RaycastFilterType.Exclude

function Vision.scan(origin, cf)
	local char = Core.LocalPlayer.Character
	if char then
		vparams.FilterDescendantsInstances = { char }
	end
	local hits = {}
	local half = math.rad(Vision.fov / 2)
	local n = Vision.rays
	for i = 0, n - 1 do
		local a = -half
		if n > 1 then
			a = -half + i * (2 * half) / (n - 1)
		end
		local dir = (cf * CFrame.Angles(0, a, 0)).LookVector
		local r = workspace:Raycast(origin, dir * Vision.range, vparams)
		if r then
			hits[#hits + 1] = { instance = r.Instance, position = r.Position, distance = r.Distance }
		end
	end
	Vision.hits = hits
	return hits
end

-- Scanner: finds proximity prompts and RemoteEvents, refreshed every 8 seconds.
local Scanner = { prompts = {}, remotes = {}, lastScan = -100, interval = 8 }

function Scanner.scan(force)
	local now = os.clock()
	if not force and now - Scanner.lastScan < Scanner.interval then
		return
	end
	Scanner.lastScan = now
	local prompts, remotes = {}, {}
	for _, obj in ipairs(workspace:GetDescendants()) do
		if obj:IsA("ProximityPrompt") then
			prompts[obj] = { action = obj.ActionText, hold = obj.HoldDuration, parent = obj.Parent }
		end
	end
	for _, obj in ipairs(game:GetService("ReplicatedStorage"):GetDescendants()) do
		if obj:IsA("RemoteEvent") then
			remotes[obj.Name] = obj
		end
	end
	Scanner.prompts = prompts
	Scanner.remotes = remotes
end

-- Logic learner: remembers which remotes and prompts the player triggers.
local Logic = { learned = {}, hooked = {} }

local function bump(key, kind, extra, mult)
	local e = Logic.learned[key]
	if not e then
		e = { type = kind, count = 0, confidence = 0, lastSeen = os.clock() }
		Logic.learned[key] = e
	end
	for k, v in pairs(extra or {}) do
		e[k] = v
	end
	e.count += 1
	e.confidence = math.min(100, Learning.reinforce(0, e.count, mult))
	e.lastSeen = os.clock()
end

-- Hook FireServer through the executor's hookfunction (if present).
-- Assigning to an Instance method directly does not work in Roblox.
function Logic.hookRemotes()
	if not hookfunction then
		return 0
	end
	local n = 0
	for name, remote in pairs(Scanner.remotes) do
		if not Logic.hooked[remote] then
			Logic.hooked[remote] = true
			local ok = pcall(function()
				local old
				old = hookfunction(remote.FireServer, function(self, ...)
					if self == remote then
						bump("remote_" .. name, "remote", { remote = remote, args = { ... } }, 3)
					end
					return old(self, ...)
				end)
			end)
			if ok then
				n += 1
			end
		end
	end
	return n
end

function Logic.hookPrompts()
	for prompt in pairs(Scanner.prompts) do
		if not Logic.hooked[prompt] then
			Logic.hooked[prompt] = true
			pcall(function()
				prompt.Triggered:Connect(function(player)
					if player ~= Core.LocalPlayer then
						return
					end
					bump("prompt_" .. prompt:GetFullName(), "prompt", { prompt = prompt }, 4)
				end)
			end)
		end
	end
end

-- Replay a learned trigger, only once confidence is high enough.
function Logic.simulate(key)
	local e = Logic.learned[key]
	if not e or e.confidence < 40 then
		return false, "Low confidence"
	end
	if e.type == "remote" and e.remote then
		pcall(function()
			e.remote:FireServer(table.unpack(e.args or {}))
		end)
		return true, "Remote fired"
	elseif e.type == "prompt" and e.prompt and fireproximityprompt then
		pcall(fireproximityprompt, e.prompt)
		return true, "Prompt fired"
	end
	return false, "Not supported here"
end

function Logic.count()
	local n = 0
	for _ in pairs(Logic.learned) do
		n += 1
	end
	return n
end

Sense.Vision = Vision
Sense.Scanner = Scanner
Sense.Logic = Logic

return Sense
