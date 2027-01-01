-- sense.lua
-- Perception: raycast vision, workspace scanner (prompts + remotes), and
-- the logic learner that records which triggers the player uses.

local Core = require(script.Parent.core)
local Perf = require(script.Parent.perf)
local Learning = require(script.Parent.learning)

local Sense = {}

-- Vision: a fan of rays from the head, along the camera's look direction.
local Vision = { range = 40, fov = 50, interval = 0.5, hits = {} }
local vparams = RaycastParams.new()
vparams.FilterType = Enum.RaycastFilterType.Exclude

-- The most rays each perf tier allows. A slow device gets fewer, whatever the player typed.
local TIER_RAY_CAP = { [1] = 20, [2] = 20, [3] = 12, [4] = 6, [5] = 3 }

-- Rays the player asked for, limited to the hard maximum and the tier cap.
function Vision.raysAllowed()
	return math.min(Core.RAYS_MAX, TIER_RAY_CAP[Perf.tier] or 3)
end

function Vision.rays()
	return math.clamp(Core.Settings.rays or 5, 1, Vision.raysAllowed())
end

-- Typed input from the UI. Returns ok, and the message or the rays now in use.
function Vision.setRays(text)
	local n = tonumber(text)
	if not n or n ~= n then
		return false, "Type a whole number from 1 to " .. Core.RAYS_MAX
	end
	n = math.floor(n)
	if n < 1 or n > Core.RAYS_MAX then
		return false, "Rays must be from 1 to " .. Core.RAYS_MAX
	end
	Core.Settings.rays = n
	return true, Vision.rays()
end

function Vision.scan(origin, cf)
	local char = Core.LocalPlayer.Character
	if char then
		vparams.FilterDescendantsInstances = { char }
	end
	local hits = {}
	local half = math.rad(Vision.fov / 2)
	local n = Vision.rays()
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

-- Scanner: proximity prompts are tracked by events (no per-interval workspace scan),
-- RemoteEvents are refreshed once a minute.
local Scanner = { prompts = {}, remotes = {}, lastRemotes = -100, remoteInterval = 60, ready = false }

local function trackPrompt(obj)
	if obj:IsA("ProximityPrompt") then
		Scanner.prompts[obj] = { action = obj.ActionText, hold = obj.HoldDuration, parent = obj.Parent }
	end
end

-- Call once at startup. One full scan, then events keep the set up to date.
function Scanner.init()
	if Scanner.ready then
		return
	end
	Scanner.ready = true
	for _, obj in ipairs(workspace:GetDescendants()) do
		trackPrompt(obj)
	end
	workspace.DescendantAdded:Connect(trackPrompt)
	workspace.DescendantRemoving:Connect(function(obj)
		Scanner.prompts[obj] = nil
	end)
	Scanner.scanRemotes(true)
end

function Scanner.scanRemotes(force)
	local now = os.clock()
	if not force and now - Scanner.lastRemotes < Scanner.remoteInterval then
		return
	end
	Scanner.lastRemotes = now
	local remotes = {}
	for _, obj in ipairs(game:GetService("ReplicatedStorage"):GetDescendants()) do
		if obj:IsA("RemoteEvent") then
			remotes[obj.Name] = obj
		end
	end
	Scanner.remotes = remotes
end

-- Called from the main loop. Cheap: remotes only change once a minute at most.
function Scanner.scan(force)
	Scanner.init()
	Scanner.scanRemotes(force)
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
