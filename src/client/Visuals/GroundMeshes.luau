--!strict
-- GroundMeshes (iteration 9, team Mesh, client): per-biome ground detail meshes
-- (gd_grass_tuft, gd_pebbles, gd_cheese_crumbs from scripts/make-meshes.py)
-- streamed round the camera by DetailStreamer (which calls GroundMeshes.step).
--
-- Like GroundScatter, the floor is cut into CELL-stud cells with PER_CELL
-- deterministic items each (hash of the arena's DecorSeed and the cell), kept
-- off the boss pad, obstacles, POIs and signature features; only cells within
-- VIEW of the camera focus are drawn, nearest first, at most MAX meshes (MAX_MOBILE
-- on phones, none on low-spec devices), at most BUILDS new meshes per step,
-- released meshes parked in a per-mesh pool. Each biome (arena attribute
-- Theme) has its own mix and flat tints (MeshModels.paint). All local and
-- non-colliding: the server part budget (MapBudget) is untouched. Nothing
-- happens when a mesh is missing, Config/Visuals.USE_MESHES is false or the
-- player picked Models: Classic (GroundScatter's parts stay either way).
--
--   GroundMeshes.init(lowSpec, mobile)
--   GroundMeshes.step(dt, focus)
--   GroundMeshes.clear()
--   GroundMeshes.itemsAt(theme, seed, cx, cz) -> {{x, z, mesh, scale, yaw, color?}}   pure

local GroundMeshes = {}

GroundMeshes.CELL = 20
GroundMeshes.PER_CELL = 2
GroundMeshes.VIEW = 64
GroundMeshes.MAX = 110
GroundMeshes.MAX_MOBILE = 40
GroundMeshes.BUILDS = 12
GroundMeshes.POOL = 40
GroundMeshes.REFRESH = 0.3

local rgb = Color3.fromRGB
local PARK = CFrame.new(0, -5000, 0)

type Kind = { mesh: string, lo: number, hi: number, colors: { Color3 }? }
local function k(mesh: string, lo: number, hi: number, colors: { Color3 }?): Kind
	return { mesh = "gd_" .. mesh, lo = lo, hi = hi, colors = colors }
end

-- per biome: a weighted mix (listed twice = twice as likely); colors = flat
-- tints (nil = the mesh's own texture)
GroundMeshes.THEMES = {
	plains = {
		k("grass_tuft", 1.1, 1.8),
		k("grass_tuft", 1, 1.6),
		k("pebbles", 1, 1.6),
		k("cheese_crumbs", 1.2, 1.8),
	},
	forest = {
		k("grass_tuft", 1.1, 1.8, { rgb(60, 130, 56), rgb(80, 148, 60) }),
		k("pebbles", 1, 1.6, { rgb(118, 120, 110), rgb(96, 110, 84) }),
		k("cheese_crumbs", 1.1, 1.6),
	},
	jungle = {
		k("grass_tuft", 1.4, 2.2, { rgb(40, 130, 56), rgb(70, 160, 60) }),
		k("grass_tuft", 1.2, 2, { rgb(52, 140, 50) }),
		k("pebbles", 1, 1.5, { rgb(110, 120, 100) }),
	},
	beach = {
		k("pebbles", 1, 1.7, { rgb(200, 186, 160), rgb(236, 226, 210) }),
		k("cheese_crumbs", 1.1, 1.6),
		k("grass_tuft", 1, 1.5, { rgb(160, 170, 96) }),
	},
	tundra = {
		k("pebbles", 1.1, 1.8, { rgb(150, 160, 180), rgb(220, 232, 245) }),
		k("grass_tuft", 0.9, 1.4, { rgb(170, 196, 186) }),
	},
	volcano = {
		k("pebbles", 1.1, 1.9, { rgb(50, 42, 42), rgb(80, 70, 68) }),
		k("cheese_crumbs", 1, 1.5, { rgb(170, 110, 60) }),
	},
	swamp = {
		k("grass_tuft", 1.2, 2, { rgb(100, 120, 60), rgb(80, 110, 50) }),
		k("pebbles", 1, 1.6, { rgb(84, 92, 78) }),
	},
	moon = {
		k("pebbles", 1.1, 1.9, { rgb(200, 205, 230), rgb(120, 125, 150) }),
		k("cheese_crumbs", 1.1, 1.7, { rgb(240, 236, 200) }), -- moon cheese
	},
	ocean = {
		k("pebbles", 1, 1.6, { rgb(150, 170, 175), rgb(110, 130, 140) }),
		k("grass_tuft", 1.2, 2, { rgb(60, 150, 90) }), -- sea grass
	},
} :: { [string]: { Kind } }

local MeshModels: any = nil
local ArenaHeight: any = nil
do
	for name, set in { MeshModels = true, ArenaHeight = false } do
		local inst = script.Parent:FindFirstChild(name)
		if inst and inst:IsA("ModuleScript") then
			local ok, mod = pcall(require, inst)
			if ok and type(mod) == "table" then
				if set then
					MeshModels = mod
				else
					ArenaHeight = mod
				end
			end
		end
	end
end

type Item = { x: number, z: number, mesh: string, scale: number, yaw: number, color: Color3? }
type Placed = { prop: any, mesh: string }

local enabled = true
local cap = GroundMeshes.MAX
local folder: Folder? = nil
local arenaRef: Instance? = nil
local arenaR = 0
local theme = "plains"
local seed = 1
local keep: { { x: number, z: number, r: number } } = {}
local cells: { [number]: { Placed } } = {}
local cellItems: { [number]: { Item } } = {}
local pools: { [string]: { any } } = {}
local count = 0
local refreshAt = 0
local stats = { placed = 0, built = 0, reused = 0 }
GroundMeshes.stats = stats

local U32 = 4294967296
local function hash(a: number, b: number, c: number): number
	local h = bit32.bxor((a * 73856093) % U32, (b * 19349663) % U32, (c * 83492791) % U32)
	h = bit32.bxor(h, bit32.rshift(h, 13))
	h = (h * 69069 + 12345) % U32
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h / U32
end

local function cellKey(ix: number, iz: number): number
	return (ix + 4096) * 8192 + (iz + 4096)
end

-- Pure: the items of cell (cx, cz) (no exclusions).
function GroundMeshes.itemsAt(themeId: string, s: number, cx: number, cz: number): { Item }
	local kinds = GroundMeshes.THEMES[themeId] or GroundMeshes.THEMES.plains
	local cell = GroundMeshes.CELL
	local sd = math.floor(s) % 100000 + 17
	local out = {}
	for i = 1, GroundMeshes.PER_CELL do
		local u = hash(cx, cz, sd * 5 + i)
		local v = hash(cz + i * 7, sd, cx)
		local w = hash(sd + i * 3, cx * 5, cz * 3)
		local kd = kinds[1 + math.floor(w * #kinds) % #kinds]
		local cols = kd.colors
		table.insert(out, {
			x = (cx + 0.1 + u * 0.8) * cell,
			z = (cz + 0.1 + v * 0.8) * cell,
			mesh = kd.mesh,
			scale = kd.lo + (kd.hi - kd.lo) * ((u + v) % 1),
			yaw = w * 6.28,
			color = if cols then cols[1 + math.floor(v * 997) % #cols] else nil,
		})
	end
	return out
end

local function blocked(x: number, z: number): boolean
	local d2 = x * x + z * z
	if d2 > (arenaR - 4) ^ 2 or d2 < 22 * 22 then
		return true
	end
	for _, c in keep do
		local dx, dz = x - c.x, z - c.z
		if dx * dx + dz * dz < c.r * c.r then
			return true
		end
	end
	return false
end

local function readArena(arena: Instance)
	arenaRef = arena
	arenaR = tonumber(arena:GetAttribute("Radius")) or 0
	local th = arena:GetAttribute("Theme")
	theme = if type(th) == "string" then th else tostring(arena:GetAttribute("MapId") or "plains")
	seed = tonumber(arena:GetAttribute("DecorSeed")) or 1
	table.clear(keep)
	for _, fname in { "Obstacles", "POIs", "Signature", "Biome" } do
		local f = arena:FindFirstChild(fname)
		if f then
			for _, m in f:GetChildren() do
				local x, z = tonumber(m:GetAttribute("X")), tonumber(m:GetAttribute("Z"))
				if x and z then
					local r = (tonumber(m:GetAttribute("Radius")) or 6) + (if fname == "POIs" then 8 else 2)
					table.insert(keep, { x = x, z = z, r = r })
				end
			end
		end
	end
	table.clear(cellItems)
end

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "TrunkfallGroundMeshes"
	f.Parent = workspace
	folder = f
	return f
end

local function park(pl: Placed)
	local pool = pools[pl.mesh]
	if not pool then
		pool = {}
		pools[pl.mesh] = pool
	end
	if #pool < GroundMeshes.POOL then
		for _, p in pl.prop.parts do
			p.CFrame = PARK
		end
		table.insert(pool, pl.prop)
	else
		for _, p in pl.prop.parts do
			p:Destroy()
		end
	end
	count -= 1
	stats.placed = count
end

local function releaseCell(key: number)
	local list = cells[key]
	if list then
		for _, pl in list do
			park(pl)
		end
		cells[key] = nil
	end
end

local function place(it: Item): Placed?
	local pool = pools[it.mesh]
	local prop = if pool and #pool > 0 then table.remove(pool) else nil
	if prop then
		MeshModels.rescaleProp(prop, it.scale)
		stats.reused += 1
	else
		prop = MeshModels.prop(it.mesh, it.scale, getFolder())
		if not prop then
			return nil
		end
		stats.built += 1
		for _, p in prop.parts do
			p.CastShadow = false
		end
	end
	for i in prop.parts do
		MeshModels.paint(prop.built, i, it.color)
	end
	local gy = if ArenaHeight then ArenaHeight.at(it.x, it.z) else 0
	local base = CFrame.new(it.x, gy, it.z) * CFrame.Angles(0, it.yaw, 0)
	for i, p in prop.parts do
		p.CFrame = base * prop.offsets[i]
	end
	count += 1
	stats.placed = count
	return { prop = prop, mesh = it.mesh }
end

function GroundMeshes.init(lowSpec: boolean, mobile: boolean)
	enabled = not lowSpec
	cap = if mobile then GroundMeshes.MAX_MOBILE else GroundMeshes.MAX
end

function GroundMeshes.clear()
	for key in cells do
		releaseCell(key)
	end
	table.clear(cellItems)
	arenaRef = nil
end

function GroundMeshes.step(dt: number, focus: Vector3)
	if not MeshModels then
		return
	end
	refreshAt -= dt
	if refreshAt > 0 then
		return
	end
	refreshAt = GroundMeshes.REFRESH
	if not enabled or not MeshModels.allowed() then
		if next(cells) ~= nil then
			GroundMeshes.clear()
		end
		return
	end
	local arena = workspace:FindFirstChild("Arena")
	if arena ~= arenaRef then
		GroundMeshes.clear()
		if arena and (tonumber(arena:GetAttribute("Radius")) or 0) > 0 then
			readArena(arena)
		end
	end
	if not arenaRef then
		return
	end
	local cell = GroundMeshes.CELL
	local view = GroundMeshes.VIEW
	local fx, fz = math.floor(focus.X / cell), math.floor(focus.Z / cell)
	local span = math.ceil(view / cell)
	local order: { { number } } = {}
	for dx = -span, span do
		for dz = -span, span do
			local d2 = (dx * dx + dz * dz) * cell * cell
			if d2 <= view * view then
				table.insert(order, { d2, fx + dx, fz + dz, cellKey(fx + dx, fz + dz) })
			end
		end
	end
	table.sort(order, function(a, b)
		return a[1] < b[1]
	end)
	-- the nearest cells that fit under the cap
	local want: { [number]: boolean } = {}
	local budget = cap
	local wanted: { { number } } = {}
	for _, o in order do
		local key = o[4]
		local items = cellItems[key]
		if not items then
			items = {}
			for _, it in GroundMeshes.itemsAt(theme, seed, o[2], o[3]) do
				-- (Visual QA) not across a plateau cliff edge
				local cliff = ArenaHeight ~= nil and ArenaHeight.onStep(it.x, it.z, 1.5 * it.scale)
				if not blocked(it.x, it.z) and not cliff then
					table.insert(items, it)
				end
			end
			cellItems[key] = items
		end
		if #items > budget then
			break
		end
		budget -= #items
		want[key] = true
		table.insert(wanted, o)
	end
	for key in cells do
		if not want[key] then
			releaseCell(key)
		end
	end
	local builds = 0
	for _, o in wanted do
		local key = o[4]
		if not cells[key] then
			if builds >= GroundMeshes.BUILDS then
				break
			end
			local list = {}
			local missing = false
			for _, it in cellItems[key] do
				local pl = place(it)
				if not pl then
					missing = true -- not uploaded / loaded yet: retried next refresh
					break
				end
				table.insert(list, pl)
				builds += 1
			end
			if missing and #list == 0 then
				break
			end
			cells[key] = list
		end
	end
end

return GroundMeshes
