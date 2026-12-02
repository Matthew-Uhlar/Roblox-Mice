-- iter7 (team Mesh): the real client renderer (Controllers/HordeRenderer +
-- Visuals/MeshModels) with and without procedural mesh assets.
--   * no assets: every mouse / champion is a part model, no errors.
--   * assets present (fake imported models in ReplicatedStorage.TrunkfallAssets:
--     one MeshPart per piece, re-centred on its bounds and at a foreign unit
--     scale, like the importer; ids added to the client's AssetIds): mice and
--     champions are built from MeshParts posed by the rig, the far LOD and the
--     fallback for a missing / broken template still use parts, hit flashes go
--     through the texture-swap tint (TextureID cleared, then restored).
--   * MeshModels directly: scale from MeshData radius, pivots from the authored
--     centres, boss anim channels, crown condition, paint round trip.
local T = require("../lib/Test")
local Runtime = require("../runtime/Runtime")
local Driver = require("../runtime/Driver")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local INFO = serde.decode("json", fs.readFile("assets/models/meshes/meshes.json")) :: { [string]: any }
local IMPORT_SCALE = 3 -- the fake importer's unit scale (must not matter)
local TEX = "rbxassetid://424242"
local MISSING = "mouse_chonk" -- no template at all
local BROKEN = "mouse_carrier" -- template without its tail piece

local function scenario(withMeshes: boolean, meshesOff: boolean?)
	local rt = Runtime.new({ root = ".", dt = 1 / 30 })
	rt:startServer()
	local RD = rt:serverModule("ServerScriptService.Server.Services.RunDirector")
	RD.WAVE_SECONDS = 20
	Driver.powerUp(rt, 25)
	local G = rt:baseGlobals()
	if withMeshes then
		rt:asServer(function()
			local RS = G.game:GetService("ReplicatedStorage")
			local folder = RS:FindFirstChild("TrunkfallAssets") or G.Instance.new("Folder")
			folder.Name = "TrunkfallAssets"
			for name, e in INFO do
				if name == MISSING or type(e.pieces) ~= "table" then
					continue
				end
				local m = G.Instance.new("Model")
				m.Name = name
				for _, pc in e.pieces do
					if name == BROKEN and pc.name == "tail" then
						continue
					end
					local p = G.Instance.new("MeshPart")
					p.Name = pc.name
					p.Size = G.Vector3.new(pc.size[1], pc.size[2], pc.size[3]) * IMPORT_SCALE
					p.CFrame = G.CFrame.new(
						G.Vector3.new(pc.center[1], pc.center[2], pc.center[3]) * IMPORT_SCALE
							+ G.Vector3.new(7, 0, 3)
					)
					p.TextureID = TEX
					p.Parent = m
				end
				m.Parent = folder
			end
			folder.Parent = RS
		end)
	end
	rt:advance(1)
	local player, client = rt:addPlayer({ userId = 717171, name = "MeshTester" })
	rt:advance(2)
	if withMeshes then
		local ids = rt:require(client, rt:find("ReplicatedStorage.Shared.Config.AssetIds", client))
		for name in INFO do
			ids[name] = 1
		end
	end
	if meshesOff then
		-- the live kill switch (Shared.Config.Visuals.USE_MESHES), as a publish would set it
		rt:require(client, rt:find("ReplicatedStorage.Shared.Config.Visuals", client)).USE_MESHES = false
	end
	local horde = rt:clientModule(client, "Client.Controllers.HordeRenderer")
	Driver.autoplay(rt, client, function(kind)
		return if kind == "extract" then "Stay" elseif kind == "route" then "risk" else nil
	end)
	rt:setWalker(player, Driver.circleWalker(rt, 18, 10))
	rt:click(client, Driver.findButton(rt, client, "TrunkfallLobby", "READY"))
	T.truthy(
		rt:runUntil(function()
			return RD.getPhase() == "Waves"
		end, 30),
		"reached Waves"
	)
	rt:advance(24) -- mice, hits and the first champions
	local folder = rt:find("Workspace.TrunkfallHorde", client)
	local meshParts, parts, flat = 0, 0, 0
	rt:runIn(client, function()
		for _, x in folder:GetDescendants() do
			if x:IsA("BasePart") and x.Position.Y > -1000 and x.Transparency < 1 then
				if x:IsA("MeshPart") then
					meshParts += 1
					if x.TextureID == "" and x.Material ~= G.Enum.Material.Neon then
						flat += 1
					end
				else
					parts += 1
				end
			end
		end
	end)
	return {
		rt = rt,
		horde = horde,
		player = player,
		client = client,
		stats = table.clone(horde.meshStats),
		meshParts = meshParts,
		parts = parts,
		flatNow = flat,
		G = G,
	}
end

-- iteration 8 helpers: a bot model (server copy and this client's view)
local function botParts(r: any): (any, any)
	local bots = r.rt:find("Workspace.Bots")
	local bot = bots and bots:GetChildren()[1]
	if not bot then
		return nil, nil
	end
	return bot, r.rt:find("Workspace.Bots." .. bot.Name, r.client)
end
local function ltm(r: any, model: any, name: string): number?
	return r.rt:runIn(r.client, function()
		local p = model:FindFirstChild(name, true)
		return if p then p.LocalTransparencyModifier else nil
	end)
end
local function meshDressStats(r: any): any
	return r.rt:clientModule(r.client, "Client.Visuals.MeshDress").stats
end
local function buildTurret(r: any): any
	local BuildModels = r.rt:clientModule(r.client, "Client.Visuals.BuildModels")
	return r.rt:runIn(r.client, function()
		local t = BuildModels.turret({})
		local b = BuildModels.barricade({ len = 10 })
		return { turret = t.meshed == true, barricade = b.meshed == true, parts = #b.parts }
	end)
end

T.describe("HordeRenderer without mesh assets", function()
	local r = scenario(false)
	T.it("draws part models only, no errors", function()
		T.eq(r.stats.mesh, 0, "no mesh sets")
		T.truthy(r.stats.parts > 0, "part models built: " .. r.stats.parts)
		T.eq(r.meshParts, 0, "no MeshParts on screen")
		T.truthy(r.parts > 0, "parts on screen: " .. r.parts)
		r.rt:assertClean(nil, "no meshes")
	end)
	T.it("(iter8) heroes, landmarks, props and builds keep their part models", function()
		local bot = botParts(r)
		T.truthy(bot, "a bot")
		T.falsy(bot:FindFirstChild("Mesh_body"), "no mesh suit")
		T.eq(meshDressStats(r).dressed, 0, "nothing dressed")
		local b = buildTurret(r)
		T.falsy(b.turret, "part turret")
		T.falsy(b.barricade, "part barricade")
	end)
end)

T.describe("HordeRenderer with mesh assets", function()
	local r = scenario(true)
	T.it("builds mice / champions from the meshes and falls back to parts", function()
		T.truthy(r.stats.mesh > 0, "mesh sets built: " .. r.stats.mesh)
		T.truthy(r.meshParts > 0, "MeshParts on screen: " .. r.meshParts)
		-- (which kinds spawn is random: the missing / broken fallbacks are checked directly below)
		T.truthy(r.stats.lod > 0, "far mice switched to the 3-part LOD: " .. r.stats.lod)
	end)
	T.it("hit flashes use the texture-swap tint", function()
		T.truthy(r.stats.flat > 0, "flat paints: " .. r.stats.flat)
	end)
	T.it("(iter8) bots wear the hero_elephant mesh + class weapon mesh, rigged", function()
		local bot, view = botParts(r)
		T.truthy(bot and view, "a bot")
		local body = bot:FindFirstChild("Mesh_body")
		T.truthy(body, "mesh body piece")
		T.eq(body:GetAttribute("MeshSet"), "mesh")
		T.eq(body:GetAttribute("Bone"), "body")
		T.truthy(body:FindFirstChild("RigWeld"), "welded like the part body")
		T.eq(bot:FindFirstChild("Mesh_trunk"):GetAttribute("Bone"), "trunk", "trunk bone")
		T.truthy(bot:FindFirstChild("Mesh_Weapon_body"), "weapon mesh")
		T.eq(bot:FindFirstChild("Body"):GetAttribute("MeshSet"), "parts", "part body is the Classic set")
		T.eq(ltm(r, view, "Mesh_body"), 0, "client shows the mesh")
		T.eq(ltm(r, view, "Body"), 1, "client hides the part body")
		T.eq(ltm(r, view, "Weapon"), 1, "client hides the part weapon")
	end)
	T.it("(iter8) MeshDress streams landmark / prop meshes over the part models", function()
		local st = meshDressStats(r)
		T.truthy(st.dressed > 0, "dressed: " .. st.dressed)
		T.truthy(st.dressed <= 80, "within the cap + slack")
	end)
	T.it("(QC M2) DetailLevel never re-shows parts MeshDress covers", function()
		local G = r.G
		local MD = r.rt:clientModule(r.client, "Client.Visuals.MeshDress")
		local DL = r.rt:clientModule(r.client, "Client.Visuals.DetailLevel")
		local covered, kept = 0, 0
		r.rt:runIn(r.client, function()
			local arena = G.workspace:FindFirstChild("Arena")
			local list = {}
			for _, d in arena:GetDescendants() do
				if d:IsA("BasePart") and MD.coversPart(d) then
					table.insert(list, d)
				end
			end
			covered = #list
			-- canopy fades from every direction around the dressed parts
			for _, p in list do
				DL.fadeCanopies(1, p.Position - G.Vector3.new(0, 6, 4), p.Position + G.Vector3.new(0, 40, 30))
			end
			for _, p in list do
				if p.LocalTransparencyModifier == 1 then
					kept += 1
				end
			end
			T.truthy(type(MD.canopies()) == "table", "mesh canopies exposed")
		end)
		T.truthy(covered > 0, "covered parts: " .. covered)
		T.eq(kept, covered, "covered parts stay hidden")
	end)
	T.it("(QC M3) MeshDress builds a few per step, pools and reuses props, is off on low-spec", function()
		local G = r.G
		local MD = r.rt:clientModule(r.client, "Client.Visuals.MeshDress")
		r.rt:runIn(r.client, function()
			local cam = G.workspace.CurrentCamera
			local focus = cam and cam.Focus.Position or G.Vector3.zero
			MD.clear()
			T.eq(MD.stats.dressed, 0, "cleared")
			local reused = MD.stats.reused
			MD.step(1, focus)
			T.truthy(MD.stats.dressed <= MD.BUILDS, "first step builds at most BUILDS: " .. MD.stats.dressed)
			for _ = 1, 30 do
				MD.step(1, focus)
			end
			T.truthy(MD.stats.reused > reused, "pooled props reused")
			T.truthy(MD.stats.dressed <= MD.MAX + MD.MAX_SLACK, "cap")
			MD.init(true)
			MD.clear()
			MD.step(1, focus)
			T.eq(MD.stats.dressed, 0, "low-spec: off")
			MD.init(false)
		end)
	end)
	T.it("(QC minors) suits: hidden welds not posed, instant apply, downed shows the tint", function()
		local G = r.G
		local BotAnimator = r.rt:clientModule(r.client, "Client.Visuals.BotAnimator")
		local _bot, view = botParts(r)
		local rig = r.rt:runIn(r.client, function()
			return BotAnimator.compile(view)
		end)
		for _, w in rig.welds do
			T.truthy(
				w.Part1:GetAttribute("MeshSet") ~= "parts",
				"no Classic-part weld posed: " .. w.Part1.Name
			)
		end
		-- a new tagged model is applied at once (no 1 s rescan)
		r.rt:asServer(function()
			local m = G.Instance.new("Model")
			m.Name = "MeshProbe"
			local p = G.Instance.new("Part")
			p.Name = "Body"
			p:SetAttribute("MeshSet", "parts")
			p.Parent = m
			m.Parent = G.workspace
			G.game:GetService("CollectionService"):AddTag(m, "TrunkfallMeshSet")
		end)
		r.rt:advance(0.1)
		local probe = r.rt:find("Workspace.MeshProbe", r.client)
		T.eq(ltm(r, probe, "Body"), 1, "applied within a frame")
		-- downed: mesh pieces untextured so BotService's tint shows; up again: texture back
		r.rt:runIn(r.client, function()
			view:SetAttribute("Downed", true) -- (the server's sim owns it; a local write stands in)
		end)
		r.rt:advance(0.3)
		local tex = r.rt:runIn(r.client, function()
			return view:FindFirstChild("Mesh_body").TextureID
		end)
		T.eq(tex, "", "downed: flat")
		r.rt:runIn(r.client, function()
			view:SetAttribute("Downed", false) -- (the server's sim owns it; a local write stands in)
		end)
		r.rt:advance(0.3)
		tex = r.rt:runIn(r.client, function()
			return view:FindFirstChild("Mesh_body").TextureID
		end)
		T.eq(tex, TEX, "up: textured")
	end)
	T.it("(iter9) hero face pieces: neutral by default, driven by BotAnimator", function()
		local bot, view = botParts(r)
		T.truthy(bot and view, "a bot")
		T.eq(bot:FindFirstChild("Mesh_lids"):GetAttribute("FaceCond"), "blink", "lids carry FaceCond")
		T.eq(bot:FindFirstChild("Mesh_mouthHappy"):GetAttribute("Bone"), "head", "mouth rides the head")
		local BotAnimator = r.rt:clientModule(r.client, "Client.Visuals.BotAnimator")
		local id = bot:GetAttribute("BotId")
		r.rt:runIn(r.client, function()
			BotAnimator.mood(id, "happy", 5)
		end)
		r.rt:advance(0.3)
		local cam = r.rt:runIn(r.client, function()
			return r.G.workspace.CurrentCamera and r.G.workspace.CurrentCamera.Focus.Position
		end)
		local near = cam and (view:GetPivot().Position - cam).Magnitude <= BotAnimator.SIMPLE
		if near then
			T.eq(ltm(r, view, "Mesh_mouthHappy"), 0, "happy mouth shown")
			T.eq(ltm(r, view, "Mesh_mouth"), 1, "neutral mouth hidden")
			T.eq(ltm(r, view, "Mesh_browsAngry"), 1, "angry brows hidden")
		else
			T.eq(ltm(r, view, "Mesh_browsAngry"), 1, "(far) angry brows hidden")
		end
	end)
	T.it("(iter9) boss meshes carry face pieces that follow their piece", function()
		local MM = r.rt:clientModule(r.client, "Client.Visuals.MeshModels")
		local holder = r.rt:runIn(r.client, function()
			local f = r.G.Instance.new("Folder")
			f.Parent = r.G.workspace
			return f
		end)
		local b = r.rt:runIn(r.client, function()
			local t = r.rt:find("ReplicatedStorage.TrunkfallAssets.boss_serpent_sisters", r.client)
			return MM.build(t, "boss_serpent_sisters", 4, holder, false)
		end)
		local faces = {}
		for _, sp in b.specs do
			if sp.face then
				faces[sp.mesh] = sp
			end
		end
		T.eq(faces.lids and faces.lids.face, "blink", "lids")
		T.eq(faces.browsAngry and faces.browsAngry.follow, "head", "brows follow the head")
		T.truthy(faces.browsAngry.anim and faces.browsAngry.anim.kind == "sway", "and sway with it")
	end)
	T.it("(iter9) ground detail meshes stream within the cap; Rind Gate / vault meshes resolve", function()
		local GM = r.rt:clientModule(r.client, "Client.Visuals.GroundMeshes")
		local MD = r.rt:clientModule(r.client, "Client.Visuals.MeshDress")
		T.truthy(GM.stats.placed > 0, "ground meshes placed: " .. GM.stats.placed)
		T.truthy(GM.stats.placed <= GM.MAX, "within the cap")
		local ok = r.rt:runIn(r.client, function()
			local m = r.G.Instance.new("Model")
			m:SetAttribute("PoiId", "cheese_vault")
			return MD.meshFor(m, false)
		end)
		T.eq(ok, "obj_cheese_vault", "vault mesh")
		T.eq(
			r.rt:runIn(r.client, function()
				return MD.portalMesh()
			end),
			"obj_portal",
			"portal mesh outside the extraction window"
		)
	end)
	T.it("(iter8) builds come from the meshes (stretched barricade)", function()
		local b = buildTurret(r)
		T.truthy(b.turret, "mesh turret")
		T.truthy(b.barricade, "mesh barricade")
	end)
	T.it("runs clean (only the broken-template warning)", function()
		r.rt:assertClean(
			{ "%[MeshModels%] " .. BROKEN .. " has no piece", "DataStore request was added to queue" },
			"meshes"
		)
	end)
	T.it("Settings > Models: Classic forces the part models and is saved", function()
		local State = r.rt:clientModule(r.client, "Client.Controllers.State")
		r.rt:runIn(r.client, function()
			State.setGfx("models", "classic")
		end)
		r.rt:advance(1)
		T.eq(r.horde.meshesAllowed(), false, "renderer honours the setting")
		r.rt:advance(1.5)
		local _, view = botParts(r)
		T.eq(ltm(r, view, "Mesh_body"), 1, "Classic: mesh suit hidden")
		T.eq(ltm(r, view, "Body"), 0, "Classic: part body shown")
		T.eq(meshDressStats(r).dressed, 0, "Classic: landmarks undressed")
		T.falsy(buildTurret(r).turret, "Classic: part turret")
		local DataService = r.rt:serverModule("ServerScriptService.Server.Services.DataService")
		T.eq(DataService.get(r.player).settings.models, "classic", "saved as SetSetting models = classic")
		local before = r.horde.meshStats.mesh
		local partsBefore = r.horde.meshStats.parts
		r.rt:advance(10) -- new spawns (pooled mesh visuals are dropped)
		T.eq(r.horde.meshStats.mesh, before, "no new mesh sets")
		T.truthy(r.horde.meshStats.parts > partsBefore, "new part models")
		r.rt:runIn(r.client, function()
			State.setGfx("models", "detailed")
		end)
		r.rt:advance(1)
		T.eq(r.horde.meshesAllowed(), true, "back to Detailed")
		T.eq(DataService.get(r.player).settings.models, nil, "Detailed is stored as nil")
		r.rt:assertClean(
			{ "%[MeshModels%] " .. BROKEN .. " has no piece", "DataStore request was added to queue" },
			"models setting"
		)
	end)

	local MeshModels = r.rt:clientModule(r.client, "Client.Visuals.MeshModels")
	local G = r.G
	local function template(name: string): any
		return r.rt:find("ReplicatedStorage.TrunkfallAssets." .. name, r.client)
	end
	T.it("scales from MeshData radius and places pieces by their authored centres", function()
		local holder = r.rt:runIn(r.client, function()
			local f = G.Instance.new("Folder")
			f.Parent = G.workspace
			return f
		end)
		local e = INFO.mouse_mouse
		local b = r.rt:runIn(r.client, function()
			return MeshModels.build(template("mouse_mouse"), "mouse_mouse", 2.4, holder, true)
		end)
		T.truthy(b, "built")
		local s = 2.4 / e.radius
		local byName: { [string]: number } = {}
		for i, sp in b.specs do
			byName[sp.mesh] = i
		end
		for _, pc in e.pieces do
			local i = byName[pc.name]
			T.truthy(i, "piece " .. pc.name)
			local p = b.parts[i]
			T.truthy(math.abs(p.Size.X - pc.size[1] * s) < 1e-3, pc.name .. " size")
			local o = b.specs[i].offset.Position
			T.truthy(math.abs(o.Y - pc.center[2] * s) < 1e-3, pc.name .. " centre")
		end
		T.truthy(b.bones and b.bones.legFL and b.bones.head and b.bones.earL and b.bones.tail, "rig bones")
		T.eq(b.specs[byName.crown].cond, "elite", "crown is elite-only")
		T.eq(b.specs[byName.crown].bone, "head", "crown rides the head")
		-- paint round trip
		local i = byName.body
		r.rt:runIn(r.client, function()
			MeshModels.paint(b, i, G.Color3.new(1, 1, 1))
		end)
		T.eq(b.parts[i].TextureID, "", "flat while tinted")
		T.eq(b.parts[i].Color, G.Color3.new(1, 1, 1), "tint colour")
		r.rt:runIn(r.client, function()
			MeshModels.paint(b, i, nil)
		end)
		T.eq(b.parts[i].TextureID, TEX, "texture restored")
	end)
	T.it("bosses get their anim channels (wheel spin, wing flaps)", function()
		local holder = r.rt:runIn(r.client, function()
			local f = G.Instance.new("Folder")
			f.Parent = G.workspace
			return f
		end)
		for _, case in { { "boss_zoomzola", "wheel", "spin" }, { "boss_ice_dragon", "wingL", "roll" } } do
			local b = r.rt:runIn(r.client, function()
				return MeshModels.build(template(case[1]), case[1], 4, holder, false)
			end)
			T.truthy(b and b.animated, case[1] .. " animated")
			local found = false
			for _, sp in b.specs do
				if sp.mesh == case[2] then
					found = sp.anim and sp.anim.kind == case[3]
				end
				T.falsy(sp.bone, "boss pieces have no bones")
			end
			T.truthy(found, case[1] .. " " .. case[2] .. " " .. case[3])
		end
		T.eq(
			r.rt:runIn(r.client, function()
				return MeshModels.build(template(BROKEN), BROKEN, 1.2, holder, true)
			end),
			nil,
			"a template missing a piece falls back"
		)
	end)
end)

T.describe("Config/Visuals.USE_MESHES = false (live kill switch)", function()
	local r = scenario(true, true)
	T.it("assets present but every creature is a part model", function()
		T.eq(r.stats.mesh, 0, "no mesh sets")
		T.eq(r.meshParts, 0, "no MeshParts on screen")
		T.truthy(r.stats.parts > 0, "part models: " .. r.stats.parts)
		local _, view = botParts(r)
		T.eq(ltm(r, view, "Mesh_body"), 1, "mesh suit hidden on this client")
		T.eq(meshDressStats(r).dressed, 0, "no landmark meshes")
		r.rt:assertClean({ "DataStore request was added to queue" }, "kill switch")
	end)
end)

T.describe("Rig / BotAnimator: iteration 7 classes and ability kinds", function()
	local rt = Runtime.new({ root = ".", dt = 1 / 30 })
	local Rig = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.Rig")
	local BotAnimator = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.BotAnimator")
	local B = Rig.B
	T.it("the new classes have attack styles", function()
		T.eq(BotAnimator.SWING.ele_vation, "snipe")
		T.eq(BotAnimator.SWING.elephaid, "shoot")
		T.eq(BotAnimator.SWING.trunkillery, "mortar")
	end)
	local function bodyPose(kind: string?, cast: number, hold: number): any
		local st = Rig.newState(0)
		st.cast = cast
		st.castKind = kind
		st.castHold = hold
		local D = Rig.newPose()
		Rig.pose("elephant", st, D, 1, 1)
		return D
	end
	T.it("every ability kind has its own cast pose", function()
		local generic = bodyPose(nil, 0.3, 0)
		for _, kind in
			{
				"lance",
				"tether",
				"anchor",
				"chain",
				"vortex",
				"leap",
				"mark",
				"turret",
				"barricade",
				"repair",
			}
		do
			T.truthy(Rig.CAST[kind], kind .. " in Rig.CAST")
			local D = bodyPose(kind, 0.3, 0)
			local diff = (D[B.body].Position - generic[B.body].Position).Magnitude
				+ (D[B.trunk].LookVector - generic[B.trunk].LookVector).Magnitude
			T.truthy(diff > 1e-3, kind .. " differs from the generic rear-up")
		end
		-- anchored: crouched lower than standing
		T.truthy(
			bodyPose("anchor", 0.5, 5)[B.body].Position.Y < bodyPose(nil, 0, 0)[B.body].Position.Y - 0.2,
			"dig-in"
		)
	end)
	T.it("(iter8) every boss has telegraph poses on pieces its mesh has", function()
		local Bosses = require("../../src/shared/Config/Bosses")
		for _, id in Bosses.ORDER do
			local tele = Rig.BOSS_TELE[id]
			T.truthy(tele, id .. " telegraph poses")
			local have = {}
			for _, pc in INFO["boss_" .. id].pieces do
				have[pc.name] = true
			end
			for piece in tele do
				T.truthy(have[piece], id .. "." .. piece .. " exists")
			end
		end
		local st = Rig.newState(0)
		st.windup = 0.8
		T.truthy(
			Rig.telePose(Rig.BOSS_TELE.green_gorilla.armL, st)
				~= Rig.telePose({ axis = "x", wind = 0, strike = 0 }, st),
			"wind-up turns the arm"
		)
	end)
	T.it("(iter9) directional flinch, per-type mouse deaths, eased transitions, foot plant", function()
		local function root(hx: number, hz: number): any
			local st = Rig.newState(0)
			Rig.hitFrom(st, hx, hz)
			st.flinch = 0.25
			return Rig.rootPose("mouse", st, 1)
		end
		T.truthy(root(1, 0).Position.X < -0.05, "hit from the right: pushed left")
		T.truthy(root(-1, 0).Position.X > 0.05, "hit from the left: pushed right")
		T.truthy(root(0, -1).Position.Z > 0.05, "hit from the front: pushed back")
		local seen = {}
		for _, id in { "mouse", "rat_runner", "chonk", "crumb_slinger", "fuse_mouse", "carrier" } do
			T.truthy(Rig.DEATH[id], id .. " death")
			local st = Rig.newState(0)
			st.deathKind = id
			st.dead = 0.5
			local cf = Rig.rootPose("mouse", st, 1)
			local key = string.format("%.2f %.2f %.2f", cf.Position.X, cf.Position.Y, cf.LookVector.Z)
			T.falsy(seen[key], id .. " has its own death")
			seen[key] = true
		end
		-- a wind-up released into a strike blends instead of popping
		local st = Rig.newState(0)
		st.windup = 1
		Rig.step(st, 1 / 30, 0, 1, 2)
		local rp0 = Rig.easeRoot(st, Rig.rootPose("biped", st, 1), 1 / 30)
		st.windup, st.strike = 0, 0.001
		Rig.step(st, 1 / 30, 0, 1, 2)
		T.truthy(st.xfade > 0, "blend window opened")
		local raw = Rig.rootPose("biped", st, 1)
		local eased = Rig.easeRoot(st, raw, 1 / 30)
		T.truthy(
			(eased.Position - rp0.Position).Magnitude < (raw.Position - rp0.Position).Magnitude,
			"eased toward the new pose"
		)
		local a, la = Rig.plant(0.3)
		local _, lb = Rig.plant(2 * math.pi * 0.85)
		T.eq(la, 0, "stance foot planted")
		T.truthy(lb > 0.5 and a <= 1, "swing foot lifts")
	end)
	T.it("(iter9) Face rules and the cloak helper", function()
		local Face = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.Face")
		T.truthy(Face.shows("blink", true, "calm") and not Face.shows("blink", false, "calm"), "lids")
		T.truthy(Face.shows("calm", false, "calm") and not Face.shows("calm", false, "angry"), "calm")
		T.truthy(Face.shows("angry", false, "angry") and not Face.shows("happy", false, "angry"), "moods")
		T.truthy(Face.default("calm") and not Face.default("blink"), "neutral default")
		local closed = 0
		for i = 0, 999 do
			if Face.blink(i * 0.01, 0.4) then
				closed += 1
			end
		end
		T.truthy(closed > 0 and closed < 120, "blinks now and then: " .. closed)
		local Cloak = rt:serverModule("StarterPlayer.StarterPlayerScripts.Client.Visuals.Cloak")
		T.eq(Cloak.strengthFor(true, 100), Cloak.OWN, "own squad: translucent")
		T.eq(Cloak.strengthFor(false, 10), Cloak.RIVAL, "rival in range: shimmer")
		T.eq(Cloak.strengthFor(false, 30), 1, "rival out of range: hidden")
	end)
	T.it("held casts keep their pose for the ability duration, then release", function()
		local st = Rig.newState(0)
		st.cast, st.castKind, st.castHold = 0.001, "tether", 1.0
		for _ = 1, 20 do
			Rig.step(st, 0.025, 0, 1, 2.2)
		end
		T.truthy(st.cast > 0 and st.castHold > 0, "still channeling")
		for _ = 1, 120 do
			Rig.step(st, 0.025, 0, 1, 2.2)
		end
		T.eq(st.cast, 0, "released")
		T.eq(st.castKind, nil, "kind cleared")
	end)
end)

return T.finish()
