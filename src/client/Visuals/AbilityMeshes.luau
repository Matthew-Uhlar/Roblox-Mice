--!strict
-- AbilityMeshes (iteration 10, team Mesh, client): pooled procedural meshes for
-- ability VFX (scripts/make-meshes.py `vfx_*`, one "body" piece each, drawn flat
-- Neon in the ability's colour). FxController owns the timing; this module owns
-- the pool, the caps and the Effects setting, plus the burn / chill status
-- visuals (embers / frost circling the target, stepped here).
--
--   AbilityMeshes.get(kind, color, scale) -> BasePart?   kind = bolt | cone |
--        shield | ember | frost; nil when off (Effects "off", Models: Classic,
--        USE_MESHES false), over the cap or the mesh is not loaded (headless:
--        AssetLoader skips loading, so never) and the caller keeps its part look
--        (iteration 11) kind = rind: the crystal ground drop, own cap KIND_CAP
--   AbilityMeshes.put(part)                 back to the pool (parked)
--   AbilityMeshes.size(kind) -> Vector3?    authored size of the mesh at scale 1
--   AbilityMeshes.coneSize(r, arc) -> Vector3?  a fan of radius r and arc (rad)
--   AbilityMeshes.status(ev)                Fx t = "status": kind "burn" | "chill",
--        n (or stacks), dur, id (hero) or eid (enemy), x / z; n <= 0 clears
--   AbilityMeshes.setLocator(fn)            fn(id?, eid?) -> (x?, y?, z?) target position
--   AbilityMeshes.step(dt)                  every frame (FxController.render)
--   AbilityMeshes.setFx(fx) / setLowSpec(b) the Effects setting / device class
--   AbilityMeshes.clear()                   release every status mesh
--
-- Budget: at most CAP[fx] live meshes (halved on low-spec), STATUS_PER[fx] per
-- status and STATUS_TARGETS[fx] status targets; parked meshes are kept up to
-- POOL per kind. Status meshes move through one BulkMoveTo with reused arrays.

local AbilityMeshes = {}

AbilityMeshes.NAMES = {
	bolt = "vfx_bolt",
	cone = "vfx_cone",
	shield = "vfx_shield",
	ember = "vfx_ember",
	frost = "vfx_frost",
	rind = "vfx_rind", -- (iteration 11) crystal ground drops (FxController pickups)
} :: { [string]: string }
AbilityMeshes.CAP = { full = 64, reduced = 24, off = 0 } :: { [string]: number }
-- (iteration 11) kinds with their own cap (not counted against CAP): rind drops
-- are many and small (96 triangles); over the cap the caller keeps its part look
AbilityMeshes.KIND_CAP = {
	rind = { full = 200, reduced = 80, off = 0 },
} :: { [string]: { [string]: number } }
AbilityMeshes.STATUS_PER = { full = 3, reduced = 1, off = 0 } :: { [string]: number }
AbilityMeshes.STATUS_TARGETS = { full = 24, reduced = 10, off = 0 } :: { [string]: number }
AbilityMeshes.LOW_MULT = 0.5
AbilityMeshes.POOL = 16
AbilityMeshes.RETRY = 5 -- s before a missing template is looked up again
AbilityMeshes.STATUS_COLORS = {
	burn = Color3.fromRGB(255, 120, 40),
	chill = Color3.fromRGB(150, 220, 255),
} :: { [string]: Color3 }

local PARK = CFrame.new(0, -5000, 0)
local CONE_HALF = math.rad(30) -- vfx_cone is authored as a 60 degree fan

local MeshModels: any = nil
do
	local inst = script.Parent:FindFirstChild("MeshModels")
	if inst and inst:IsA("ModuleScript") then
		local ok, mod = pcall(require, inst)
		MeshModels = if ok and type(mod) == "table" then mod else nil
	end
end

type Proto = { part: BasePart, size: Vector3 }
local protos: { [string]: Proto | false } = {}
local missingAt: { [string]: number } = {}
local pools: { [string]: { BasePart } } = {}
local kindOf: { [BasePart]: string } = {}
local live = 0
local liveKind: { [string]: number } = {}
local fx = "full"
local lowSpec = false
local folder: Folder? = nil

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "TrunkfallVfxMeshes"
	f.Parent = workspace
	folder = f
	return f
end

function AbilityMeshes.setFx(v: any)
	fx = if v == "reduced" or v == "off" then v else "full"
end

function AbilityMeshes.setLowSpec(b: boolean)
	lowSpec = b == true
end

function AbilityMeshes.mode(): string
	return fx
end

function AbilityMeshes.cap(): number
	local c = AbilityMeshes.CAP[fx] or 0
	return if lowSpec then math.floor(c * AbilityMeshes.LOW_MULT) else c
end

local function proto(kind: string): Proto?
	local name = AbilityMeshes.NAMES[kind]
	if not name or not MeshModels then
		return nil
	end
	local p = protos[name]
	if p then
		return p
	end
	if p == false and os.clock() < (missingAt[name] or 0) then
		return nil
	end
	local found: Proto? = nil
	local ok = pcall(function()
		local info = MeshModels.info(name)
		local template = MeshModels.template(name)
		if not info or not template then
			return
		end
		local part = template:FindFirstChild("body", true)
		if not (part and part:IsA("BasePart")) then
			part = template:FindFirstChildWhichIsA("BasePart", true)
		end
		local pc = info.pieces[1]
		if part and part:IsA("BasePart") and pc then
			found = { part = part, size = pc.size }
		end
	end)
	if ok and found then
		protos[name] = found
		return found
	end
	protos[name] = false
	missingAt[name] = os.clock() + AbilityMeshes.RETRY
	return nil
end

-- Whether `kind` can be drawn as a mesh right now (setting, switches, template).
function AbilityMeshes.available(kind: string): boolean
	if fx == "off" then
		return false
	end
	if MeshModels and MeshModels.allowed and not MeshModels.allowed() then
		return false
	end
	return proto(kind) ~= nil
end

function AbilityMeshes.size(kind: string): Vector3?
	local p = proto(kind)
	return if p then p.size else nil
end

-- Size of vfx_cone for a fan of radius r and full arc `arc` (radians).
function AbilityMeshes.coneSize(r: number, arc: number): Vector3?
	local s = AbilityMeshes.size("cone")
	if not s or s.Z <= 0 then
		return nil
	end
	local k = r / s.Z
	local half = math.clamp(arc * 0.5, math.rad(5), math.rad(80))
	local wide = math.clamp(math.tan(half) / math.tan(CONE_HALF), 0.15, 4)
	return Vector3.new(s.X * k * wide, math.max(0.15, s.Y * math.min(k, 3)), s.Z * k)
end

-- The cap for `kind`: its own KIND_CAP when it has one, else the shared CAP.
function AbilityMeshes.capFor(kind: string): number
	local kc = AbilityMeshes.KIND_CAP[kind]
	if not kc then
		return AbilityMeshes.cap()
	end
	local c = kc[fx] or 0
	return if lowSpec then math.floor(c * AbilityMeshes.LOW_MULT) else c
end

local function liveOf(kind: string): number
	return if AbilityMeshes.KIND_CAP[kind] then liveKind[kind] or 0 else live
end

function AbilityMeshes.get(kind: string, color: Color3, scale: number): BasePart?
	if liveOf(kind) >= AbilityMeshes.capFor(kind) or not AbilityMeshes.available(kind) then
		return nil
	end
	local pr = proto(kind) :: Proto
	local pool = pools[kind]
	local p: BasePart? = if pool then table.remove(pool) else nil
	if not p then
		local ok, c = pcall(function()
			return pr.part:Clone()
		end)
		if not ok or typeof(c) ~= "Instance" then
			return nil
		end
		local np = c :: BasePart
		for _, d in np:GetChildren() do
			d:Destroy() -- (the importer's SurfaceAppearance: flat Neon only)
		end
		np.Anchored = true
		np.CanCollide = false
		np.CanQuery = false
		np.CanTouch = false
		np.CastShadow = false
		np.Massless = true
		np.Material = Enum.Material.Neon
		pcall(function()
			(np :: any).TextureID = ""
		end)
		np.CFrame = PARK
		np.Parent = getFolder()
		p = np
	end
	local part = p :: BasePart
	part.Size = pr.size * math.max(0.05, scale)
	part.Color = color
	part.Transparency = 0
	kindOf[part] = kind
	if AbilityMeshes.KIND_CAP[kind] then
		liveKind[kind] = (liveKind[kind] or 0) + 1
	else
		live += 1
	end
	return part
end

function AbilityMeshes.put(p: BasePart?)
	if not p then
		return
	end
	local kind = kindOf[p]
	if not kind then
		return -- not ours, or already returned
	end
	kindOf[p] = nil
	if AbilityMeshes.KIND_CAP[kind] then
		liveKind[kind] = math.max(0, (liveKind[kind] or 0) - 1)
	else
		live = math.max(0, live - 1)
	end
	p.CFrame = PARK
	p.Transparency = 1
	local pool = pools[kind]
	if not pool then
		pool = {}
		pools[kind] = pool
	end
	if #pool < AbilityMeshes.POOL then
		table.insert(pool, p)
	else
		p:Destroy()
	end
end

----------------------------------------------------------------------
-- burn / chill status visuals
----------------------------------------------------------------------

type Status = {
	kind: string,
	id: number?,
	eid: number?,
	x: number,
	y: number,
	z: number,
	untilT: number,
	t: number,
	parts: { BasePart },
}
local statuses: { [string]: Status } = {}
local statusCount = 0
local clock = 0
local locate: ((number?, number?) -> (number?, number?, number?))? = nil
local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}

function AbilityMeshes.setLocator(fn: (number?, number?) -> (number?, number?, number?))
	locate = fn
end

local function dropStatus(key: string)
	local s = statuses[key]
	if not s then
		return
	end
	for _, p in s.parts do
		AbilityMeshes.put(p)
	end
	statuses[key] = nil
	statusCount -= 1
end

-- Fx `status` (Combat/World applyStatus): one entry per target and kind.
function AbilityMeshes.status(ev: any)
	if type(ev) ~= "table" then
		return
	end
	local kind = if ev.kind == "burn" or ev.kind == "chill" then ev.kind else nil
	if not kind then
		return
	end
	local id, eid = tonumber(ev.id), tonumber(ev.eid)
	if not id and not eid then
		return
	end
	local key = (if id then "h" .. tostring(id) else "e" .. tostring(eid)) .. kind
	local n = math.floor(tonumber(ev.n) or tonumber(ev.stacks) or 0)
	local want = math.min(n, AbilityMeshes.STATUS_PER[fx] or 0)
	if lowSpec then
		want = math.min(want, 1)
	end
	if want <= 0 then
		dropStatus(key)
		return
	end
	local s = statuses[key]
	if not s then
		if statusCount >= (AbilityMeshes.STATUS_TARGETS[fx] or 0) then
			return
		end
		s = {
			kind = kind,
			id = id,
			eid = eid,
			x = tonumber(ev.x) or 0,
			y = 0,
			z = tonumber(ev.z) or 0,
			untilT = 0,
			t = (if id then id else eid or 0) % 7,
			parts = {},
		}
		statuses[key] = s
		statusCount += 1
	end
	local st = s :: Status
	st.untilT = clock + math.clamp(tonumber(ev.dur) or 2.5, 0.2, 12)
	local mesh = if kind == "burn" then "ember" else "frost"
	local color = AbilityMeshes.STATUS_COLORS[kind]
	while #st.parts < want do
		local p = AbilityMeshes.get(mesh, color, if kind == "burn" then 1.1 else 1.0)
		if not p then
			break
		end
		table.insert(st.parts, p)
	end
	while #st.parts > want do
		AbilityMeshes.put(table.remove(st.parts))
	end
	if #st.parts == 0 then
		dropStatus(key)
	end
end

function AbilityMeshes.step(dt: number)
	clock += dt
	if statusCount == 0 then
		return
	end
	local count = 0
	for key, s in statuses do
		if clock >= s.untilT or fx == "off" then
			dropStatus(key)
			continue
		end
		s.t += dt
		if locate then
			local x, y, z = locate(s.id, s.eid)
			if x and z then
				s.x, s.y, s.z = x, y or 0, z
			end
		end
		local n = #s.parts
		local fade = math.clamp((s.untilT - clock) / 0.3, 0, 1)
		for i, p in s.parts do
			local a = s.t * (if s.kind == "burn" then 2.2 else 0.8) + (i - 1) / n * math.pi * 2
			local cf: CFrame
			if s.kind == "burn" then
				-- embers circle the body and flicker upward
				local lift = (s.t * 1.6 + i * 0.37) % 1
				cf = CFrame.new(s.x + math.cos(a) * 1.4, s.y + 1 + lift * 1.6, s.z + math.sin(a) * 1.4)
					* CFrame.Angles(0, -a, math.sin(s.t * 9 + i) * 0.25)
				p.Transparency = 0.15 + 0.75 * lift * lift + (1 - fade) * 0.85
			else
				-- frost crystals crust round the feet, slowly turning
				cf = CFrame.new(s.x + math.cos(a) * 1.2, s.y + 0.05, s.z + math.sin(a) * 1.2)
					* CFrame.Angles(0, -a, 0.15)
				p.Transparency = 0.2 + (1 - fade) * 0.8
			end
			count += 1
			moveParts[count] = p
			moveCFrames[count] = cf
		end
	end
	for i = #moveParts, count + 1, -1 do
		moveParts[i] = nil
		moveCFrames[i] = nil
	end
	if count > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function AbilityMeshes.clear()
	for key in statuses do
		dropStatus(key)
	end
	statusCount = 0
end

function AbilityMeshes.stats(): { live: number, statuses: number, rind: number }
	return { live = live, statuses = statusCount, rind = liveKind.rind or 0 }
end

return AbilityMeshes
