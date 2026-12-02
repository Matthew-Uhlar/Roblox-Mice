--!strict
-- SquadFx (iteration 9, team Client): Ele-Phantom's cloak and Herd Formation in
-- the world. FxController forwards to it (its chunk is at Luau's local limit):
--   SquadFx.setup(deps)          FxController's particle / text / disc helpers
--   SquadFx.ability(kind, ev)    ability kinds cloak / cloak_end / cloak_refused
--                                (they carry no x/z: drawn at the caster)
--   SquadFx.formation(ev)        Fx {t="formation", id, links, mates, broken}
--   SquadFx.step(dt)             every frame (cloak scan + shimmer, rings)
--   SquadFx.myFormation()        the local hero's last formation (HUD chip)
--
-- Cloak contract (lead): model attribute "Cloaked" = true (CombatService /
-- BotService). Own squad: translucent; rivals: Visuals/Cloak's shimmer within
-- 18 studs, hidden beyond (Util/HerdView). Without Visuals/Cloak: a plain
-- LocalTransparencyModifier + a faint Highlight. The Effects setting "off"
-- drops the glass / ripple and the particles; the hiding itself is gameplay
-- and always applies.

local Players = game:GetService("Players")

local Client = script.Parent.Parent
local State = require(script.Parent.State)
local HerdView = require(Client.Util.HerdView)

local SquadFx = {}

export type Deps = {
	particles: any,
	text: (x: number, z: number, text: string, color: Color3, big: boolean) -> (),
	disc: (x: number, z: number, r: number, color: Color3, life: number, alpha: number) -> (),
	rootOf: (id: number) -> BasePart?,
	gy: (x: number, z: number) -> number,
	low: boolean,
}

local deps: Deps? = nil

local Cloak: any = nil
do
	local folder = Client:FindFirstChild("Visuals")
	local inst = folder and folder:FindFirstChild("Cloak")
	if inst and inst:IsA("ModuleScript") then
		local ok, mod = pcall(require, inst)
		if ok and type(mod) == "table" and type(mod.apply) == "function" then
			Cloak = mod
		end
	end
end
local GLASS0 = if Cloak then Cloak.GLASS else false
local RIPPLE0 = if Cloak then Cloak.RIPPLE else 0

SquadFx.COLOR = Color3.fromRGB(150, 120, 230) -- the cloak violet
SquadFx.FORM_COLOR = Color3.fromRGB(255, 214, 92) -- formation gold
SquadFx.BROKEN_COLOR = Color3.fromRGB(235, 90, 70)
SquadFx.SCAN = 0.1 -- s between cloak scans

function SquadFx.setup(d: Deps)
	deps = d
end

local function fxMode(): string
	local ok, g = pcall(State.gfx)
	return if ok and type(g) == "table" then tostring(g.fx) else "full"
end

local function modelRoot(m: Instance): BasePart?
	local r = m:FindFirstChild("HumanoidRootPart")
	if r and r:IsA("BasePart") then
		return r
	end
	if m:IsA("Model") and m.PrimaryPart then
		return m.PrimaryPart
	end
	return m:FindFirstChildWhichIsA("BasePart", true)
end

----------------------------------------------------------------------
-- Cloak
----------------------------------------------------------------------

type Fallback = { saved: { [BasePart]: number }, hl: Highlight? }
local cloaked: { [Instance]: { strength: number, at: number } } = {}
local fallback: { [Instance]: Fallback } = {}
local scanAcc = 0
local clock = 0

local function fallbackApply(m: Instance, strength: number?)
	local f = fallback[m]
	if strength == nil then
		if f then
			for p, ltm in f.saved do
				if p.Parent then
					p.LocalTransparencyModifier = ltm
				end
			end
			if f.hl then
				f.hl:Destroy()
			end
			fallback[m] = nil
		end
		return
	end
	if not f then
		f = { saved = {}, hl = nil }
		fallback[m] = f
	end
	local fb = f :: Fallback
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			if fb.saved[d] == nil then
				fb.saved[d] = d.LocalTransparencyModifier
			end
			d.LocalTransparencyModifier = strength
		end
	end
	if strength < 1 then
		local hl = fb.hl
		if not hl then
			local h = Instance.new("Highlight")
			h.Name = "CloakShimmer"
			h.DepthMode = Enum.HighlightDepthMode.Occluded
			h.FillColor = SquadFx.COLOR
			h.OutlineColor = SquadFx.COLOR
			h.Adornee = m
			h.Parent = m
			fb.hl = h
			hl = h
		end
		local hh = hl :: Highlight
		hh.FillTransparency = 0.92
		hh.OutlineTransparency = if strength >= HerdView.RIVAL then 0.75 else 0.5
		hh.Enabled = true
	elseif fb.hl then
		fb.hl.Enabled = false
	end
end

local function setCloak(m: Instance, strength: number?)
	local e = cloaked[m]
	if strength == nil then
		if e then
			cloaked[m] = nil
			if Cloak then
				pcall(Cloak.apply, m, false)
			else
				fallbackApply(m, nil)
			end
		end
		return
	end
	-- re-apply on a change, and every second (gear / suit parts added mid-cloak)
	if e and e.strength == strength and clock - e.at < 1 then
		return
	end
	cloaked[m] = { strength = strength, at = clock }
	if Cloak then
		pcall(Cloak.apply, m, true, strength)
	else
		fallbackApply(m, strength)
	end
end

-- Is this model a cloaked rival you cannot see (other systems hide their extras)?
function SquadFx.hiddenRival(m: Instance): boolean
	local e = cloaked[m]
	return e ~= nil and e.strength >= HerdView.HIDDEN
end

local function scanCloaks()
	local myId = State.localUserId()
	local mySq = State.mySquad()
	local me = Players.LocalPlayer
	local myRoot = me and me.Character and modelRoot(me.Character)
	local center: Vector3? = if myRoot
		then myRoot.Position
		else (if workspace.CurrentCamera then workspace.CurrentCamera.Focus.Position else nil)
	local seen: { [Instance]: boolean } = {}
	local function consider(m: Instance, id: number?)
		if m:GetAttribute("Cloaked") ~= true then
			return
		end
		seen[m] = true
		local sq = m:GetAttribute("Squad")
		local squad: number? = if type(sq) == "number" then sq else (if id then State.squadOf(id) else nil)
		local own = (id ~= nil and id == myId) or (mySq ~= nil and squad == mySq)
		local root = modelRoot(m)
		local dist = if center and root then (root.Position - center).Magnitude else math.huge
		local s = if Cloak and type(Cloak.strengthFor) == "function"
			then Cloak.strengthFor(own, dist)
			else HerdView.cloakStrength(own, dist)
		setCloak(m, s)
	end
	for _, plr in Players:GetPlayers() do
		if plr.Character then
			consider(plr.Character, plr.UserId)
		end
	end
	local bots = workspace:FindFirstChild("Bots")
	if bots then
		for _, m in bots:GetChildren() do
			consider(m, tonumber(m:GetAttribute("BotId")))
		end
	end
	for m in cloaked do
		if not seen[m] or not m.Parent then
			setCloak(m, nil)
		end
	end
end

function SquadFx.ability(kind: string, ev: any)
	local d = deps
	local id = tonumber(ev.id)
	if not d or not id then
		return
	end
	local root = d.rootOf(id)
	if not root then
		return -- a rival out of range (the server filters those anyway)
	end
	local pos = root.Position
	local x, z = pos.X, pos.Z
	local mine = id == State.localUserId()
	local extra = fxMode() ~= "off"
	local n = if d.low then 6 else 14
	if kind == "cloak" then
		d.disc(x, z, 5, SquadFx.COLOR, 0.5, 0.35)
		if extra then
			d.particles.burst("boomSmoke", pos, if d.low then 2 else 4, SquadFx.COLOR)
			d.particles.burst("glint", pos + Vector3.new(0, 1.5, 0), n, SquadFx.COLOR)
		end
		scanAcc = math.huge -- apply the cloak this frame, not on the next scan
	elseif kind == "cloak_end" then
		local reason = tostring(ev.reason or "")
		local loud = reason == "revealed" or reason == "attack" or reason == "cast" or reason == "storm"
		if extra then
			d.particles.burst("glint", pos + Vector3.new(0, 1.5, 0), if loud then n else 4, SquadFx.COLOR)
		end
		if loud then
			d.disc(x, z, 4, if reason == "revealed" then SquadFx.BROKEN_COLOR else SquadFx.COLOR, 0.35, 0.3)
		end
		scanAcc = math.huge
	end
	if mine or (kind == "cloak_end" and ev.reason == "revealed") then
		local text = HerdView.cloakText(kind, ev.reason)
		if text and (mine or kind ~= "cloak_refused") then
			d.text(
				x,
				z,
				text,
				if kind == "cloak" then SquadFx.COLOR else SquadFx.BROKEN_COLOR,
				kind ~= "cloak_end"
			)
		end
	end
end

----------------------------------------------------------------------
-- Herd Formation rings
----------------------------------------------------------------------

type Form = { links: { string }, mates: number, broken: boolean }
type Ring = { part: BasePart, id: number, shown: number }
local forms: { [number]: Form } = {}
local rings: { [number]: Ring } = {}
local ringFolder: Folder? = nil

local function getRingPart(): BasePart
	if not ringFolder or not ringFolder.Parent then
		local f = Instance.new("Folder")
		f.Name = "TrunkfallHerdRings"
		f.Parent = workspace
		ringFolder = f
	end
	local p = Instance.new("Part")
	p.Name = "HerdRing"
	p.Shape = Enum.PartType.Cylinder
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Size = Vector3.new(0.06, 7, 7)
	p.Transparency = 1
	p.Parent = ringFolder
	return p
end

local function dropRing(id: number)
	local r = rings[id]
	if r then
		r.part:Destroy()
		rings[id] = nil
	end
end

function SquadFx.formation(ev: any)
	local id = tonumber(ev.id)
	if not id then
		return
	end
	local links: { string } = {}
	if type(ev.links) == "table" then
		for _, l in ev.links do
			table.insert(links, tostring(l))
		end
	end
	local old = forms[id]
	forms[id] = { links = links, mates = tonumber(ev.mates) or 0, broken = ev.broken == true }
	-- a pulse when a link is gained (own squad only)
	local d = deps
	if d and #links > (if old then #old.links else 0) and State.squadOf(id) == State.mySquad() then
		local root = d.rootOf(id)
		if root then
			d.disc(root.Position.X, root.Position.Z, 8, SquadFx.FORM_COLOR, 0.6, 0.4)
			if id == State.localUserId() and fxMode() ~= "off" then
				d.particles.burst(
					"glint",
					root.Position + Vector3.new(0, 2, 0),
					if d.low then 4 else 10,
					SquadFx.FORM_COLOR
				)
			end
		end
	end
end

function SquadFx.myFormation(): Form?
	local id = State.localUserId()
	return if id then forms[id] else nil
end

local function updateRings(dt: number)
	local d = deps
	local mySq = State.mySquad()
	for id, f in forms do
		local root = if d then d.rootOf(id) else nil
		local show, broken = HerdView.ringFor(f.links, f.broken, mySq ~= nil and State.squadOf(id) == mySq)
		if root and (show or broken) then
			local r = rings[id]
			if not r then
				r = { part = getRingPart(), id = id, shown = 0 }
				rings[id] = r
			end
			local ring = r :: Ring
			ring.shown = math.min(1, ring.shown + dt * 3)
			local pos = root.Position
			local y = if d then d.gy(pos.X, pos.Z) else pos.Y - 3
			local size = 6.5 + math.min(#f.links, 4) * 0.6
			ring.part.Size = Vector3.new(0.06, size, size)
			ring.part.Color = if broken then SquadFx.BROKEN_COLOR else SquadFx.FORM_COLOR
			local base = if broken then 0.85 else 0.55
			ring.part.Transparency = 1 - (1 - (base + 0.08 * math.sin(clock * 3))) * ring.shown
			ring.part.CFrame = CFrame.new(pos.X, y + 0.1, pos.Z) * CFrame.Angles(0, 0, math.pi / 2)
		else
			dropRing(id)
		end
	end
	for id in rings do
		if not forms[id] then
			dropRing(id)
		end
	end
end

function SquadFx.clear()
	table.clear(forms)
	for id in rings do
		dropRing(id)
	end
	for m in cloaked do
		setCloak(m, nil)
	end
end

function SquadFx.step(dt: number)
	clock += dt
	if Cloak then
		local off = fxMode() == "off"
		Cloak.GLASS = GLASS0 and not off
		Cloak.RIPPLE = if off then 0 else RIPPLE0
	end
	scanAcc += dt
	if scanAcc >= SquadFx.SCAN then
		scanAcc = 0
		scanCloaks()
	end
	if Cloak and next(cloaked) ~= nil then
		pcall(Cloak.step, dt)
	end
	updateRings(dt)
end

-- A new arena / the lobby: forget formations.
State.subscribe("run", function(run: any)
	local phase = if type(run) == "table" then run.phase else nil
	if phase == nil or phase == "Lobby" or phase == "Results" then
		table.clear(forms)
	end
end)

return SquadFx
