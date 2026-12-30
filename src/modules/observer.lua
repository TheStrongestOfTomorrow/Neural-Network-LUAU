-- observer.lua
-- Learns from the local player: movement, sprints, jumps, keys, GUI presses,
-- and the world parts the character touches (with what each one did).
-- Every observed action goes through Observer.record, the single funnel.

local Core = require(script.Parent.core)
local Brain = require(script.Parent.brain)
local Insight = require(script.Parent.insight)
local Sense = require(script.Parent.sense)

local Observer = { active = false, sess = nil, lastPos = Vector3.zero, acc = 0, wasAir = false }

local T = Core.Tokens
local AI = Core.AI
local SAMPLE = 0.15 -- seconds between samples
local MOVE_MIN = 2 -- studs per sample that count as movement
local SPRINT_SPEED = 20 -- studs per second that count as a sprint
local EFFECT_WINDOW = 0.6 -- seconds after a press to watch what it changed
local LIST_CAP = 8 -- max entries kept per effect list
local TOUCH_COOLDOWN = 1.5 -- seconds before the same part is learned again
local ENEMY_RANGE = 12 -- studs: how far an enemy counts as 'near' when attacking or hurt

-- Weak keys: a part that is destroyed does not stay in memory here.
Observer.lastTouch = setmetatable({}, { __mode = "k" })

function Observer.start()
	if Observer.active then
		return
	end
	if not Brain.isActive() then
		Core.toast("🧠 Load or create a brain first (Brains tab)")
		return false
	end
	Observer.active = true
	AI.learning = true
	AI.mode = "observing"
	Observer.sess = Core.newSession("self")
	T.cur = T.max
	local _, hrp = Core.char()
	if hrp then
		Observer.lastPos = hrp.Position
	end
	Observer.bindTouch()
	Observer.charConn = Core.LocalPlayer.CharacterAdded:Connect(function()
		task.spawn(function()
			local c = Core.LocalPlayer.Character
			if c then
				c:WaitForChild("HumanoidRootPart")
			end
			if Observer.active then
				Observer.bindTouch()
			end
		end)
	end)
	Core.toast("👁 Observer ON (learning from you)")
end

function Observer.stop()
	if not Observer.active then
		return
	end
	Observer.active = false
	AI.learning = false
	if AI.mode == "observing" then
		AI.mode = "idle"
	end
	Observer.finishEffect()
	Observer.disconnect(Observer.touchConn)
	Observer.disconnect(Observer.childConn)
	Observer.disconnect(Observer.toolConn)
	Observer.disconnect(Observer.charConn)
	Observer.touchConn, Observer.childConn, Observer.toolConn, Observer.charConn = nil, nil, nil, nil
	local pl = Brain.ensurePlace()
	if Observer.sess and #Observer.sess.actions > 2 then
		table.insert(pl.sess, Observer.sess)
	end
	Observer.sess = nil
	Brain.save()
	Core.toast("👁 Observer OFF | brain saved")
end

function Observer.toggle()
	if Observer.active then
		Observer.stop()
	else
		Observer.start()
	end
end

function Observer.record(act, pos, data)
	local s = Observer.sess
	if not s then
		return
	end
	if not Core.tokensSpend(T.cost.rec) then
		return
	end
	local d = data
	if not d and pos then
		d = { x = pos.X, y = pos.Y, z = pos.Z }
	end
	local entry = { type = act, t = os.clock() - s.start, data = d }
	s.actions[#s.actions + 1] = entry
	if act == "move" and pos then
		Brain.mark(pos, "visited")
	end
	Insight.onAction(act)
	return entry
end
-- Everything the player can see or measure right now. Diffed after a press
-- to learn what the action did.
local function snapshot()
	local _, _, hum = Core.char()
	return {
		gui = Core.guiSnapshot(),
		stats = Core.statSnapshot(),
		health = hum and hum.Health or nil,
	}
end

-- Start watching what an action does. Clicks and keys replace an open watch
-- (they are rare); jumps wait for the open watch to finish (they are frequent).
-- A world part's state, for learning what touching it did.
local function partState(part)
	if not part then
		return nil
	end
	return {
		exists = part.Parent ~= nil,
		transparency = part.Transparency,
		canCollide = part.CanCollide,
		pos = part.Position,
	}
end

local function watch(entry, replace, part)
	if Observer.pending and not replace then
		return
	end
	Observer.finishEffect()
	local _, hrp = Core.char()
	Observer.pending = {
		act = entry,
		before = snapshot(),
		pos = hrp and hrp.Position or nil,
		t0 = os.clock(),
		part = part,
		partBefore = partState(part),
	}
end

function Observer.disconnect(conn)
	if conn then
		pcall(function()
			conn:Disconnect()
		end)
	end
end

-- Listen for the character touching things. Rebound after every respawn.
function Observer.bindTouch()
	Observer.disconnect(Observer.touchConn)
	Observer.disconnect(Observer.childConn)
	Observer.touchConn, Observer.childConn = nil, nil
	local c, hrp = Core.char()
	if hrp then
		Observer.touchConn = hrp.Touched:Connect(Observer.onTouch)
	end
	if c then
		Observer.childConn = c.ChildAdded:Connect(function(child)
			if child:IsA("Tool") then
				Observer.bindTool()
			end
		end)
	end
	Observer.bindTool()
	Observer.lastHealth = nil
end

-- Listen for the equipped tool's Activated event (a swing or a use).
function Observer.bindTool()
	Observer.disconnect(Observer.toolConn)
	Observer.toolConn = nil
	local c = Core.char()
	local tool = c and c:FindFirstChildOfClass("Tool")
	if tool then
		Observer.toolConn = tool.Activated:Connect(function()
			Observer.onAttack(tool)
		end)
	end
end

-- The character swung or used its tool. Learn the nearest enemy and what the swing did.
function Observer.onAttack(tool)
	if not Observer.active or not Observer.sess then
		return
	end
	local dist, model, enemyHum, enemyHrp = Core.nearestEnemy(ENEMY_RANGE)
	local data = { tool = tool and tool.Name or "", dist = dist and math.floor(dist + 0.5) or -1 }
	if enemyHrp then
		data.target = Core.worldPath(model)
		data.x, data.y, data.z = enemyHrp.Position.X, enemyHrp.Position.Y, enemyHrp.Position.Z
	end
	local entry = Observer.record("attack", nil, data)
	if entry then
		watch(entry, true, nil)
		Observer.pending.enemy = enemyHum
		Observer.pending.enemyBefore = enemyHum and enemyHum.Health or nil
	end
end

-- The character's health dropped. Learn how much, and how near the nearest enemy was.
function Observer.onHurt(dmg)
	if not Observer.sess then
		return
	end
	local dist = Core.nearestEnemy(ENEMY_RANGE)
	Observer.record("hurt", nil, { dmg = math.floor(dmg + 0.5), near = dist and math.floor(dist + 0.5) or -1 })
end

-- The character touched a world part. Its own parts and terrain are not learned.
function Observer.onTouch(other)
	if not Observer.active or not Observer.sess or not other then
		return
	end
	local char = Core.LocalPlayer.Character
	local cur = other
	while cur do
		if cur == char then
			return
		end
		cur = cur.Parent
	end
	if other.ClassName == "Terrain" then
		return
	end
	local p = other.Position
	if not p then
		return
	end
	local now = os.clock()
	local last = Observer.lastTouch[other]
	if last and now - last < TOUCH_COOLDOWN then
		return
	end
	Observer.lastTouch[other] = now
	local entry = Observer.record("touch", nil, {
		path = Core.worldPath(other),
		name = other.Name,
		class = other.ClassName,
		x = p.X,
		y = p.Y,
		z = p.Z,
	})
	if entry then
		watch(entry, false, other)
	end
end

-- A GUI button was pressed: record it, then watch what it does.
function Observer.recordPress(btn)
	if not Observer.sess then
		return
	end
	local entry = Observer.record("ui_click", nil, { path = Core.instPath(btn), text = btn.Text or "" })
	if entry then
		watch(entry, true)
	end
end

-- A keyboard key was pressed (not a hotkey of this script, not while typing).
function Observer.recordKey(name)
	if not Observer.sess then
		return
	end
	local entry = Observer.record("key", nil, { key = name })
	if entry then
		watch(entry, true)
	end
end

function Observer.finishEffect()
	local p = Observer.pending
	if not p then
		return
	end
	Observer.pending = nil
	local now = snapshot()
	local d = Core.guiDiff(p.before.gui, now.gui)
	local _, hrp = Core.char()
	local moved = 0
	if hrp and p.pos then
		moved = math.floor((hrp.Position - p.pos).Magnitude + 0.5)
	end
	local remotes = {}
	for key, e in pairs(Sense.Logic.learned) do
		if key:sub(1, 7) == "remote_" and e.lastSeen and e.lastSeen >= p.t0 then
			table.insert(remotes, key:sub(8))
		end
	end
	table.sort(remotes)

	-- Stat changes as "Coins +5" / "Coins -2", sorted by name.
	local statNames, stats = {}, {}
	for name in pairs(now.stats) do
		table.insert(statNames, name)
	end
	table.sort(statNames)
	for _, name in ipairs(statNames) do
		local before, after = p.before.stats[name], now.stats[name]
		if before ~= nil and before ~= after then
			local delta = after - before
			table.insert(stats, name .. (delta >= 0 and " +" or " ") .. tostring(delta))
		end
	end

	local function cap(list)
		local out = {}
		for i = 1, math.min(#list, LIST_CAP) do
			out[i] = list[i]
		end
		return out
	end
	local effect = {
		opened = cap(d.opened),
		closed = cap(d.closed),
		changed = cap(d.changed),
		remotes = cap(remotes),
		stats = cap(stats),
		moved = moved,
	}
	if p.before.health and now.health and p.before.health ~= now.health then
		effect.health = now.health - p.before.health
	end

	-- The touched part: gone (picked up), hidden, opened (no longer collides), or moved (door).
	if p.part and p.partBefore then
		local b, a = p.partBefore, partState(p.part)
		local fx = {}
		if b.exists and not a.exists then
			fx.gone = true
		end
		if a.exists and b.transparency ~= a.transparency then
			fx.transparency = tostring(b.transparency) .. " -> " .. tostring(a.transparency)
		end
		if b.canCollide ~= a.canCollide then
			fx.canCollide = tostring(b.canCollide) .. " -> " .. tostring(a.canCollide)
		end
		if b.pos and a.pos then
			local d = math.floor((a.pos - b.pos).Magnitude + 0.5)
			if d > 0 then
				fx.moved = d
			end
		end
		if next(fx) ~= nil then
			effect.part = fx
		end
	end
	if p.enemy and p.enemyBefore then
		local hp = p.enemy.Health
		if hp ~= p.enemyBefore then
			effect.enemyHealth = hp - p.enemyBefore
		end
		if hp <= 0 then
			effect.killed = true
		end
	end
	p.act.data.effect = effect
end

function Observer.tick(dt)
	if not Observer.active then
		return
	end
	if Observer.pending and os.clock() - Observer.pending.t0 >= EFFECT_WINDOW then
		Observer.finishEffect()
	end
	Observer.acc += dt
	if Observer.acc < SAMPLE then
		return
	end
	Observer.acc = 0
	local _, hrp, hum = Core.char()
	if not hrp then
		return
	end
	local delta = (hrp.Position - Observer.lastPos).Magnitude
	if delta > MOVE_MIN then
		local speed = delta / SAMPLE
		Observer.lastPos = hrp.Position
		Observer.record("move", hrp.Position)
		if speed > SPRINT_SPEED then
			Observer.record("sprint", hrp.Position)
		end
	end
	if hum then
		local airborne = hum.FloorMaterial == Enum.Material.Air
		if airborne and not Observer.wasAir then
			watch(Observer.record("jump", hrp.Position), false)
		end
		Observer.wasAir = airborne
	end
	if hum then
		local h = hum.Health
		if Observer.lastHealth and h < Observer.lastHealth then
			Observer.onHurt(Observer.lastHealth - h)
		end
		Observer.lastHealth = h
	end
end

return Observer
