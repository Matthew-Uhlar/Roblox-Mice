--!strict
-- Cloak (iteration 9, team Mesh, client): the cloak shimmer for Ele-Phantom's
-- `cloak` (docs/iter/9/PLAN.md §A). A cloaked hero is drawn as a faint
-- distortion: its visible parts turn to Glass (refraction on capable devices)
-- with a high LocalTransparencyModifier that ripples part by part. Everything
-- is local to this client (nothing replicates, the server's look is kept and
-- restored exactly). Team Client wires it (who is cloaked, who may see the
-- shimmer: own squad / rivals within the reveal range).
--
--   Cloak.apply(model, on, strength?)   strength 0..1: 1 = barely there
--                                       (rivals in range), 0.6 = clearly ghosted
--                                       (yourself / your squad); default 0.85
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
type Entry = { strength: number, parts: { [BasePart]: Saved }, order: { BasePart } }

local cloaked: { [Instance]: Entry } = {}
local t = 0

local function shimmerAt(strength: number, i: number): number
	return math.clamp(strength + math.sin(t * Cloak.SPEED + i * 0.9) * Cloak.RIPPLE, 0, 0.98)
end

local function restore(e: Entry)
	for p, sv in e.parts do
		if p.Parent then
			p.LocalTransparencyModifier = sv.ltm
			p.Material = sv.material
		end
	end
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
		e = { strength = 0.85, parts = {}, order = {} }
		cloaked[model] = e
	end
	local entry = e :: Entry
	entry.strength = math.clamp(tonumber(strength) or 0.85, 0, 0.98)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and not entry.parts[d] and d.Transparency < 1 and d.LocalTransparencyModifier < 1 then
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
