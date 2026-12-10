--!strict
-- Renders Net.S2C.Fx batches ({FxEvent}) as local, pooled visuals.
-- Every event type in docs/COMBAT-API.md has a handler (see `handlers` below;
-- FxController.handledTypes() lists them):
--   contract: proj, hit, die, tele, slam, pickup, pickupTaken, boom, down,
--             revive, ability, melee (+ heal if the server sends it)
--   added:    projEnd, strike, hurt, dead, zone, orbit, chain, boss, bossPhase,
--             minion, dash, leap, blink, roulette, adapt, fizzle, surge, clear,
--             enrage (boss enrage after 120 s: red pulsing aura + banner)
--   POIs / portal (Team G2, GDD §3.8 / §3.9):
--     poi          pooled ground ring + progress fill per POI (kind colour; dim when
--                  the waves are not running, grey when done)
--     poiProgress  grows the fill (10% steps from the server, eased here)
--     poiDone      burst + floating label (cheese, buff name, chest, Epic pick, ...)
--     trap         Mousetrap snap: small shockwave (its telegraph is a normal `tele`)
--     portal       open: spinning motes over the Rind Gate in its colour; pull: the
--                  motes spiral into your hero and the screen fades to black for the
--                  next arena (held until the Waves phase, max 6 s); close: removed
-- R4 Graphics (GDD-v2 §6): real ParticleEmitters (src/client/Visuals/Particles,
-- built-in rbxasset textures only) for hit sparks, death poofs with cheese crumbs,
-- explosions (core + shockwave + smoke), the enrage fire aura, the portal pull
-- implosion, gear glints, dodges, hero kills and squad wipes; Trails on
-- projectiles (none on low-spec); and squad-coloured Highlights on enemy-squad
-- heroes and bots (the server's "SquadHighlight", enabled only for enemies).
--   v2 handlers: dodge, gearEquip, heroKill, squadOut, gear (ground drop glint).
-- v3 Graphics: directional hit sparks, crit star bursts with a camera punch,
-- per-class ability VFX (water geyser, thorn ring, fire, fizz, gusts, golden
-- shield), weapon swing ribbons and weapon flicks (Visuals/HeroFx), squad
-- ground rings under every hero, bot elephant poses (Visuals/BotAnimator),
-- enemy wind-up / lunge / roar / enrage hooks into HordeRenderer, Mouse
-- Champion spawn pillars, enrage and death explosions with a loot fountain
-- (Fx `champ`), and rarity light beams over loot.
-- v3 champions: `rally` (red-gold ring pulses + a buff aura under the rallied
-- mice for `dur`), tele styles `champIntro` (gold ground sigil for the 1.5 s
-- landing), `rally` (red-gold) and `chain` (electric), hostile `chain` arcs
-- (`hostile = true`, `src`) as red jittering Beams (pooled), and a pooled dust
-- trail at the feet of every hero / bot with the `Sprinting` attribute (10 Hz scan).
-- Ground zones (boss puddles, dash trails, player puddles / fields / rings)
-- are pooled discs with a ring edge: hostile ones red or purple, friendly ones
-- in the owner's class colour, following the owner when `follow`, fading out
-- at `ttl`. Everything is pooled and capped harder on mobile. Parts are
-- anchored, non-colliding and non-queryable; moving parts go through one
-- BulkMoveTo.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Client = script.Parent.Parent
local Remotes = require(Client.Util.Remotes)
local Device = require(Client.Util.Device)
local Defs = require(Client.Util.Defs)
local Format = require(Client.Util.Format)
local State = require(script.Parent.State)

local function visualModule(name: string): any
	local folder = Client:FindFirstChild("Visuals")
	local inst = folder and folder:FindFirstChild(name)
	if inst and inst:IsA("ModuleScript") then
		local ok, mod = pcall(require, inst)
		if ok and type(mod) == "table" then
			return mod
		end
	end
	return nil
end
-- Particle bursts; a no-op stub keeps Fx working if the module is missing.
local Particles: any = visualModule("Particles")
	or {
		burst = function() end,
		burstDir = function() end,
		loop = function()
			return nil
		end,
		clear = function() end,
		setLowSpec = function() end,
	}

local HeroFx: any = visualModule("HeroFx")
local BotAnimator: any = visualModule("BotAnimator")
-- v4 (team G): one table so this chunk stays under Luau's local-register limit.
--   Juice      level-up burst, boss arrival, crumb arrival pops, own-hit test
--   Storm      "The Melt" wall (Fx `storm` and Net.S2C.Storm)
--   me/others  hero positions refreshed at 4 Hz (damage-number ownership)
local V4: any = {
	gy = function(_x: number, _z: number): number
		return 0
	end,
	Juice = visualModule("Juice"),
	TotemDress = visualModule("TotemDress"), -- iteration 5 Phase B #4: totem variants
	TalentFx = visualModule("TalentFx"), -- (iteration 6, team Talents) keystone / ascension Fx
	-- iter4: plateau heights (Visuals/ArenaHeight); V4.gy(x, z) -> ground height
	Height = visualModule("ArenaHeight"),
	Storm = visualModule("StormWall"),
	me = nil,
	others = {},
	scanAt = 0,
	lastLevel = nil,
	OTHER_SCALE = 0.6, -- other heroes' damage numbers: 60% size
	OTHER_ALPHA = 0.4, -- ... at 0.4 transparency
	buildMod = nil, -- iteration 6: Controllers/BuildRenderer (lazy; false = missing)
	-- (iteration 10, team Mesh) pooled ability VFX meshes + burn / chill status
	-- visuals (Visuals/AbilityMeshes) and the per-biome lighting (Visuals/BiomeLighting)
	AM = visualModule("AbilityMeshes"),
	heatStop = {} :: { [number]: () -> () }, -- Heat Shield auras by caster id (heat_end)
	BiomeLighting = visualModule("BiomeLighting"),
}
-- iteration 6: forwards a build Fx to Controllers/BuildRenderer.handleFx.
V4.toBuild = function(ev: any)
	if V4.buildMod == nil then
		local ok, mod = pcall(require, script.Parent:FindFirstChild("BuildRenderer") :: any)
		V4.buildMod = if ok and type(mod) == "table" then mod else false
	end
	if V4.buildMod and type(V4.buildMod.handleFx) == "function" then
		V4.buildMod.handleFx(ev)
	end
end
if V4.Height then
	V4.gy = function(x: number, z: number): number
		return V4.Height.at(x, z)
	end
end

local FxController = {}

local LOW = Device.lowSpec()
Particles.setLowSpec(LOW)
local CAP = {
	proj = if LOW then 160 else 400,
	hit = if LOW then 18 else 40,
	crumbs = if LOW then 50 else 180,
	pickups = if LOW then 120 else 320,
	effects = if LOW then 60 else 160,
	zones = if LOW then 16 else 48, -- friendly zones are evicted first; hostile ones may exceed this
	zonesHard = if LOW then 32 else 96,
	pois = if LOW then 16 else 24, -- POI ground markers (a stage has at most 12)
	portalMotes = if LOW then 6 else 12,
	pullMotes = if LOW then 8 else 16,
}
local CRUMBS_PER_DEATH = if LOW then 2 else 5
local PROJ_Y = 2.5
local GROUND_Y = 0.08
local GRAVITY = 70
local PARK = CFrame.new(0, -5000, 0)
local BIND_NAME = "TrunkfallFx"

local COLORS = {
	danger = Color3.fromRGB(255, 75, 62), -- STYLE.md danger telegraph #FF4B3E
	curse = Color3.fromRGB(142, 92, 247), -- STYLE.md curse purple #8E5CF7
	strike = Color3.fromRGB(255, 130, 60),
	shadow = Color3.fromRGB(30, 20, 15),
	cheese = Color3.fromRGB(255, 204, 51),
	cheeseDark = Color3.fromRGB(235, 160, 30),
	cream = Color3.fromRGB(255, 244, 214),
	brown = Color3.fromRGB(120, 80, 45),
	red = Color3.fromRGB(235, 60, 50),
	enemyProj = Color3.fromRGB(255, 80, 60),
	white = Color3.fromRGB(255, 255, 255),
	green = Color3.fromRGB(110, 220, 110),
	orange = Color3.fromRGB(255, 140, 40),
}

local PROJ_COLORS: { [string]: Color3 } = {
	bolt = Color3.fromRGB(90, 185, 255),
	water = Color3.fromRGB(90, 185, 255),
	spread = Color3.fromRGB(215, 170, 110),
	peanut = Color3.fromRGB(215, 170, 110),
	lob = Color3.fromRGB(150, 235, 90),
	fizz = Color3.fromRGB(150, 235, 90),
	puddle = Color3.fromRGB(255, 120, 40),
	cone = Color3.fromRGB(230, 230, 255),
	orbit = Color3.fromRGB(220, 220, 230),
}

local ABILITY_COLORS: { [string]: Color3 } = {
	dash = Color3.fromRGB(255, 255, 255),
	burst = Color3.fromRGB(90, 185, 255),
	ring = Color3.fromRGB(120, 210, 90),
	shield = Color3.fromRGB(255, 210, 80),
	puddle = Color3.fromRGB(255, 120, 40),
	hover = Color3.fromRGB(170, 220, 255),
	field = Color3.fromRGB(190, 120, 240),
	turret = Color3.fromRGB(255, 204, 51), -- iteration 6: the Tinkerphant
	barricade = Color3.fromRGB(200, 150, 90),
	repair = Color3.fromRGB(110, 235, 120),
	chain = Color3.fromRGB(150, 210, 255), -- iteration 6 advanced
	vortex = Color3.fromRGB(180, 140, 255),
	leap = Color3.fromRGB(235, 205, 150),
	leap_land = Color3.fromRGB(235, 205, 150),
	mark = Color3.fromRGB(255, 120, 90),
	mark_pop = Color3.fromRGB(255, 120, 90),
	-- iteration 7 (team Client): Ele Vation / Elephaid / Trunkillery (V4.cls7Fx)
	lance = Color3.fromRGB(255, 90, 70),
	lance_aim = Color3.fromRGB(255, 60, 60),
	tether = Color3.fromRGB(120, 255, 170),
	tether_end = Color3.fromRGB(120, 255, 170),
	tether_revive = Color3.fromRGB(120, 255, 170),
	anchor = Color3.fromRGB(200, 160, 110),
	anchor_end = Color3.fromRGB(200, 160, 110),
	-- iteration 9 (team Client): Ele-Phantom's cloak (Controllers/SquadFx)
	cloak = Color3.fromRGB(150, 120, 230),
	cloak_end = Color3.fromRGB(150, 120, 230),
	cloak_refused = Color3.fromRGB(235, 90, 70),
	-- (iteration 10, team Mesh) Embertusk's Heat Shield (ember bubble + vfx_shield)
	heatshield = Color3.fromRGB(255, 120, 40),
	heat_end = Color3.fromRGB(255, 120, 40),
}

----------------------------------------------------------------------
-- Pools
----------------------------------------------------------------------

local folder: Folder? = nil
local partPools: { [Enum.PartType]: { BasePart } } = {}

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "TrunkfallFx"
	f.Parent = workspace
	folder = f
	return f
end

local function getPart(
	shape: Enum.PartType,
	size: Vector3,
	color: Color3,
	transparency: number?,
	neon: boolean?
): BasePart
	local pool = partPools[shape]
	local p: BasePart
	if pool and #pool > 0 then
		p = table.remove(pool) :: BasePart
	else
		local np = Instance.new("Part")
		np.Shape = shape
		np.Anchored = true
		np.CanCollide = false
		np.CanQuery = false
		np.CanTouch = false
		np.CastShadow = false
		np.TopSurface = Enum.SurfaceType.Smooth
		np.BottomSurface = Enum.SurfaceType.Smooth
		np.CFrame = PARK
		np.Parent = getFolder()
		p = np
	end
	p.Size = size
	p.Color = color
	p.Transparency = transparency or 0
	p.Material = if neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
	return p
end

local function putPart(p: BasePart)
	p.CFrame = PARK
	p.Transparency = 1
	local shape = (p :: Part).Shape
	local pool = partPools[shape]
	if not pool then
		pool = {}
		partPools[shape] = pool
	end
	table.insert(pool, p)
end

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------

local function num(v: any, default: number): number
	local n = tonumber(v)
	if n == nil or n ~= n or n == math.huge or n == -math.huge then
		return default
	end
	return n
end

-- Cone / arc angles are full angles in degrees (COMBAT-API: telegraph cone
-- `angle`, strike `angle`, melee `arc`).
local function toRadians(a: any, defaultDeg: number): number
	return math.rad(math.clamp(num(a, defaultDeg), 1, 360))
end

local function flatDir(dx: any, dz: any): (number, number)
	local x, z = num(dx, 0), num(dz, -1)
	local m = math.sqrt(x * x + z * z)
	if m < 1e-4 then
		return 0, -1
	end
	return x / m, z / m
end

local function discCFrame(x: number, z: number, y: number?): CFrame
	-- Cylinder axis is X; rotate so the flat face points up.
	return CFrame.new(x, y or GROUND_Y, z) * CFrame.Angles(0, 0, math.pi / 2)
end

local function modelRoot(model: Instance): BasePart?
	local r = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
	if r and r:IsA("BasePart") then
		return r
	end
	if model:IsA("Model") and model.PrimaryPart then
		return model.PrimaryPart
	end
	return model:FindFirstChildWhichIsA("BasePart", true)
end

-- Bot teammates (ids <= -1000, Shared.Util.Ids) live as server-built models
-- under workspace.Bots, tagged with a BotId attribute and named "Bot_<-id>"
-- (BotService).
local botCache: { [number]: Instance } = {}
local function botModel(id: number): Instance?
	local cached = botCache[id]
	if cached and cached.Parent then
		return cached
	end
	botCache[id] = nil
	local bots = workspace:FindFirstChild("Bots")
	if not bots then
		return nil
	end
	local byName = "Bot_" .. tostring(-id)
	for _, m in bots:GetChildren() do
		local attr = m:GetAttribute("BotId")
		if (attr ~= nil and tonumber(attr) == id) or m.Name == byName then
			botCache[id] = m
			return m
		end
	end
	return nil
end

-- Root part for a party member id: real players (UserId; negative for Studio test players) or bots (Ids.isBot).
local function characterRoot(userId: number): BasePart?
	if State.isBot(userId) then
		local m = botModel(userId)
		return if m then modelRoot(m) else nil
	end
	local plr = Players:GetPlayerByUserId(userId)
	local char = plr and plr.Character
	if not char then
		return nil
	end
	return modelRoot(char)
end

local hordeRenderer: any = nil
local function horde(): any
	if hordeRenderer == nil then
		local ok, mod = pcall(require, script.Parent.HordeRenderer)
		hordeRenderer = if ok then mod else false
	end
	return hordeRenderer or nil
end

local cameraController: any = nil
local function shake(x: number, z: number, strength: number)
	if cameraController == nil then
		local ok, mod = pcall(require, script.Parent.CameraController)
		cameraController = if ok then mod else false
	end
	if not cameraController then
		return
	end
	local cam = cameraController.getFocus and cameraController.getFocus()
	local d = if cam then math.sqrt((cam.X - x) ^ 2 + (cam.Z - z) ^ 2) else 0
	if d < 60 then
		cameraController.shake(strength * (1 - d / 60), 0.35)
	end
end

-- Crit camera punch: a short FOV kick (rate-limited, only near the camera).
local lastPunch = 0
local function punch(x: number, z: number, strength: number)
	local now = os.clock()
	if now - lastPunch < 0.12 then
		return
	end
	if cameraController == nil then
		local ok, mod = pcall(require, script.Parent.CameraController)
		cameraController = if ok then mod else false
	end
	if not cameraController or type(cameraController.punch) ~= "function" then
		return
	end
	local cam = cameraController.getFocus and cameraController.getFocus()
	local d = if cam then math.sqrt((cam.X - x) ^ 2 + (cam.Z - z) ^ 2) else 0
	if d < 45 then
		lastPunch = now
		cameraController.punch(strength * (1 - d / 45))
	end
end

----------------------------------------------------------------------
-- Generic timed effects (closures returning false when finished)
----------------------------------------------------------------------

-- tag "hostile": boss / enemy visuals removed by the `clear` event.
type Effect = { update: (dt: number) -> boolean, kill: () -> (), tag: string? }
local effects: { Effect } = {}
-- Effects added while `effects` is being updated (e.g. dust puffs spawned by a
-- dash effect) wait here, so the update loop never sees the list shift.
local pendingEffects: { Effect } = {}
local updatingEffects = false

local function addEffect(e: Effect)
	if updatingEffects then
		if #pendingEffects + #effects >= CAP.effects then
			e.kill()
			return
		end
		table.insert(pendingEffects, e)
		return
	end
	if #effects >= CAP.effects then
		local oldest = table.remove(effects, 1)
		if oldest then
			oldest.kill()
		end
	end
	table.insert(effects, e)
end

-- Expanding, fading disc (slam shockwave, ability ring).
local function expandingDisc(x: number, z: number, r: number, color: Color3, life: number, startAlpha: number)
	local p = getPart(Enum.PartType.Cylinder, Vector3.new(0.2, 0.1, 0.1), color, startAlpha, true)
	local t = 0
	local function kill()
		putPart(p)
	end
	addEffect({
		update = function(dt)
			t += dt
			local f = math.min(t / life, 1)
			local d = math.max(0.1, 2 * r * (1 - (1 - f) ^ 3))
			p.Size = Vector3.new(0.2, d, d)
			p.CFrame = discCFrame(x, z, GROUND_Y + 0.05)
			p.Transparency = startAlpha + (1 - startAlpha) * f
			if f >= 1 then
				kill()
				return false
			end
			return true
		end,
		kill = kill,
	})
end

-- Expanding, fading ball (boom, poof).
local function expandingBall(
	x: number,
	y: number,
	z: number,
	r: number,
	color: Color3,
	life: number,
	startAlpha: number
)
	local p = getPart(Enum.PartType.Ball, Vector3.one * 0.2, color, startAlpha, true)
	p.CFrame = CFrame.new(x, y, z)
	local t = 0
	local function kill()
		putPart(p)
	end
	addEffect({
		update = function(dt)
			t += dt
			local f = math.min(t / life, 1)
			p.Size = Vector3.one * math.max(0.2, 2 * r * (1 - (1 - f) ^ 2))
			p.Transparency = startAlpha + (1 - startAlpha) * f
			if f >= 1 then
				kill()
				return false
			end
			return true
		end,
		kill = kill,
	})
end

-- Fan of thin blocks from (x, z) in direction (dx, dz): used by cone telegraphs and melee swipes.
local function fanParts(
	dx: number,
	dz: number,
	radius: number,
	angle: number,
	rays: number,
	color: Color3,
	alpha: number
): { BasePart }
	local parts = {}
	local baseYaw = math.atan2(-dx, -dz)
	local width = math.max(0.6, radius * angle / rays)
	for i = 1, rays do
		local a = if rays == 1 then 0 else -angle / 2 + angle * (i - 1) / (rays - 1)
		local p = getPart(Enum.PartType.Block, Vector3.new(width, 0.15, 0.1), color, alpha, false)
		p:SetAttribute("yaw", baseYaw + a)
		table.insert(parts, p)
	end
	return parts
end

local function placeFan(parts: { BasePart }, x: number, z: number, len: number, width: number?)
	for _, p in parts do
		local yaw = (p:GetAttribute("yaw") :: number?) or 0
		local l = math.max(0.1, len)
		p.Size = Vector3.new(width or p.Size.X, p.Size.Y, l)
		p.CFrame = CFrame.new(x, GROUND_Y, z) * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0, -l / 2)
	end
end

----------------------------------------------------------------------
-- Projectiles, crumbs and pickups (bulk-moved each frame)
----------------------------------------------------------------------

type Proj = {
	part: BasePart,
	x: number,
	z: number,
	vx: number,
	vz: number,
	ttl: number,
	hostile: boolean,
	mesh: BasePart?, -- (iteration 10, team Mesh) vfx_bolt over the ball (the ball keeps the trail)
	yaw: number,
}
local projs: { [any]: Proj } = {}
local projCount = 0
local projSeq = 0

type Crumb = {
	part: BasePart,
	x: number,
	y: number,
	z: number,
	vx: number,
	vy: number,
	vz: number,
	t: number,
	life: number,
	spin: number,
}
local crumbs: { Crumb } = {}

type Pickup = {
	part: BasePart,
	x: number,
	z: number,
	phase: number,
	flying: boolean,
	t: number,
	fromX: number,
	fromY: number,
	fromZ: number,
	target: number?,
	-- (iteration 11, team Mesh) crystal drop look (Util/RindDrop): the vfx_rind
	-- mesh (else the cheese block), its tier size, its age on the ground and a
	-- take that waits for the drop to linger
	mesh: boolean,
	size: Vector3,
	age: number,
	waitFly: number,
}
local pickups: { [any]: Pickup } = {}
local pickupCount = 0

local function projColor(kind: any): (Color3, boolean)
	if type(kind) == "string" then
		local k = string.lower(kind)
		if
			string.find(k, "enemy")
			or string.find(k, "boss")
			or string.find(k, "mouse")
			or string.find(k, "sling")
			or string.find(k, "hostile")
		then
			return COLORS.enemyProj, true
		end
		for name, c in PROJ_COLORS do
			if string.find(k, name) then
				return c, false
			end
		end
	elseif type(kind) == "number" then
		-- Numeric kinds: assume enemy/boss projectiles (ids into Enemies/Bosses).
		return COLORS.enemyProj, true
	end
	return COLORS.cheese, false
end

-- Projectile parts carry a Trail between two attachments (pooled separately from
-- the generic part pools so trails never leak onto other effects).
local projPool: { BasePart } = {}
local function getProjPart(size: number, color: Color3, x: number, z: number): BasePart
	local p = table.remove(projPool)
	if not p then
		local np = Instance.new("Part")
		np.Shape = Enum.PartType.Ball
		np.Anchored = true
		np.CanCollide = false
		np.CanQuery = false
		np.CanTouch = false
		np.CastShadow = false
		np.Material = Enum.Material.Neon
		np.TopSurface = Enum.SurfaceType.Smooth
		np.BottomSurface = Enum.SurfaceType.Smooth
		np.CFrame = PARK
		if not LOW then
			local a0 = Instance.new("Attachment")
			a0.Position = Vector3.new(0, 0.3, 0)
			a0.Parent = np
			local a1 = Instance.new("Attachment")
			a1.Position = Vector3.new(0, -0.3, 0)
			a1.Parent = np
			local tr = Instance.new("Trail")
			tr.Attachment0 = a0
			tr.Attachment1 = a1
			tr.Lifetime = 0.16
			tr.MinLength = 0.05
			tr.FaceCamera = true
			tr.LightEmission = 0.8
			tr.Transparency = NumberSequence.new(0.2, 1)
			tr.WidthScale = NumberSequence.new(1, 0.1)
			tr.Enabled = false
			tr.Parent = np
		end
		np.Parent = getFolder()
		p = np
	end
	local part = p :: BasePart
	part.Size = Vector3.one * size
	part.Color = color
	part.Transparency = 0
	part.CFrame = CFrame.new(x, PROJ_Y, z)
	local tr = part:FindFirstChildOfClass("Trail")
	if tr then
		tr.Color = ColorSequence.new(color)
		tr:Clear()
		tr.Enabled = true
	end
	return part
end

local function putProjPart(p: BasePart)
	local tr = p:FindFirstChildOfClass("Trail")
	if tr then
		tr.Enabled = false
		tr:Clear()
	end
	p.CFrame = PARK
	table.insert(projPool, p)
end

local function releaseProj(key: any)
	local pr = projs[key]
	if pr then
		putProjPart(pr.part)
		if pr.mesh and V4.AM then
			V4.AM.put(pr.mesh) -- (iteration 10, team Mesh)
			pr.mesh = nil
		end
		projs[key] = nil
		projCount -= 1
	end
end

local lastShot: { [number]: number } = {}
local function onProj(ev: any)
	local key = ev.id
	if key == nil then
		projSeq += 1
		key = "n" .. projSeq
	end
	local existing = projs[key]
	local r = math.clamp(num(ev.r, 0.5), 0.2, 6)
	local x, z = num(ev.x, 0), num(ev.z, 0)
	if existing then
		existing.x, existing.z = x, z
		existing.vx, existing.vz = num(ev.vx, 0), num(ev.vz, 0)
		existing.ttl = num(ev.ttl, 1)
		existing.yaw = math.atan2(-existing.vx, -existing.vz) -- (iteration 10, team Mesh)
		return
	end
	if projCount >= CAP.proj then
		return
	end
	local color, hostile = projColor(ev.kind)
	if ev.hostile == true then
		color, hostile = COLORS.enemyProj, true
	elseif ev.owner ~= nil then
		hostile = false
	end
	local size = if hostile then math.max(r * 2, 1.2) else math.max(r * 2, 0.6)
	if not hostile and ev.owner ~= nil and HeroFx then
		local owner = tonumber(ev.owner)
		local now = os.clock()
		if owner and (lastShot[owner] or 0) + 0.12 < now then
			lastShot[owner] = now
			local kind = string.lower(tostring(ev.kind or ""))
			HeroFx.attack(
				owner,
				if string.find(kind, "lob") or string.find(kind, "fizz") then "lob" else "bolt"
			)
			-- muzzle puff in the projectile's colour
			local v = Vector3.new(num(ev.vx, 0), 0, num(ev.vz, 0))
			if v.Magnitude > 0.1 and not LOW then
				Particles.burstDir("sparkDir", Vector3.new(x, PROJ_Y, z), v.Unit, 3, color)
			end
		end
	end
	local p = getProjPart(size, color, x, z)
	-- (iteration 10, team Mesh) hero shots: a vfx_bolt comet (enemy shots keep
	-- the plain red balls: readability); the ball stays, invisible, for the trail
	local mesh = if not hostile and V4.AM then V4.AM.get("bolt", color, math.max(size, 0.8)) else nil
	if mesh then
		p.Transparency = 1
	end
	projs[key] = {
		part = p,
		x = x,
		z = z,
		vx = num(ev.vx, 0),
		vz = num(ev.vz, 0),
		ttl = math.clamp(num(ev.ttl, 1), 0, 10),
		hostile = hostile,
		mesh = mesh,
		yaw = math.atan2(-num(ev.vx, 0), -num(ev.vz, 0)),
	}
	projCount += 1
end

local function spawnCrumbs(x: number, z: number, n: number, color: Color3?)
	for _ = 1, n do
		if #crumbs >= CAP.crumbs then
			return
		end
		local c = if color then color elseif math.random() < 0.5 then COLORS.cheese else COLORS.cheeseDark
		local s = 0.35 + math.random() * 0.35
		local p = getPart(Enum.PartType.Block, Vector3.new(s, s * 0.7, s), c, 0, false)
		local a = math.random() * math.pi * 2
		local sp = 6 + math.random() * 8
		table.insert(crumbs, {
			part = p,
			x = x,
			y = 1,
			z = z,
			vx = math.cos(a) * sp,
			vy = 10 + math.random() * 8,
			vz = math.sin(a) * sp,
			t = 0,
			life = 0.55 + math.random() * 0.2,
			spin = (math.random() - 0.5) * 20,
		})
	end
end

local function releasePickup(key: any)
	local pk = pickups[key]
	if pk then
		if pk.mesh and V4.AM then
			V4.AM.put(pk.part)
		else
			putPart(pk.part)
		end
		pickups[key] = nil
		pickupCount -= 1
	end
end

local function onPickup(ev: any)
	local key = ev.id
	if key == nil or pickups[key] or pickupCount >= CAP.pickups then
		return
	end
	-- (iteration 11, team Mesh) a crystal in the drop's tier colour (Util/RindDrop)
	local rgb, sc = V4.RindDrop.look(ev.xp)
	local mesh = if V4.AM then V4.AM.get("rind", Color3.fromRGB(rgb[1], rgb[2], rgb[3]), 1.1 * sc) else nil
	if mesh then
		mesh.Material = Enum.Material.Glass
		mesh.Reflectance = 0.2
		mesh.Transparency = 0.05
	end
	local p = mesh or getPart(Enum.PartType.Block, Vector3.new(0.9, 0.55, 0.9), COLORS.cheese, 0, false)
	pickups[key] = {
		mesh = mesh ~= nil,
		size = p.Size,
		age = 0,
		waitFly = 0,
		part = p,
		x = num(ev.x, 0),
		z = num(ev.z, 0),
		phase = math.random() * 6,
		flying = false,
		t = 0,
		fromX = 0,
		fromY = 0,
		fromZ = 0,
		target = nil,
	}
	pickupCount += 1
end

local function onPickupTaken(ev: any)
	local pk = pickups[ev.id]
	if not pk or pk.flying then
		return
	end
	-- (iteration 9 QC) `by` is left out for a viewer who cannot see a cloaked taker:
	-- the crumb just vanishes
	local by = tonumber(ev.by)
	if by == nil or characterRoot(by) == nil then
		releasePickup(ev.id)
		return
	end
	pk.flying = true
	pk.t = 0
	pk.fromX, pk.fromY, pk.fromZ = pk.x, 1 + V4.gy(pk.x, pk.z), pk.z
	pk.target = by
	-- (iteration 11) the drop lingers on the ground for a beat before it flies
	pk.waitFly = V4.RindDrop.flyDelay(pk.age)
end

----------------------------------------------------------------------
-- Damage / heal numbers (BillboardGui on Terrain attachments)
----------------------------------------------------------------------

type Number = {
	att: Attachment,
	gui: BillboardGui,
	label: TextLabel,
	t: number,
	life: number,
	big: boolean,
	active: boolean,
	scale: number,
	alpha: number,
}
local numbers: { Number } = {}
local numberFree: { Number } = {}

local function newNumber(): Number
	local att = Instance.new("Attachment")
	att.Name = "FxNumber"
	att.Parent = workspace.Terrain
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(140, 48)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 200
	gui.Enabled = false
	gui.Parent = att
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextStrokeTransparency = 0
	label.TextStrokeColor3 = Color3.fromRGB(60, 36, 20)
	label.Parent = gui
	return {
		att = att,
		gui = gui,
		label = label,
		t = 0,
		life = 0.7,
		big = false,
		active = false,
		scale = 1,
		alpha = 0,
	}
end

local function showNumber(
	x: number,
	z: number,
	text: string,
	color: Color3,
	big: boolean,
	scale: number?,
	alpha: number?
)
	local n: Number
	if #numbers >= CAP.hit then
		n = table.remove(numbers, 1) :: Number -- recycle oldest
	elseif #numberFree > 0 then
		n = table.remove(numberFree) :: Number
	else
		n = newNumber()
	end
	n.att.Position = Vector3.new(x + (math.random() - 0.5) * 1.5, 3, z + (math.random() - 0.5) * 1.5)
	n.label.Text = text
	n.label.TextColor3 = color
	local sc = scale or 1
	n.scale = sc
	n.alpha = alpha or 0
	n.label.TextTransparency = n.alpha
	n.label.TextStrokeTransparency = n.alpha
	n.gui.Size = if big then UDim2.fromOffset(200 * sc, 70 * sc) else UDim2.fromOffset(130 * sc, 44 * sc)
	n.gui.StudsOffset = Vector3.zero
	n.gui.Enabled = true
	n.t = 0
	n.life = if big then 0.9 else 0.65
	n.big = big
	n.active = true
	table.insert(numbers, n)
end

local function updateNumbers(dt: number)
	local i = 1
	while i <= #numbers do
		local n = numbers[i]
		n.t += dt
		local f = n.t / n.life
		if f >= 1 then
			n.gui.Enabled = false
			n.active = false
			table.remove(numbers, i)
			table.insert(numberFree, n)
		else
			n.gui.StudsOffset = Vector3.new(0, 2.5 * (1 - (1 - f) ^ 2), 0)
			local fade = n.alpha + (1 - n.alpha) * math.clamp((f - 0.6) / 0.4, 0, 1)
			n.label.TextTransparency = fade
			n.label.TextStrokeTransparency = fade
			if n.big then
				local pop = (1 + 0.35 * math.max(0, 1 - f * 5)) * n.scale
				n.gui.Size = UDim2.fromOffset(200 * pop, 70 * pop)
			end
			i += 1
		end
	end
end

----------------------------------------------------------------------
-- Telegraphs
----------------------------------------------------------------------

-- Telegraph colour by style (v3 champion styles; default danger red).
local TELE_COLORS: { [string]: Color3 } = {
	champIntro = Color3.fromRGB(255, 200, 70),
	rally = Color3.fromRGB(255, 120, 50),
	chain = Color3.fromRGB(255, 70, 120),
}

-- champIntro: a gold rotating sigil (two counter-spinning rune rings of thin
-- blocks + a star) on the ground for the landing time.
local function champSigil(x: number, z: number, r: number, life: number, color: Color3)
	local n = if LOW then 6 else 10
	local parts: { BasePart } = {}
	for i = 1, n * 2 do
		parts[i] = getPart(Enum.PartType.Block, Vector3.new(0.35, 0.1, 1.6), color, 0.35, true)
	end
	local star: { BasePart } = {}
	for i = 1, 5 do
		star[i] = getPart(
			Enum.PartType.Block,
			Vector3.new(0.3, 0.1, r * 1.5),
			color:Lerp(COLORS.white, 0.3),
			0.5,
			true
		)
	end
	local t = 0
	local function kill()
		for _, p in parts do
			putPart(p)
		end
		for _, p in star do
			putPart(p)
		end
		table.clear(parts)
		table.clear(star)
	end
	addEffect({
		tag = "tele",
		kill = kill,
		update = function(dt)
			t += dt
			if t >= life + 0.2 then
				kill()
				return false
			end
			local grow = math.min(1, t / 0.3)
			local fade = math.max(0, (t - life) / 0.2)
			for i, p in parts do
				local outer = i <= n
				local rr = (if outer then r else r * 0.62) * grow
				local a = (i % n) / n * math.pi * 2 + (if outer then t * 1.2 else -t * 1.8)
				p.CFrame = CFrame.new(x + math.cos(a) * rr, GROUND_Y + 0.07, z + math.sin(a) * rr)
					* CFrame.Angles(0, -a, 0)
				p.Transparency = 0.35 + 0.65 * fade
			end
			for i, p in star do
				local a = i / 5 * math.pi * 2 + t * 0.6
				p.Size = Vector3.new(0.3, 0.1, math.max(0.2, r * 1.15 * grow))
				p.CFrame = CFrame.new(x, GROUND_Y + 0.06, z)
					* CFrame.Angles(0, a, 0)
					* CFrame.new(r * 0.3 * grow, 0, 0)
				p.Transparency = 0.5 + 0.5 * fade
			end
			return true
		end,
	})
end

local function onTele(ev: any)
	local shape = ev.shape
	local style = tostring(ev.style or "")
	local tc = TELE_COLORS[style] or COLORS.red
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local r = math.max(0.5, num(ev.r, 4))
	local delay = math.clamp(num(ev.delay, 1), 0.05, 10)
	if ev.src ~= nil then
		-- the caster holds its wind-up pose until the telegraph fills, then strikes
		local h = horde()
		if h and h.windup then
			h.windup(tonumber(ev.src), delay, ev.style, ev.shape)
		end
	end
	local t = 0
	local parts: { BasePart } = {}
	local updateFill: (f: number) -> ()

	if shape == "line" then
		local dx, dz = flatDir(ev.dx, ev.dz)
		local len = math.max(1, num(ev.len, r * 4))
		local width = math.max(2, r * 2)
		local rim = getPart(Enum.PartType.Block, Vector3.new(width, 0.12, len), tc, 0.65, false)
		local fill = getPart(Enum.PartType.Block, Vector3.new(width, 0.16, 0.1), tc, 0.4, false)
		local yaw = math.atan2(-dx, -dz)
		local base = CFrame.new(x, GROUND_Y, z) * CFrame.Angles(0, yaw, 0)
		rim.CFrame = base * CFrame.new(0, 0, -len / 2)
		parts = { rim, fill }
		updateFill = function(f)
			local l = math.max(0.1, len * f)
			fill.Size = Vector3.new(width, 0.16, l)
			fill.CFrame = base * CFrame.new(0, 0.02, -l / 2)
		end
	elseif shape == "cone" then
		local dx, dz = flatDir(ev.dx, ev.dz)
		local angle = toRadians(ev.angle, 60)
		local rays = if LOW then 5 else 9
		local rim = fanParts(dx, dz, r, angle, rays, tc, 0.7)
		local fill = fanParts(dx, dz, r, angle, rays, tc, 0.45)
		placeFan(rim, x, z, r)
		for _, p in rim do
			table.insert(parts, p)
		end
		for _, p in fill do
			table.insert(parts, p)
		end
		updateFill = function(f)
			placeFan(fill, x, z, r * f)
		end
	else -- circle (default)
		local rim = getPart(Enum.PartType.Cylinder, Vector3.new(0.12, 2 * r, 2 * r), tc, 0.65, false)
		rim.CFrame = discCFrame(x, z)
		local fill = getPart(Enum.PartType.Cylinder, Vector3.new(0.16, 0.1, 0.1), tc, 0.4, false)
		parts = { rim, fill }
		updateFill = function(f)
			local d = math.max(0.1, 2 * r * f)
			fill.Size = Vector3.new(0.16, d, d)
			fill.CFrame = discCFrame(x, z, GROUND_Y + 0.02)
		end
	end

	if style == "champIntro" then
		champSigil(x, z, r, delay, tc)
		Particles.burst("sparkleLoop", Vector3.new(x, 1, z), 6, tc)
	elseif style == "chain" and not LOW then
		Particles.burst("glint", Vector3.new(x, 2, z), 4, Color3.fromRGB(150, 220, 255))
	end

	updateFill(0)
	local function kill()
		for _, p in parts do
			putPart(p)
		end
		table.clear(parts)
	end
	addEffect({
		tag = "tele",
		update = function(dt)
			t += dt
			local f = math.min(t / delay, 1)
			updateFill(f)
			if t >= delay + 0.12 then
				kill()
				return false
			elseif f >= 1 then
				for _, p in parts do
					p.Transparency = 0.2 -- brief "it's happening" flash
				end
			end
			return true
		end,
		kill = kill,
	})
end

----------------------------------------------------------------------
-- Down / revive indicators
----------------------------------------------------------------------

-- Own squad: "Stand close to revive" plus the green revive ring; PartyHud says
-- when they are back up. Enemy heroes (QC-A minor 8): "Enemy squad", no ring,
-- and the tag lives exactly as long as the server's "Downed" attribute on
-- their character / bot model (CombatService / BotService write it).
type DownTag = { gui: BillboardGui, ring: BasePart?, userId: number, t: number, enemy: boolean }
local downTags: { [number]: DownTag } = {}
local DOWN_ATTR_GRACE = 0.6 -- s for the attribute to replicate after the Fx

local function removeDown(userId: number)
	local d = downTags[userId]
	if d then
		d.gui:Destroy()
		if d.ring then
			putPart(d.ring)
		end
		downTags[userId] = nil
	end
end

-- The server's Downed attribute for a hero (nil when the model is missing).
local function downedAttr(userId: number): boolean?
	local m: Instance? = nil
	if State.isBot(userId) then
		m = botModel(userId)
	else
		local plr = Players:GetPlayerByUserId(userId)
		m = plr and plr.Character
	end
	if not m then
		return nil
	end
	return m:GetAttribute("Downed") == true
end

local function isEnemy(userId: number): boolean
	if userId == State.localUserId() then
		return false
	end
	local mine, theirs = State.mySquad(), State.squadOf(userId)
	return mine ~= nil and theirs ~= nil and mine ~= theirs
end

local function onDown(ev: any)
	local userId = tonumber(ev.id)
	if not userId or downTags[userId] then
		return
	end
	local enemy = isEnemy(userId)
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(200, 64)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 4, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, 0, 0.6, 0)
	title.Font = Enum.Font.FredokaOne
	title.TextScaled = true
	title.Text = "💫 DOWN!"
	title.TextColor3 = Color3.fromRGB(255, 90, 80)
	title.TextStrokeTransparency = 0
	title.Parent = gui
	local sub = Instance.new("TextLabel")
	sub.BackgroundTransparency = 1
	sub.Position = UDim2.fromScale(0, 0.6)
	sub.Size = UDim2.new(1, 0, 0.4, 0)
	sub.Font = Enum.Font.GothamBold
	sub.TextScaled = true
	sub.Text = if userId == State.localUserId()
		then "Hang on!"
		elseif enemy then "Enemy squad"
		else "Stand close to revive"
	sub.TextColor3 = Color3.fromRGB(255, 244, 214)
	sub.TextStrokeTransparency = 0.2
	sub.Parent = gui
	local root = characterRoot(userId)
	gui.Adornee = root
	gui.Parent = getFolder()
	-- Revive radius ring (GDD: 8 studs): only where you can revive (own squad).
	local ring = if enemy
		then nil
		else getPart(Enum.PartType.Cylinder, Vector3.new(0.12, 16, 16), COLORS.green, 0.7, true)
	downTags[userId] = { gui = gui, ring = ring, userId = userId, t = 0, enemy = enemy }
end

local function updateDownTags(dt: number)
	for userId, d in downTags do
		d.t += dt
		if d.enemy and d.t > DOWN_ATTR_GRACE and downedAttr(userId) ~= true then
			removeDown(userId) -- the server says they are up (or gone)
			continue
		end
		local root = characterRoot(userId)
		local ring = d.ring
		if root then
			if d.gui.Adornee ~= root then
				d.gui.Adornee = root
			end
			if ring then
				ring.CFrame = discCFrame(root.Position.X, root.Position.Z)
				ring.Transparency = 0.6 + 0.2 * math.sin(d.t * 6)
			end
		elseif ring then
			ring.CFrame = PARK
		end
	end
end

----------------------------------------------------------------------
-- Orbiting blades (Filet's cleavers): {t="orbit", id, n, r, blade, omega, t0}
-- Blade i sits at angle omega * (t - t0) + i * 2pi / n around the owner.
----------------------------------------------------------------------

type Orbit = {
	n: number,
	r: number,
	blade: number,
	omega: number,
	t0: number?,
	localStart: number,
	lastAt: number,
	blades: { BasePart },
}
local orbits: { [number]: Orbit } = {}
local ORBIT_TIMEOUT = 12 -- server refreshes every ~5 s while orbiters exist

local function removeOrbit(id: number)
	local o = orbits[id]
	if o then
		for _, b in o.blades do
			putPart(b)
		end
		orbits[id] = nil
	end
end

local function onOrbit(ev: any)
	local id = tonumber(ev.id)
	if not id then
		return
	end
	local n = math.clamp(math.floor(num(ev.n, 0)), 0, 12)
	if n <= 0 then
		removeOrbit(id)
		return
	end
	local r = math.max(1, num(ev.r, 6))
	local blade = math.clamp(num(ev.blade, 1), 0.4, 6)
	local omega = num(ev.omega, 3)
	local o = orbits[id]
	if o and o.n == n and o.blade == blade then
		o.r, o.omega, o.t0, o.lastAt = r, omega, tonumber(ev.t0), os.clock()
		return
	end
	removeOrbit(id)
	local blades = {}
	for i = 1, n do
		blades[i] = getPart(
			Enum.PartType.Block,
			Vector3.new(0.35, 0.3, blade * 2),
			Color3.fromRGB(225, 225, 240),
			0,
			false
		)
	end
	orbits[id] = {
		n = n,
		r = r,
		blade = blade,
		omega = omega,
		t0 = tonumber(ev.t0),
		localStart = os.clock(),
		lastAt = os.clock(),
		blades = blades,
	}
end

-- Uses the server's t0 when it shares the GetServerTimeNow clock base, else a local phase.
local function orbitBase(o: Orbit, now: number): number
	local t0 = o.t0
	if t0 then
		local sn = State.serverNow()
		if math.abs(sn - t0) < 86400 then
			return o.omega * (sn - t0)
		end
	end
	return o.omega * (now - o.localStart)
end

----------------------------------------------------------------------
-- Ground zones: {t="zone", id, kind, x, z, r, ttl, owner?, follow?, hostile?}
-- A translucent disc plus a ring edge (CylinderHandleAdornment with an inner
-- radius). Hostile zones (boss puddles, dash trails) are red, or curse purple
-- for cursed kinds, and pulse; friendly zones use the owner's class colour.
----------------------------------------------------------------------

local HOSTILE_ZONE_FILL: { [string]: Color3 } = {
	gorgonzola = COLORS.curse, -- mouldy cheese trail
	cauldron = COLORS.curse, -- witch's brew
}
local HOSTILE_ZONE_RIM: { [string]: Color3 } = {
	ice = Color3.fromRGB(170, 225, 255),
	mustard = Color3.fromRGB(255, 200, 40),
	rust = Color3.fromRGB(150, 70, 35),
	soup = Color3.fromRGB(255, 140, 40),
	gorgonzola = Color3.fromRGB(90, 40, 170),
	cauldron = Color3.fromRGB(90, 40, 170),
}
local FRIENDLY_ZONE_FALLBACK: { [string]: Color3 } = {
	puddle = Color3.fromRGB(90, 185, 255),
	ring = Color3.fromRGB(120, 210, 90),
	fire = Color3.fromRGB(255, 120, 40),
	soda = Color3.fromRGB(190, 120, 240),
}
local ZONE_FADE_IN = 0.2
local ZONE_FADE_OUT = 0.35
local RIM_WIDTH = 0.45

type Zone = {
	id: any,
	seq: number,
	fill: BasePart,
	rim: CylinderHandleAdornment?,
	x: number,
	z: number,
	r: number,
	y: number,
	owner: number?,
	follow: boolean,
	hostile: boolean,
	mine: boolean,
	t: number,
	ttl: number,
	fillAlpha: number,
	rimAlpha: number,
}
local zones: { [any]: Zone } = {}
local zoneCount = 0
local zoneSeq = 0
local rimPool: { CylinderHandleAdornment } = {}
local rimAnchor: BasePart? = nil
local rimSupported = true

-- Invisible part at the origin that every ring adornment hangs off, so an
-- adornment's CFrame is its world CFrame.
local function getRimAnchor(): BasePart
	if rimAnchor and rimAnchor.Parent then
		return rimAnchor
	end
	local p = Instance.new("Part")
	p.Name = "ZoneAnchor"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	p.Size = Vector3.one * 0.1
	p.CFrame = CFrame.identity
	p.Parent = getFolder()
	rimAnchor = p
	return p
end

local function getRim(color: Color3, alpha: number): CylinderHandleAdornment?
	if not rimSupported then
		return nil
	end
	local a = table.remove(rimPool)
	if not a then
		local ok, made = pcall(function()
			local n = Instance.new("CylinderHandleAdornment")
			n.Name = "ZoneRim"
			n.Height = 0.14
			n.AlwaysOnTop = false
			n.ZIndex = 1
			n.InnerRadius = 0
			n.Adornee = getRimAnchor()
			n.Parent = getFolder()
			return n
		end)
		if not ok then
			rimSupported = false -- engine without InnerRadius: the disc alone still shows the zone
			return nil
		end
		a = made
	end
	local rim = a :: CylinderHandleAdornment
	rim.Color3 = color
	rim.Transparency = alpha
	rim.Visible = true
	return rim
end

local function putRim(a: CylinderHandleAdornment)
	a.Visible = false
	table.insert(rimPool, a)
end

-- Class colour of a party member (PartyHud, else Lobby), or nil.
local function memberColor(id: number?): Color3?
	if id == nil then
		return nil
	end
	local classId = nil
	local party = State.get("party")
	if type(party) == "table" and type(party[id]) == "table" then
		classId = party[id].classId
	end
	if classId == nil then
		local lobby = State.get("lobby")
		local players = if type(lobby) == "table" then lobby.players else nil
		if type(players) == "table" and type(players[id]) == "table" then
			classId = players[id].classId
		end
	end
	local def = if classId ~= nil then Defs.get("Classes", classId) else nil
	if def and def.color then
		return Format.rgb(def.color)
	end
	return nil
end

local function placeZone(zn: Zone, radius: number)
	local d = math.max(0.2, radius * 2)
	zn.fill.Size = Vector3.new(0.1, d, d)
	local rim = zn.rim
	if rim then
		rim.Radius = math.max(0.2, radius)
		rim.InnerRadius = math.max(0, radius - RIM_WIDTH)
		rim.CFrame = CFrame.new(zn.x, zn.y + 0.02, zn.z) * CFrame.Angles(math.pi / 2, 0, 0)
	end
end

local function releaseZone(id: any)
	local zn = zones[id]
	if not zn then
		return
	end
	putPart(zn.fill)
	if zn.rim then
		putRim(zn.rim)
	end
	zones[id] = nil
	zoneCount -= 1
end

-- Frees one slot: teammates' friendly zones first, then our own, then the
-- oldest hostile one (only past the hard cap).
local function evictZone(allowHostile: boolean): boolean
	local best: Zone? = nil
	local bestRank = math.huge
	for _, zn in zones do
		local rank = if zn.hostile then 2 elseif zn.mine then 1 else 0
		if (allowHostile or not zn.hostile) and (rank * 1e9 + zn.seq) < bestRank then
			best = zn
			bestRank = rank * 1e9 + zn.seq
		end
	end
	if best then
		releaseZone(best.id)
		return true
	end
	return false
end

local function onZone(ev: any)
	local id = ev.id
	if id == nil then
		zoneSeq += 1
		id = "z" .. zoneSeq
	end
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local r = math.clamp(num(ev.r, 4), 0.5, 80)
	local ttl = math.clamp(num(ev.ttl, 3), 0.1, 60)
	local existing = zones[id]
	if existing then -- re-sent: refresh in place
		existing.x, existing.z, existing.r = x, z, r
		existing.ttl = existing.t + ttl
		placeZone(existing, r)
		return
	end
	local hostile = ev.hostile == true
	local owner = tonumber(ev.owner)
	if not hostile and zoneCount >= CAP.zones and not evictZone(false) then
		return -- full of hostile zones: friendly visuals are the ones to skip
	end
	if hostile and zoneCount >= CAP.zonesHard then
		evictZone(true)
	end
	local kind = tostring(ev.kind or "")
	local mine = owner ~= nil and owner == State.localUserId()
	local fillColor: Color3
	local rimColor: Color3
	local fillAlpha: number
	local rimAlpha: number
	if hostile then
		fillColor = HOSTILE_ZONE_FILL[kind] or COLORS.danger
		rimColor = HOSTILE_ZONE_RIM[kind] or Color3.fromRGB(200, 30, 30)
		fillAlpha, rimAlpha = 0.5, 0.15
	else
		fillColor = memberColor(owner) or FRIENDLY_ZONE_FALLBACK[kind] or COLORS.cheese
		rimColor = fillColor:Lerp(COLORS.white, 0.35)
		-- Own zones read clearly; teammates' stay subtle so the field doesn't drown.
		fillAlpha = if mine then 0.72 else 0.82
		rimAlpha = if mine then 0.3 else 0.5
	end
	zoneSeq += 1
	local fill = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 0.2, 0.2), fillColor, 1, hostile)
	local zn: Zone = {
		id = id,
		seq = zoneSeq,
		fill = fill,
		rim = getRim(rimColor, 1),
		x = x,
		z = z,
		r = r,
		-- Stagger heights so overlapping translucent discs don't z-fight; hostile on top.
		y = GROUND_Y + 0.01 + (zoneSeq % 6) * 0.004 + (if hostile then 0.03 else 0),
		owner = owner,
		follow = ev.follow == true and owner ~= nil,
		hostile = hostile,
		mine = mine,
		t = 0,
		ttl = ttl,
		fillAlpha = fillAlpha,
		rimAlpha = rimAlpha,
	}
	zones[id] = zn
	zoneCount += 1
	placeZone(zn, r * 0.6)
end

local function zoneAt(zn: Zone): (number, number)
	if zn.follow and zn.owner then
		local root = characterRoot(zn.owner)
		if root then
			local p = root.Position
			zn.x, zn.z = p.X, p.Z
		end
	end
	return zn.x, zn.z
end

-- Per-frame zone update. Appends moving discs to the BulkMoveTo lists.
local function updateZones(
	dt: number,
	now: number,
	parts: { BasePart },
	cframes: { CFrame },
	count: number
): number
	for id, zn in zones do
		zn.t += dt
		if zn.t >= zn.ttl then
			releaseZone(id)
			continue
		end
		local grow = math.min(zn.t / ZONE_FADE_IN, 1)
		local fade = math.clamp((zn.ttl - zn.t) / ZONE_FADE_OUT, 0, 1) * grow
		local radius = zn.r * (0.6 + 0.4 * (1 - (1 - grow) ^ 2))
		local pulse = if zn.hostile then 0.08 * math.sin(now * 7 + zn.seq) else 0
		zn.fill.Transparency = math.min(1, 1 - (1 - zn.fillAlpha) * fade + pulse)
		local x, z = zoneAt(zn)
		if grow < 1 or zn.follow then
			placeZone(zn, radius)
		end
		local rim = zn.rim
		if rim then
			rim.Transparency = math.min(1, 1 - (1 - zn.rimAlpha) * fade + pulse)
		end
		count += 1
		parts[count] = zn.fill
		cframes[count] = discCFrame(x, z, zn.y)
	end
	return count
end

local function clearZones(hostileOnly: boolean, ownerId: number?)
	for id, zn in zones do
		if (not hostileOnly or zn.hostile) and (ownerId == nil or zn.owner == ownerId) then
			releaseZone(id)
		end
	end
end

----------------------------------------------------------------------
-- Boss movement, strikes and surges
----------------------------------------------------------------------

local function bossPos(id: any): (number?, number?)
	local h = horde()
	if h and h.position and tonumber(id) then
		return h.position(tonumber(id) :: number)
	end
	return nil, nil
end

-- Pattern ids like "spider_stomp" -> "Spider Stomp".
local function pretty(s: any): string
	local text = tostring(s or ""):gsub("_", " ")
	return (text:gsub("(%a)([%w']*)", function(a: string, b: string)
		return string.upper(a) .. b
	end))
end

-- A short-lived effect that runs `step(t, dt)` for `life` seconds, then
-- `onEnd(true)`; if it is cut short (cap, clear) it gets `onEnd(false)`.
local function timed(
	life: number,
	tag: string?,
	step: (t: number, dt: number) -> (),
	onEnd: ((natural: boolean) -> ())?
)
	local t = 0
	local ended = false
	local function finish(natural: boolean)
		if not ended then
			ended = true
			if onEnd then
				onEnd(natural)
			end
		end
	end
	addEffect({
		tag = tag,
		update = function(dt)
			t += dt
			if t >= life then
				finish(true)
				return false
			end
			step(t, dt)
			return true
		end,
		kill = function()
			finish(false)
		end,
	})
end

-- (iteration 10, team Mesh) a vfx_cone fan sweeping out from (x, z) toward
-- (dx, dz): radius r, full arc `arc` (rad); grows in, then fades over `life`.
-- Nothing when the mesh is unavailable (Effects off, Classic, not loaded).
V4.meshCone = function(
	x: number,
	z: number,
	dx: number,
	dz: number,
	r: number,
	arc: number,
	color: Color3,
	life: number
)
	local AM = V4.AM
	if not AM or r <= 0.5 then
		return
	end
	local size = AM.coneSize(r, arc)
	local p = if size then AM.get("cone", color, 1) else nil
	if not p or not size then
		return
	end
	p.Size = size
	p.Transparency = 0.3
	local base = CFrame.new(x, V4.gy(x, z) + 0.15, z) * CFrame.Angles(0, math.atan2(-dx, -dz), 0)
	timed(life, nil, function(t)
		local f = math.clamp(t / (life * 0.35), 0.2, 1)
		p.Size = Vector3.new(size.X * f, size.Y, size.Z * f)
		p.CFrame = base * CFrame.new(0, size.Y / 2, -size.Z * f / 2)
		p.Transparency = 0.3 + 0.7 * (t / life)
	end, function()
		AM.put(p)
	end)
end

-- (iteration 10, team Mesh) Fx `status` (Combat/World applyStatus): burn embers
-- / chill frost on a hero (`id`) or a mouse / boss (`eid`); Visuals/AbilityMeshes.
V4.locate = function(id: number?, eid: number?): (number?, number?, number?)
	if id then
		local root = characterRoot(id)
		if root then
			local pos = root.Position
			return pos.X, V4.gy(pos.X, pos.Z), pos.Z
		end
	end
	if eid then
		local h = horde()
		if h and h.position then
			local x, z = h.position(eid)
			if x and z then
				return x, V4.gy(x, z), z
			end
		end
	end
	return nil, nil, nil
end
if V4.AM then
	V4.AM.setLowSpec(LOW)
	V4.AM.setLocator(V4.locate)
end

-- Impact flash where a telegraphed boss strike lands (line / cone / circle).
local function onStrike(ev: any)
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local r = math.max(0.5, num(ev.r, 4))
	local parts: { BasePart } = {}
	local life = 0.25
	if ev.shape == "line" then
		local dx, dz = flatDir(ev.dx, ev.dz)
		local len = math.max(1, num(ev.len, r * 4))
		local width = math.max(2, r * 2)
		local p = getPart(Enum.PartType.Block, Vector3.new(width, 0.3, len), COLORS.strike, 0.1, true)
		p.CFrame = CFrame.new(x, GROUND_Y + 0.15, z)
			* CFrame.Angles(0, math.atan2(-dx, -dz), 0)
			* CFrame.new(0, 0, -len / 2)
		parts = { p }
		shake(x + dx * len / 2, z + dz * len / 2, 0.5)
	elseif ev.shape == "cone" then
		local dx, dz = flatDir(ev.dx, ev.dz)
		parts = fanParts(dx, dz, r, toRadians(ev.angle, 50), if LOW then 4 else 7, COLORS.strike, 0.15)
		placeFan(parts, x, z, r)
		shake(x, z, 0.5)
		V4.meshCone(x, z, dx, dz, r, toRadians(ev.angle, 50), COLORS.strike, 0.35) -- (iteration 10, team Mesh)
	else
		local p = getPart(Enum.PartType.Cylinder, Vector3.new(0.3, 2 * r, 2 * r), COLORS.strike, 0.1, true)
		p.CFrame = discCFrame(x, z, GROUND_Y + 0.1)
		parts = { p }
		shake(x, z, math.clamp(r / 8, 0.3, 1))
	end
	local function kill()
		for _, p in parts do
			putPart(p)
		end
		table.clear(parts)
	end
	timed(life, "hostile", function(t)
		local a = 0.1 + 0.9 * (t / life)
		for _, p in parts do
			p.Transparency = a
		end
	end, kill)
end

-- Boss dash: dust puffs behind the boss while it charges (path was telegraphed).
local function onDash(ev: any)
	local id = ev.id
	local dur = math.clamp(num(ev.dur, 0.5), 0.05, 4)
	local dx, dz = flatDir(ev.dx, ev.dz)
	local every = if LOW then 0.14 else 0.06
	local acc = every
	timed(dur, "hostile", function(_t, dt)
		acc += dt
		if acc < every then
			return
		end
		acc = 0
		local bx, bz = bossPos(id)
		if bx and bz then
			expandingBall(bx - dx * 3, 0.8, bz - dz * 3, 1.8, COLORS.cream, 0.35, 0.35)
		end
	end)
	local bx, bz = bossPos(id)
	if bx and bz then
		expandingDisc(bx, bz, 5, COLORS.brown, 0.3, 0.4)
	end
end

-- Boss leap: dust at take-off and a landing shadow that grows until impact.
local function onLeap(ev: any)
	local tx, tz = num(ev.x, 0), num(ev.z, 0)
	local dur = math.clamp(num(ev.dur, 0.9), 0.1, 4)
	local bx, bz = bossPos(ev.id)
	if bx and bz then
		expandingDisc(bx, bz, 6, COLORS.brown, 0.35, 0.35)
		spawnCrumbs(bx, bz, if LOW then 2 else 6, COLORS.brown)
	end
	local shadow = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 0.2, 0.2), COLORS.shadow, 0.75, false)
	timed(dur, "hostile", function(t)
		local f = t / dur
		local d = math.max(0.2, 2 * (1.5 + 3.5 * f))
		shadow.Size = Vector3.new(0.1, d, d)
		shadow.CFrame = discCFrame(tx, tz, GROUND_Y + 0.06)
		shadow.Transparency = 0.75 - 0.35 * f
	end, function()
		putPart(shadow)
	end)
end

-- Boss blink: purple poof where it vanishes, an imploding ring where it lands.
local function onBlink(ev: any)
	local tx, tz = num(ev.x, 0), num(ev.z, 0)
	local delay = math.clamp(num(ev.delay, 0.9), 0.05, 4)
	local bx, bz = bossPos(ev.id)
	if bx and bz then
		expandingBall(bx, 2, bz, 4, COLORS.curse, 0.35, 0.3)
	end
	local ring = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 0.2, 0.2), COLORS.curse, 0.6, true)
	timed(delay, "hostile", function(t)
		local f = t / delay
		local d = math.max(0.2, 2 * (9 - 7 * f))
		ring.Size = Vector3.new(0.1, d, d)
		ring.CFrame = discCFrame(tx, tz, GROUND_Y + 0.07)
		ring.Transparency = 0.6 - 0.3 * f
	end, function(natural)
		putPart(ring)
		if natural then
			expandingBall(tx, 2, tz, 3.5, COLORS.curse, 0.3, 0.3)
		end
	end)
end

local lastSurgeToast = -math.huge

-- Wave surge: a banner (throttled) and a small rumble.
local function onSurge(_ev: any)
	local cam = workspace.CurrentCamera
	if cam then
		local f = cam.Focus.Position
		shake(f.X, f.Z, 0.6)
	end
	if os.clock() - lastSurgeToast > 12 then
		lastSurgeToast = os.clock()
		State.toast:Fire("The horde surges! 🐭🐭🐭", "bad")
	end
end

-- Boss enrage ({t="enrage", id, x, z}): a red pulsing aura that follows the
-- boss until it is gone (or `clear` runs), plus a banner. One aura per boss.
local enraged: { [any]: boolean } = {}
local function onEnrage(ev: any)
	local id = ev.id
	local key = tonumber(id) or id or "boss"
	local hr = horde()
	if hr and hr.enrage then
		hr.enrage(tonumber(id), true)
	end
	local x, z = num(ev.x, 0), num(ev.z, 0)
	expandingDisc(x, z, 18, COLORS.danger, 0.6, 0.2)
	shake(x, z, 1.2)
	showNumber(x, z, "ENRAGED!", COLORS.danger, true)
	-- No toast here: RunDirector sends the single "enraged: faster attacks" toast.
	if enraged[key] then
		return
	end
	enraged[key] = true
	local disc = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 0.2, 0.2), COLORS.danger, 0.6, true)
	local glow = getPart(Enum.PartType.Ball, Vector3.one * 0.2, COLORS.danger, 0.85, true)
	local fire = Particles.loop("fire", COLORS.danger)
	local t, missing = 0, 0
	local function stop()
		enraged[key] = nil
		putPart(disc)
		putPart(glow)
		if fire then
			fire.stop()
		end
	end
	addEffect({
		tag = "hostile",
		update = function(dt)
			t += dt
			local bx, bz = bossPos(id)
			if bx and bz then
				x, z, missing = bx, bz, 0
			else
				missing += dt
				if missing > 1.5 then -- boss died or despawned
					stop()
					return false
				end
			end
			local pulse = 0.5 + 0.5 * math.sin(t * 6)
			local d = 14 + 3 * pulse
			disc.Size = Vector3.new(0.1, d, d)
			disc.CFrame = discCFrame(x, z, GROUND_Y + 0.09)
			disc.Transparency = 0.45 + 0.3 * pulse
			glow.Size = Vector3.one * (10 + 2 * pulse)
			glow.CFrame = CFrame.new(x, 3, z)
			if fire then
				fire.move(CFrame.new(x, 0.5, z))
			end
			glow.Transparency = 0.8 + 0.12 * pulse
			return true
		end,
		kill = stop,
	})
end

-- Ability auras that stay on the caster: Riposte shield bubble, Updraft hover ring.
local function abilityAura(id: number, kind: string, dur: number, r: number, color: Color3)
	local stopped = false
	local heat = kind == "heatshield"
	local myStop: (() -> ())? = nil
	if heat then -- (iteration 10, team Mesh) Embertusk's Heat Shield: an ember bubble
		kind = "shield"
		-- (iteration 10 QC) a recast replaces the old bubble; only our own stop is cleared later
		local prev = V4.heatStop[id]
		if prev then
			prev()
		end
		local function stopFn() -- (heat_end: dropped early)
			stopped = true
		end
		myStop = stopFn
		V4.heatStop[id] = stopFn
	end
	local shape = if kind == "shield" then Enum.PartType.Ball else Enum.PartType.Cylinder
	local p = getPart(shape, Vector3.one * 0.2, color, 0.75, true)
	-- (iteration 10, team Mesh) a faceted vfx_shield shell round the bubble
	local shell = if kind == "shield" and V4.AM then V4.AM.get("shield", color, 3.6) else nil
	timed(dur, nil, function(t)
		local root = characterRoot(id)
		if not root or stopped then
			p.CFrame = PARK
			if shell then
				shell.CFrame = PARK
			end
			return
		end
		if shell then
			local fadeS = math.clamp((dur - t) / 0.25, 0, 1) * math.clamp(t / 0.15, 0, 1)
			shell.CFrame = CFrame.new(root.Position) * CFrame.Angles(0, t * 0.6, 0)
			shell.Transparency = 1 - 0.55 * fadeS
		end
		local pos = root.Position
		local fade = math.clamp((dur - t) / 0.25, 0, 1)
		if kind == "shield" then
			p.Size = Vector3.one * 7
			p.CFrame = CFrame.new(pos)
			p.Transparency = 1 - 0.3 * fade - 0.05 * math.sin(t * 10)
		else
			local d = math.max(0.2, math.min(r, 6) * 2)
			p.Size = Vector3.new(0.1, d, d)
			p.CFrame = discCFrame(pos.X, pos.Z, GROUND_Y + 0.08)
			p.Transparency = 1 - 0.35 * fade
		end
	end, function()
		putPart(p)
		if shell and V4.AM then
			V4.AM.put(shell)
		end
		if heat and myStop ~= nil and V4.heatStop[id] == myStop then
			V4.heatStop[id] = nil -- (iteration 10 QC) not a newer bubble's stop
		end
	end)
end

-- A rising / fading upright column (water geyser, fizz spout, light pillar).
local function column(x: number, z: number, d: number, h: number, color: Color3, life: number, alpha: number)
	local p = getPart(Enum.PartType.Cylinder, Vector3.new(0.2, d, d), color, alpha, true)
	timed(life, nil, function(t)
		local f = t / life
		local hh = math.max(0.2, h * math.min(1, f * 4))
		p.Size = Vector3.new(hh, d * (1 - 0.4 * f), d * (1 - 0.4 * f))
		p.CFrame = CFrame.new(x, hh / 2, z) * CFrame.Angles(0, 0, math.pi / 2)
		p.Transparency = alpha + (1 - alpha) * math.max(0, (f - 0.4) / 0.6)
	end, function()
		putPart(p)
	end)
end

-- Thorns popping out of the ground in a ring (Ellie Fawn's Thorn Ring).
local function thornRing(x: number, z: number, r: number, color: Color3)
	local n = if LOW then 6 else 12
	local parts = {}
	for i = 1, n do
		parts[i] = getPart(Enum.PartType.Block, Vector3.new(0.5, 0.1, 0.5), color, 0, false)
	end
	timed(0.7, nil, function(t)
		local up = math.min(1, t / 0.12) * (1 - math.max(0, (t - 0.45) / 0.25))
		for i, p in parts do
			local a = i / n * math.pi * 2
			local h = 2.2 * up
			p.Size = Vector3.new(0.45, math.max(0.1, h), 0.45)
			p.CFrame = CFrame.new(x + math.cos(a) * r, h / 2, z + math.sin(a) * r)
				* CFrame.Angles(math.sin(a) * 0.4, a, math.cos(a) * 0.4)
		end
	end, function()
		for _, p in parts do
			putPart(p)
		end
	end)
end

-- Per-class ability VFX on top of the generic ring (Fx `ability` kind).
local function classAbilityFx(kind: string, x: number, z: number, r: number, color: Color3, _ev: any)
	local at = Vector3.new(x, 1, z)
	if kind == "burst" then -- Ele Fonte's Geyser: a water jet + splash
		column(x, z, math.min(r, 6), 14, Color3.fromRGB(120, 200, 255), 0.7, 0.35)
		Particles.burstDir("water", at, Vector3.yAxis, 22)
		Particles.burst("splash", at, 8)
		shake(x, z, 0.4)
	elseif kind == "ring" then -- Ellie Fawn's Thorn Ring
		thornRing(x, z, math.max(2, r * 0.8), Color3.fromRGB(110, 170, 70))
		Particles.burst("leaves", at + Vector3.new(0, 1, 0), 14)
	elseif kind == "puddle" then -- Filet's Sizzle: a burst of flame
		Particles.burst("flame", at, 14)
		Particles.burst("boomSmoke", at + Vector3.new(0, 1, 0), 3)
		expandingBall(x, 1, z, math.min(r, 6) * 0.7, Color3.fromRGB(255, 150, 50), 0.3, 0.35)
	elseif kind == "field" then -- Fizzante's Soda Geyser: fizz everywhere
		column(x, z, math.min(r, 8) * 0.6, 10, Color3.fromRGB(170, 255, 140), 0.6, 0.5)
		Particles.burst("fizz", at, 20)
		Particles.burst("fizz", at + Vector3.new(0, 2, 0), 10, Color3.fromRGB(255, 130, 220))
	elseif kind == "hover" then -- Jumbo's Updraft: a whirl of wind
		for i = 0, 5 do
			local a = i / 6 * math.pi * 2
			Particles.burstDir("gust", at, Vector3.new(math.cos(a), 0.6, math.sin(a)), 3)
		end
		Particles.burst("dodge", at + Vector3.new(0, 1.5, 0), 8)
	elseif kind == "shield" then -- Le F'ante's Riposte: golden flash
		Particles.burst("glint", at + Vector3.new(0, 1.5, 0), 16, Color3.fromRGB(255, 220, 90))
		Particles.burst("boomShock", at + Vector3.new(0, 1.5, 0), 1, Color3.fromRGB(255, 220, 90))
	elseif kind == "dash" then -- Elephante's Stampede: dust + an impact ring
		Particles.burst("boomSmoke", at, 4)
		expandingDisc(x, z, math.max(3, r * 1.4), Color3.fromRGB(230, 200, 150), 0.35, 0.35)
		shake(x, z, 0.5)
	elseif kind == "turret" or kind == "barricade" then -- Tinkerphant builds: bolts + sparks
		-- (the model itself is Controllers/BuildRenderer's, from the build Fx)
		Particles.burst(
			"spark",
			at + Vector3.new(0, 1, 0),
			if LOW then 6 else 12,
			Color3.fromRGB(255, 220, 120)
		)
		Particles.burst("boomSmoke", at, 2)
		shake(x, z, 0.2)
	elseif V4.ADV_COLOR[kind] then -- iteration 6: chain / vortex / leap / mark
		V4.advFx(kind, x, z, r, _ev)
	elseif V4.CLS7[kind] then -- iteration 7: lance / tether / anchor
		V4.cls7Fx(kind, x, z, r, _ev)
	elseif kind == "cloak" or kind == "cloak_end" or kind == "cloak_refused" then
		local sq = V4.squad() -- iteration 9: Ele-Phantom (Controllers/SquadFx, at the caster)
		if sq then
			sq.ability(kind, _ev)
		end
	elseif kind == "heatshield" then -- (iteration 10, team Mesh) Embertusk raises the Heat Shield
		Particles.burst("flame", at, if LOW then 6 else 14)
		Particles.burst("spark", at + Vector3.new(0, 1.5, 0), if LOW then 4 else 10, color)
	elseif kind == "heat_end" then -- (iteration 10, team Mesh) the shield drops (no x / z: at the hero)
		local id = tonumber(_ev.id)
		local stop = id and V4.heatStop[id]
		if stop then
			V4.heatStop[id] = nil
			stop()
		end
	elseif kind == "repair" then -- Tinkerphant's Repair Pulse: a green wrench wave
		local green = Color3.fromRGB(110, 235, 120)
		expandingDisc(x, z, math.max(4, r), green, 0.6, 0.25)
		expandingBall(x, 1, z, math.min(r, 8) * 0.5, green, 0.35, 0.55)
		Particles.burst("heal", at + Vector3.new(0, 1.5, 0), if LOW then 8 else 16, green)
		Particles.burst("glint", at + Vector3.new(0, 2, 0), 8, green)
		V4.toBuild({ t = "repairPulse", x = x, z = z, r = r })
	end
	local _ = color
end

----------------------------------------------------------------------
-- Mouse Champions (Fx {t = "champ", id, champId, x, z, phase, escaped?})
--   spawn  portal burst + a pillar of light visible across the map
--   enrage red glow pulse on the model (HordeRenderer.enrage) + roar + burst
--   dead   explosion + loot fountain (gold coins, crumbs, glints); escaped
--          champions (the boss arrived) just vanish in a puff
----------------------------------------------------------------------

local function champDef(champId: any): any
	return Defs.get("Champions", champId)
end

local function champColor(champId: any): Color3
	local def = champDef(champId)
	if type(def) == "table" and type(def.color) == "table" then
		return Color3.fromRGB(def.color[1] or 255, def.color[2] or 140, def.color[3] or 40)
	end
	return Color3.fromRGB(255, 140, 40)
end

-- A tall light pillar (seen from anywhere on the map), fading over `life`.
local function lightPillar(x: number, z: number, color: Color3, life: number, height: number)
	local core = getPart(
		Enum.PartType.Cylinder,
		Vector3.new(height, 2.4, 2.4),
		color:Lerp(COLORS.white, 0.5),
		0.15,
		true
	)
	local glow = getPart(Enum.PartType.Cylinder, Vector3.new(height, 7, 7), color, 0.7, true)
	local base = CFrame.new(x, height / 2, z) * CFrame.Angles(0, 0, math.pi / 2)
	core.CFrame = base
	glow.CFrame = base
	timed(life, nil, function(t)
		local f = t / life
		local fade = math.max(0, (f - 0.55) / 0.45)
		local w = 1 + 0.12 * math.sin(t * 9)
		core.Size = Vector3.new(height, 2.4 * w * (1 - fade * 0.7), 2.4 * w * (1 - fade * 0.7))
		core.Transparency = 0.15 + 0.85 * fade
		glow.Transparency = 0.7 + 0.3 * fade
	end, function()
		putPart(core)
		putPart(glow)
	end)
end

-- Gold coins arcing out of a dead champion (pooled crumbs with more lift).
local function coinFountain(x: number, z: number, n: number)
	for _ = 1, n do
		if #crumbs >= CAP.crumbs then
			return
		end
		local p = getPart(Enum.PartType.Cylinder, Vector3.new(0.18, 0.75, 0.75), COLORS.cheese, 0, true)
		local a = math.random() * math.pi * 2
		local sp = 4 + math.random() * 9
		table.insert(crumbs, {
			part = p,
			x = x,
			y = 2,
			z = z,
			vx = math.cos(a) * sp,
			vy = 22 + math.random() * 14,
			vz = math.sin(a) * sp,
			t = 0,
			life = 1.3 + math.random() * 0.5,
			spin = (math.random() - 0.5) * 30,
		})
	end
end

local function onChamp(ev: any)
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local id = tonumber(ev.id)
	local phase = tostring(ev.phase or "spawn")
	local color = champColor(ev.champId)
	local h = horde()
	local at = Vector3.new(x, 2, z)
	if phase == "spawn" then
		lightPillar(x, z, color, if LOW then 2.5 else 4, 220)
		Particles.burst("implode", at + Vector3.new(0, 2, 0), 2, color)
		Particles.burst("boomShock", at, 1, color)
		Particles.burstDir("pillar", Vector3.new(x, 1, z), Vector3.yAxis, 24, color)
		expandingDisc(x, z, 16, color, 0.9, 0.2)
		expandingDisc(x, z, 9, COLORS.white, 0.5, 0.3)
		shake(x, z, 1)
		local def = champDef(ev.champId)
		showNumber(x, z, "👑 " .. Defs.name(def, ev.champId), color, true)
	elseif phase == "enrage" then
		if h and h.enrage then
			h.enrage(id, true)
		end
		Particles.burst("boomShock", at, 1, COLORS.danger)
		Particles.burst("flame", at, 10, COLORS.danger)
		expandingDisc(x, z, 12, COLORS.danger, 0.5, 0.25)
		shake(x, z, 0.8)
		showNumber(x, z, "ENRAGED!", COLORS.danger, true)
	elseif phase == "dead" then
		if h and h.kill then
			h.kill(id)
		end
		if ev.escaped == true then
			Particles.burst("poof", at, 10)
			Particles.burst("implode", at, 1, color)
			return
		end
		Particles.burst("boomCore", at, 5, color)
		Particles.burst("boomShock", at, 1, COLORS.cheese)
		Particles.burst("boomSmoke", at, 6)
		Particles.burstDir("coins", Vector3.new(x, 2, z), Vector3.yAxis, 30)
		Particles.burst("glint", at + Vector3.new(0, 2, 0), 24, COLORS.cheese)
		coinFountain(x, z, if LOW then 8 else 20)
		spawnCrumbs(x, z, if LOW then 4 else 10)
		expandingBall(x, 2, z, 7, color, 0.4, 0.3)
		expandingDisc(x, z, 14, COLORS.cheese, 0.6, 0.25)
		lightPillar(x, z, COLORS.cheese, 1.6, 60)
		shake(x, z, 1.4)
	end
end

----------------------------------------------------------------------
-- v3 champion abilities: rally aura, hostile chain lightning beams
----------------------------------------------------------------------

local RALLY_GOLD = Color3.fromRGB(255, 190, 60)

-- Captain Whiskers' rally {t = "rally", id, x, z, r, dur, n}: red-gold ring
-- pulses, then for `dur` a pulsing rim and a small aura disc under each
-- rallied mouse (HordeRenderer.miceWithin, capped; discs follow the mice).
local function onRally(ev: any)
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local r = math.clamp(num(ev.r, 26), 2, 80)
	local dur = math.clamp(num(ev.dur, 8), 0.5, 15)
	expandingDisc(x, z, r, COLORS.danger, 0.6, 0.25)
	expandingDisc(x, z, r * 0.7, RALLY_GOLD, 0.8, 0.3)
	Particles.burst("boomShock", Vector3.new(x, 1.5, z), 1, RALLY_GOLD)
	Particles.burst("flame", Vector3.new(x, 1, z), 8, COLORS.danger)
	shake(x, z, 0.5)
	local n = tonumber(ev.n)
	showNumber(
		x,
		z,
		if n and n > 0 then "RALLY! ×" .. tostring(math.floor(n)) else "RALLY!",
		RALLY_GOLD,
		true
	)
	local h = horde()
	local ids: { number } = if h and h.miceWithin then h.miceWithin(x, z, r, if LOW then 8 else 18) else {}
	local rim = getPart(Enum.PartType.Cylinder, Vector3.new(0.12, 2 * r, 2 * r), COLORS.danger, 0.7, true)
	rim.CFrame = discCFrame(x, z, GROUND_Y + 0.04)
	local discs: { BasePart } = {}
	for i = 1, #ids do
		discs[i] = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 3.2, 3.2), RALLY_GOLD, 0.45, true)
	end
	timed(dur, "hostile", function(t)
		local pulse = 0.5 + 0.5 * math.sin(t * 6)
		local fade = math.clamp((dur - t) / 0.4, 0, 1)
		rim.Color = COLORS.danger:Lerp(RALLY_GOLD, pulse)
		rim.Transparency = 1 - (0.15 + 0.15 * pulse) * fade
		for i, id in ids do
			local d = discs[i]
			local mx, mz = nil, nil
			if h and h.position then
				mx, mz = h.position(id)
			end
			if mx and mz then
				d.CFrame = discCFrame(mx, mz, GROUND_Y + 0.1)
				d.Transparency = 1 - (0.35 + 0.25 * pulse) * fade
			else
				d.CFrame = PARK
			end
		end
	end, function()
		putPart(rim)
		for _, d in discs do
			putPart(d)
		end
	end)
end

-- Pooled Beams (two Attachments on Terrain) for hostile chain lightning.
type BeamFx = { a0: Attachment, a1: Attachment, beam: Beam }
local beamFree: { BeamFx } = {}
local beamLive = 0
local BEAM_CAP = if LOW then 8 else 24

local function getBeam(color: Color3): BeamFx?
	if beamLive >= BEAM_CAP then
		return nil
	end
	local b = table.remove(beamFree)
	if not b then
		local a0 = Instance.new("Attachment")
		a0.Name = "FxBeam0"
		a0.Parent = workspace.Terrain
		local a1 = Instance.new("Attachment")
		a1.Name = "FxBeam1"
		a1.Parent = workspace.Terrain
		local beam = Instance.new("Beam")
		beam.Attachment0 = a0
		beam.Attachment1 = a1
		beam.FaceCamera = true
		beam.LightEmission = 1
		beam.LightInfluence = 0
		beam.Segments = 8
		beam.Width0 = 0.9
		beam.Width1 = 0.6
		beam.Enabled = false
		beam.Parent = a0
		b = { a0 = a0, a1 = a1, beam = beam }
	end
	local bf = b :: BeamFx
	bf.beam.Color = ColorSequence.new(color, COLORS.white)
	bf.beam.Transparency = NumberSequence.new(0)
	bf.beam.Enabled = true
	beamLive += 1
	return bf
end

local function putBeam(b: BeamFx)
	b.beam.Enabled = false
	beamLive -= 1
	table.insert(beamFree, b)
end

-- {t = "chain", x1, z1, x2, z2, src, hostile = true}: a red jittering arc.
local function hostileChain(ev: any)
	local a = Vector3.new(num(ev.x1, 0), PROJ_Y, num(ev.z1, 0))
	local b = Vector3.new(num(ev.x2, 0), PROJ_Y, num(ev.z2, 0))
	if (b - a).Magnitude < 0.1 then
		return
	end
	Particles.burst("spark", b, 6, COLORS.danger)
	local bf = getBeam(COLORS.danger)
	if not bf then
		return
	end
	bf.a0.WorldPosition = a
	bf.a1.WorldPosition = b
	local life = 0.35
	local t = 0
	local jitter = 0
	local function kill()
		putBeam(bf)
	end
	addEffect({
		tag = "hostile",
		update = function(dt)
			t += dt
			if t >= life then
				kill()
				return false
			end
			jitter -= dt
			if jitter <= 0 then
				jitter = 0.05
				bf.beam.CurveSize0 = (math.random() - 0.5) * 6
				bf.beam.CurveSize1 = (math.random() - 0.5) * 6
			end
			bf.beam.Transparency = NumberSequence.new(t / life)
			return true
		end,
		kill = kill,
	})
end

----------------------------------------------------------------------
-- Iteration 6 (team Abilities): the advanced ability kinds (Fx t = "ability"):
--   chain     {x, z, pts = {{x, z}...}}   an arcing bolt along the path
--   vortex    {x, z, r, dur}               a swirling ring that pulls inward
--   leap      {fromX, fromZ, x, z, r, dur} an arc trail, then
--   leap_land {x, z, r}                    the landing slam
--   mark      {x, z, r, dur, n}            target sigils on the fuse, then
--   mark_pop  {x, z, r}                    they pop
-- `ascended = true` (the Ascension-node signatures): gold, bigger, more.
-- The Effects setting: "off" keeps only the generic cast disc, "reduced" trims.
-- Kept in the V4 table: this chunk is at Luau's 200-local limit.
----------------------------------------------------------------------
V4.ASC_GOLD = Color3.fromRGB(255, 214, 92)
V4.ADV_COLOR = {
	chain = Color3.fromRGB(150, 210, 255),
	vortex = Color3.fromRGB(180, 140, 255),
	leap = Color3.fromRGB(235, 205, 150),
	leap_land = Color3.fromRGB(235, 205, 150),
	mark = Color3.fromRGB(255, 120, 90),
	mark_pop = Color3.fromRGB(255, 120, 90),
}

-- One jittering arc a -> b after `delay` s (a pooled Beam).
V4.arc = function(a: Vector3, b: Vector3, color: Color3, life: number, delay: number, width: number)
	local t = -delay
	local bf: BeamFx? = nil
	local jitter = 0
	local function kill()
		if bf then
			putBeam(bf)
			bf = nil
		end
	end
	addEffect({
		update = function(dt)
			t += dt
			if t < 0 then
				return true
			end
			if not bf then
				bf = getBeam(color)
				if not bf then
					return false
				end
				bf.a0.WorldPosition = a
				bf.a1.WorldPosition = b
				bf.beam.Width0, bf.beam.Width1 = width, width * 0.7
				Particles.burst("spark", b, if LOW then 3 else 6, color)
			end
			local cur = bf :: BeamFx
			if t >= life then
				kill()
				return false
			end
			jitter -= dt
			if jitter <= 0 then
				jitter = 0.04
				cur.beam.CurveSize0 = (math.random() - 0.5) * 5
				cur.beam.CurveSize1 = (math.random() - 0.5) * 5
			end
			cur.beam.Transparency = NumberSequence.new(t / life)
			return true
		end,
		kill = kill,
	})
end

V4.advFx = function(kind: string, x: number, z: number, r: number, ev: any)
	local mode = State.gfx().fx
	if mode == "off" then
		return
	end
	local reduced = LOW or mode == "reduced"
	local asc = ev.ascended == true
	local color = if asc then V4.ASC_GOLD else (V4.ADV_COLOR[kind] or COLORS.cheese)
	local y = V4.gy(x, z)
	local at = Vector3.new(x, y + 1, z)
	if kind == "chain" then
		local prev = Vector3.new(x, y + PROJ_Y, z)
		local pts = if type(ev.pts) == "table" then ev.pts else {}
		for i, pt in pts do
			if i > 12 then
				break
			end
			local px, pz = num(pt.x or pt[1], x), num(pt.z or pt[2], z)
			local nxt = Vector3.new(px, V4.gy(px, pz) + PROJ_Y, pz)
			V4.arc(prev, nxt, color, if asc then 0.45 else 0.3, (i - 1) * 0.05, if asc then 1.4 else 0.9)
			if asc and not reduced then
				V4.arc(prev, nxt, COLORS.white, 0.25, (i - 1) * 0.05 + 0.03, 0.5)
			end
			prev = nxt
		end
		Particles.burst("spark", at, if reduced then 4 else 10, color)
	elseif kind == "vortex" then
		local dur = math.clamp(num(ev.dur, 3), 0.3, 8)
		local rr = math.max(2, r)
		local n = if reduced then 6 else (if asc then 16 else 10)
		local parts = {}
		for i = 1, n do
			parts[i] = getPart(Enum.PartType.Block, Vector3.new(0.5, 0.25, 1.6), color, 0.35, true)
		end
		local ring = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, rr * 2, rr * 2), color, 0.8, true)
		local puff = 0
		timed(dur, nil, function(t, dt)
			local fade = math.clamp((dur - t) / 0.3, 0, 1) * math.clamp(t / 0.2, 0, 1)
			ring.CFrame = CFrame.new(x, y + 0.08, z) * CFrame.Angles(0, 0, math.pi / 2)
			ring.Transparency = 1 - 0.2 * fade
			for i, p in parts do
				local a = t * (if asc then 5 else 3.5) + i / n * math.pi * 2
				-- each blade spirals inward, then starts over at the rim
				local k = ((t * 0.8 + i / n) % 1)
				local rad = rr * (1 - 0.75 * k)
				p.CFrame = CFrame.new(x + math.cos(a) * rad, y + 0.6 + k * 1.5, z + math.sin(a) * rad)
					* CFrame.Angles(0, -a, 0.3)
				p.Transparency = 1 - 0.65 * fade * (1 - k * 0.6)
			end
			puff -= dt
			if puff <= 0 and not reduced then
				puff = 0.25
				local a = math.random() * math.pi * 2
				Particles.burstDir(
					"gust",
					Vector3.new(x + math.cos(a) * rr, y + 1, z + math.sin(a) * rr),
					Vector3.new(-math.cos(a), 0.2, -math.sin(a)),
					2
				)
			end
		end, function()
			for _, p in parts do
				putPart(p)
			end
			putPart(ring)
		end)
		if asc then
			expandingBall(x, y + 1, z, rr * 0.5, color, 0.4, 0.4)
		end
	elseif kind == "leap" then
		local fx0, fz0 = num(ev.fromX, x), num(ev.fromZ, z)
		local dur = math.clamp(num(ev.dur, 0.5), 0.15, 2)
		local h = math.clamp(math.sqrt((x - fx0) ^ 2 + (z - fz0) ^ 2) * 0.35, 3, 12)
		local n = if reduced then 5 else 10
		local dots = {}
		for i = 1, n do
			dots[i] = getPart(Enum.PartType.Ball, Vector3.one * (if asc then 0.9 else 0.6), color, 1, true)
		end
		Particles.burst("boomSmoke", Vector3.new(fx0, V4.gy(fx0, fz0) + 0.5, fz0), if reduced then 2 else 4)
		timed(dur + 0.35, nil, function(t)
			local f = math.min(1, t / dur)
			for i, p in dots do
				local u = i / n
				if u <= f then
					local px, pz = fx0 + (x - fx0) * u, fz0 + (z - fz0) * u
					p.CFrame = CFrame.new(px, V4.gy(px, pz) + 1 + h * 4 * u * (1 - u), pz)
					p.Transparency = math.clamp(0.25 + (t - u * dur) * 2, 0.25, 1)
				end
			end
		end, function()
			for _, p in dots do
				putPart(p)
			end
		end)
	elseif kind == "leap_land" then
		local rr = math.max(3, r)
		expandingDisc(x, z, rr * 1.3, color, 0.45, 0.25)
		Particles.burst("boomSmoke", at, if reduced then 3 else 6)
		Particles.burst("boomShock", at, 1, color)
		shake(x, z, if asc then 1 else 0.6)
		if asc then
			expandingBall(x, y + 1, z, rr * 0.8, color, 0.35, 0.35)
			if not reduced then
				Particles.burst("glint", at + Vector3.new(0, 1, 0), 16, color)
			end
		end
	elseif kind == "mark" then
		local dur = math.clamp(num(ev.dur, 2), 0.3, 6)
		local n = math.clamp(math.floor(num(ev.n, 4)), 1, if reduced then 4 else 10)
		local rr = math.max(2, r)
		local sig = {}
		for i = 1, n do
			-- spread over the area (golden angle): the server's marks are on mice
			local a = i * 2.39996
			local d = rr * math.sqrt(i / (n + 1))
			local px, pz = x + math.cos(a) * d, z + math.sin(a) * d
			local p = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 2, 2), color, 0.4, true)
			sig[i] = { p = p, x = px, z = pz, y = V4.gy(px, pz) + 0.1 }
		end
		timed(dur, nil, function(t)
			local pulse = 0.5 + 0.5 * math.sin(t * (6 + 6 * t / dur))
			for _, m in sig do
				local d = 1.6 + 0.6 * pulse + (if asc then 0.6 else 0)
				m.p.Size = Vector3.new(0.1, d, d)
				m.p.CFrame = CFrame.new(m.x, m.y, m.z) * CFrame.Angles(0, 0, math.pi / 2)
				m.p.Transparency = 0.3 + 0.4 * (1 - pulse)
			end
		end, function()
			for _, m in sig do
				putPart(m.p)
			end
		end)
	elseif kind == "mark_pop" then
		local rr = math.max(2, r)
		Particles.burst("spark", at, if reduced then 6 else 14, color)
		expandingBall(x, y + 1, z, rr * 0.6, color, 0.25, 0.4)
		if asc then
			Particles.burst("boomShock", at, 1, color)
			shake(x, z, 0.4)
		end
	end
end

----------------------------------------------------------------------
-- Iteration 7 (team Client): the new classes' ability Fx (Combat/Weapons
-- iteration 7 block). Fx t = "ability" with kind:
--   lance_aim     {fromX, fromZ, x, z, r, dur}   laser sight (rivals see it too)
--   lance         {fromX, fromZ, x, z, r, burn?} the shot; burn = s of a burning line
--   tether        {target, x, z, r, dur, self?}  beam caster -> target until tether_end
--   tether_end    {target, reason}
--   tether_revive {target, x, z}                 the ascended link's revive
--   anchor        {x, z, r, dur}                 ground plate (r = dug-in weapon range)
--   anchor_end    {x, z}
-- plus t = "steady" {id, on}. Telegraphs (lance_aim, the anchor plate) show
-- whatever the Effects setting; "off" drops only the extra particles.
----------------------------------------------------------------------
V4.CLS7 = {
	lance = true,
	lance_aim = true,
	tether = true,
	tether_end = true,
	tether_revive = true,
	anchor = true,
	anchor_end = true,
}
V4.tethers = {} -- "caster:target" -> true while live
V4.anchors = {} -- caster id -> true while dug in

-- A flat glowing strip a -> b (world XZ) `w` wide at height `h`.
V4.strip = function(
	ax: number,
	az: number,
	bx: number,
	bz: number,
	w: number,
	h: number,
	color: Color3,
	alpha: number
): BasePart?
	local a = Vector3.new(ax, V4.gy(ax, az) + h, az)
	local b = Vector3.new(bx, V4.gy(bx, bz) + h, bz)
	local len = (b - a).Magnitude
	if len < 0.3 then
		return nil
	end
	local p = getPart(Enum.PartType.Block, Vector3.new(w, 0.15, len), color, alpha, true)
	p.CFrame = CFrame.lookAt(a, b) * CFrame.new(0, 0, -len / 2)
	return p
end

V4.heroPos = function(id: number?, fx: number, fz: number): Vector3
	local root = if id then characterRoot(id) else nil
	if root then
		return root.Position
	end
	return Vector3.new(fx, V4.gy(fx, fz) + 2, fz)
end

V4.cls7Fx = function(kind: string, x: number, z: number, r: number, ev: any)
	local mode = State.gfx().fx
	local extra = mode ~= "off"
	local reduced = LOW or mode == "reduced"
	local asc = ev.ascended == true
	local color = if asc then V4.ASC_GOLD else (ABILITY_COLORS[kind] or COLORS.cheese)
	local y = V4.gy(x, z)
	local at = Vector3.new(x, y + 1, z)
	local id = tonumber(ev.id)
	if kind == "lance_aim" then
		local fx0, fz0 = num(ev.fromX, x), num(ev.fromZ, z)
		local dur = math.clamp(num(ev.dur, 0.35), 0.1, 1.5)
		local p = V4.strip(fx0, fz0, x, z, 0.25, PROJ_Y - 1, color, 0.3)
		if p then
			local sight = p
			timed(dur, nil, function(t)
				sight.Transparency = 0.15 + 0.35 * (0.5 + 0.5 * math.sin(t * 40))
			end, function()
				putPart(sight)
			end)
		end
	elseif kind == "lance" then
		local fx0, fz0 = num(ev.fromX, x), num(ev.fromZ, z)
		local w = math.clamp(r * 0.8, 0.4, 5)
		local p = V4.strip(fx0, fz0, x, z, w, PROJ_Y - 1, color, 0.1)
		if p then
			local tracer = p
			timed(0.3, nil, function(t)
				tracer.Transparency = 0.1 + 0.9 * (t / 0.3)
			end, function()
				putPart(tracer)
			end)
		end
		if extra then
			Particles.burst("spark", at, if reduced then 5 else 12, color)
			Particles.burst("boomSmoke", Vector3.new(fx0, V4.gy(fx0, fz0) + 2, fz0), 2)
		end
		shake(fx0, fz0, if asc then 0.7 else 0.35)
		local burn = math.clamp(num(ev.burn, 0), 0, 8)
		if burn > 0 then
			local line =
				V4.strip(fx0, fz0, x, z, math.max(1.5, w * 1.5), 0.08, Color3.fromRGB(255, 130, 40), 0.45)
			if line then
				local fire = line
				local puff = 0
				timed(burn, nil, function(t, dt)
					fire.Transparency = 0.45 + 0.55 * math.clamp((t - burn + 0.4) / 0.4, 0, 1)
					puff -= dt
					if extra and not reduced and puff <= 0 then
						puff = 0.2
						local u = math.random()
						local px, pz = fx0 + (x - fx0) * u, fz0 + (z - fz0) * u
						Particles.burst("flame", Vector3.new(px, V4.gy(px, pz) + 0.5, pz), 2)
					end
				end, function()
					putPart(fire)
				end)
			end
		end
	elseif kind == "tether" then
		local target = tonumber(ev.target)
		local dur = math.clamp(num(ev.dur, 5), 0.2, 12)
		local key = tostring(id) .. ":" .. tostring(target)
		V4.tethers[key] = true
		local bf = getBeam(color)
		if bf then
			local beam = bf :: BeamFx
			beam.beam.Width0, beam.beam.Width1 = if asc then 1 else 0.6, if asc then 1 else 0.6
			local t, glow = 0, 0
			local function kill()
				putBeam(beam)
			end
			addEffect({
				update = function(dt)
					t += dt
					if t >= dur + 0.5 or V4.tethers[key] ~= true then
						kill()
						return false
					end
					local a = V4.heroPos(id, x, z)
					local b = if target and target ~= id
						then V4.heroPos(target, x, z)
						else a + Vector3.new(0, 3, 0)
					beam.a0.WorldPosition = a
					beam.a1.WorldPosition = b
					beam.beam.Transparency = NumberSequence.new(0.25 + 0.2 * math.sin(t * 8))
					glow -= dt
					if extra and not reduced and glow <= 0 then
						glow = 0.5
						Particles.burst("heal", b, 3, color)
					end
					return true
				end,
				kill = kill,
			})
		end
	elseif kind == "tether_end" then
		local key = tostring(id) .. ":" .. tostring(tonumber(ev.target))
		V4.tethers[key] = nil
		if ev.reason == "broken" then
			local tr = tonumber(ev.target)
			local p = V4.heroPos(tr, x, z)
			Particles.burst("spark", p, 6, color)
		end
	elseif kind == "tether_revive" then
		expandingDisc(x, z, 7, color, 0.6, 0.2)
		expandingBall(x, y + 1, z, 3, color, 0.4, 0.4)
		if extra then
			Particles.burst("heal", at + Vector3.new(0, 1, 0), if reduced then 8 else 18, color)
		end
		showNumber(x, z, "Lifeline!", color, true)
	elseif kind == "anchor" then
		local dur = math.clamp(num(ev.dur, 8), 0.3, 20)
		local cid = id or 0
		V4.anchors[cid] = true
		local plate = getPart(Enum.PartType.Cylinder, Vector3.new(0.3, 6, 6), color, 0.25, false)
		plate.CFrame = CFrame.new(x, y + 0.15, z) * CFrame.Angles(0, 0, math.pi / 2)
		local rr = math.max(4, r)
		local ring = getPart(Enum.PartType.Cylinder, Vector3.new(0.08, rr * 2, rr * 2), color, 0.88, true)
		ring.CFrame = CFrame.new(x, y + 0.06, z) * CFrame.Angles(0, 0, math.pi / 2)
		Particles.burst("boomSmoke", at, if reduced then 2 else 5)
		shake(x, z, 0.4)
		local t = 0
		local function kill()
			putPart(plate)
			putPart(ring)
		end
		addEffect({
			update = function(dt)
				t += dt
				if t >= dur + 0.3 or V4.anchors[cid] ~= true then
					kill()
					return false
				end
				ring.Transparency = 0.82 + 0.08 * math.sin(t * 3)
				return true
			end,
			kill = kill,
		})
	elseif kind == "anchor_end" then
		V4.anchors[id or 0] = nil
		if extra then
			Particles.burst("boomSmoke", at, 3)
		end
	end
end

-- iteration 8 (team Gameplay): an Epic boss (Fx boss `epic = true`; Config/Bosses
-- EPIC.color): a violet pillar on arrival, then a pulsing violet ring that follows
-- the boss (HordeRenderer.position) until it is gone. The model tint itself is
-- HordeRenderer's (snapshot flag bit 0 on a boss).
V4.epicAura = function(id: number?, x: number, z: number)
	local def = Defs.module("Bosses")
	local c = if type(def) == "table" and type(def.EPIC) == "table" then def.EPIC.color else nil
	local color = if type(c) == "table"
		then Color3.fromRGB(c[1] or 200, c[2] or 90, c[3] or 255)
		else Color3.fromRGB(200, 90, 255)
	column(x, z, 5, 30, color, 1.2, 0.4)
	Particles.burst("glint", Vector3.new(x, V4.gy(x, z) + 3, z), if LOW then 10 else 24, color)
	local ring = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 16, 16), color, 0.6, true)
	local t = 0
	local cx, cz = x, z
	local function kill()
		putPart(ring)
	end
	addEffect({
		update = function(dt)
			t += dt
			local h = horde()
			if id and h and h.position then
				local px, pz = h.position(id)
				if px == nil or pz == nil then
					if t > 3 then
						kill()
						return false
					end
				else
					cx, cz = px, pz
				end
			elseif t > 20 then
				kill()
				return false
			end
			local pulse = 0.5 + 0.5 * math.sin(t * 3)
			local d = 14 + 2 * pulse
			ring.Size = Vector3.new(0.1, d, d)
			ring.CFrame = CFrame.new(cx, V4.gy(cx, cz) + 0.08, cz) * CFrame.Angles(0, 0, math.pi / 2)
			ring.Transparency = 0.55 + 0.25 * pulse
			return true
		end,
		kill = kill,
	})
end

-- ===== (iteration 9, team Client) Ele-Phantom cloak + Herd Formation =====
-- Controllers/SquadFx (lazy; false = missing). Cloak kinds carry no x/z: the
-- ability handler draws them at the caster (V4.CLOAK skips the generic disc).
V4.CLOAK = { cloak = true, cloak_end = true, cloak_refused = true }
V4.squadMod = nil
V4.squad = function(): any
	if V4.squadMod == nil then
		local inst = script.Parent:FindFirstChild("SquadFx")
		local ok, mod = pcall(require, inst :: any)
		V4.squadMod = if inst and ok and type(mod) == "table" then mod else false
		if V4.squadMod then
			V4.squadMod.setup({
				particles = Particles,
				text = showNumber,
				disc = expandingDisc,
				rootOf = characterRoot,
				gy = V4.gy,
				low = LOW,
			})
		end
	end
	return V4.squadMod or nil
end
-- ===== end iteration 9 =====

-- t = "steady" {id, on}: a short glint on the hero when Steady Trunk turns on.
V4.steady = function(ev: any)
	if ev.on ~= true then
		return
	end
	local id = tonumber(ev.id)
	local root = if id then characterRoot(id) else nil
	if root then
		Particles.burst(
			"glint",
			root.Position + Vector3.new(0, 2, 0),
			if LOW then 4 else 8,
			Color3.fromRGB(255, 120, 100)
		)
		if id == State.localUserId() then
			showNumber(root.Position.X, root.Position.Z, "Steady", Color3.fromRGB(255, 160, 140), false)
		end
	end
end

----------------------------------------------------------------------
-- Sprint dust (v3: `Sprinting` attribute on characters and bot models)
----------------------------------------------------------------------

type SprintTrail = { loop: any, root: BasePart, drop: number }
local sprintTrails: { [Instance]: SprintTrail } = {}
local sprintAcc = 0
local SPRINT_CAP = if LOW then 4 else 12

local function updateSprint(dt: number)
	for _, st in sprintTrails do
		if st.root.Parent then
			st.loop.move(CFrame.new(st.root.Position - Vector3.new(0, st.drop, 0)))
		end
	end
	sprintAcc += dt
	if sprintAcc < 0.1 then
		return
	end
	sprintAcc = 0
	-- (iteration 9 QC) no sprint dust on hidden cloaked rivals (required here: the chunk
	-- is at the 200-local limit; require is cached)
	local SquadFx = require(script.Parent.SquadFx)
	local live: { [Instance]: boolean } = {}
	for _, plr in Players:GetPlayers() do
		local c = plr.Character
		if c and c:GetAttribute("Sprinting") == true and not SquadFx.hiddenRival(c) then
			live[c] = true
		end
	end
	local bots = workspace:FindFirstChild("Bots")
	if bots then
		for _, m in bots:GetChildren() do
			if m:GetAttribute("Sprinting") == true and not SquadFx.hiddenRival(m) then
				live[m] = true
			end
		end
	end
	local count = 0
	for m, st in sprintTrails do
		if not live[m] or not m.Parent or not st.root.Parent then
			st.loop.stop()
			sprintTrails[m] = nil
		else
			count += 1
		end
	end
	for m in live do
		if count >= SPRINT_CAP then
			break
		end
		if not sprintTrails[m] then
			local root = modelRoot(m)
			if root then
				local loop = Particles.loop("sprintDust")
				if loop then
					local hum = m:FindFirstChildOfClass("Humanoid")
					local drop = root.Size.Y / 2 + (if hum then hum.HipHeight else 2) - 0.2
					sprintTrails[m] = { loop = loop, root = root, drop = drop }
					count += 1
				end
			end
		end
	end
end

local function clearSprint()
	for m, st in sprintTrails do
		st.loop.stop()
		sprintTrails[m] = nil
	end
end

----------------------------------------------------------------------
-- Event dispatch
----------------------------------------------------------------------

----------------------------------------------------------------------
-- Points of interest + portal (Team G2)
----------------------------------------------------------------------

local PoiDefs: any = nil
do
	local ok, mod = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Pois"))
	end)
	if ok then
		PoiDefs = mod
	end
end

local function poiDef(kind: any): any
	if PoiDefs and type(PoiDefs.get) == "function" then
		return PoiDefs.get(tostring(kind))
	end
	return nil
end

local function rgbColor(t: any, fallback: Color3): Color3
	if type(t) == "table" and tonumber(t[1]) and tonumber(t[2]) and tonumber(t[3]) then
		return Color3.fromRGB(
			math.clamp(tonumber(t[1]) :: number, 0, 255),
			math.clamp(tonumber(t[2]) :: number, 0, 255),
			math.clamp(tonumber(t[3]) :: number, 0, 255)
		)
	end
	return fallback
end

type PoiMark = {
	kind: string,
	x: number,
	z: number,
	r: number,
	color: Color3,
	state: string,
	active: boolean,
	p: number, -- server progress 0..1
	shown: number, -- eased progress drawn
	ring: BasePart,
	fill: BasePart,
	dirty: boolean,
}
local poiMarks: { [number]: PoiMark } = {}
local poiCount = 0
local GREY = Color3.fromRGB(150, 150, 150)

local function removePoiMark(id: number)
	local m = poiMarks[id]
	if m then
		poiMarks[id] = nil
		poiCount -= 1
		putPart(m.ring)
		putPart(m.fill)
	end
end

local function clearPoiMarks()
	for id in poiMarks do
		removePoiMark(id)
	end
end

local function drawPoiMark(m: PoiMark)
	local done = m.state == "done"
	local d = math.max(0.2, m.r * 2)
	m.ring.Size = Vector3.new(0.1, d, d)
	m.ring.CFrame = discCFrame(m.x, m.z, GROUND_Y + 0.02)
	m.ring.Color = if done then GREY else m.color
	m.ring.Transparency = if done then 0.93 elseif not m.active then 0.88 else 0.7
	local fd = math.max(0.1, d * math.clamp(m.shown, 0, 1))
	m.fill.Size = Vector3.new(0.12, fd, fd)
	m.fill.CFrame = discCFrame(m.x, m.z, GROUND_Y + 0.04)
	m.fill.Color = m.color
	m.fill.Transparency = if done or m.shown <= 0.01 or not m.active then 1 else 0.45
	m.dirty = false
end

local function onPoi(ev: any)
	local id = tonumber(ev.id)
	if not id then
		return
	end
	local m = poiMarks[id]
	local def = poiDef(ev.kind)
	if not m then
		if poiCount >= CAP.pois then
			return
		end
		local color = if def then rgbColor(def.color, COLORS.cheese) else COLORS.cheese
		m = {
			kind = tostring(ev.kind),
			x = num(ev.x, 0),
			z = num(ev.z, 0),
			r = math.clamp(num(ev.r, 6), 1, 40),
			color = color,
			state = "idle",
			active = false,
			p = 0,
			shown = 0,
			ring = getPart(Enum.PartType.Cylinder, Vector3.new(0.1, 1, 1), color, 0.7, true),
			fill = getPart(Enum.PartType.Cylinder, Vector3.new(0.12, 0.1, 0.1), color, 1, true),
			dirty = true,
		}
		poiMarks[id] = m
		poiCount += 1
	end
	local pm = m :: PoiMark
	if ev.kind ~= nil and tostring(ev.kind) ~= pm.kind then
		-- a new stage reuses ids: start this mark over
		removePoiMark(id)
		onPoi(ev)
		return
	end
	pm.x, pm.z = num(ev.x, pm.x), num(ev.z, pm.z)
	pm.state = if type(ev.state) == "string" then ev.state else pm.state
	pm.active = ev.active == true
	if tonumber(ev.p) then
		pm.p = math.clamp(tonumber(ev.p) :: number, 0, 1)
	end
	pm.dirty = true
end

local function onPoiProgress(ev: any)
	local m = poiMarks[tonumber(ev.id) or -1]
	if m then
		m.p = math.clamp(num(ev.p, 0), 0, 1)
		m.dirty = true
	end
end

local function onPoiDone(ev: any)
	local id = tonumber(ev.id)
	local def = poiDef(ev.kind)
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local color = if def then rgbColor(def.color, COLORS.cheese) else COLORS.cheese
	local r = if def then def.radius else 6
	local m = if id then poiMarks[id] else nil
	if m then
		m.state, m.p, m.dirty = "done", 1, true
	end
	expandingDisc(x, z, r * 1.6, color, 0.6, 0.25)
	expandingBall(x, 2, z, r * 0.6, color, 0.45, 0.4)
	local text = if def then def.name else "!"
	local reward = if def then def.reward else nil
	if reward == "cheese" and tonumber(ev.cheese) then
		text = string.format("+%d 🧀", tonumber(ev.cheese) :: number)
	elseif ev.chest == true then
		text = "Chest! Free upgrade!"
	elseif reward == "crumbs" then
		text = "Crumbs!"
	elseif reward == "epic_pick" then
		text = "EPIC pick!"
	elseif reward == "revive" then
		text = "The Herd returns!"
	end
	showNumber(x, z, text, color, true)
	shake(x, z, 0.4)
end

local function onTrap(ev: any)
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local r = math.max(1, num(ev.r, 3))
	expandingDisc(x, z, r * 1.3, COLORS.brown, 0.3, 0.2)
	expandingBall(x, 0.8, z, r * 0.5, COLORS.cream, 0.2, 0.5)
	shake(x, z, 0.35)
end

local function updatePoiMarks(dt: number)
	for _, m in poiMarks do
		local target = if m.state == "done" then 1 else m.p
		if math.abs(m.shown - target) > 0.002 then
			m.shown += (target - m.shown) * math.min(1, dt * 10)
			m.dirty = true
		end
		if m.dirty then
			drawPoiMark(m)
		end
	end
end

-- Portal ------------------------------------------------------------------------

type Portal = { x: number, z: number, color: Color3, motes: { BasePart }, t: number, pull: number }
local portalFx: Portal? = nil

local function removePortal()
	local pf = portalFx
	if pf then
		portalFx = nil
		for _, p in pf.motes do
			putPart(p)
		end
	end
end

local function ensurePortal(x: number, z: number, color: Color3): Portal
	local pf = portalFx
	if pf and (pf.x - x) ^ 2 + (pf.z - z) ^ 2 < 1 then
		pf.color = color
		for _, p in pf.motes do
			p.Color = color
		end
		return pf
	end
	removePortal()
	local motes = {}
	for _ = 1, CAP.portalMotes do
		table.insert(motes, getPart(Enum.PartType.Ball, Vector3.one * 0.7, color, 0.15, true))
	end
	local np: Portal = { x = x, z = z, color = color, motes = motes, t = 0, pull = 0 }
	portalFx = np
	expandingDisc(x, z, 9, color, 0.7, 0.2)
	return np
end

local function updatePortal(dt: number)
	local pf = portalFx
	if not pf then
		return
	end
	pf.t += dt
	local spin = if pf.pull > 0 then 7 else 2.2
	local n = #pf.motes
	for i, p in pf.motes do
		local a = pf.t * spin + (i - 1) / n * math.pi * 2
		local rr = 5.2 + math.sin(pf.t * 3 + i) * 0.6
		local y = 1.2 + ((pf.t * 1.5 + i / n) % 1) * 6
		p.CFrame = CFrame.new(pf.x + math.cos(a) * rr, y, pf.z + math.sin(a) * rr)
	end
end

-- Screen fade for the pull (black, held until the next arena's Waves phase).
local fadeGui: ScreenGui? = nil
local fadeFrame: Frame? = nil
local fade = { state = "none", t = 0, released = false }
local FADE_IN = 1.2
local FADE_HOLD_MAX = 6
local FADE_OUT = 0.6

local function getFade(): Frame?
	if fadeFrame and fadeFrame.Parent then
		return fadeFrame
	end
	local lp = Players.LocalPlayer
	local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local g = Instance.new("ScreenGui")
	g.Name = "TrunkfallPortalFade"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.DisplayOrder = 12 -- above the HUD (10), below touch controls, upgrades, votes and toasts
	g.Parent = pg
	local f = Instance.new("Frame")
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundColor3 = Color3.new(0, 0, 0)
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Parent = g
	fadeGui, fadeFrame = g, f
	return f
end

local function releaseFade()
	if fade.state == "in" or fade.state == "hold" then
		fade.released = true
	end
end

local function updateFade(dt: number)
	if fade.state == "none" then
		return
	end
	local f = getFade()
	fade.t += dt
	if fade.state == "in" then
		if f then
			f.BackgroundTransparency = 1 - math.min(fade.t / FADE_IN, 1)
		end
		if fade.t >= FADE_IN + 0.3 then
			fade.state, fade.t = "hold", 0
		end
	elseif fade.state == "hold" then
		if f then
			f.BackgroundTransparency = 0
		end
		if fade.released or fade.t >= FADE_HOLD_MAX then
			fade.state, fade.t = "out", 0
		end
	elseif fade.state == "out" then
		local k = math.min(fade.t / FADE_OUT, 1)
		if f then
			f.BackgroundTransparency = k
		end
		if k >= 1 then
			fade.state, fade.t, fade.released = "none", 0, false
		end
	end
end

-- Motes spiral from a ring around your hero into it while the screen fades.
local function pullSwirl(color: Color3)
	local root = characterRoot(Players.LocalPlayer and Players.LocalPlayer.UserId or 0)
	if not root then
		return
	end
	local motes: { BasePart } = {}
	for _ = 1, CAP.pullMotes do
		table.insert(motes, getPart(Enum.PartType.Ball, Vector3.one * 0.6, color, 0.1, true))
	end
	local life = 1.5
	timed(life, nil, function(t)
		local pos = root.Position
		local f = t / life
		for i, p in motes do
			local a = f * 10 + (i - 1) / #motes * math.pi * 2
			local rr = 7 * (1 - f) + 0.3
			p.CFrame = CFrame.new(pos.X + math.cos(a) * rr, pos.Y - 1 + f * 3, pos.Z + math.sin(a) * rr)
			p.Transparency = 0.1 + 0.8 * f
		end
	end, function()
		for _, p in motes do
			putPart(p)
		end
	end)
end

-- Per-viewer Rind Gate tint (QC-B V2-m4): the server keeps the shared gate
-- neutral gold during the extraction window; this client tints it (motes and
-- the gate's "Tint" parts, a local-only write) from ITS squad's choice: your
-- own pick, else your squad's leading vote. Rivals never see it.
local EXTRACT_TINT: { [string]: Color3 } = {
	Extract = Color3.fromRGB(255, 204, 51),
	Stay = Color3.fromRGB(110, 220, 110),
	DoubleOrNothing = Color3.fromRGB(235, 60, 50),
}

function FxController.squadPortalColor(e: any): Color3?
	if type(e) ~= "table" or e.closed then
		return nil
	end
	local pick = e.myPick or e.yourChoice
	if pick == nil and type(e.votes) == "table" then
		local best = 0
		for k, n in e.votes do
			local v = tonumber(n) or 0
			if v > best and EXTRACT_TINT[tostring(k)] then
				best, pick = v, tostring(k)
			end
		end
	end
	return if pick then EXTRACT_TINT[tostring(pick)] else nil
end

local function tintGateLocally(color: Color3)
	local arena = workspace:FindFirstChild("Arena")
	local gate = arena and arena:FindFirstChild("RindGate") or workspace:FindFirstChild("RindGate")
	if not gate then
		return
	end
	for _, d in gate:GetDescendants() do
		if d:GetAttribute("Tint") then
			if d:IsA("BasePart") or d:IsA("PointLight") then
				(d :: any).Color = color
			elseif d:IsA("ParticleEmitter") then
				d.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
			end
		end
	end
end

local function applySquadPortalTint()
	local pf = portalFx
	local color = FxController.squadPortalColor(State.get("extract"))
	if not pf or not color or pf.pull > 0 then
		return
	end
	pf.color = color
	for _, p in pf.motes do
		p.Color = color
	end
	tintGateLocally(color)
end

local function onPortal(ev: any)
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local color = rgbColor(ev.color, COLORS.cheese)
	if ev.phase == "close" then
		removePortal()
		return
	end
	local pf = ensurePortal(x, z, color)
	if ev.phase == "open" then
		applySquadPortalTint()
	end
	if ev.phase == "pull" then
		pf.pull = 1
		pullSwirl(color)
		Particles.burst("implode", Vector3.new(x, 2.5, z), 2, color)
		Particles.burst("glint", Vector3.new(x, 2, z), 16, color)
		fade.state, fade.t, fade.released = "in", 0, false
		shake(x, z, 0.8)
		State.toast:Fire("🌀 Through the Rind Gate!", "info")
	end
end

-- STYLE.md rarity colours.
local RARITY_COLORS: { [string]: Color3 } = {
	common = Color3.fromRGB(184, 184, 184),
	Common = Color3.fromRGB(184, 184, 184),
	rare = Color3.fromRGB(78, 168, 255),
	Rare = Color3.fromRGB(78, 168, 255),
	epic = Color3.fromRGB(179, 107, 255),
	Epic = Color3.fromRGB(179, 107, 255),
	legendary = Color3.fromRGB(255, 154, 46),
	Legendary = Color3.fromRGB(255, 154, 46),
}

local SquadsMod: any = nil
do
	local ok, mod = pcall(function()
		local util = ReplicatedStorage:WaitForChild("Shared"):FindFirstChild("Util")
		local inst = util and util:FindFirstChild("Squads")
		return if inst and inst:IsA("ModuleScript") then require(inst) :: any else nil
	end)
	SquadsMod = if ok then mod else nil
end

local function squadColor(squad: number?): Color3?
	if squad and SquadsMod and type(SquadsMod.get) == "function" then
		local s = SquadsMod.get(squad)
		if s and type(s.color) == "table" then
			return Color3.fromRGB(s.color[1] or 255, s.color[2] or 255, s.color[3] or 255)
		end
	end
	return nil
end

-- Squad Highlights (GDD-v2 §6): enemy-squad heroes and bots get an outline in
-- their squad colour; your own squad never does. Uses the server's
-- "SquadHighlight" (HeroDecor / BotModel) or a local one; refreshed 4x a second.
local HL_NAME = "SquadHighlight"
local hlAcc = 0
local function squadOfModel(m: Instance, userId: number?): number?
	local a = m:GetAttribute("Squad")
	if type(a) == "number" then
		return a
	end
	if userId and type(State.squadOf) == "function" then
		local ok, sq = pcall(State.squadOf, userId)
		if ok and type(sq) == "number" then
			return sq
		end
	end
	return nil
end

-- Downed heroes get a dim, flickering outline; spawn-protected ones a soft white
-- fill (attributes "Downed" / "Protected" set by CombatService / BotService).
local function setHighlight(m: Instance, squad: number?, mine: number?)
	local h = m:FindFirstChild(HL_NAME)
	-- iteration 9: a cloaked rival gets no outline (Controllers/SquadFx draws its shimmer)
	local enemy = squad ~= nil and mine ~= nil and squad ~= mine and m:GetAttribute("Cloaked") ~= true
	if not enemy then
		if h and h:IsA("Highlight") then
			h.Enabled = false
		end
		return
	end
	if not h then
		local nh = Instance.new("Highlight")
		nh.Name = HL_NAME
		nh.DepthMode = Enum.HighlightDepthMode.Occluded
		nh.FillTransparency = 0.85
		nh.OutlineTransparency = 0.1
		nh.Adornee = m
		nh.Parent = m
		h = nh
	end
	if h and h:IsA("Highlight") then
		local c = squadColor(squad) or COLORS.danger
		local downed = m:GetAttribute("Downed") == true
		local protected = m:GetAttribute("Protected") == true
		h.OutlineColor = c
		h.FillColor = if protected then Color3.new(1, 1, 1) else c
		h.FillTransparency = if protected then 0.6 elseif downed then 0.95 else 0.85
		h.OutlineTransparency = if downed
			then (if math.floor(os.clock() * 4) % 2 == 0 then 0.35 else 0.7)
			else 0.1
		h.Enabled = true
	end
end

local function updateHighlights(dt: number)
	hlAcc += dt
	if hlAcc < 0.25 then
		return
	end
	hlAcc = 0
	local mine = if type(State.mySquad) == "function" then State.mySquad() else nil
	local me = Players.LocalPlayer
	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		if char and plr ~= me then
			setHighlight(char, squadOfModel(char, plr.UserId) or squadOfModel(plr), mine)
		end
	end
	local bots = workspace:FindFirstChild("Bots")
	if bots then
		for _, m in bots:GetChildren() do
			local id = tonumber(m:GetAttribute("BotId"))
			setHighlight(m, squadOfModel(m, id), mine)
		end
	end
end

----------------------------------------------------------------------
-- Loot bags and ground gear (QC-A M2): Fx bag / bagProgress / bagGone and
-- gear / gearGone. One pooled marker per id, readable from the top-down camera:
--   * a bobbing body: a burlap cheese sack (bags) or a spinning gem (gear);
--   * a neon ground disc in the rarity colour that pulses (the glint), a small
--     glint ball bobbing above (not on low-spec) and an occasional sparkle;
--   * bags: a channel fill that grows with bagProgress and fades if it stalls;
--   * a small BillboardGui label: "🧀 N + gear ×n" or the item's name.
-- Removed on bagGone / gearGone and when a new arena starts (each stage has a
-- fresh World, so ids restart). Not touched by clearWorld: bags and dropped gear
-- stay pickable during the route choice and the Rind Gate window.
----------------------------------------------------------------------

type LootMark = {
	kind: string,
	x: number,
	z: number,
	color: Color3,
	body: BasePart,
	knot: BasePart?,
	glint: BasePart?,
	disc: BasePart,
	chan: BasePart?,
	beam: BasePart?,
	gui: BillboardGui,
	label: TextLabel,
	phase: number,
	p: number,
	shown: number,
	progAt: number,
	sparkleAt: number,
}
local lootMarks: { [string]: LootMark } = {}
local lootCount = 0
local lootGuiPool: { BillboardGui } = {}
local LOOT_CAP = if LOW then 24 else 48
local LOOT_STALL = 1.0 -- s without bagProgress before the channel fill fades
local BAG_COLOR = Color3.fromRGB(196, 150, 92) -- burlap
local LOOT_NEUTRAL = Color3.fromRGB(255, 214, 90) -- cheese-only bag

local function lootColor(rarity: any): Color3?
	return if rarity ~= nil then RARITY_COLORS[tostring(rarity)] else nil
end

local function lootGui(): (BillboardGui, TextLabel)
	local gui = table.remove(lootGuiPool)
	if gui then
		local l = gui:FindFirstChild("Label")
		if l and l:IsA("TextLabel") then
			gui.Enabled = true
			return gui, l
		end
		gui:Destroy()
	end
	local g = Instance.new("BillboardGui")
	g.Name = "LootLabel"
	g.Size = UDim2.fromOffset(150, 30)
	g.StudsOffsetWorldSpace = Vector3.new(0, 4.2, 0)
	g.AlwaysOnTop = true
	g.LightInfluence = 0
	g.MaxDistance = 110
	local l = Instance.new("TextLabel")
	l.Name = "Label"
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(1, 1)
	l.Font = Enum.Font.FredokaOne
	l.TextScaled = true
	l.TextColor3 = COLORS.white
	l.TextStrokeTransparency = 0
	l.Parent = g
	g.Parent = getFolder()
	return g, l
end

local function removeLoot(key: string)
	local m = lootMarks[key]
	if not m then
		return
	end
	lootMarks[key] = nil
	lootCount -= 1
	putPart(m.body)
	putPart(m.disc)
	if m.knot then
		putPart(m.knot)
	end
	if m.glint then
		putPart(m.glint)
	end
	if m.chan then
		putPart(m.chan)
	end
	if m.beam then
		putPart(m.beam)
	end
	m.gui.Enabled = false
	m.gui.Adornee = nil
	table.insert(lootGuiPool, m.gui)
end

local function clearLoot()
	for key in lootMarks do
		removeLoot(key)
	end
end

-- Light beam height by rarity (none for common / cheese-only).
local BEAM_HEIGHT: { [string]: number } = {}
for k, h in { rare = 9, epic = 14, legendary = 22 } do
	BEAM_HEIGHT[k] = h
	BEAM_HEIGHT[string.upper(string.sub(k, 1, 1)) .. string.sub(k, 2)] = h
end
local function beamHeight(color: Color3): number
	for k, c in RARITY_COLORS do
		if c == color and BEAM_HEIGHT[k] then
			return BEAM_HEIGHT[k]
		end
	end
	return 0
end

local function paintLoot(m: LootMark, color: Color3)
	m.color = color
	m.disc.Color = color
	local bh = beamHeight(color)
	if bh > 0 and not LOW then
		local beam = m.beam or getPart(Enum.PartType.Cylinder, Vector3.new(bh, 0.6, 0.6), color, 0.55, true)
		m.beam = beam
		beam.Size = Vector3.new(bh, 0.6, 0.6)
		beam.Color = color:Lerp(COLORS.white, 0.25)
		beam.CFrame = CFrame.new(m.x, bh / 2 + V4.gy(m.x, m.z), m.z) * CFrame.Angles(0, 0, math.pi / 2)
	elseif m.beam then
		putPart(m.beam)
		m.beam = nil
	end
	m.label.TextColor3 = color:Lerp(COLORS.white, 0.35)
	if m.glint then
		m.glint.Color = color:Lerp(COLORS.white, 0.5)
	end
	if m.kind == "bag" then
		if m.knot then
			m.knot.Color = color
		end
		if m.chan then
			m.chan.Color = color
		end
	else
		m.body.Color = color
	end
end

local function newLoot(kind: string, key: string, x: number, z: number, color: Color3): LootMark?
	if lootCount >= LOOT_CAP then
		return nil
	end
	local bag = kind == "bag"
	local body = if bag
		then getPart(Enum.PartType.Ball, Vector3.new(2.4, 2.4, 2.4), BAG_COLOR, 0, false)
		else getPart(Enum.PartType.Block, Vector3.new(1.1, 1.1, 1.1), color, 0, true)
	local disc = getPart(
		Enum.PartType.Cylinder,
		Vector3.new(0.1, if bag then 5 else 4, if bag then 5 else 4),
		color,
		0.55,
		true
	)
	disc.CFrame = discCFrame(x, z, GROUND_Y + 0.03 + V4.gy(x, z))
	local gui, label = lootGui()
	gui.Adornee = disc
	local m: LootMark = {
		kind = kind,
		x = x,
		z = z,
		color = color,
		body = body,
		knot = if bag then getPart(Enum.PartType.Ball, Vector3.new(0.8, 0.8, 0.8), color, 0, true) else nil,
		glint = if LOW
			then nil
			else getPart(Enum.PartType.Ball, Vector3.new(0.45, 0.45, 0.45), color, 0.1, true),
		disc = disc,
		chan = if bag
			then getPart(Enum.PartType.Cylinder, Vector3.new(0.12, 0.1, 0.1), color, 1, true)
			else nil,
		gui = gui,
		label = label,
		phase = (x * 0.37 + z * 0.61) % 6.28,
		p = 0,
		shown = 0,
		progAt = 0,
		sparkleAt = os.clock() + 1,
	}
	lootMarks[key] = m
	lootCount += 1
	paintLoot(m, color)
	return m
end

local function onBag(ev: any)
	local id = tonumber(ev.id)
	if not id then
		return
	end
	local key = "b" .. id
	local x, z = num(ev.x, 0), num(ev.z, 0)
	local color = lootColor(ev.r) or LOOT_NEUTRAL
	local m = lootMarks[key] or newLoot("bag", key, x, z, color)
	if not m then
		return
	end
	if m.x ~= x or m.z ~= z then
		m.x, m.z = x, z
		m.disc.CFrame = discCFrame(x, z, GROUND_Y + 0.03)
		if m.beam then
			m.beam.CFrame = CFrame.new(x, m.beam.Size.X / 2, z) * CFrame.Angles(0, 0, math.pi / 2)
		end
	end
	paintLoot(m, color)
	local cheese = math.max(0, math.floor(num(ev.cheese, 0)))
	local n = math.max(0, math.floor(num(ev.n, 0)))
	local parts = {}
	if cheese > 0 then
		table.insert(parts, "🧀 " .. Format.int(cheese))
	end
	if n > 0 then
		table.insert(parts, "gear ×" .. n)
	end
	m.label.Text = if #parts > 0 then table.concat(parts, " + ") else "Loot bag"
end

local function onBagProgress(ev: any)
	local m = lootMarks["b" .. tostring(tonumber(ev.id) or -1)]
	if m then
		m.p = math.clamp(num(ev.p, 0), 0, 1)
		m.progAt = os.clock()
	end
end

local function onLootGone(prefix: string, ev: any)
	local key = prefix .. tostring(tonumber(ev.id) or -1)
	local m = lootMarks[key]
	if m then
		Particles.burst("glint", Vector3.new(m.x, 1.5, m.z), 10, m.color)
		removeLoot(key)
	end
end

local function onGroundGear(ev: any)
	local item = if type(ev.item) == "table" then ev.item else {}
	local color = lootColor(item.rarity) or COLORS.cheese
	local x, z = num(ev.x, 0), num(ev.z, 0)
	Particles.burst("glint", Vector3.new(x, 1.5, z), 8, color)
	local id = tonumber(ev.id)
	if not id then
		return
	end
	local key = "g" .. id
	local m = lootMarks[key]
	if m then
		removeLoot(key) -- an id reused for a new item: start over
	end
	local nm = newLoot("gear", key, x, z, color)
	if nm then
		local itemId = tostring(item.id or "gear")
		local def = Defs.get("Gear", itemId)
		nm.label.Text = Defs.name(def, itemId)
	end
end

local function updateLoot(
	_dt: number,
	now: number,
	parts: { BasePart },
	cframes: { CFrame },
	count: number
): number
	local clock = os.clock()
	for _, m in lootMarks do
		local t = now * 2.2 + m.phase
		local bob = math.sin(t) * 0.3
		local lift = V4.gy(m.x, m.z) -- iter4: loot on plateaus
		count += 1
		parts[count] = m.body
		if m.kind == "bag" then
			cframes[count] = CFrame.new(m.x, lift + 1.3 + bob * 0.5, m.z) * CFrame.Angles(0, m.phase, 0)
			if m.knot then
				count += 1
				parts[count] = m.knot
				cframes[count] = CFrame.new(m.x, lift + 2.6 + bob * 0.5, m.z)
			end
		else
			cframes[count] = CFrame.new(m.x, lift + 1.6 + bob, m.z)
				* CFrame.Angles(math.rad(45), now * 1.5 + m.phase, math.rad(45))
		end
		if m.glint then
			count += 1
			parts[count] = m.glint
			cframes[count] = CFrame.new(m.x + 0.6, lift + 3.1 - bob, m.z)
			m.glint.Transparency = 0.15 + 0.6 * (0.5 + 0.5 * math.sin(t * 2.3))
		end
		m.disc.Transparency = 0.45 + 0.25 * (0.5 + 0.5 * math.sin(t * 1.7))
		if m.beam then
			m.beam.Transparency = 0.5 + 0.2 * (0.5 + 0.5 * math.sin(t * 1.3))
		end
		local chan = m.chan
		if chan then
			local target = if clock - m.progAt > LOOT_STALL then 0 else m.p
			m.shown += (target - m.shown) * math.min(1, _dt * 8)
			if m.shown > 0.02 then
				local d = math.max(0.1, 5 * m.shown)
				chan.Size = Vector3.new(0.12, d, d)
				chan.CFrame = discCFrame(m.x, m.z, GROUND_Y + 0.05 + lift)
				chan.Transparency = 0.35
			elseif chan.Transparency < 1 then
				chan.Transparency = 1
			end
		end
		if not LOW and clock >= m.sparkleAt then
			m.sparkleAt = clock + 2.5 + (m.phase % 1)
			Particles.burst("glint", Vector3.new(m.x, lift + 2.2, m.z), 3, m.color)
		end
	end
	return count
end

----------------------------------------------------------------------
-- (iteration 11, team Mesh) ability-rank visuals: the cast Fx carries
-- rk = { a, b } (the caster's two upgrade track levels, 0..6; missing = 0, 0).
-- Upgraded casts get a more saturated, brighter colour, a taller glow column,
-- more sparkles and extra pieces (echo ring, bloom, rising shards, crown) as
-- the levels rise (Client/Util/RankFx). The ground ring keeps the true radius.
----------------------------------------------------------------------
V4.RankFx = require(Client.Util.RankFx)
V4.RindDrop = require(Client.Util.RindDrop) -- (iteration 11) crystal ground drops

V4.rankColor = function(color: Color3, a: number, b: number): Color3
	local h, s, v = color:ToHSV()
	return Color3.fromHSV(V4.RankFx.saturate(h, s, v, a, b))
end

-- Rising shards (vfx_bolt meshes, else neon slivers) on a ring of radius rr.
V4.rankShards = function(x: number, z: number, rr: number, n: number, h: number, color: Color3, phase: number)
	local list: { { p: BasePart, mesh: boolean, a: number } } = {}
	for i = 0, n - 1 do
		local a = phase + i / n * math.pi * 2
		local mesh = if V4.AM then V4.AM.get("bolt", color, 0.9) else nil
		local p = mesh or getPart(Enum.PartType.Block, Vector3.new(0.35, 1.6, 0.35), color, 0.2, true)
		table.insert(list, { p = p, mesh = mesh ~= nil, a = a })
	end
	local life = 0.55
	timed(life, nil, function(t)
		local f = t / life
		local y = 0.6 + h * math.sin(math.min(f * 1.4, 1) * math.pi / 2)
		for _, e in list do
			local cf = CFrame.new(x + math.cos(e.a) * rr, y, z + math.sin(e.a) * rr)
				* CFrame.Angles(0, -e.a + f * 2, 0)
			if e.mesh then
				e.p.CFrame = cf * CFrame.Angles(math.pi / 2, 0, 0)
			else
				e.p.CFrame = cf
			end
			e.p.Transparency = 0.15 + 0.85 * math.max(0, (f - 0.5) / 0.5)
		end
	end, function()
		for _, e in list do
			if e.mesh and V4.AM then
				V4.AM.put(e.p)
			else
				putPart(e.p)
			end
		end
	end)
end

V4.rankFlourish = function(x: number, z: number, r: number, color: Color3, a: number, b: number)
	local mode = State.gfx().fx
	if mode == "off" then
		return
	end
	local RF = V4.RankFx
	local reduced = LOW or mode == "reduced"
	local m = RF.sizeMult(a, b)
	local extra = RF.extraPieces(a, b)
	if reduced then
		extra = math.min(extra, 2)
	end
	local rr = math.clamp(r, 2, 8)
	local at = Vector3.new(x, 1.5, z)
	column(x, z, rr * 0.3 * m, 5 * m, color, 0.45, 0.55)
	Particles.burst("glint", at, math.floor((if reduced then 4 else 8) * RF.countMult(a, b)), color)
	if extra >= 1 then -- an inner echo ring, a beat later
		task.delay(0.12, function()
			expandingDisc(x, z, r * 0.6, color, 0.45, 0.35)
		end)
	end
	if extra >= 2 then -- a bright bloom at the centre
		expandingBall(x, 1.5, z, rr * 0.35 * m, color, 0.35, 0.4)
	end
	if extra >= 3 then -- shards rising on a ring
		V4.rankShards(x, z, rr * 0.55, if reduced then 3 else 5, 2.5 * m, color, 0)
	end
	if extra >= 4 then -- a crown: a second, higher ring of shards
		V4.rankShards(x, z, rr * 0.3, if reduced then 3 else 4, 4.5 * m, color, math.pi / 4)
		Particles.burst("boomShock", at, 1, color)
	end
end

local handlers: { [string]: (any) -> () } = {
	champ = onChamp,
	-- iteration 6: the Tinkerphant's builds live in Controllers/BuildRenderer
	-- (no new top-level locals here: this chunk is at Luau's 200-register limit)
	build = function(ev)
		V4.toBuild(ev)
	end,
	buildHp = function(ev)
		V4.toBuild(ev)
	end,
	buildShot = function(ev)
		V4.toBuild(ev)
	end,
	-- (iteration 6, team Talents) talent keystones and Ascension mechanics
	tk = function(ev)
		if V4.TalentFx then
			V4.TalentFx.handle(ev)
		end
	end,
	buildEnd = function(ev)
		V4.toBuild(ev)
		if ev.reason == "destroyed" then
			local x, z = num(ev.x, 0), num(ev.z, 0)
			Particles.burst(
				"spark",
				Vector3.new(x, 1.5, z),
				if LOW then 6 else 12,
				Color3.fromRGB(255, 200, 120)
			)
			Particles.burst("crumbs", Vector3.new(x, 1, z), 6, Color3.fromRGB(150, 98, 56))
		end
	end,
	rally = onRally,
	storm = function(ev)
		if V4.Storm then
			V4.Storm.set(ev)
		end
	end,
	-- iter2 Cheese Gems: {t = "gemDrop", id?, x, z, tier, unique?} / {t = "gemGone", id}
	gemDrop = function(ev)
		if V4.Juice and V4.Juice.gemDrop then
			V4.Juice.gemDrop(ev.id, num(ev.x, 0), num(ev.z, 0), num(ev.tier, 1), ev.unique == true, Particles)
		end
	end,
	gemGone = function(ev)
		if V4.Juice and V4.Juice.gemGone and ev.id ~= nil then
			V4.Juice.gemGone(ev.id)
		end
	end,
	poi = onPoi,
	poiProgress = onPoiProgress,
	poiDone = onPoiDone,
	trap = onTrap,
	portal = onPortal,
	dodge = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		Particles.burst("dodge", Vector3.new(x, 1.5, z))
		showNumber(x, z, "DODGE", Color3.fromRGB(170, 220, 255), false)
	end,
	gearEquip = function(ev)
		local id = tonumber(ev.id)
		local root = if id then characterRoot(id) else nil
		local item = if type(ev.item) == "table" then ev.item else {}
		local color = RARITY_COLORS[tostring(item.rarity)] or COLORS.cheese
		if root then
			local p = root.Position
			Particles.burst("glint", p + Vector3.new(0, 1, 0), 14, color)
			expandingDisc(p.X, p.Z, 5, color, 0.4, 0.35)
		end
	end,
	gear = onGroundGear,
	gearGone = function(ev)
		onLootGone("g", ev)
	end,
	bag = onBag,
	bagProgress = onBagProgress,
	bagGone = function(ev)
		onLootGone("b", ev)
	end,
	heroKill = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local color = squadColor(tonumber(ev.bySquad)) or COLORS.danger
		Particles.burst("boomShock", Vector3.new(x, 1.5, z), 1, color)
		Particles.burst("glint", Vector3.new(x, 2, z), 16, color)
		expandingDisc(x, z, 9, color, 0.5, 0.25)
		shake(x, z, 0.8)
	end,
	-- v2 POIs (Combat/Pois): vault channel start / contest / open, totem
	-- capture progress and owner changes, shop cart purchases.
	vault = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local color = squadColor(tonumber(ev.squad)) or COLORS.cheese
		local phase = tostring(ev.phase or "")
		if phase == "done" then
			Particles.burst("glint", Vector3.new(x, 3, z), 30, COLORS.cheese)
			Particles.burst("boomShock", Vector3.new(x, 2, z), 1, COLORS.cheese)
			expandingDisc(x, z, 10, COLORS.cheese, 0.7, 0.2)
			shake(x, z, 0.6)
		elseif phase == "contested" then
			Particles.burst("spark", Vector3.new(x, 3, z), 8, COLORS.danger)
		else
			expandingDisc(x, z, 8, color, 0.5, 0.3)
			Particles.burst("glint", Vector3.new(x, 3, z), 10, color)
		end
	end,
	totem = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local owner = tonumber(ev.owner)
		if owner ~= nil and owner ~= tonumber(ev.prev) then
			local color = squadColor(owner) or COLORS.cheese
			expandingDisc(x, z, math.max(4, num(ev.r, 8)), color, 0.6, 0.25)
			Particles.burst("glint", Vector3.new(x, 8, z), 20, color)
			Particles.burst("implode", Vector3.new(x, 6, z), 1, color)
		end
	end,
	cart = function(ev)
		Particles.burst("glint", Vector3.new(num(ev.x, 0), 3, num(ev.z, 0)), 12, COLORS.cheese)
	end,
	squadOut = function(ev)
		local color = squadColor(tonumber(ev.squad)) or COLORS.danger
		local cam = workspace.CurrentCamera
		local f = if cam then cam.Focus.Position else Vector3.zero
		Particles.burst("implode", f + Vector3.new(0, 4, 0), 2, color)
	end,
	proj = onProj,
	hit = function(ev)
		local amount = num(ev.amount, 0)
		if amount <= 0 then
			return
		end
		local crit = ev.crit == true
		local hx, hz = num(ev.x, 0), num(ev.z, 0)
		-- sparks fly away from the attacker (approximated by your own hero: most
		-- hits near the camera are yours or your squad's)
		local me = characterRoot(State.localUserId() or 0)
		local dir = Vector3.new(math.random() - 0.5, 0.3, math.random() - 0.5)
		if me then
			local d = Vector3.new(hx - me.Position.X, 0, hz - me.Position.Z)
			if d.Magnitude > 0.5 then
				dir = d.Unit + Vector3.new(0, 0.35, 0)
			end
		end
		local at = Vector3.new(hx, 1.6, hz)
		Particles.burstDir(
			"sparkDir",
			at,
			dir,
			if crit then 10 else 6,
			if crit then Color3.fromRGB(255, 220, 40) else nil
		)
		if crit then
			Particles.burst("critStar", at + Vector3.new(0, 0.6, 0), 1)
			Particles.burst("critRay", at, 10)
			if not LOW then
				expandingDisc(hx, hz, 3.2, Color3.fromRGB(255, 220, 60), 0.18, 0.3)
			end
			punch(hx, hz, 1)
		end
		local text = if amount < 10 and amount ~= math.floor(amount)
			then string.format("%.1f", amount)
			else tostring(math.floor(amount + 0.5))
		if crit then
			text ..= "!"
		end
		-- v4: only your own hits at full size (`by` when the server sends it,
		-- else the nearest-hero test in Visuals/Juice)
		local mine = true
		local by = tonumber(ev.by)
		-- (iteration 9, team Mesh) directional hit react: the mouse / boss leans
		-- away from the hero who hit it (else from your own hero, like the sparks)
		do
			local hr = horde()
			if hr and hr.hitFrom and ev.id ~= nil then
				local src = if by ~= nil then characterRoot(by) else me
				if src then
					hr.hitFrom(tonumber(ev.id), src.Position.X, src.Position.Z)
				end
			end
		end
		if by ~= nil then
			mine = by == State.localUserId()
		elseif V4.Juice then
			mine = V4.Juice.isMine(hx, hz, V4.me, V4.others)
		end
		showNumber(
			hx,
			hz,
			text,
			if crit then Color3.fromRGB(255, 220, 40) else COLORS.white,
			crit,
			if mine then 1 else V4.OTHER_SCALE,
			if mine then 0 else V4.OTHER_ALPHA
		)
	end,
	heal = function(ev)
		local amount = num(ev.amount, 0)
		if amount <= 0 then
			return
		end
		local x, z = num(ev.x, 0), num(ev.z, 0)
		if ev.x == nil and ev.id then
			local root = characterRoot(num(ev.id, 0))
			if root then
				x, z = root.Position.X, root.Position.Z
			end
		end
		showNumber(x, z, "+" .. tostring(math.floor(amount + 0.5)), COLORS.green, false)
	end,
	die = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local h = horde()
		-- iter1 boss kill beat: 0.6 s client slow-mo feel, chest burst, confetti
		if h and h.isBoss and h.isBoss(tonumber(ev.id)) then
			if cameraController == nil then
				local okC, modC = pcall(require, script.Parent.CameraController)
				cameraController = if okC then modC else false
			end
			if cameraController and cameraController.slowmo then
				cameraController.slowmo(0.6)
				cameraController.punch(1.2)
			end
			pcall(Particles.setTimeScale, 0.3)
			task.delay(0.6, function()
				pcall(Particles.setTimeScale, 1)
			end)
			if V4.Juice and V4.Juice.bossKill then
				V4.Juice.bossKill(x, z, Particles)
			end
		end
		if h and h.kill and ev.id ~= nil then
			h.kill(tonumber(ev.id))
		end
		spawnCrumbs(x, z, CRUMBS_PER_DEATH)
		Particles.burst("poof", Vector3.new(x, 1.2, z))
		Particles.burst("crumbs", Vector3.new(x, 1, z))
		if not LOW or #effects < CAP.effects / 2 then
			expandingBall(x, 1.2, z, 1.6, COLORS.cream, 0.25, 0.35)
		end
	end,
	tele = onTele,
	slam = function(ev)
		local x, z, r = num(ev.x, 0), num(ev.z, 0), math.max(1, num(ev.r, 6))
		expandingDisc(x, z, r, COLORS.brown, 0.35, 0.25)
		expandingDisc(x, z, r * 0.7, COLORS.cream, 0.25, 0.4)
		spawnCrumbs(x, z, if LOW then 3 else 8, COLORS.brown)
		shake(x, z, math.clamp(r / 6, 0.4, 1.5))
	end,
	boom = function(ev)
		local x, z, r = num(ev.x, 0), num(ev.z, 0), math.max(1, num(ev.r, 5))
		expandingBall(x, 1, z, r, COLORS.orange, 0.3, 0.15)
		expandingDisc(x, z, r * 1.1, COLORS.cheese, 0.3, 0.4)
		local at = Vector3.new(x, 1.5, z)
		Particles.burst("boomCore", at, math.clamp(math.floor(r / 2), 2, 5))
		Particles.burst("boomShock", at, 1)
		Particles.burst("boomSmoke", at, math.clamp(math.floor(r / 1.5), 3, 7))
		Particles.burst("spark", at, 10)
		shake(x, z, math.clamp(r / 8, 0.3, 1.2))
	end,
	pickup = onPickup,
	pickupTaken = onPickupTaken,
	orbit = onOrbit,
	projEnd = function(ev)
		if ev.id ~= nil then
			releaseProj(ev.id)
		end
	end,
	hurt = function(ev)
		local amount = num(ev.amount, 0)
		if amount <= 0 then
			return
		end
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local id = tonumber(ev.id)
		if ev.x == nil and id then
			local root = characterRoot(id)
			if root then
				x, z = root.Position.X, root.Position.Z
			end
		end
		showNumber(x, z, "-" .. tostring(math.floor(amount + 0.5)), COLORS.red, id == State.localUserId())
		-- iter1: hit react on elephants (bots and Herd Suit players)
		if id and BotAnimator and BotAnimator.hit then
			-- (iteration 9, team Mesh) lean away from the attacker (`by` = enemy id)
			local ax, az = nil, nil
			local hr0 = horde()
			if hr0 and hr0.position and ev.by ~= nil then
				ax, az = hr0.position(tonumber(ev.by) or -1)
			end
			BotAnimator.hit(id, ax, az)
		end
		-- the mouse that bit lunges (HordeRenderer ignores ids it does not draw)
		local hr = horde()
		if hr and hr.lunge and ev.by ~= nil then
			hr.lunge(tonumber(ev.by))
		end
	end,
	dead = function(ev)
		local id = tonumber(ev.id)
		if id then
			removeDown(id)
			removeOrbit(id)
			clearZones(false, id)
		end
	end,
	-- World.clearEnemies (boss start / boss death): enemies, enemy projectiles,
	-- pending strikes and hostile zones go. Crumbs, down tags, orbiters and
	-- player zones stay, because they still exist on the server.
	clear = function(_ev)
		FxController.clearHostile()
	end,
	zone = onZone,
	strike = onStrike,
	dash = onDash,
	leap = onLeap,
	blink = onBlink,
	surge = onSurge,
	enrage = onEnrage,
	adapt = function(ev)
		local x, z = bossPos(ev.id)
		if x and z then
			local mode = tostring(ev.mode or "")
			local icon = if mode == "near" then "🦶 " elseif mode == "far" then "🎯 " else "🕸 "
			showNumber(x, z, icon .. pretty(ev.pattern), Color3.fromRGB(210, 170, 255), true)
		end
	end,
	chain = function(ev)
		if ev.hostile == true then
			hostileChain(ev)
			return
		end
		local a = Vector3.new(num(ev.x1, 0), PROJ_Y, num(ev.z1, 0))
		local b = Vector3.new(num(ev.x2, 0), PROJ_Y, num(ev.z2, 0))
		local len = (b - a).Magnitude
		if len < 0.1 then
			return
		end
		local p = getPart(
			Enum.PartType.Block,
			Vector3.new(0.25, 0.25, len),
			Color3.fromRGB(150, 220, 255),
			0.1,
			true
		)
		p.CFrame = CFrame.lookAt(a, b) * CFrame.new(0, 0, -len / 2)
		local t = 0
		local function kill()
			putPart(p)
		end
		addEffect({
			update = function(dt)
				t += dt
				p.Transparency = 0.1 + 0.9 * math.min(t / 0.15, 1)
				if t >= 0.15 then
					kill()
					return false
				end
				return true
			end,
			kill = kill,
		})
	end,
	boss = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		if V4.Juice then
			V4.Juice.bossArrive(x, z, if type(ev.name) == "string" then ev.name else nil, Particles)
		end
		-- iter1 boss ceremony: the camera pans to the boss and back
		if cameraController == nil then
			local okC, modC = pcall(require, script.Parent.CameraController)
			cameraController = if okC then modC else false
		end
		if cameraController and cameraController.cinematic then
			cameraController.cinematic(Vector3.new(x, 0, z), 1.3, 84)
		end
		expandingDisc(x, z, 14, COLORS.red, 0.6, 0.3)
		expandingBall(x, 2, z, 6, COLORS.cream, 0.5, 0.4)
		shake(x, z, 1.4)
		if ev.epic == true then -- iteration 8 (team Gameplay): the Epic variant
			V4.epicAura(tonumber(ev.id), x, z)
		end
	end,
	bossPhase = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local hr = horde()
		if hr and hr.roar then
			hr.roar(tonumber(ev.id))
		end
		Particles.burst("boomShock", Vector3.new(x, 2, z), 1, COLORS.danger)
		expandingDisc(x, z, 16, COLORS.red, 0.5, 0.2)
		shake(x, z, 1.2)
		local phase = tonumber(ev.phase)
		showNumber(x, z, if phase then "PHASE " .. tostring(phase) .. "!" else "NEW PHASE!", COLORS.red, true)
	end,
	minion = function(ev)
		expandingBall(num(ev.x, 0), 1, num(ev.z, 0), 2.5, COLORS.cream, 0.3, 0.3)
	end,
	fizzle = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		expandingBall(x, 2, z, 4, Color3.fromRGB(190, 120, 240), 0.35, 0.4)
		showNumber(x, z, "fizzle…", Color3.fromRGB(210, 170, 255), false)
	end,
	roulette = function(ev)
		local h = horde()
		local x, z = nil, nil
		if h and h.position then
			x, z = h.position(tonumber(ev.id) or -1)
		end
		if x and z then
			local spell = tostring(ev.spell or "?"):gsub("_", " ")
			showNumber(x, z, "🎲 " .. spell, Color3.fromRGB(210, 170, 255), true)
		end
	end,
	steady = function(ev) -- iteration 7: Ele Vation's Steady Trunk on / off
		V4.steady(ev)
	end,
	formation = function(ev) -- iteration 9: Herd Formation ring (Controllers/SquadFx)
		local sq = V4.squad()
		if sq then
			sq.formation(ev)
		end
	end,
	down = onDown,
	-- (iteration 10, team Mesh) burn / chill status visuals (V4.locate, Visuals/AbilityMeshes)
	status = function(ev)
		if V4.AM then
			V4.AM.status(ev)
		end
	end,
	-- (iteration 10 QC) the status ran out / was cleared: drop its visual (n = 0)
	status_end = function(ev)
		if V4.AM then
			V4.AM.status({ kind = ev.kind, id = ev.id, eid = ev.eid, n = 0 })
		end
	end,
	-- (iteration 10 QC) boss Cleanse resolved: shed its burn / chill visuals, plus a frost-white
	-- flash ring as the tell (the ward follows for `ward` s)
	bossCleanse = function(ev)
		local eid = tonumber(ev.id)
		if V4.AM and eid then
			V4.AM.status({ kind = "burn", eid = eid, n = 0 })
			V4.AM.status({ kind = "chill", eid = eid, n = 0 })
		end
		local x, z = tonumber(ev.x), tonumber(ev.z)
		if x and z then
			expandingDisc(x, z, 9, Color3.fromRGB(235, 245, 255), 0.45, 0.35)
		end
	end,
	revive = function(ev)
		local userId = tonumber(ev.id)
		if not userId then
			return
		end
		removeDown(userId)
		if BotAnimator then
			BotAnimator.revive(userId)
		end
		local root = characterRoot(userId)
		local x, z = tonumber(ev.x), tonumber(ev.z)
		if root then
			x, z = root.Position.X, root.Position.Z
		end
		if x and z then
			expandingDisc(x, z, 8, COLORS.green, 0.5, 0.3)
			local text = if ev.kind == "secondWind" then "Second Wind!" else "Revived!"
			showNumber(x, z, text, COLORS.green, true)
		end
	end,
	ability = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local r = num(ev.r, 0)
		if r <= 0.5 then
			r = 4
		end
		local kind = tostring(ev.kind)
		local color = ABILITY_COLORS[kind] or COLORS.cheese
		-- (iteration 11, team Mesh) rank visuals (rk = { a, b }; missing = 0, 0)
		local ra, rb = V4.RankFx.parse(ev.rk)
		local ranked = ra + rb > 0
		if ranked then
			color = V4.rankColor(color, ra, rb)
		end
		if kind == "turret" or kind == "barricade" then
			r = math.min(r, 4) -- the build's footprint, not its range / length
		end
		-- iteration 7: lance / tether / anchor draw their own shapes (r is a range there)
		-- iteration 9: cloak kinds have no x/z (SquadFx draws them at the caster)
		if not V4.CLS7[kind] and not V4.CLOAK[kind] and kind ~= "heat_end" then
			expandingDisc(x, z, r, color, 0.4, 0.3)
		end
		if kind == "burst" or kind == "field" then
			expandingBall(x, 1, z, r * 0.6 * V4.RankFx.sizeMult(ra, rb), color, 0.3, 0.5)
		end
		local id = tonumber(ev.id)
		local dur = num(ev.dur, 0)
		if id and dur > 0 and (kind == "shield" or kind == "hover" or kind == "heatshield") then
			abilityAura(id, kind, math.min(dur, 10), r, color)
		end
		if id and BotAnimator then
			BotAnimator.cast(id, kind, dur) -- iter7 (team Mesh): per-kind cast pose
		end
		classAbilityFx(kind, x, z, r, color, ev)
		if ranked and ev.x ~= nil and ev.z ~= nil and not V4.CLOAK[kind] and kind ~= "heat_end" then
			V4.rankFlourish(x, z, r, color, ra, rb)
		end
		if kind == "dash" and ev.fromX ~= nil and ev.fromZ ~= nil then
			-- Streak along the dash path.
			local a = Vector3.new(num(ev.fromX, x), PROJ_Y - 1, num(ev.fromZ, z))
			local b = Vector3.new(x, PROJ_Y - 1, z)
			local len = (b - a).Magnitude
			if len > 0.5 then
				local p =
					getPart(Enum.PartType.Block, Vector3.new(math.max(1, r), 0.2, len), color, 0.4, true)
				p.CFrame = CFrame.lookAt(a, b) * CFrame.new(0, 0, -len / 2)
				timed(0.25, nil, function(t)
					p.Transparency = 0.4 + 0.6 * (t / 0.25)
				end, function()
					putPart(p)
				end)
			end
		end
	end,
	melee = function(ev)
		local x, z = num(ev.x, 0), num(ev.z, 0)
		local dx, dz = flatDir(ev.dx, ev.dz)
		local r = math.max(1, num(ev.r, 6))
		local arc = toRadians(ev.arc, 120)
		local id = tonumber(ev.id)
		local cone = ev.style == "cone"
		if HeroFx then
			local tint = memberColor(id) or COLORS.cream
			if cone and arc < math.rad(50) then
				HeroFx.thrust(x, z, dx, dz, r, tint)
			elseif cone then
				-- gust: a wide airy fan + wind puffs
				HeroFx.swoosh(x, z, dx, dz, r * 0.7, arc, Color3.fromRGB(220, 240, 255))
				Particles.burstDir("gust", Vector3.new(x, 2, z), Vector3.new(dx, 0.05, dz), 6)
			else
				HeroFx.swoosh(x, z, dx, dz, r, arc, tint)
			end
			HeroFx.attack(id, if cone then "cone" else "melee", dx, dz)
		end
		if cone then -- (iteration 10, team Mesh) the cone's mesh fan
			V4.meshCone(x, z, dx, dz, r, arc, memberColor(id) or COLORS.cream, 0.25)
		end
		local parts = fanParts(dx, dz, r, arc, if LOW then 3 else 6, COLORS.cream, 0.35)
		placeFan(parts, x, z, r)
		local t = 0
		local life = 0.18
		local function kill()
			for _, p in parts do
				putPart(p)
			end
			table.clear(parts)
		end
		addEffect({
			update = function(dt)
				t += dt
				local f = math.min(t / life, 1)
				for _, p in parts do
					p.Transparency = 0.35 + 0.65 * f
				end
				if f >= 1 then
					kill()
					return false
				end
				return true
			end,
			kill = kill,
		})
	end,
}

local warned: { [string]: boolean } = {}

local function onFx(batch: any)
	if type(batch) ~= "table" then
		return
	end
	for _, ev in batch do
		if type(ev) == "table" then
			local h = handlers[tostring(ev.t)]
			if h then
				local ok, err = pcall(h, ev)
				if not ok and not warned[tostring(ev.t)] then
					warned[tostring(ev.t)] = true
					warn("[Trunkfall] Fx '" .. tostring(ev.t) .. "' failed: " .. tostring(err))
				end
			end
		end
	end
end

----------------------------------------------------------------------
-- Frame update
----------------------------------------------------------------------

local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}

local function render(dt: number)
	local count = 0
	local now = os.clock()
	if V4.AM then
		V4.AM.step(dt) -- (iteration 10, team Mesh) status embers / frost
	end

	for key, pr in projs do
		pr.ttl -= dt
		if pr.ttl <= 0 then
			releaseProj(key)
		else
			pr.x += pr.vx * dt
			pr.z += pr.vz * dt
			count += 1
			moveParts[count] = pr.part
			moveCFrames[count] = CFrame.new(pr.x, PROJ_Y, pr.z)
			local mesh = pr.mesh
			if mesh then -- (iteration 10, team Mesh) the comet faces its travel, rolling
				count += 1
				moveParts[count] = mesh
				moveCFrames[count] = CFrame.new(pr.x, PROJ_Y, pr.z) * CFrame.Angles(0, pr.yaw, now * 9)
			end
		end
	end

	local i = 1
	while i <= #crumbs do
		local c = crumbs[i]
		c.t += dt
		if c.t >= c.life then
			putPart(c.part)
			crumbs[i] = crumbs[#crumbs]
			crumbs[#crumbs] = nil
		else
			c.vy -= GRAVITY * dt
			c.x += c.vx * dt
			c.y = math.max(0.2 + V4.gy(c.x, c.z), c.y + c.vy * dt)
			c.z += c.vz * dt
			local f = c.t / c.life
			if f > 0.6 then
				c.part.Transparency = (f - 0.6) / 0.4
			end
			count += 1
			moveParts[count] = c.part
			moveCFrames[count] = CFrame.new(c.x, c.y, c.z)
				* CFrame.Angles(c.t * c.spin, c.t * c.spin * 0.7, 0)
			i += 1
		end
	end

	for key, pk in pickups do
		pk.age += dt
		if pk.flying and pk.waitFly > 0 then
			pk.waitFly -= dt
			pk.fromX, pk.fromY, pk.fromZ = pk.x, 1 + V4.gy(pk.x, pk.z), pk.z
		end
		if pk.flying and pk.waitFly <= 0 then
			pk.t += dt
			local f = math.min(pk.t / 0.25, 1)
			local root = if pk.target then characterRoot(pk.target) else nil
			if root == nil or f >= 1 then
				if root and V4.Juice and pk.target == State.localUserId() then
					V4.Juice.arrivalPop(root.Position, Particles)
				end
				releasePickup(key)
				continue
			end
			pk.part.Size = pk.size * (1 - 0.55 * f) -- v4 crumb vacuum shrink
			local tp = root.Position
			local e = f * f
			local x = pk.fromX + (tp.X - pk.fromX) * e
			local y = pk.fromY + (tp.Y - pk.fromY) * e + math.sin(f * math.pi) * 2
			local z = pk.fromZ + (tp.Z - pk.fromZ) * e
			count += 1
			moveParts[count] = pk.part
			moveCFrames[count] = CFrame.new(x, y, z) * CFrame.Angles(0, now * 12, 0)
		else
			count += 1
			moveParts[count] = pk.part
			if pk.mesh then
				-- (iteration 11) the crystal pops out, lands upright and lingers with a
				-- slow turn and a gentle bob (Util/RindDrop)
				local hop, landed = V4.RindDrop.hop(pk.age)
				local lift = pk.size.Y * 0.5 + 0.1 + hop
				if landed then
					lift += V4.RindDrop.bob(now, pk.phase) + V4.RindDrop.BOB
				end
				moveCFrames[count] = CFrame.new(pk.x, V4.gy(pk.x, pk.z) + lift, pk.z)
					* CFrame.Angles(0, now * 1.2 + pk.phase, 0)
			else
				moveCFrames[count] = CFrame.new(
					pk.x,
					V4.gy(pk.x, pk.z) + 0.8 + math.sin(now * 4 + pk.phase) * 0.25,
					pk.z
				) * CFrame.Angles(0, now * 3 + pk.phase, math.rad(15))
			end
		end
	end

	for id, o in orbits do
		if os.clock() - o.lastAt > ORBIT_TIMEOUT then
			removeOrbit(id)
			continue
		end
		local root = characterRoot(id)
		if root then
			local pos = root.Position
			local base = orbitBase(o, now)
			for i, b in o.blades do
				local a = base + (i - 1) * math.pi * 2 / o.n
				local bx, bz = pos.X + math.cos(a) * o.r, pos.Z + math.sin(a) * o.r
				count += 1
				moveParts[count] = b
				moveCFrames[count] = CFrame.new(bx, 2, bz) * CFrame.Angles(0, now * 12 + i, 0)
			end
		end
	end

	count = updateZones(dt, now, moveParts, moveCFrames, count)
	count = updateLoot(dt, now, moveParts, moveCFrames, count)

	for j = #moveParts, count + 1, -1 do
		moveParts[j] = nil
		moveCFrames[j] = nil
	end
	if count > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end

	updatingEffects = true
	local k = 1
	while k <= #effects do
		local ok, alive = pcall(effects[k].update, dt)
		if ok and alive then
			k += 1
		else
			if not ok then
				pcall(effects[k].kill)
			end
			table.remove(effects, k)
		end
	end
	updatingEffects = false
	for _, e in pendingEffects do
		addEffect(e)
	end
	table.clear(pendingEffects)

	if HeroFx then
		local cam = workspace.CurrentCamera
		local ok, err = pcall(HeroFx.step, dt, if cam then cam.Focus.Position else nil)
		if not ok and not warned.heroFx then
			warned.heroFx = true
			warn("[Trunkfall] HeroFx failed: " .. tostring(err))
		end
	end
	if V4.TalentFx then
		local okK, errK = pcall(V4.TalentFx.step, dt) -- (iteration 6, team Talents)
		if not okK then
			warn("[Trunkfall] TalentFx failed: " .. tostring(errK))
			V4.TalentFx = nil
		end
	end
	if V4.TotemDress then
		local okT, errT = pcall(V4.TotemDress.step, dt)
		if not okT then
			warn("[Trunkfall] TotemDress failed: " .. tostring(errT))
			V4.TotemDress = nil
		end
	end
	updateNumbers(dt)
	updateDownTags(dt)
	updatePoiMarks(dt)
	updatePortal(dt)
	updateFade(dt)
	updateHighlights(dt)
	if V4.squad() then -- iteration 9: cloak scan + shimmer, formation rings
		local okSq, errSq = pcall(V4.squadMod.step, dt)
		if not okSq and not V4.squadWarned then
			V4.squadWarned = true
			warn("[Trunkfall] SquadFx.step failed: " .. tostring(errSq))
		end
	end
	updateSprint(dt)
	-- v4: hero positions for damage-number ownership (4 Hz), storm wall, juice
	if now >= V4.scanAt then
		V4.scanAt = now + 0.25
		local myId = State.localUserId()
		local mine = characterRoot(myId)
		V4.me = if mine then mine.Position else nil
		local others = {}
		for _, plr in Players:GetPlayers() do
			if plr.UserId ~= myId and plr.Character then
				local r = modelRoot(plr.Character)
				if r then
					table.insert(others, r.Position)
				end
			end
		end
		local bots = workspace:FindFirstChild("Bots")
		if bots then
			for _, m in bots:GetChildren() do
				local r = if m:IsA("Model") then m.PrimaryPart else nil
				if r then
					table.insert(others, r.Position)
				end
			end
		end
		V4.others = others
	end
	if V4.Storm then
		local cam = workspace.CurrentCamera
		local mine = characterRoot(State.localUserId())
		pcall(V4.Storm.step, dt, if mine then mine.Position else nil, if cam then cam.Focus.Position else nil)
	end
	if V4.Juice then
		V4.Juice.step(dt)
	end
end

----------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------

-- Clears enemy-side visuals only: hostile projectiles, telegraphs, strikes and
-- other boss effects, and hostile zones.
function FxController.clearHostile()
	for key, pr in projs do
		if pr.hostile then
			releaseProj(key)
		end
	end
	local k = 1
	while k <= #effects do
		local e = effects[k]
		if e.tag == "tele" or e.tag == "hostile" then
			table.remove(effects, k)
			pcall(e.kill)
		else
			k += 1
		end
	end
	clearZones(true, nil)
end

-- Clears world-bound effects (pickups, projectiles, telegraphs, zones, down tags).
function FxController.clearWorld()
	if V4.TalentFx then
		pcall(V4.TalentFx.clear) -- (iteration 6, team Talents)
	end
	if V4.AM then
		pcall(V4.AM.clear) -- (iteration 10, team Mesh)
	end
	for key in projs do
		releaseProj(key)
	end
	for key in pickups do
		releasePickup(key)
	end
	for _, c in crumbs do
		putPart(c.part)
	end
	table.clear(crumbs)
	local old = table.clone(effects)
	table.clear(effects)
	for _, e in old do
		pcall(e.kill)
	end
	for _, e in pendingEffects do
		pcall(e.kill)
	end
	table.clear(pendingEffects)
	clearZones(false, nil)
	clearSprint()
	for userId in downTags do
		removeDown(userId)
	end
	for id in orbits do
		removeOrbit(id)
	end
	-- POI markers belong to the arena; the portal and the pull fade outlive the
	-- vote phases (they end on "close" / the next Waves phase).
	clearPoiMarks()
	if V4.Storm then
		V4.Storm.clear()
	end
	if V4.Juice then
		V4.Juice.clear()
	end
end

-- Lets other client code play a local effect, e.g. FxController.play({t = "boom", x = 0, z = 0, r = 5}).
function FxController.play(ev: any)
	onFx({ ev })
end

-- Every Fx `t` with a handler (sorted). Used to check coverage of COMBAT-API.
function FxController.handledTypes(): { string }
	local out = {}
	for k in handlers do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

local connections: { any } = {}
local bound = false

function FxController.init()
	if bound then
		return
	end
	bound = true
	getFolder()
	table.insert(connections, Remotes.on(Remotes.S2C.Fx, onFx))
	-- v4: audio self-starts here (Controllers/SoundController; idempotent init)
	do
		local inst = script.Parent:FindFirstChild("SoundController")
		if inst and inst:IsA("ModuleScript") then
			local ok, snd = pcall(require, inst)
			if ok and type(snd) == "table" and type(snd.init) == "function" then
				task.spawn(function()
					local okInit, err = pcall(snd.init)
					if not okInit then
						warn("[Trunkfall] SoundController.init failed: " .. tostring(err))
					end
				end)
			end
		end
	end
	if V4.Storm then
		V4.Storm.setLowSpec(LOW)
		if Remotes.S2C.Storm then
			table.insert(connections, Remotes.on(Remotes.S2C.Storm, V4.Storm.set))
		end
	end
	if V4.Juice then
		V4.Juice.setLowSpec(LOW)
	end
	-- (iteration 10, team Mesh) per-biome Lighting / Atmosphere / ColorCorrection
	if V4.BiomeLighting then
		local ok, err = pcall(V4.BiomeLighting.init, LOW)
		if not ok then
			warn("[Trunkfall] BiomeLighting.init failed: " .. tostring(err))
		end
	end
	-- iteration 5 Phase B #3: the saved Effects setting, applied live
	table.insert(connections, {
		Disconnect = State.subscribe("gfx", function()
			local fx = State.gfx().fx
			if Particles.setFx then
				Particles.setFx(fx)
			end
			if V4.Juice and V4.Juice.setFx then
				V4.Juice.setFx(fx)
			end
			if V4.TalentFx and V4.TalentFx.setFx then
				V4.TalentFx.setFx(fx) -- (iteration 6, team Talents)
			end
			if V4.AM then
				V4.AM.setFx(fx) -- (iteration 10, team Mesh)
			end
		end, true),
	})
	-- v4: level-up burst in the world (own hero, during a run)
	table.insert(connections, {
		Disconnect = State.subscribe("hud", function(hud)
			local lv = if type(hud) == "table" then tonumber(hud.level) else nil
			if lv and V4.lastLevel and lv > V4.lastLevel and State.inCombat() and V4.Juice then
				local root = characterRoot(State.localUserId())
				if root then
					V4.Juice.levelUp(root.Position, Particles)
					-- (iteration 9, team Mesh) a happy face on a level-up
					if BotAnimator and BotAnimator.mood then
						BotAnimator.mood(State.localUserId(), "happy", 2)
					end
					punch(root.Position.X, root.Position.Z, 0.6)
				end
			end
			V4.lastLevel = lv
		end),
	})
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 3, render)

	table.insert(connections, {
		Disconnect = State.subscribe("extract", function()
			applySquadPortalTint()
		end),
	})
	local lastPhase: string? = nil
	table.insert(connections, {
		Disconnect = State.subscribe("run", function(run)
			local phase = if type(run) == "table" then run.phase else nil
			if phase ~= lastPhase then
				lastPhase = phase
				if phase ~= "Waves" and phase ~= "Boss" and phase ~= "StageClear" then
					FxController.clearWorld()
				end
				-- lobby island decor is hidden locally while this player is in a run
				local dl = visualModule("DetailLevel")
				if dl and type(dl.setLobbyHidden) == "function" then
					pcall(dl.setLobbyHidden, phase ~= nil and phase ~= "Lobby" and phase ~= "Results")
				end
				if phase == nil or phase == "Lobby" or phase == "Results" then
					V4.lastLevel = nil -- a new run starts at level 1: no burst
				end
				if phase == "Waves" or phase == nil or phase == "Lobby" or phase == "Results" then
					removePortal() -- a fresh arena (or the lobby) has no portal
					releaseFade()
					clearLoot() -- a fresh World: bag and ground ids restart
				end
			end
		end),
	})
	-- PartyHud (own squad) is authoritative for squad-mates' "downed"; enemy
	-- tags follow the server's Downed attribute instead (updateDownTags).
	table.insert(connections, {
		Disconnect = State.subscribe("party", function(party)
			if type(party) ~= "table" then
				return
			end
			for userId, d in downTags do
				if not d.enemy then
					local entry = party[userId]
					if entry == nil or entry.downed ~= true then
						removeDown(userId)
					end
				end
			end
		end),
	})
end

function FxController.destroy()
	for _, c in connections do
		c.Disconnect()
	end
	table.clear(connections)
	if bound then
		RunService:UnbindFromRenderStep(BIND_NAME)
		bound = false
	end
	FxController.clearWorld()
	if V4.Storm then
		pcall(V4.Storm.destroy)
	end
	clearLoot()
	for _, g in lootGuiPool do
		g:Destroy()
	end
	table.clear(lootGuiPool)
	removePortal()
	if HeroFx then
		pcall(HeroFx.clear)
	end
	if fadeGui then
		fadeGui:Destroy()
		fadeGui, fadeFrame = nil, nil
	end
	fade.state = "none"
	for _, n in numbers do
		n.att:Destroy()
	end
	for _, n in numberFree do
		n.att:Destroy()
	end
	table.clear(numbers)
	table.clear(numberFree)
	for _, a in rimPool do
		a:Destroy()
	end
	table.clear(rimPool)
	rimAnchor = nil
	if folder then
		folder:Destroy()
		folder = nil
	end
	table.clear(partPools)
end

return FxController
