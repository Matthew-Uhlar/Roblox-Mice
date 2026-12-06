--!strict
-- Iteration 9 (team Gameplay, docs/iter/9/PLAN.md §B): Herd Formation (Config/Formation,
-- World._updateFormation), the Cheese Vault heist (Config/Pois HEIST_*, Combat/Pois mode
-- "heist") and its stall vouchers (Run/RunWallet).
local T = require("../lib/Test")
local Rng = require("../../src/shared/Util/Rng")
local World = require("../../src/shared/Combat/World")
local Defaults = require("../../src/shared/Combat/Defaults")
local Pois = require("../../src/shared/Combat/Pois")
local Config = require("../../src/shared/Config/Pois")
local Formation = require("../../src/shared/Config/Formation")
local Maps = require("../../src/shared/Config/Maps")
local Classes = require("../../src/shared/Config/Classes")
local RunWallet = require("../../src/shared/Run/RunWallet")
local RunShop = require("../../src/shared/Config/RunShop")
local BotBrain = require("../../src/shared/Bots/BotBrain")
local FxFilter = require("../../src/shared/Combat/FxFilter")
local serde = (require :: any)("@lune/serde")

local DT = 1 / 30

local function newWorld(seed: number, stage: number?, mods: { [string]: any }?): any
	return World.new({
		rng = Rng.new(seed),
		mods = Defaults.mods(mods),
		arenaRadius = 400,
		obstacles = {},
		enemyPool = { "mouse" },
		cycle = 1,
		stage = stage or 1,
		enemyCap = 0,
	} :: any)
end

local function harmless(): any
	local w = Defaults.weapon("bolt")
	w.damage = 0
	return w
end

local function addHero(w: any, id: number, x: number, z: number, squad: number, classId: string?)
	w:addPlayer(id, Defaults.stats(), harmless(), Defaults.ability("burst"), x, z, squad)
	if classId then
		w:setHeroClass(id, classId)
	end
end

local function run(w: any, seconds: number): ({ any }, { any })
	local fx, evs = {}, {}
	local t = w.now
	for _ = 1, math.floor(seconds / DT + 0.5) do
		t += DT
		for _, f in w:step(DT, t) do
			table.insert(fx, f)
		end
		for _, e in w:drainEvents() do
			table.insert(evs, e)
		end
	end
	return fx, evs
end

local function of(list: { any }, key: string, val: any): { any }
	local out = {}
	for _, e in list do
		if e[key] == val then
			table.insert(out, e)
		end
	end
	return out
end

local function poiOf(w: any, id: number): any
	for _, p in w:pois() do
		if p.id == id then
			return p
		end
	end
	return nil
end

T.describe("Herd Formation (Config/Formation)", function()
	T.it("links by role mix; a lone hero has none; unknown classes count as strikers", function()
		T.deepEq(Formation.links({ "elephante" }, 3), {})
		T.deepEq(Formation.links({ "elephante", "elephaid" }, 3), { "shield_wall" })
		T.deepEq(Formation.links({ "le_fante", "jumbo" }, 4), { "crossfire" })
		T.deepEq(
			Formation.links({ "elephante", "elephaid", "jumbo" }, 3),
			{ "shield_wall", "drill", "full_herd" }
		)
		T.deepEq(Formation.links({ "elephante", "elephante" }, 2), {}, "a squad of 2 is never a full herd")
		T.eq(Formation.roleOf("brand_new_class"), Formation.DEFAULT_ROLE)
		T.deepEq(Formation.links({ "brand_new_class", "fizzante" }, 4), { "crossfire" })
		for _, id in Classes.ORDER do
			T.truthy(Formation.ROLES[id] ~= nil, "a formation role for " .. id)
		end
		for _, id in Formation.LINK_ORDER do
			T.truthy(Formation.LINKS[id] ~= nil, id)
		end
	end)

	T.it("standing squadmates within 20 studs stack small buffs, recomputed on a timer", function()
		local w = newWorld(1)
		addHero(w, 1, 0, 0, 1, "elephante")
		addHero(w, 2, 10, 0, 1, "elephaid")
		addHero(w, 3, 0, 10, 1, "jumbo")
		addHero(w, 4, 200, 0, 2, "le_fante")
		local base = table.clone(w.players[1].stats)
		local fx = run(w, Formation.TICK + 0.1)
		local p1 = w:getPlayer(1)
		T.deepEq(p1.formLinks, { "shield_wall", "drill", "full_herd" })
		T.eq(p1.formMates, 2)
		T.eq(p1.formBroken, false)
		local st = w.players[1].stats
		T.near(st.damageTakenMult, (base.damageTakenMult or 1) * 0.92, 1e-6)
		T.near(st.attackSpeedMult, base.attackSpeedMult * 1.06, 1e-6)
		T.near(st.pveDamageMult, (base.pveDamageMult or 1) + 0.08, 1e-6)
		T.near(st.damageMult, base.damageMult, 1e-6, "PvE damage only")
		T.eq(#of(of(fx, "t", "formation"), "id", 1), 1, "one fx when it forms")
		T.eq(of(of(fx, "t", "formation"), "id", 1)[1].squad, 1, "(iteration 9 QC) carries the squad")
		T.eq(#of(of(fx, "t", "formation"), "id", 4), 0, "a lone hero never changed")
		T.deepEq(w:formation(4), { links = {}, mates = 0, broken = false })
		local all = w:getPlayers()
		T.deepEq(all[2].formLinks, { "shield_wall", "drill", "full_herd" })
		-- the healer walks off: nothing changes until the next tick, then the links drop
		w:setPlayerPosition(2, 80, 0)
		local fx2 = run(w, 0.1)
		T.eq(#of(fx2, "t", "formation"), 0, "not per step")
		run(w, Formation.TICK)
		T.deepEq(w:getPlayer(1).formLinks, {}, "tank + support: no link")
		T.near(w.players[1].stats.damageTakenMult or 1, base.damageTakenMult or 1, 1e-6)
		for _, f in fx2 do
			T.truthy(pcall(serde.encode, "json", f))
		end
	end)

	T.it("all-bot squads get no links (filler squads)", function()
		local w = newWorld(5)
		addHero(w, -1001, 0, 0, 3, "elephante")
		addHero(w, -1002, 5, 0, 3, "elephaid")
		addHero(w, -1003, 0, 5, 3, "jumbo")
		run(w, Formation.TICK + 0.1)
		T.deepEq(w:getPlayer(-1001).formLinks, {})
		T.eq(w:getPlayer(-1001).formMates, 2)
	end)

	T.it("capped in PvP: hero-vs-hero damage breaks the formation for PVP_LOCK s", function()
		local w = newWorld(2)
		addHero(w, 1, 0, 0, 1, "elephante")
		addHero(w, 2, 5, 0, 1, "elephaid")
		addHero(w, 3, 0, 5, 1, "jumbo")
		addHero(w, 4, 15, 15, 2, "le_fante")
		run(w, Formation.TICK + 0.1)
		T.truthy(#w:getPlayer(1).formLinks > 0)
		w.players[1].protectUntil = 0 -- past the drop-in protection
		w.players[4].protectUntil = 0
		T.truthy(w:damageHeroFrom(w.players[1], 5, w.players[4]) > 0)
		local fx = run(w, Formation.TICK)
		local p1 = w:getPlayer(1)
		T.eq(p1.formBroken, true)
		T.deepEq(p1.formLinks, {})
		T.eq(#of(of(of(fx, "t", "formation"), "broken", true), "id", 1), 1)
		T.eq(#of(of(of(fx, "t", "formation"), "broken", true), "id", 4), 1, "the attacker too")
		T.eq(w.players[1].stats.damageTakenMult or 1, 1)
		run(w, Formation.PVP_LOCK + Formation.TICK)
		T.eq(w:getPlayer(1).formBroken, false)
		T.truthy(#w:getPlayer(1).formLinks > 0, "back after the lock")
	end)
end)

T.describe("Cheese Vault heist (mode heist)", function()
	-- (iteration 10, team Gameplay) these heroes deal no damage, so surge mice would hold the
	-- ring (Config HEIST_SURGE_HOLD, covered in GameplayIter10): off for the iteration 9 cases
	local hold = Config.HEIST_SURGE_HOLD
	Config.HEIST_SURGE_HOLD = math.huge
	T.it("at most one per stage, never before stage 2", function()
		local found = 0
		for seed = 1, 300 do
			for _, mapId in { "plains", "beach" } do
				local s1 = Pois.rollStage(Rng.new(seed), mapId, 1)
				local s2 = Pois.rollStage(Rng.new(seed), mapId, 2)
				local n1, n2 = 0, 0
				T.eq(#s1, #s2)
				for _, k in s2 do
					if k == "cheese_vault" then
						n2 += 1
					end
				end
				for _, k in s1 do
					if k == "cheese_vault" then
						n1 += 1
					end
				end
				T.eq(n1, 0, "no vault on stage 1")
				T.truthy(n2 <= 1, "at most one vault")
				found += n2
			end
		end
		T.truthy(found > 300 and found < 560, "~78% of stages from stage 2: " .. found)
		-- the full layout carries the stage too
		for seed = 1, 40 do
			local n = 0
			for _, e in Pois.layout(Rng.new(seed), Maps.ORDER[1], nil, nil, 1) do
				n += if e.kind == "cheese_vault" then 1 else 0
			end
			T.eq(n, 0)
		end
	end)

	T.it(
		"a squad channel (20 s; iteration 10: 35 s): rivals nearby are alerted, mice surge, the squad is paid",
		function()
			local w = newWorld(3, 3, { enemyDamageMult = 0 })
			addHero(w, 1, 0, 0, 1)
			addHero(w, 2, 60, 60, 1) -- squadmate far away: paid too
			addHero(w, 3, 100, 0, 2) -- inside the alert radius
			addHero(w, 4, 380, 0, 3) -- too far for the ping
			local id = w:addPoi({ kind = "cheese_vault", x = 0, z = 0 })
			local def = Config.get("cheese_vault") :: any
			T.eq(def.mode, "heist")
			T.eq(def.channel, 35) -- (iteration 10, team Gameplay) was 20
			w:startWaves(300)
			local fx0, evs0 = run(w, 0.5)
			T.eq(#of(evs0, "type", "poiAlert"), 0, "not armed yet (HEIST_ARM)")
			local fx, evs = run(w, Config.HEIST_ARM)
			for _, f in fx0 do
				table.insert(fx, f)
			end
			local alert = of(evs, "type", "poiAlert")
			T.eq(#alert, 1)
			T.eq(alert[1].squad, 1)
			T.deepEq(alert[1].alerted, { 2 })
			local start = of(of(fx, "t", "vault"), "phase", "start")
			T.eq(#start, 1)
			T.eq(start[1].dur, def.channel)
			T.eq(start[1].heist, true)
			T.deepEq(start[1].alerted, { 2 })
			local surge = of(of(fx, "t", "vault"), "phase", "surge")
			T.eq(#surge, 1, "a surge at once")
			T.truthy((surge[1].n or 0) >= Config.HEIST_SURGE_BASE + 3, "stage 3: base + 3 mice + an elite")
			T.truthy(w.liveCount > 0, "mice at the vault")
			T.eq(w.players[1].carrying, Pois.HEIST_CARRY, "robbing: no cloaking")
			T.eq(w.players[2].carrying, nil, "outside the ring")
			local view = poiOf(w, id)
			T.eq(view.state, "active")
			T.eq(view.squad, 1)
			local fx2, evs2 = run(w, def.channel)
			local r = of(evs2, "type", "poiReward")
			T.eq(#r, 1)
			T.eq(r[1].kind, "vault")
			T.eq(r[1].heist, true)
			T.eq(r[1].rinds, Config.heistRinds(3))
			T.eq(r[1].members, 2)
			T.eq(#r[1].items, def.gearItems)
			local rinds = of(evs2, "type", "rinds")
			local paid: { [number]: number } = {}
			for _, e in of(rinds, "kind", "vault") do
				paid[e.id] = (paid[e.id] or 0) + e.amount
			end
			T.eq(paid[1], Config.heistRinds(3))
			T.eq(paid[2], Config.heistRinds(3))
			T.eq(paid[3], nil)
			T.eq(#of(of(evs2, "type", "whey"), "kind", "vault"), 2)
			T.truthy(#of(of(fx2, "t", "vault"), "phase", "surge") >= 3, "mice keep surging")
			-- (iteration 9 QC) bounded: ceil(20 / 5) + 1 surges per attempt, finite live cap
			T.eq(Pois.heistSurgeMax({ channel = def.channel }), 5) -- (iteration 10) channel 35, every 8.75
			T.truthy(
				#of(of(fx, "t", "vault"), "phase", "surge") + #of(of(fx2, "t", "vault"), "phase", "surge")
					<= 5
			)
			T.truthy(Config.HEIST_SURGE_LIVE_CAP < math.huge)
			T.eq(w.cap, 0, "the wave cap is restored")
			T.eq(poiOf(w, id).state, "done")
			T.eq(w.players[1].carrying, nil, "cleared at the end")
			for _, f in fx2 do
				T.truthy(pcall(serde.encode, "json", f), tostring(f.t))
			end
			T.truthy(Config.heistRinds(3) > Config.heistRinds(2), "scales with the stage")
		end
	)

	T.it("a rival inside holds it; with nobody of the squad inside it fails and waits", function()
		local w = newWorld(4, 2, { enemyDamageMult = 0 })
		addHero(w, 1, 0, 0, 1)
		addHero(w, 2, 100, 0, 2)
		local id = w:addPoi({ kind = "cheese_vault", x = 0, z = 0 })
		w:startWaves(300)
		run(w, Config.HEIST_ARM + 5)
		local p0 = poiOf(w, id).progress
		local ch = (Config.get("cheese_vault") :: any).channel -- (iteration 10, team Gameplay) 35 s
		T.truthy(math.abs(p0 - 5 / ch) < 0.05, tostring(p0))
		w:setPlayerPosition(2, 3, 0)
		run(w, 3)
		T.eq(poiOf(w, id).contested, true)
		T.near(poiOf(w, id).progress, p0, 0.02, "held while contested")
		-- (iteration 9 QC) no surges while progress is held
		local fxC = run(w, Config.HEIST_SURGE_EVERY * 2)
		T.eq(#of(of(fxC, "t", "vault"), "phase", "surge"), 0, "no surge while contested")
		-- the owner leaves: fail after HEIST_GRACE
		w:setPlayerPosition(1, 120, 0)
		w:setPlayerPosition(2, 120, 40)
		local _, evs = run(w, Config.HEIST_GRACE + 0.2)
		T.eq(#of(evs, "type", "heistFailed"), 1)
		local v = poiOf(w, id)
		T.eq(v.state, "idle")
		T.eq(v.progress, 0)
		T.eq(v.squad, nil)
		-- squad 2 cannot restart it before retryAt
		w:setPlayerPosition(2, 0, 0)
		run(w, 1)
		T.eq(poiOf(w, id).state, "idle")
		local fxR = run(w, Config.HEIST_RETRY + Config.HEIST_ARM)
		T.eq(poiOf(w, id).state, "active")
		T.eq(poiOf(w, id).squad, 2)
		-- (iteration 9 QC) a retry waits one interval before its first surge
		T.eq(#of(of(fxR, "t", "vault"), "phase", "surge"), 0, "retry: no surge at once")
		local fxR2 = run(w, Config.HEIST_SURGE_EVERY)
		T.eq(#of(of(fxR2, "t", "vault"), "phase", "surge"), 1, "then one after an interval")
	end)

	T.it("stall vouchers: about HEIST_VOUCHER_CHANCE of heists; a voucher pays a stall buff", function()
		local hits = 0
		for seed = 1, 60 do
			local w = newWorld(100 + seed, 2, { enemyDamageMult = 0 })
			addHero(w, 1, 0, 0, 1)
			w:addPoi({ kind = "cheese_vault", x = 0, z = 0 })
			w:startWaves(300)
			local _, evs = run(w, (Config.get("cheese_vault") :: any).channel + 0.5 + Config.HEIST_ARM)
			local r = of(evs, "type", "poiReward")[1]
			T.truthy(r ~= nil)
			if r and r.voucher then
				hits += 1
			end
		end
		T.truthy(hits >= 10 and hits <= 34, "voucher rolls: " .. hits)
		local wl = RunWallet.new()
		T.eq(RunWallet.addVoucher(wl), 1)
		T.eq(RunWallet.view(wl).vouchers, 1)
		local ok, _, price = RunWallet.buyBuff(wl, RunShop.BUFF_ORDER[1])
		T.eq(ok, true)
		T.eq(price, 0)
		T.eq(wl.vouchers, 0)
		local ok2, why = RunWallet.buyBuff(wl, RunShop.BUFF_ORDER[2])
		T.eq(ok2, false)
		T.eq(why, "funds")
	end)

	T.it("bots hold their squad's heist at low HP and contest a rival's", function()
		local function view(squad: number, hp: number): any
			return {
				self = { x = 0, z = 0, hp = hp, maxHp = 100, downed = false, abilityReady = false, squad = 1 },
				allies = { { id = 7, x = 0, z = 0, hp = hp, maxHp = 100, downed = false, squad = 1 } },
				enemies = {},
				pois = {
					{
						id = 1,
						kind = "cheese_vault",
						x = 30,
						z = 0,
						r = 9,
						state = "active",
						progress = 0.4,
						active = true,
						mode = "heist",
						squad = squad,
					},
				},
			}
		end
		local b = BotBrain.new(7, "elephante", Rng.new(1))
		local i1 = b:think(view(1, 20), 0.1)
		T.truthy(i1.moveX > 0.5, "holds its own heist")
		local b2 = BotBrain.new(7, "elephante", Rng.new(1))
		local i2 = b2:think(view(2, 90), 0.1)
		T.truthy(i2.moveX > 0.5, "crashes a rival heist")
	end)
	Config.HEIST_SURGE_HOLD = hold -- (iteration 10, team Gameplay)
end)

-- (iteration 9 QC) FxFilter: formation to its own squad, a cloaked taker's pickupTaken
-- anonymised, and the cloak filter for a viewer at an unknown position.
T.describe("FxFilter cloak / squad (iteration 9 QC)", function()
	T.it("formation Fx reach only the hero's own squad", function()
		T.eq(table.find(FxFilter.ALWAYS, "formation"), nil)
		local batch = { { t = "formation", id = 1, squad = 1, links = {}, mates = 0, broken = true } }
		T.eq(#FxFilter.forViewer(batch, 0, 0, nil, 2, nil, 1), 1, "own squad")
		T.eq(#FxFilter.forViewer(batch, 0, 0, nil, 9, nil, 2), 0, "rival squad")
		T.eq(#FxFilter.forViewer(batch, 0, 0, nil, 9, nil, nil), 0, "no known squad")
		T.eq(#FxFilter.forViewer(batch, nil, nil, nil, 2, nil, 1), 1, "own squad, unknown position")
	end)

	T.it("pickupTaken by a hidden cloaked hero is sent without `by`", function()
		local hide = { [7] = { x = 0, z = 0, squad = 2 } }
		local fx = { t = "pickupTaken", id = 99, by = 7 }
		local batch = { fx }
		local far = FxFilter.forViewer(batch, 100, 0, nil, 1, hide, 1)
		T.eq(#far, 1, "not dropped")
		T.eq(far[1].id, 99)
		T.eq(far[1].by, nil, "the taker is not revealed")
		T.eq(fx.by, 7, "the shared batch is untouched")
		T.eq(FxFilter.forViewer(batch, 5, 0, nil, 1, hide, 1)[1].by, 7, "within the shimmer")
		T.eq(FxFilter.forViewer(batch, 100, 0, nil, 8, hide, 2)[1].by, 7, "own squad")
		T.eq(FxFilter.forViewer(batch, nil, nil, nil, 1, hide, 1)[1].by, nil, "unknown position")
	end)

	T.it("an unknown viewer position still hides cloaked heroes (infinitely far)", function()
		local hide = { [7] = { x = 0, z = 0, squad = 2 } }
		local batch = {
			{ t = "hurt", id = 7, x = 0, z = 0 },
			{ t = "hit", id = 3, x = 900, z = 0 },
		}
		local out = FxFilter.forViewer(batch, nil, nil, nil, 1, hide, 1)
		T.eq(#out, 1, "the cloaked hero's Fx dropped")
		T.eq(out[1].id, 3, "no distance culling without a position")
		T.eq(#FxFilter.forViewer(batch, nil, nil, nil, 8, hide, 2), 2, "own squad sees both")
		T.eq(FxFilter.forViewer(batch, nil, nil, nil, 1, nil, 1), batch, "no cloak: same table")
	end)
end)

return T.finish()
