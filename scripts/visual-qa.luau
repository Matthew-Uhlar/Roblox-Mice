--!nocheck
-- visual-qa.luau (Visual QA): exports the scenes scripts/visual-qa.py checks for
-- clipping, floating and grounding. It runs the REAL assembly code, so the
-- checks use the same offsets the game uses:
--
--   lune run scripts/visual-qa.luau <out.json> [heroes|bosses|arenas]
--
-- Fake imported mesh templates (one MeshPart per piece of every
-- assets/models/meshes/meshes.json model, tagged QaMesh / QaPiece, like
-- tests/specs/RuntimeMeshes.spec.luau) are put in ReplicatedStorage
-- .TrunkfallAssets, then, inside the headless runtime emulator (tests/runtime):
--
--   heroes  server Visuals/BotModel (Herd Suit, MeshSuit body + class suit +
--           weapon mesh, ClassGear hat / face / back) per class, at rest and in
--           the client's BotAnimator poses (Rig.pose + Rig.rootPose); and every
--           class x skin through Visuals/HeroDecor on a blocky R15 stand-in
--           (where the ClassSkins accessories are worn).
--   bosses  client Visuals/MeshModels boss meshes posed like HordeRenderer:
--           Rig.rootPose("boss") + Spec anim channels + Visuals/BossAnim clip
--           keys (wind-up and strike samples) about each piece's joint.
--   arenas  server ArenaBuilder per map (seeded POI layout), the Rind Gate
--           (portal / extraction gate) at the centre and on each plateau, an
--           objective yard (every objective POI + the Cheese Vault), then the
--           client's MeshDress (landmarks, props, objectives), GroundMeshes
--           and GroundScatter placing their meshes / parts; plus the plateaus.
--
-- Every exported part: n (name), cls, shape, size, cf (12 numbers), set
-- (MeshSet), bone, mesh / piece (template it came from), g (QA group), t.
-- Nothing in src/ or tests/runtime is modified (modules are wrapped in memory).

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local Inst = require("../tests/runtime/Instance")
local Runtime = require("../tests/runtime/Runtime")

local outPath = process.args[1] or "assets/previews/_scenes/visual-qa.json"
local only = process.args[2]

local INFO = serde.decode("json", fs.readFile("assets/models/meshes/meshes.json"))
local V3, CF = roblox.Vector3.new, roblox.CFrame.new

local function cfList(cf)
	return { cf:GetComponents() }
end
local function v3(v)
	return { v.X, v.Y, v.Z }
end

local function partRecord(p, cf)
	local shape = "Block"
	local cls = p.ClassName
	if cls == "Part" or cls == "SpawnLocation" then
		shape = p.Shape.Name
	elseif cls == "WedgePart" then
		shape = "Wedge"
	elseif cls == "CornerWedgePart" then
		shape = "CornerWedge"
	elseif cls == "MeshPart" then
		shape = "Mesh"
	end
	local sm = p:FindFirstChildOfClass("SpecialMesh")
	if sm and sm.MeshType == roblox.Enum.MeshType.Sphere then
		shape = "Egg"
	end
	return {
		n = p.Name,
		cls = cls,
		shape = shape,
		size = v3(p.Size),
		cf = cfList(cf or p.CFrame),
		set = p:GetAttribute("MeshSet"),
		bone = p:GetAttribute("Bone"),
		cond = p:GetAttribute("FaceCond"),
		mesh = p:GetAttribute("QaMesh"),
		piece = p:GetAttribute("QaPiece"),
		g = p:GetAttribute("QaGroup"),
		t = p.Transparency,
		color = { math.floor(p.Color.R * 255), math.floor(p.Color.G * 255), math.floor(p.Color.B * 255) },
		neon = p.Material == roblox.Enum.Material.Neon,
	}
end

local function visibleParts(root)
	local out = {}
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 0.99 and d.Position.Y > -1000 then
			table.insert(out, d)
		end
	end
	return out
end

local rt = Runtime.new({ root = "." })
local G = rt:baseGlobals()
local scene = { heroes = {}, avatars = {}, bosses = {}, arenas = {}, notes = {} }

local function note(s)
	table.insert(scene.notes, s)
	print("  note: " .. s)
end

-- fake imported templates + asset ids (server context: client modules run here too)
rt:asServer(function()
	local RS = G.game:GetService("ReplicatedStorage")
	local folder = RS:FindFirstChild("TrunkfallAssets") or G.Instance.new("Folder")
	folder.Name = "TrunkfallAssets"
	for name, e in INFO do
		if type(e.pieces) ~= "table" then
			continue
		end
		local m = G.Instance.new("Model")
		m.Name = name
		for _, pc in e.pieces do
			local p = G.Instance.new("MeshPart")
			p.Name = pc.name
			p.Size = V3(pc.size[1], pc.size[2], pc.size[3])
			p.CFrame = CF(pc.center[1], pc.center[2], pc.center[3])
			p:SetAttribute("QaMesh", name)
			p:SetAttribute("QaPiece", pc.name)
			p.Parent = m
		end
		m.Parent = folder
	end
	folder.Parent = RS
	local ids = rt:serverModule("ReplicatedStorage.Shared.Config.AssetIds")
	for name in INFO do
		ids[name] = 1
	end
end)

local function tagAll(parts, group)
	for _, p in parts do
		local ok, isPart = pcall(function()
			return p:IsA("BasePart")
		end)
		if ok and isPart and p:GetAttribute("QaGroup") == nil then
			p:SetAttribute("QaGroup", group)
		end
	end
	return parts
end

-- wraps module functions so the parts they return carry a QA group
local function wrap(mod, fname, group)
	local orig = mod[fname]
	mod[fname] = function(...)
		local r = table.pack(orig(...))
		if type(r[1]) == "table" then
			local g = if type(group) == "function" then group(...) else group
			tagAll(r[1], g)
		end
		return table.unpack(r, 1, r.n)
	end
end

------------------------------------------------------------------------------------------
-- heroes
------------------------------------------------------------------------------------------
if not only or only == "heroes" then
	rt:asServer(function()
		local Classes = rt:serverModule("ReplicatedStorage.Shared.Config.Classes")
		local ClassSkins = rt:serverModule("ReplicatedStorage.Shared.Config.ClassSkins")
		local ClassGear = rt:serverModule("ServerScriptService.Server.Visuals.ClassGear")
		local MeshSuit = rt:serverModule("ServerScriptService.Server.Visuals.MeshSuit")
		local BotModel = rt:serverModule("ServerScriptService.Server.Visuals.BotModel")
		local HeroDecor = rt:serverModule("ServerScriptService.Server.Visuals.HeroDecor")
		local AscensionLooks = rt:serverModule("ServerScriptService.Server.Visuals.AscensionLooks")
		local BotAnimator = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.BotAnimator")
		local Rig = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.Rig")
		wrap(ClassGear, "hat", "hat")
		wrap(ClassGear, "face", "face")
		wrap(ClassGear, "back", "back")
		wrap(ClassGear, "weapon", "weapon")
		wrap(ClassGear, "accessory", function(_, _, _, accId)
			return "acc:" .. tostring(accId)
		end)
		wrap(MeshSuit, "weapon", "weapon_mesh")
		do
			local orig = MeshSuit.suit
			MeshSuit.suit = function(model)
				local out = orig(model)
				for _, p in out do
					p:SetAttribute("QaGroup", "suit:" .. string.gsub(p.Name, "^Mesh_Suit_", ""))
				end
				return out
			end
		end
		wrap(AscensionLooks, "add", function(_, look)
			return "asc:" .. tostring(look)
		end)

		local function poseScenes(m, cid)
			local r = BotAnimator.compile(m)
			if not r then
				note("BotAnimator.compile failed for " .. cid)
				return {}
			end
			local poses = {}
			local function add(name, setup)
				local st = Rig.newState(0)
				setup(st)
				local D = Rig.newPose()
				Rig.pose("elephant", st, D, r.scale or 1, 1)
				local rp = Rig.rootPose("elephant", st, r.scale or 1)
				r.D = D
				Rig.solve(r.rig, rp, D, r.A)
				local cfs = {}
				for wi, w in r.welds do
					local b = r.rig.partBone[wi]
					local c0 = if b ~= 0 then r.A[b] * r.rig.partLocal[wi] else rp * r.rest[wi]
					cfs[w.Part1] = c0
				end
				table.insert(poses, { name = name, cfs = cfs })
			end
			add("idle", function(st)
				st.t = 0.7
			end)
			for i, g in { 0, 0.5, 1, 1.5 } do
				add("walk" .. i, function(st)
					st.t = 1.2 + g
					st.moving = 1
					st.gait = g * math.pi
				end)
			end
			for _, s in { 0.15, 0.3, 0.42, 0.6, 0.8 } do
				add("attack@" .. s, function(st)
					st.t = 1.5
					st.swingKind = BotAnimator.SWING[cid] or "melee"
					st.swing = s
				end)
			end
			for _, c in { 0.15, 0.3, 0.6, 0.85 } do
				add("ability@" .. c, function(st)
					st.t = 1.5
					st.cast = c
				end)
			end
			add("hit", function(st)
				st.t = 1.5
				st.flinch = 0.25
				st.hitX, st.hitZ = 0.7, -0.7
			end)
			add("downed", function(st)
				st.t = 2
				st.downed = 1
			end)
			for _, v in { 0.2, 0.5 } do
				add("revive@" .. v, function(st)
					st.t = 2
					st.revive = v
				end)
			end
			return poses
		end

		local function export(m, kind, cid, skin)
			local list = visibleParts(m)
			local rec = { kind = kind, class = cid, skin = skin, parts = {}, poses = {} }
			for _, p in list do
				table.insert(rec.parts, partRecord(p))
			end
			return rec, list
		end

		for _, cid in Classes.ORDER do
			local m = BotModel.build({ id = 0, name = cid, classId = cid }, 1, { suit = true })
			local rec, list = export(m, "suit", cid, nil)
			rec.scale = m:GetAttribute("RigScale")
			for _, ps in poseScenes(m, cid) do
				local cfs = {}
				for i, p in list do
					local c0 = ps.cfs[p]
					cfs[i] = if c0 then cfList(c0) else false
				end
				table.insert(rec.poses, { name = ps.name, cfs = cfs })
			end
			table.insert(scene.heroes, rec)
			m:Destroy()
		end
		for _, look in { "bull", "matriarch", "ancient" } do
			local m = BotModel.build(
				{ id = 0, name = look, classId = "elephante", ascLook = look },
				1,
				{ suit = true }
			)
			local rec = export(m, "asc", "elephante", look)
			rec.scale = m:GetAttribute("RigScale")
			table.insert(scene.heroes, rec)
			m:Destroy()
		end

		-- (iteration 11) class x skin on the Herd Suit: the skin accessory on the elephant
		for _, skin in ClassSkins.LIST do
			local m = BotModel.build(
				{ id = 0, name = skin.id, classId = skin.classId, skinId = skin.id },
				1,
				{ suit = true }
			)
			local rec = export(m, "suitskin", skin.classId, skin.id)
			rec.scale = m:GetAttribute("RigScale")
			local _, attach = ClassGear.accessoryOf(skin.id)
			rec.attach = attach
			table.insert(scene.heroes, rec)
			m:Destroy()
		end

		-- class x skin on the R15 stand-in (HeroDecor's avatar path wears the accessory)
		local R15 = {
			{ "HumanoidRootPart", { 2, 2, 1 }, { 0, 3, 0 }, 1 },
			{ "Head", { 1.2, 1.2, 1.2 }, { 0, 5.1, 0 } },
			{ "UpperTorso", { 2, 1.6, 1 }, { 0, 3.7, 0 } },
			{ "LowerTorso", { 2, 0.4, 1 }, { 0, 2.7, 0 } },
			{ "LeftUpperArm", { 1, 1.2, 1 }, { -1.5, 3.8, 0 } },
			{ "RightUpperArm", { 1, 1.2, 1 }, { 1.5, 3.8, 0 } },
			{ "LeftHand", { 1, 0.9, 1 }, { -1.5, 2.75, 0 } },
			{ "RightHand", { 1, 0.9, 1 }, { 1.5, 2.75, 0 } },
			{ "LeftUpperLeg", { 1, 2.5, 1 }, { -0.5, 1.25, 0 } },
			{ "RightUpperLeg", { 1, 2.5, 1 }, { 0.5, 1.25, 0 } },
		}
		local skins = {}
		for _, cid in Classes.ORDER do
			table.insert(skins, { cid, nil })
		end
		for _, skin in ClassSkins.LIST do
			table.insert(skins, { skin.classId, skin.id })
		end
		for _, e in skins do
			local cid, sid = e[1], e[2]
			local char = G.Instance.new("Model")
			char.Name = "Hero_" .. cid
			for _, d in R15 do
				local part = G.Instance.new("Part")
				part.Name = d[1]
				part.Size = V3(d[2][1], d[2][2], d[2][3])
				part.CFrame = CF(d[3][1], d[3][2], d[3][3])
				part.Transparency = d[4] or 0
				part.Anchored = true
				part:SetAttribute("QaGroup", "avatar")
				part.Parent = char
			end
			HeroDecor.apply(char, cid, sid, nil)
			local _, attach = ClassGear.accessoryOf(sid)
			local rec = export(char, "avatar", cid, sid)
			rec.attach = attach
			table.insert(scene.avatars, rec)
			char:Destroy()
		end
	end)
	print(string.format("heroes: %d suits, %d avatars", #scene.heroes, #scene.avatars))
end

------------------------------------------------------------------------------------------
-- bosses (HordeRenderer's mesh boss path)
------------------------------------------------------------------------------------------
if not only or only == "bosses" then
	rt:asServer(function()
		local Bosses = rt:serverModule("ReplicatedStorage.Shared.Config.Bosses")
		local BossModels = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.BossModels")
		local MeshModels = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.MeshModels")
		local BossAnim = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.BossAnim")
		local Rig = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.Rig")
		local Spec = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.Spec")
		local holder = G.Instance.new("Folder")
		holder.Name = "QaBosses"
		holder.Parent = G.workspace
		for _, id in Bosses.ORDER do
			local name = MeshModels.resolve("boss_" .. id) -- a fixed _v2 revision (HordeRenderer)
			local tmpl = MeshModels.template(name)
			local spec = BossModels.build(id, Bosses.get(id))
			if not tmpl or not spec then
				note("no mesh template for " .. name)
				continue
			end
			local r = spec.radius
			local b = MeshModels.build(tmpl, name, r, holder, false)
			if not b then
				note("MeshModels.build failed for " .. name)
				continue
			end
			local tele = Rig.BOSS_TELE and Rig.BOSS_TELE[id] or nil
			for _, sp in b.specs do
				sp.tele = if sp.mesh
					then (tele and (tele[sp.mesh] or (sp.follow and tele[sp.follow])))
					else nil
				sp.clips = if sp.mesh then BossAnim.track(id, sp.follow or sp.mesh) else nil
			end
			local rec = { id = id, mesh = name, radius = r, pieces = {}, frames = {} }
			for i, p in b.parts do
				local sp = b.specs[i]
				table.insert(rec.pieces, { piece = sp.mesh, cond = sp.cond, size = v3(p.Size), mesh = name })
			end
			local k = r * 0.5
			-- clips: every authored clip + the boss's default variant
			local clips = {}
			local seen = {}
			for clip in BossAnim.BOSS[id] or {} do
				if not seen[clip] then
					seen[clip] = true
					table.insert(clips, clip)
				end
			end
			for _, v in (Rig.BOSS_VARIANTS and Rig.BOSS_VARIANTS[id]) and { Rig.BOSS_VARIANTS[id] } or {} do
				if type(v) == "string" and not seen[v] then
					seen[v] = true
					table.insert(clips, v)
				end
			end
			if #clips == 0 then
				table.insert(clips, "slam")
			end
			table.sort(clips)
			local samples = { { "rest", 0, 0 } }
			for _, w in { 0.5, 1 } do
				table.insert(samples, { "wind", w, 0 })
			end
			for _, s in { 0.1, 0.2, 0.35, 0.5, 0.7, 0.9 } do
				table.insert(samples, { "strike", 0, s })
			end
			for _, clip in clips do
				for _, smp in samples do
					if smp[1] == "rest" and clip ~= clips[1] then
						continue
					end
					local ps = Rig.newState(0)
					ps.t = 1.3
					ps.variant = clip
					ps.windup = smp[2]
					ps.strike = smp[3]
					local rp = Rig.rootPose("boss", ps, k * 1.6)
					local root = rp
					local cfs = {}
					for i in b.parts do
						local sp = b.specs[i]
						local cf
						if sp.anim and sp.anim.kind ~= "pulse" then
							cf = root * Spec.pose(sp, ps.t, 0.15)
						else
							cf = root * sp.offset
						end
						if (sp.tele or sp.clips) and (ps.windup > 0 or ps.strike > 0) then
							local tr = if sp.clips
								then BossAnim.pose(sp.clips, ps)
								else Rig.telePose(sp.tele, ps)
							if tr ~= roblox.CFrame.identity then
								local j = sp.joint
								cf = root * (j * tr * j:Inverse() * root:ToObjectSpace(cf))
							end
						end
						cfs[i] = cfList(cf)
					end
					table.insert(rec.frames, {
						clip = clip,
						phase = smp[1],
						t = if smp[1] == "wind" then smp[2] else smp[3],
						cfs = cfs,
					})
				end
			end
			for _, p in b.parts do
				p:Destroy()
			end
			table.insert(scene.bosses, rec)
		end
		holder:Destroy()
	end)
	print(string.format("bosses: %d", #scene.bosses))
end

------------------------------------------------------------------------------------------
-- arenas: grounding of landmarks, props, objectives, ground meshes and scatter
------------------------------------------------------------------------------------------
if not only or only == "arenas" or (only and string.sub(only, 1, 4) == "map:") then
	local mapOnly = if only and string.sub(only, 1, 4) == "map:" then string.sub(only, 5) else nil
	rt:asServer(function()
		local ArenaBuilder = rt:serverModule("ServerScriptService.Server.Services.ArenaBuilder")
		local Maps = rt:serverModule("ReplicatedStorage.Shared.Config.Maps")
		local Pois = rt:serverModule("ReplicatedStorage.Shared.Combat.Pois")
		local PoiModels = rt:serverModule("ServerScriptService.Server.Visuals.PoiModels")
		local PoiDefs = rt:serverModule("ReplicatedStorage.Shared.Config.Pois")
		local Rng = rt:serverModule("ReplicatedStorage.Shared.Util.Rng")
		local MeshDress = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.MeshDress")
		local GroundMeshes = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.GroundMeshes")
		local GroundScatter =
			rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.GroundScatter")
		-- dress everything in one pass (module fields are read at step time)
		MeshDress.VIEW, MeshDress.MAX, MeshDress.BUILDS, MeshDress.MAX_SLACK = 1e5, 100000, 100000, 0
		GroundMeshes.MAX, GroundMeshes.BUILDS = 100000, 100000
		MeshDress.init(false)
		GroundMeshes.init(false, false)
		pcall(GroundScatter.init, false, false)
		-- terrain relief (cosmetic mounds and micro bumps: small balls rising less
		-- than a stud above Y = 0) is ground too; plateaus come from ArenaBuilder
		local relief = {}
		local TM = Inst.reg(Inst.METHODS, "Terrain")
		local fillBall = TM.FillBall
		TM.FillBall = function(t, c, r, mat, ...)
			if mat ~= roblox.Enum.Material.Air and r <= 10 and c.Y + r > 0.02 and c.Y + r < 1.0 then
				table.insert(relief, { x = c.X, z = c.Z, y = c.Y, r = r })
			end
			return fillBall(t, c, r, mat, ...)
		end
		local gate = "obj_portal"
		MeshDress.portalMesh = function()
			return gate
		end
		local YARD = { "caravan", "beacon", "rescue_cage", "miniboss_camp", "cheese_vault", "power_totem" }

		local function propRecord(prop, kind, mesh, x, z, extra)
			local rec = { kind = kind, mesh = mesh, x = x, z = z, parts = {} }
			for _, p in prop do
				if p.Position.Y > -1000 then
					table.insert(rec.parts, partRecord(p))
				end
			end
			for k2, v in extra or {} do
				rec[k2] = v
			end
			return rec
		end

		for _, mapId in Maps.ORDER do
			if mapOnly and mapOnly ~= mapId then
				continue
			end
			local seed = 1234
			table.clear(relief)
			-- client caches (ArenaHeight re-reads the arena's Heights every 0.5 s of
			-- virtual time) must see this map: step the emulator clock (no frames run)
			rt.S.now += 1
			local layout = Pois.layout(Rng.new(seed):fork(7), mapId, Pois.arenaRadius(mapId))
			local arena = ArenaBuilder.build(mapId, seed, { pois = layout })
			local model = arena.model
			local plateaus = {}
			for _, p in ArenaBuilder.plateaus or {} do
				table.insert(plateaus, { x = p.x, z = p.z, r = p.r, h = p.h, rw = p.rw, ramps = p.ramps })
			end
			local rec = {
				map = mapId,
				radius = arena.radius,
				plateaus = plateaus,
				relief = table.clone(relief),
				objects = {},
			}
			-- objective yard: every objective POI built by the server's PoiModels,
			-- spread on a ring at half radius (real placement uses the same builder)
			local yard = G.Instance.new("Folder")
			yard.Name = "POIs_QA"
			for i, id in YARD do
				local a = (i - 0.5) / #YARD * math.pi * 2 + 0.3
				local x, z = math.cos(a) * arena.radius * 0.55, math.sin(a) * arena.radius * 0.55
				local pm = G.Instance.new("Model")
				pm.Name = "POI_" .. id
				pm:SetAttribute("PoiId", id)
				pm:SetAttribute("X", x)
				pm:SetAttribute("Z", z)
				pm:SetAttribute("QaYard", true)
				local def = PoiDefs.get(id)
				local c = def and def.color or { 255, 200, 60 }
				local okB, errB = pcall(
					PoiModels.build,
					pm,
					id,
					x,
					z,
					roblox.Color3.fromRGB(250, 220, 110),
					roblox.Color3.fromRGB(c[1], c[2], c[3]),
					Rng.new(7),
					{ kind = id, x = x, z = z, r = 6 }
				)
				if not okB then
					note(mapId .. ": PoiModels.build " .. id .. " failed: " .. tostring(errB))
				end
				pm.Parent = yard
			end
			yard.Parent = model

			-- the Rind Gate at the centre and on every plateau centre (the storm's
			-- last circle, where RunDirector opens it, can land on one)
			local gateSpots = { { 0, 0, "centre" } }
			for i, p in plateaus do
				table.insert(gateSpots, { p.x, p.z, "plateau" .. i })
			end
			for _, gname in { "obj_portal", "obj_extract_gate" } do
				gate = gname
				for _, spot in gateSpots do
					ArenaBuilder.buildPortal(spot[1], spot[2], roblox.Color3.fromRGB(255, 204, 51))
					MeshDress.clear()
					MeshDress.step(10, V3(spot[1], 0, spot[2]))
					local f = G.workspace:FindFirstChild("TrunkfallMeshDress")
					local gm = model:FindFirstChild(ArenaBuilder.PORTAL_NAME)
					local parts = {}
					for _, p in (f and f:GetDescendants() or {}) do
						if
							p:IsA("BasePart")
							and p:GetAttribute("QaMesh") == gname
							and p.Position.Y > -1000
						then
							table.insert(parts, p)
						end
					end
					local partsGate = {}
					for _, p in (gm and visibleParts(gm) or {}) do
						if p.Material ~= roblox.Enum.Material.Neon then
							table.insert(partsGate, partRecord(p))
						end
					end
					local r2 = propRecord(parts, "objective", gname, spot[1], spot[2], { where = spot[3] })
					r2.partModel = partsGate
					table.insert(rec.objects, r2)
				end
			end
			ArenaBuilder.clearPortal()
			gate = "obj_portal"

			-- everything else MeshDress dresses (one step, unlimited view)
			MeshDress.clear()
			MeshDress.step(10, V3(0, 0, 0))
			local f = G.workspace:FindFirstChild("TrunkfallMeshDress")
			local byProp = {}
			for _, p in (f and f:GetChildren() or {}) do
				if p:IsA("BasePart") and p.Position.Y > -1000 then
					table.insert(byProp, p)
				end
			end
			-- group the dressed parts by their target model: re-derive from the
			-- targets' X/Z (MeshDress places each prop at the target's X/Z)
			local targets = {}
			for _, fo in model:GetChildren() do
				local obstacle = fo.Name == "Obstacles"
				if fo:IsA("Folder") or fo:IsA("Model") then
					for _, m in fo:GetChildren() do
						if m:IsA("Model") then
							local mesh = MeshDress.meshFor(m, obstacle)
							local x, z = tonumber(m:GetAttribute("X")), tonumber(m:GetAttribute("Z"))
							if x == nil or z == nil then
								local p = m:GetPivot().Position
								x, z = p.X, p.Z
							end
							if mesh then
								local kind = if obstacle
									then "landmark"
									elseif string.sub(mesh, 1, 4) == "obj_" then "objective"
									else "prop"
								local partsM = {}
								for _, p in visibleParts(m) do
									if p.Material ~= roblox.Enum.Material.Neon then
										table.insert(partsM, partRecord(p))
									end
								end
								table.insert(targets, {
									m = m,
									mesh = mesh,
									x = x,
									z = z,
									kind = kind,
									yard = m:GetAttribute("QaYard") == true,
									partModel = partsM,
								})
							end
						end
					end
				end
			end
			-- assign each dressed MeshPart to the nearest target with its mesh name
			local buckets = {}
			for _, p in byProp do
				local mn = p:GetAttribute("QaMesh")
				local best, bd = nil, math.huge
				for ti, t in targets do
					if t.mesh == mn then
						local dx, dz = p.Position.X - t.x, p.Position.Z - t.z
						local d = dx * dx + dz * dz
						if d < bd then
							best, bd = ti, d
						end
					end
				end
				if best then
					buckets[best] = buckets[best] or {}
					table.insert(buckets[best], p)
				end
			end
			for ti, t in targets do
				local parts = buckets[ti]
				if parts then
					local r2 = propRecord(parts, t.kind, t.mesh, t.x, t.z, { yard = t.yard, name = t.m.Name })
					r2.partModel = t.partModel
					table.insert(rec.objects, r2)
				end
			end
			MeshDress.clear()

			-- ground detail meshes (GroundMeshes) and part scatter (GroundScatter) at a
			-- few camera foci spread over the arena
			local foci = { V3(0, 0, 0) }
			for i = 0, 5 do
				local a = i / 6 * math.pi * 2
				table.insert(foci, V3(math.cos(a) * arena.radius * 0.6, 0, math.sin(a) * arena.radius * 0.6))
			end
			for _, p in plateaus do
				table.insert(foci, V3(p.x, 0, p.z))
			end
			local seenG = {}
			local nG, nS = 0, 0
			for _, fc in foci do
				GroundMeshes.step(10, fc)
				local gf = G.workspace:FindFirstChild("TrunkfallGroundMeshes")
				-- one record per placed item: parts sharing a template, grouped by position
				local items = {}
				for _, p in (gf and gf:GetChildren() or {}) do
					if p:IsA("BasePart") and p.Position.Y > -1000 then
						local key = p:GetAttribute("QaMesh")
							.. "@"
							.. string.format(
								"%.1f,%.1f",
								math.floor(p.Position.X / 3),
								math.floor(p.Position.Z / 3)
							)
						items[key] = items[key] or {}
						table.insert(items[key], p)
					end
				end
				for key, parts in items do
					if not seenG[key] and nG < 400 then
						seenG[key] = true
						nG += 1
						local c = parts[1].Position
						table.insert(
							rec.objects,
							propRecord(parts, "ground", parts[1]:GetAttribute("QaMesh"), c.X, c.Z)
						)
					end
				end
				local okS = pcall(GroundScatter.step, 10, fc)
				local sf = okS and G.workspace:FindFirstChild("TrunkfallScatter")
				for _, p in (sf and sf:GetDescendants() or {}) do
					if p:IsA("BasePart") and p.Position.Y > -1000 and p.Transparency < 0.99 then
						local key = string.format("s%.2f,%.2f", p.Position.X, p.Position.Z)
						if not seenG[key] and nS < 600 then
							seenG[key] = true
							nS += 1
							table.insert(rec.objects, {
								kind = "scatter",
								mesh = p.Shape.Name,
								x = p.Position.X,
								z = p.Position.Z,
								parts = { partRecord(p) },
							})
						end
					end
				end
			end
			pcall(GroundMeshes.clear)
			pcall(GroundScatter.clear)
			table.insert(scene.arenas, rec)
			print(string.format("arena %-10s objects=%d plateaus=%d", mapId, #rec.objects, #plateaus))
			ArenaBuilder.clear()
		end
	end)
end

fs.writeFile(outPath, serde.encode("json", scene))
print("wrote " .. outPath)
