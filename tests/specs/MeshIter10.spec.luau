--!strict
-- (iteration 10, team Mesh) docs/iter/10/PLAN.md §C:
--   * ability VFX meshes (vfx_bolt / cone / shield / ember / frost): in the
--     manifest, pooled by client Visuals/AbilityMeshes, capped per Effects
--     setting (off draws none), status embers / frost follow Fx `status`;
--   * boss attack clips (Visuals/BossAnim): every boss x every telegraph clip
--     winds up, strikes and recovers to rest, on pieces its mesh has;
--   * Embertusk: wpn_embertusk, suit_embertusk (MeshSuit.suit), ui_class_embertusk,
--     all named by Config/HeroLooks;
--   * per-biome lighting (Config/BiomeLighting + client Visuals/BiomeLighting).
local T = require("../lib/Test")
local Runtime = require("../runtime/Runtime")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Bosses = require("../../src/shared/Config/Bosses")
local Maps = require("../../src/shared/Config/Maps")
local BiomeLighting = require("../../src/shared/Config/BiomeLighting")
local HeroLooks = require("../../src/shared/Config/HeroLooks")

local BASE = "assets/models/"
local manifest = serde.decode("json", fs.readFile(BASE .. "manifest.json")) :: { any }
local INFO = serde.decode("json", fs.readFile(BASE .. "meshes/meshes.json")) :: { [string]: any }
local byName: { [string]: any } = {}
for _, e in manifest do
	byName[e.name] = e
end
local function pieces(name: string): { [string]: any }
	local out = {}
	for _, pc in (INFO[name] or {}).pieces or {} do
		out[pc.name] = pc
	end
	return out
end
local VFX = { "vfx_bolt", "vfx_cone", "vfx_shield", "vfx_ember", "vfx_frost" }

T.describe("(iter10) mesh assets", function()
	T.it("VFX meshes are listed, single-piece, within budget", function()
		for _, n in VFX do
			local e = byName[n]
			T.truthy(
				e and e.type == "Model" and fs.isFile(BASE .. e.path),
				n .. " in the manifest, file exists"
			)
			T.eq(INFO[n].kind, "vfx", n .. " kind")
			T.truthy(INFO[n].triangles <= 800, n .. " triangles " .. tostring(INFO[n].triangles))
			T.truthy(pieces(n).body, n .. " has its body piece")
		end
	end)
	T.it("Embertusk weapon, suit and emblem are listed and named by HeroLooks", function()
		local look = HeroLooks.embertusk
		T.truthy(look, "HeroLooks.embertusk")
		T.eq(look.weapon, "wpn_embertusk")
		for _, n in { look.weapon, look.suit :: string } do
			T.truthy(byName[n] and fs.isFile(BASE .. byName[n].path), n .. " listed + file")
		end
		T.truthy(INFO.wpn_embertusk.triangles <= 900, "weapon budget")
		T.truthy(pieces("wpn_embertusk").glow.neon, "molten seam is Neon")
		local suit = pieces("suit_embertusk")
		T.eq(INFO.suit_embertusk.kind, "suit")
		T.eq(suit.head.bone, "head", "brow plate rides the head")
		T.eq(suit.gem.bone, "head", "ember gem rides the head")
		T.truthy(suit.gem.neon and suit.glow.neon, "vents and gem are Neon")
		T.truthy(suit.body, "mantle")
		local em = byName[look.emblem]
		T.truthy(em and em.type == "Image" and fs.isFile(BASE .. em.path), "emblem image listed + file")
		T.truthy(
			string.find(fs.readFile("src/client/UI/SkinSlices.luau"), '"ui_class_embertusk"', 1, true),
			"the skin knows the emblem"
		)
		local md = fs.readFile("src/shared/Config/MeshData.luau")
		for _, n in { "vfx_bolt", "wpn_embertusk", "suit_embertusk" } do
			T.truthy(string.find(md, '["' .. n .. '"]', 1, true), "MeshData has " .. n)
		end
	end)
end)

T.describe("(iter10) Config/BiomeLighting", function()
	T.it("every map and the lobby have a preset; unknown ids fall back", function()
		for _, id in Maps.ORDER do
			T.truthy(BiomeLighting.PRESETS[id], id .. " preset")
		end
		T.truthy(BiomeLighting.PRESETS.lobby, "lobby preset")
		T.eq(BiomeLighting.get("nope"), BiomeLighting.PRESETS.plains, "fallback")
	end)
	T.it("graphics settings: reduced softens, off neutralises, low thins the air", function()
		local p = BiomeLighting.get("volcano")
		local full = BiomeLighting.resolve(p, "full", false)
		local red = BiomeLighting.resolve(p, "reduced", false)
		local off = BiomeLighting.resolve(p, "off", false)
		local low = BiomeLighting.resolve(p, "full", true)
		T.eq(full.contrast, p.grade.contrast)
		T.truthy(red.contrast < full.contrast and red.glare < full.glare, "reduced")
		T.eq(off.contrast, 0)
		T.eq(off.saturation, 0)
		T.deepEq(off.tint, { 255, 255, 255 })
		T.eq(off.tween, 0)
		T.truthy(low.density < full.density and low.haze < full.haze, "low: thinner")
		T.falsy(low.shadows, "low: no shadows")
		T.truthy(full.shadows and full.tween > 0, "full: shadows, tweened")
	end)
end)

-- runtime: client modules with fake imported VFX / suit templates
local rt = Runtime.new({ root = ".", dt = 1 / 30 })
rt:startServer()
local G = rt:baseGlobals()
rt:asServer(function()
	local RS = G.game:GetService("ReplicatedStorage")
	local folder = RS:FindFirstChild("TrunkfallAssets") or G.Instance.new("Folder")
	folder.Name = "TrunkfallAssets"
	for _, name in { "vfx_bolt", "vfx_cone", "vfx_shield", "vfx_ember", "vfx_frost", "suit_embertusk" } do
		local m = G.Instance.new("Model")
		m.Name = name
		for _, pc in INFO[name].pieces do
			local p = G.Instance.new("MeshPart")
			p.Name = pc.name
			p.Size = G.Vector3.new(pc.size[1], pc.size[2], pc.size[3]) * 2
			p.TextureID = "rbxassetid://1"
			p.Parent = m
		end
		m.Parent = folder
	end
	folder.Parent = RS
end)
rt:advance(1)
local _player, client = rt:addPlayer({ userId = 727272, name = "VfxTester" })
rt:advance(2)
local ids = rt:require(client, rt:find("ReplicatedStorage.Shared.Config.AssetIds", client))
for _, n in VFX do
	ids[n] = 1
end
local AM = rt:clientModule(client, "Client.Visuals.AbilityMeshes")
local Rig = rt:clientModule(client, "Client.Visuals.Rig")
local BossAnim = rt:clientModule(client, "Client.Visuals.BossAnim")

T.describe("(iter10) Visuals/AbilityMeshes", function()
	T.it("pooled flat Neon meshes at the authored size, capped per Effects setting", function()
		local got = rt:runIn(client, function()
			AM.setFx("full")
			local c = G.Color3.new(1, 0.5, 0)
			local p = AM.get("bolt", c, 2)
			local out = {
				neon = p and p.Material == G.Enum.Material.Neon,
				flat = p and p.TextureID == "",
				size = p and p.Size.Z,
				color = p and p.Color == c,
			}
			AM.put(p)
			local q = AM.get("bolt", c, 1)
			out.reused = q == p
			AM.put(q)
			AM.put(q) -- double put is ignored
			out.live0 = AM.stats().live
			local held = {}
			for _ = 1, 200 do
				local x = AM.get("ember", c, 1)
				if not x then
					break
				end
				table.insert(held, x)
			end
			out.fullCap = #held
			for _, x in held do
				AM.put(x)
			end
			AM.setFx("reduced")
			table.clear(held)
			for _ = 1, 200 do
				local x = AM.get("ember", c, 1)
				if not x then
					break
				end
				table.insert(held, x)
			end
			out.reducedCap = #held
			for _, x in held do
				AM.put(x)
			end
			AM.setFx("off")
			out.off = AM.get("bolt", c, 1) == nil
			AM.setFx("full")
			out.missing = AM.get("nope", c, 1) == nil
			out.cone = AM.coneSize(10, math.rad(120))
			return out
		end)
		T.truthy(got.neon and got.flat and got.color, "flat Neon in the colour")
		T.near(got.size, INFO.vfx_bolt.pieces[1].size[3] * 2, 1e-3, "authored size x scale")
		T.truthy(got.reused, "pooled")
		T.eq(got.live0, 0, "all returned")
		T.eq(got.fullCap, AM.CAP.full, "full cap")
		T.eq(got.reducedCap, AM.CAP.reduced, "reduced cap")
		T.truthy(got.off, "Effects off: no meshes")
		T.truthy(got.missing, "unknown kind")
		T.near(got.cone.Z, 10, 1e-3, "cone length = radius")
		T.truthy(got.cone.X > 10, "a 120 degree fan is wider than the authored 60")
	end)
	T.it("burn / chill status meshes follow Fx `status` (n or stacks), expire and clear", function()
		local got = rt:runIn(client, function()
			AM.setFx("full")
			AM.setLocator(function(_id, eid)
				if eid == 5 then
					return 10, 0, 20
				end
				return nil, nil, nil
			end)
			local out = {}
			AM.status({ t = "status", kind = "burn", eid = 5, n = 5, dur = 1 })
			AM.status({ t = "status", kind = "chill", id = 9, stacks = 1, dur = 1, x = 0, z = 0 })
			AM.step(1 / 30)
			out.live = AM.stats().live
			out.targets = AM.stats().statuses
			local near = 0
			for _, x in G.workspace.TrunkfallVfxMeshes:GetChildren() do
				if (x.Position - G.Vector3.new(10, 0, 20)).Magnitude < 5 then
					near += 1
				end
			end
			out.near = near
			AM.status({ t = "status", kind = "burn", eid = 5, n = 0 })
			out.afterZero = AM.stats().live
			AM.step(2)
			out.expired = AM.stats().statuses
			AM.status({ t = "status", kind = "chill", id = 9, n = 2, dur = 5 })
			AM.clear()
			out.cleared = AM.stats().live
			AM.setFx("off")
			AM.status({ t = "status", kind = "burn", eid = 5, n = 3, dur = 5 })
			out.offLive = AM.stats().live
			AM.setFx("full")
			return out
		end)
		T.eq(got.live, AM.STATUS_PER.full + 1, "3 embers (capped) + 1 frost")
		T.eq(got.targets, 2)
		T.eq(got.near, AM.STATUS_PER.full, "embers circle the located enemy")
		T.eq(got.afterZero, 1, "n = 0 clears that status")
		T.eq(got.expired, 0, "expired after dur")
		T.eq(got.cleared, 0, "clear")
		T.eq(got.offLive, 0, "Effects off: no status meshes")
	end)
	T.it("FxController draws hero shots as comets and handles `status`", function()
		local Fx = rt:clientModule(client, "Client.Controllers.FxController")
		local handled = Fx.handledTypes()
		T.truthy(table.find(handled, "status"), "status handled")
		local live = rt:runIn(client, function()
			AM.setFx("full")
			Fx.play({ t = "proj", id = 991, x = 0, z = 0, vx = 30, vz = 0, ttl = 2, r = 0.5, owner = 727272 })
			Fx.play({ t = "proj", id = 992, x = 0, z = 0, vx = 30, vz = 0, ttl = 2, r = 0.5, hostile = true })
			return AM.stats().live
		end)
		T.eq(live, 1, "hero shot -> one vfx_bolt; the hostile shot stays a ball")
		rt:advance(3)
		T.eq(AM.stats().live, 0, "returned when the shot ends")
	end)
end)

T.describe("(iter10) Visuals/BossAnim", function()
	T.it("every boss x every telegraph clip winds up, strikes and recovers", function()
		local clips: { [string]: boolean } = {}
		for _, c in Rig.CLIP_FOR_STYLE do
			clips[c] = true
		end
		for _, c in Rig.BOSS_VARIANTS do
			clips[c] = true
		end
		for name, clip in BossAnim.CLIPS do
			T.truthy(clips[name], name .. " is a clip Rig.clipFor can pick")
			-- no pop from wind-up into strike, and the recover ends at rest
			T.eq(clip.wind[#clip.wind][2], clip.strike[1][2], name .. " continuous")
			T.eq(clip.strike[#clip.strike][2] + clip.strike[#clip.strike][3], 0, name .. " ends at rest")
		end
		for _, id in Bosses.ORDER do
			local have: { [string]: boolean } = {}
			for _, pc in INFO["boss_" .. id].pieces do
				have[pc.name] = true
			end
			for clip, set in BossAnim.BOSS[id] or {} do
				T.truthy(BossAnim.CLIPS[clip], id .. " " .. clip .. " is a clip")
				for piece in set do
					T.truthy(have[piece], id .. "." .. piece .. " exists on the mesh")
				end
			end
			for clip in clips do
				local wind, strike, rest = 0, 0, 0
				for piece in have do
					local tr = BossAnim.track(id, piece)
					if tr then
						local st = Rig.newState(0)
						st.variant = clip
						st.windup = 1
						wind += (BossAnim.pose(tr, st).LookVector - G.Vector3.new(0, 0, -1)).Magnitude + (
							BossAnim.pose(tr, st).UpVector - G.Vector3.new(0, 1, 0)
						).Magnitude
						st.windup, st.strike = 0, 0.3
						strike += (BossAnim.pose(tr, st).LookVector - G.Vector3.new(0, 0, -1)).Magnitude + (
							BossAnim.pose(tr, st).UpVector - G.Vector3.new(0, 1, 0)
						).Magnitude
						st.strike = 0.9999
						rest += (BossAnim.pose(tr, st).LookVector - G.Vector3.new(0, 0, -1)).Magnitude
					end
				end
				T.truthy(wind > 1e-3, id .. " " .. clip .. " winds up")
				T.truthy(strike > 1e-3, id .. " " .. clip .. " strikes")
				T.truthy(rest < 0.05, id .. " " .. clip .. " recovers")
			end
		end
	end)
end)

T.describe("(iter10) MeshSuit suit layer and client biome lighting", function()
	T.it("an Embertusk model gets its suit pieces on the body / head bones", function()
		local MeshSuit = rt:serverModule("ServerScriptService.Server.Visuals.MeshSuit")
		local got = rt:asServer(function()
			local m = G.Instance.new("Model")
			m:SetAttribute("ClassId", "embertusk")
			local added = MeshSuit.suit(m)
			local bones = {}
			for _, p in added do
				bones[p.Name] = p:GetAttribute("Bone")
			end
			local other = G.Instance.new("Model")
			other:SetAttribute("ClassId", "filet")
			return { n = #added, bones = bones, none = #MeshSuit.suit(other) }
		end)
		T.eq(got.n, #INFO.suit_embertusk.pieces, "every suit piece")
		T.eq(got.bones.Mesh_Suit_head, "head")
		T.eq(got.bones.Mesh_Suit_gem, "head")
		T.eq(got.bones.Mesh_Suit_body, "body")
		T.eq(got.none, 0, "classes without a suit get none")
	end)
	T.it("the client grades Lighting for the current mood under the Effects setting", function()
		local State = rt:clientModule(client, "Client.Controllers.State")
		local BL = rt:clientModule(client, "Client.Visuals.BiomeLighting")
		local function contrast(): number?
			return rt:runIn(client, function()
				local cc = G.game:GetService("Lighting"):FindFirstChild("TrunkfallGrade")
				return if cc then cc.Contrast else nil
			end)
		end
		rt:advance(1)
		local mood = BL.current()
		T.truthy(mood, "applied a biome: " .. tostring(mood))
		local expect = BiomeLighting.resolve(BiomeLighting.get(mood), State.gfx().fx, false).contrast
		T.near(contrast() or -1, expect, 1e-4, "grade contrast")
		rt:runIn(client, function()
			State.setGfx("fx", "off")
		end)
		rt:advance(1)
		T.near(contrast() or -1, 0, 1e-4, "Effects off: neutral grade")
		rt:runIn(client, function()
			State.setGfx("fx", "full")
		end)
		rt:advance(1)
	end)
	T.it("runs clean", function()
		rt:assertClean(nil, "iter10 mesh")
	end)
end)

return T.finish()
