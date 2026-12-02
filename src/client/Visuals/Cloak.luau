--!strict
-- Cloak (iteration 9, team Mesh, client): the cloak shimmer for Ele-Phantom's
-- `cloak` (docs/iter/9/PLAN.md §A). A cloaked hero is drawn as a faint
-- distortion: its visible parts turn to Glass (refraction on capable devices)
-- with a high LocalTransparencyModifier that ripples part by part. Everything
-- is local to this client (nothing replicates, the server's look is kept and
-- restored exactly). Team Client wires it (who is cloaked, who may see the
-- shimmer: own squad / rivals within the reveal range).
--
--   Cloak.apply(model, on, strength?)   strength 0..1: 0.9 = barely there
--                                       (rivals in range), 0.6 = clearly ghosted
--                                       (yourself / your squad), 1 = hidden;
--                                       default 0.85 (call again to change it)
--   Cloak.strengthFor(ownSquad, dist)   the contract: own squad 0.6, rivals
--                                       0.9 within REVEAL (18) studs, else 1
--   Cloak.step(dt)                      every frame: the shimmer ripple
--   Cloak.isCloaked(model) -> boolean   (BotAnimator leaves the face alone)
--   Cloak.clear()                       uncloak everything
--
-- Parts already hidden on this client (the other look of a MeshSet model,
-- LocalTransparencyModifier 1) stay hidden. Parts added while cloaked (gear,
-- a rebuilt suit) are picked up by the next Cloak.apply(model, true).

local Cloak = {}

Cloak.GLASS = true -- Glass material: the background shows through bent
Cloak.RIPPLE = 0.08 -- shimmer amplitude (transparency)
Cloak.SPEED = 7 -- ripple speed

type Saved = { ltm: number, material: Enum.Material }
-- (iteration 9 QC) effects turned off while fully hidden: Enabled (Trail / ParticleEmitter /
-- Beam / Light) or Transparency (Decal / Texture), restored on reveal / uncloak
type FxSaved = { enabled: boolean?, transparency: number? }
type Entry = {
	strength: number,
	parts: { [BasePart]: Saved },
	order: { BasePart },
	fx: { [Instance]: FxSaved },
}

local cloaked: { [Instance]: Entry } = {}
local t = 0

local function shimmerAt(strength: number, i: number): number
	if strength >= 1 then
		return 1 -- hidden (a rival beyond the reveal range)
	end
	return math.clamp(strength + math.sin(t * Cloak.SPEED + i * 0.9) * Cloak.RIPPLE, 0, 0.98)
end

-- The lead's contract (model attribute "Cloaked" = true): your own squad sees a
-- translucent ghost, rivals see the shimmer within REVEAL studs and nothing
-- beyond. -> the strength to pass to Cloak.apply.
Cloak.REVEAL = 18
Cloak.OWN = 0.6
Cloak.RIVAL = 0.9
function Cloak.strengthFor(ownSquad: boolean, distance: number): number
	if ownSquad then
		return Cloak.OWN
	end
	return if distance <= Cloak.REVEAL then Cloak.RIVAL else 1
end

-- (iteration 9 QC) the effects a fully hidden rival must not show
local function hideFx(e: Entry, d: Instance)
	if e.fx[d] then
		return
	end
	if d:IsA("Trail") or d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Light") then
		local inst = d :: any
		e.fx[d] = { enabled = inst.Enabled }
		inst.Enabled = false
	elseif d:IsA("Decal") then -- Decal and Texture
		e.fx[d] = { transparency = d.Transparency }
		d.Transparency = 1
	end
end

local function restoreFx(e: Entry)
	for d, sv in e.fx do
		if d.Parent then
			if sv.enabled ~= nil then
				(d :: any).Enabled = sv.enabled
			elseif sv.transparency ~= nil then
				(d :: any).Transparency = sv.transparency
			end
		end
	end
	table.clear(e.fx)
end

local function restore(e: Entry)
	for p, sv in e.parts do
		if p.Parent then
			p.LocalTransparencyModifier = sv.ltm
			p.Material = sv.material
		end
	end
	restoreFx(e)
end

function Cloak.isCloaked(model: Instance?): boolean
	return model ~= nil and cloaked[model] ~= nil
end

function Cloak.apply(model: Instance, on: boolean, strength: number?)
	local e = cloaked[model]
	if not on then
		if e then
			restore(e)
			cloaked[model] = nil
		end
		return
	end
	if not e then
		e = { strength = 0.85, parts = {}, order = {}, fx = {} }
		cloaked[model] = e
	end
	local entry = e :: Entry
	entry.strength = math.clamp(tonumber(strength) or 0.85, 0, 1)
	local hidden = entry.strength >= 1 -- (iteration 9 QC) effects off only while fully hidden
	if not hidden then
		restoreFx(entry)
	end
	for _, d in model:GetDescendants() do
		if hidden then
			hideFx(entry, d)
		end
		if
			d:IsA("BasePart")
			and not entry.parts[d]
			and d.Transparency < 1
			and d.LocalTransparencyModifier < 1
		then
			entry.parts[d] = { ltm = d.LocalTransparencyModifier, material = d.Material }
			table.insert(entry.order, d)
			if Cloak.GLASS and d.Material ~= Enum.Material.Neon then
				d.Material = Enum.Material.Glass
			end
			d.LocalTransparencyModifier = shimmerAt(entry.strength, #entry.order)
		end
	end
end

function Cloak.step(dt: number)
	if next(cloaked) == nil then
		return
	end
	t += dt
	for model, e in cloaked do
		if not model.Parent then
			cloaked[model] = nil
			continue
		end
		for i, p in e.order do
			if p.Parent then
				p.LocalTransparencyModifier = shimmerAt(e.strength, i)
			end
		end
	end
end

function Cloak.clear()
	for _, e in cloaked do
		restore(e)
	end
	table.clear(cloaked)
end

return Cloak
