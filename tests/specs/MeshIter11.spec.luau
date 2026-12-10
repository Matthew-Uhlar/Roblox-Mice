--!strict
-- (iteration 11, team Mesh) docs/iter/11/PLAN.md §C:
--   * ability-rank visuals: Client/Util/RankFx (rk = { a, b }, missing = 0, 0);
--   * crystal rind drops: vfx_rind + Client/Util/RindDrop + FxController pickups;
--   * hidden triangles culled (meshkit.cull_hidden), hero_elephant feet on the floor;
--   * skin accessories on the Herd Suit (BotModel, like HeroDecor's avatar path).
local T = require("../lib/Test")
local Runtime = require("../runtime/Runtime")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local RankFx = require("../../src/client/Util/RankFx")
local RindDrop = require("../../src/client/Util/RindDrop")
local ClassSkins = require("../../src/shared/Config/ClassSkins")

local BASE = "assets/models/"
local manifest = serde.decode("json", fs.readFile(BASE .. "manifest.json")) :: { any }
local INFO = serde.decode("json", fs.readFile(BASE .. "meshes/meshes.json")) :: { [string]: any }

T.describe("(iter11) Util/RankFx", function()
	T.it("parses rk, treating missing or bad values as 0, 0", function()
		T.deepEq({ RankFx.parse(nil) }, { 0, 0 })
		T.deepEq({ RankFx.parse("x") }, { 0, 0 })
		T.deepEq({ RankFx.parse({}) }, { 0, 0 })
		T.deepEq({ RankFx.parse({ 2, 5 }) }, { 2, 5 })
		T.deepEq({ RankFx.parse({ -3, 99 }) }, { 0, 6 })
		T.deepEq({ RankFx.parse({ 2.7, "4" }) }, { 2, 4 })
		T.deepEq({ RankFx.parse({ a = 1, b = 3 }) }, { 1, 3 })
	end)
	T.it("size, saturation and pieces grow with the levels", function()
		T.eq(RankFx.sizeMult(0, 0), 1)
		T.near(RankFx.sizeMult(6, 6), 1 + RankFx.SIZE_GAIN, 1e-9)
		T.truthy(RankFx.sizeMult(3, 0) > 1 and RankFx.sizeMult(3, 0) < RankFx.sizeMult(3, 3), "monotonic")
		T.eq(RankFx.countMult(0, 0), 1)
		T.deepEq({
			RankFx.extraPieces(0, 0),
			RankFx.extraPieces(3, 0),
			RankFx.extraPieces(3, 3),
			RankFx.extraPieces(6, 6),
		}, { 0, 1, 2, 4 })
		local h, s, v = RankFx.saturate(0.3, 0.4, 0.7, 0, 0)
		T.deepEq({ h, s, v }, { 0.3, 0.4, 0.7 }, "rank 0 keeps the colour")
		local h2, s2, v2 = RankFx.saturate(0.3, 0.4, 0.7, 6, 6)
		T.eq(h2, 0.3, "hue kept")
		T.truthy(s2 > 0.4 and s2 <= 1 and v2 > 0.7 and v2 <= 1, "more saturated and brighter")
		local _, s3 = RankFx.saturate(0.3, 0.4, 0.7, 3, 0)
		T.truthy(s3 > 0.4 and s3 < s2, "partway")
	end)
end)

T.describe("(iter11) Util/RindDrop", function()
	T.it("tiers by value, a pop-out hop and a short linger", function()
		T.eq(RindDrop.tier(nil), 1)
		T.eq(RindDrop.tier(1), 1)
		T.eq(RindDrop.tier(5), 3)
		T.eq(RindDrop.tier(1000), #RindDrop.TIERS)
		local _, s1 = RindDrop.look(1)
		local _, s4 = RindDrop.look(100)
		T.truthy(s4 > s1, "bigger drops are bigger")
		local h0, l0 = RindDrop.hop(0)
		local hm = RindDrop.hop(RindDrop.HOP_TIME / 2)
		local he, le = RindDrop.hop(RindDrop.HOP_TIME)
		T.eq(h0, 0)
		T.falsy(l0)
		T.near(hm, RindDrop.HOP_HEIGHT, 1e-9, "arc top")
		T.eq(he, 0)
		T.truthy(le, "landed")
		T.eq(RindDrop.flyDelay(0), RindDrop.LINGER)
		T.eq(RindDrop.flyDelay(10), 0)
		T.truthy(math.abs(RindDrop.bob(1.3, 0.4)) <= RindDrop.BOB)
	end)
end)

T.describe("(iter11) mesh assets", function()
	T.it("vfx_rind is listed, one body piece, within budget", function()
		local found = false
		for _, e in manifest do
			found = found or e.name == "vfx_rind"
		end
		T.truthy(found, "manifest entry")
		local e = INFO.vfx_rind
		T.truthy(e, "meshes.json entry")
		T.eq(e.kind, "vfx")
		T.truthy(e.triangles <= 120, "triangles " .. tostring(e.triangles))
		T.eq(#e.pieces, 1)
		T.eq(e.pieces[1].name, "body")
	end)
	T.it("hero_elephant's feet end at the floor (no leg below it)", function()
		local e = INFO.hero_elephant
		for _, pc in e.pieces do
			if string.sub(pc.name, 1, 3) == "leg" then
				local bottom = pc.center[2] - pc.size[2] / 2 - e.shift[2]
				T.truthy(bottom > -0.05, pc.name .. " bottom " .. tostring(bottom))
			end
		end
	end)
	T.it("the bosses' triangle budgets dropped with the hidden shells", function()
		local total = 0
		for name, e in INFO do
			if string.sub(name, 1, 5) == "boss_" or string.sub(name, 1, 6) == "champ_" then
				total += e.triangles
			end
		end
		-- iteration 10 total was 153,990; at least 1,000 hidden triangles went
		T.truthy(total <= 152990, "boss + champion triangles " .. tostring(total))
	end)
end)

-- runtime: the Herd Suit wears the skin accessory; pickups draw crystals
local rt = Runtime.new({ root = ".", dt = 1 / 30 })
rt:startServer()
local G = rt:baseGlobals()
rt:asServer(function()
	local RS = G.game:GetService("ReplicatedStorage")
	local folder = RS:FindFirstChild("TrunkfallAssets") or G.Instance.new("Folder")
	folder.Name = "TrunkfallAssets"
	local m = G.Instance.new("Model")
	m.Name = "vfx_rind"
	local p = G.Instance.new("MeshPart")
	p.Name = "body"
	p.Parent = m
	m.Parent = folder
	folder.Parent = RS
end)
rt:advance(1)
local _player, client = rt:addPlayer({ userId = 737373, name = "RindTester" })
rt:advance(2)
local ids = rt:require(client, rt:find("ReplicatedStorage.Shared.Config.AssetIds", client))
ids.vfx_rind = 1

T.describe("(iter11) Herd Suit skin accessories", function()
	T.it("every skin's accessory is built on the suit at its attach point", function()
		local ClassGear = rt:serverModule("ServerScriptService.Server.Visuals.ClassGear")
		local BotModel = rt:serverModule("ServerScriptService.Server.Visuals.BotModel")
		local got = rt:asServer(function()
			local calls: { [string]: number } = {}
			local orig = ClassGear.accessory
			ClassGear.accessory = function(parent, at, s, accId, colors)
				calls[accId] = (calls[accId] or 0) + 1
				return orig(parent, at, s, accId, colors)
			end
			local hats = 0
			local origHat = ClassGear.hat
			ClassGear.hat = function(...)
				hats += 1
				return origHat(...)
			end
			local out = {}
			for _, skin in ClassSkins.LIST do
				hats = 0
				local model = BotModel.build(
					{ id = 0, name = skin.id, classId = skin.classId, skinId = skin.id },
					1,
					{ suit = true }
				)
				local acc = ClassSkins.ACCESSORIES[skin.accessory]
				out[skin.id] = {
					calls = calls[skin.accessory] or 0,
					hat = hats,
					attach = acc and acc.attach,
				}
				calls = {}
				model:Destroy()
			end
			ClassGear.accessory = orig
			ClassGear.hat = origHat
			return out
		end)
		for _, skin in ClassSkins.LIST do
			local r = got[skin.id]
			T.eq(r.calls, 1, skin.id .. " wears " .. skin.accessory)
			if r.attach == "head" or r.attach == "aura" then
				T.eq(r.hat, 0, skin.id .. ": the accessory replaces the class hat")
			else
				T.eq(r.hat, 1, skin.id .. ": the class hat stays")
			end
		end
	end)
end)

T.describe("(iter11) FxController rank visuals and crystal drops", function()
	local Fx = rt:clientModule(client, "Client.Controllers.FxController")
	local AM = rt:clientModule(client, "Client.Visuals.AbilityMeshes")
	T.it("ability casts with and without rk play cleanly", function()
		rt:runIn(client, function()
			Fx.play({ t = "ability", kind = "burst", x = 0, z = 0, r = 6, id = 737373 })
			Fx.play({ t = "ability", kind = "burst", x = 0, z = 0, r = 6, id = 737373, rk = { 6, 6 } })
			Fx.play({ t = "ability", kind = "ring", x = 3, z = 0, r = 5, rk = { 3, "bad" } })
			Fx.play({
				t = "ability",
				kind = "dash",
				x = 0,
				z = 0,
				fromX = -8,
				fromZ = 0,
				r = 2,
				rk = { 1, 0 },
			})
		end)
		rt:advance(2)
		T.eq(AM.stats().live, 0, "rank shards returned to the pool")
		rt:assertClean(nil, "iter11 rank fx")
	end)
	T.it("pickups draw a vfx_rind crystal, linger, then fly and return it", function()
		local n = rt:runIn(client, function()
			AM.setFx("full")
			Fx.play({ t = "pickup", id = 8801, x = 2, z = 2, xp = 1 })
			Fx.play({ t = "pickup", id = 8802, x = 4, z = 2, xp = 20 })
			return AM.stats().rind
		end)
		T.eq(n, 2, "two crystals")
		rt:runIn(client, function()
			Fx.play({ t = "pickupTaken", id = 8801 }) -- no taker: just vanishes
		end)
		T.eq(AM.stats().rind, 1, "released at once without a taker")
		rt:advance(1)
		T.eq(AM.stats().rind, 1, "an untaken drop lingers")
		rt:assertClean(nil, "iter11 drops")
	end)
end)

return T.finish()
