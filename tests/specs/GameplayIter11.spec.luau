--!strict
-- Iteration 11 (team Gameplay, docs/iter/11/PLAN.md §A-B): ability upgrade ranks
-- (Config/AbilityRanks, RunWallet, World casts + the `rk` Fx contract), bundle pickups,
-- rank titles and the HUD's Best Solo line.
local T = require("../lib/Test")
local Rng = require("../../src/shared/Util/Rng")
local World = require("../../src/shared/Combat/World")
local Weapons = require("../../src/shared/Combat/Weapons")
local Defaults = require("../../src/shared/Combat/Defaults")
local AbilityRanks = require("../../src/shared/Config/AbilityRanks")
local ClassAbilities = require("../../src/shared/Config/ClassAbilities")
local Classes = require("../../src/shared/Config/Classes")
local Bundles = require("../../src/shared/Config/Bundles")
local RankTitles = require("../../src/shared/Config/RankTitles")
local RunWallet = require("../../src/shared/Run/RunWallet")
local RunShopModel = require("../../src/client/Util/RunShopModel")
local LadderModel = require("../../src/client/Util/LadderModel")
local HeroTagMath = require("../../src/client/Util/HeroTagMath")

local DT = 1 / 30

local function newWorld(seed: number): any
	return World.new({
		rng = Rng.new(seed),
		mods = Defaults.mods(),
		arenaRadius = 400,
		obstacles = {},
		enemyPool = { "mouse" },
		cycle = 1,
		stage = 1,
		enemyCap = 0,
	} :: any)
end

local function run(w: any, seconds: number): { any }
	local fx = {}
	local t = w.now
	for _ = 1, math.floor(seconds / DT + 0.5) do
		t += DT
		for _, f in w:step(DT, t) do
			table.insert(fx, f)
		end
		w:drainEvents()
	end
	return fx
end

local function abilityFx(list: { any }): { any }
	local out = {}
	for _, f in list do
		if f.t == "ability" then
			table.insert(out, f)
		end
	end
	return out
end

-- a world with hero 1 casting `abilityId` (ranks a / b), returns (world, hero)
local function caster(abilityId: string, a: number, b: number): (any, any)
	local w = newWorld(7)
	local stats = Defaults.stats()
	stats.maxHp = 1000
	local wpn = Defaults.weapon("bolt")
	wpn.damage = 0
	local def = ClassAbilities.defCopy(abilityId) :: any
	w:addPlayer(1, stats, wpn, def, 0, 0, 1)
	if a > 0 or b > 0 then
		w:setRunMods(1, { add = {}, mul = {}, abilityRanks = { [abilityId] = { a = a, b = b } } })
	end
	run(w, 0.1)
	w.cap = 50 -- room for the test's own spawns (no waves: enemyCap 0)
	return w, w.players[1]
end

T.describe("Config/AbilityRanks", function()
	T.it("every class ability has two meaningful tracks", function()
		local n = 0
		for _, classId in Classes.ORDER do
			local list = ClassAbilities.forClass(classId)
			T.eq(#list, 7, classId .. " has 7 abilities")
			for _, e in list do
				local tr = AbilityRanks.tracks(e.id)
				T.truthy(tr ~= nil and #tr == 2, e.id .. " has 2 tracks")
				local d = e.def :: any
				for _, eff in tr :: { string } do
					T.truthy(AbilityRanks.EFFECTS[eff] ~= nil, e.id .. ": known effect " .. eff)
					if eff == "area" then
						T.truthy((d.area or 0) > 0, e.id .. " area track needs an area")
					elseif eff == "linger" then
						T.truthy((d.duration or 0) > 0, e.id .. " linger needs a duration")
						T.truthy(
							d.kind ~= "leap" and d.kind ~= "dash" and d.kind ~= "mark" and d.kind ~= "shield",
							e.id .. ": linger never stretches air time, fuses or invulnerability"
						)
					elseif eff == "power" or eff == "echo" then
						T.truthy((d.damage or 0) > 0, e.id .. " " .. eff .. " needs damage")
						T.truthy(d.kind ~= "turret" and d.kind ~= "barricade", "no build damage tracks")
					elseif eff == "jumps" then
						T.truthy(type(d.jumps) == "number", e.id .. " jumps needs a chain")
					elseif eff == "mend" then
						T.truthy((d.heal or 0) > 0, e.id .. " mend needs a heal")
					end
				end
				T.truthy(tr[1] ~= tr[2], e.id .. " tracks differ")
				n += 1
			end
		end
		T.eq(n, 91)
		for id in AbilityRanks.BY_ABILITY do
			T.truthy(ClassAbilities.get(id) ~= nil, "no stale id " .. id)
		end
	end)

	T.it("costs climb steeply from 10 to 7,500 over 6 levels", function()
		T.eq(AbilityRanks.LEVELS, 6)
		T.eq(AbilityRanks.cost(0), 10)
		T.eq(AbilityRanks.cost(5), 7500)
		T.eq(AbilityRanks.cost(6), nil)
		local total = 0
		for l = 0, 5 do
			local c = AbilityRanks.cost(l) :: number
			if l > 0 then
				T.truthy(c > (AbilityRanks.cost(l - 1) :: number) * 2.5, "steep")
			end
			total += c
		end
		T.eq(total, 9575)
	end)

	T.it("apply changes how the ability plays; power is capped against heroes", function()
		local quake = ClassAbilities.defCopy("elephante_trunk_quake") :: any -- area, refund
		local same = AbilityRanks.apply(quake, 0, 0)
		T.eq(same, quake)
		local d, ex = AbilityRanks.apply(quake, 6, 3)
		T.near(d.area, quake.area * 1.4, 1e-9)
		T.near((ex :: any).refund, 0.45, 1e-9)
		local finale = ClassAbilities.defCopy("le_fante_grand_finale") :: any -- area, power
		local d2 = AbilityRanks.apply(finale, 0, 6)
		T.near(d2.damage, finale.damage * 1.55, 1e-9)
		T.near(d2.damage * d2.rkPvp, finale.damage * 1.15, 1e-6, "heroes get at most +15%")
		local arc = ClassAbilities.defCopy("ele_fonte_arc_spray") :: any -- jumps, chill
		local d3 = AbilityRanks.apply(arc, 6, 6)
		T.eq(d3.jumps, arc.jumps + 4)
		T.eq(d3.chill, 3)
		T.truthy(AbilityRanks.describe("ele_fonte_arc_spray", "a", 0) ~= "")
	end)
end)

T.describe("RunWallet ability ranks and bundles", function()
	T.it("buys levels in order with rinds, refuses unknown / broke / maxed, keeps them on death", function()
		local w = RunWallet.new()
		local ok, why = RunWallet.buyAbilityRank(w, "elephante_stampede", "a")
		T.eq(ok, false)
		T.eq(why, "funds")
		RunWallet.earnRinds(w, 20000, nil, true)
		T.eq((RunWallet.buyAbilityRank(w, "nope", "a")), false)
		T.eq((RunWallet.buyAbilityRank(w, "elephante_stampede", "c")), false)
		for _ = 1, 6 do
			T.truthy((RunWallet.buyAbilityRank(w, "elephante_stampede", "a")))
		end
		local ok7, why7 = RunWallet.buyAbilityRank(w, "elephante_stampede", "a")
		T.eq(ok7, false)
		T.eq(why7, "max")
		T.truthy((RunWallet.buyAbilityRank(w, "elephante_stampede", "b")))
		T.near(w.rinds, 20000 - 9575 - 10, 1e-6)
		local a, b = RunWallet.abilityLevels(w, "elephante_stampede")
		T.eq(a, 6)
		T.eq(b, 1)
		RunWallet.knockout(w)
		T.eq((RunWallet.abilityLevels(w, "elephante_stampede")), 6)
		local d: any = RunWallet.deltas(w, "elephante")
		T.eq(d.abilityRanks.elephante_stampede.a, 6)
		T.eq(RunWallet.view(w).abilityRanks.elephante_stampede.b, 1)
	end)

	T.it("holds at most 3 bundles; their upside and downside join the run layer", function()
		local w = RunWallet.new()
		T.eq(RunWallet.addBundle(w, "bogus"), false)
		T.truthy(RunWallet.addBundle(w, "rind_satchel"))
		T.truthy(RunWallet.addBundle(w, "crumb_almanac"))
		T.truthy(RunWallet.addBundle(w, "whey_flask"))
		T.eq(RunWallet.addBundle(w, "lucky_rind"), false)
		local d: any = RunWallet.deltas(w, nil)
		T.near(d.add.rindMult, 0.2 - 0.08, 1e-9)
		T.near(d.mul.xpMult, 0.92 * 1.15, 1e-9)
		T.near(d.mul.wheyMult, 1.25 * 0.9, 1e-9)
		RunWallet.knockout(w)
		T.eq(#RunWallet.view(w).bundles, 3, "kept on death")
		for _, id in Bundles.ORDER do
			local b = Bundles.get(id) :: any
			T.truthy(b.upside ~= "" and b.downside ~= "", id .. " has a trade-off")
		end
	end)
end)

T.describe("World: ranked casts", function()
	T.it("the cast Fx carries rk = {a, b}, and none without ranks", function()
		local w0 = caster("elephante_trunk_quake", 0, 0)
		T.truthy(w0:useAbility(1, 0, 0, w0.now))
		local f0 = abilityFx(run(w0, 0.1))
		T.truthy(#f0 >= 1)
		T.eq(f0[1].rk, nil)
		local w = caster("elephante_trunk_quake", 4, 2)
		T.truthy(w:useAbility(1, 0, 0, w.now))
		local f = abilityFx(run(w, 0.1))
		T.truthy(#f >= 1)
		T.eq(f[1].rk[1], 4)
		T.eq(f[1].rk[2], 2)
		T.near(f[1].r, f0[1].r * 1.24, 1e-6, "wider ring")
	end)

	T.it("haste shortens the cooldown; refund cuts it per kill right after the cast", function()
		local w, p = caster("elephante_war_trumpet", 0, 6) -- area, haste
		T.truthy(w:useAbility(1, 0, 0, w.now))
		T.near(p.abilityReadyAt - w.now, 10 * (1 - 0.26), 0.05)
		local w2, p2 = caster("elephante_trunk_quake", 0, 6) -- refund 1 s per kill
		T.truthy(w2:useAbility(1, 0, 0, w2.now))
		local before = p2.abilityReadyAt
		for _ = 1, 5 do
			local e = w2:spawnEnemy("mouse", 200, 200)
			w2:_killEnemy(e, p2)
		end
		T.near(before - p2.abilityReadyAt, 8 * AbilityRanks.REFUND_CAP, 1e-6, "capped at 40% of the cooldown")
	end)

	T.it("barrier soaks damage after the cast", function()
		local w, p = caster("elephante_stampede", 0, 6) -- echo, barrier
		T.truthy(w:useAbility(1, 30, 0, w.now))
		T.truthy(p.rankBarrier ~= nil)
		T.near(p.rankBarrier.hp, 140, 1e-6)
		local hp = p.hp
		T.eq(w:damagePlayer(p, 100, "contact"), 0)
		T.eq(p.hp, hp)
		run(w, AbilityRanks.BARRIER_TIME + 0.2)
		local hp2 = p.hp
		T.truthy(w:damagePlayer(p, 100, "contact") > 0, "gone after BARRIER_TIME")
		T.truthy(p.hp < hp2)
	end)

	T.it("echo replays the cast for a share of the damage, never against heroes", function()
		local w = caster("elephante_stampede", 6, 0)
		T.truthy(w:useAbility(1, 30, 0, w.now))
		local f = abilityFx(run(w, 1))
		T.truthy(#f >= 2, "the aftershock fires")
		-- rkPvp 0 (aftershock) and a capped power multiplier in Weapons.hitHero
		local hits = {}
		local fake: any = {
			now = 0,
			damageHeroFrom = function(_self: any, _h: any, base: number)
				table.insert(hits, base)
				return base
			end,
		}
		local p: any = { stats = {}, hitStatus = { rkPvp = 0 } }
		T.eq(Weapons.hitHero(fake, p, {}, 50, { noCrit = true }), 0)
		p.hitStatus = { rkPvp = 0.5 }
		Weapons.hitHero(fake, p, {}, 50, { noCrit = true })
		T.eq(hits[1], 25)
	end)
end)

T.describe("Bundle drops", function()
	T.it("a champion / elite kill can drop a bundle for the killer, at most 3", function()
		local w, p = caster("elephante_stampede", 0, 0)
		local saved = Bundles.ELITE_CHANCE
		Bundles.ELITE_CHANCE = 1
		local got = 0
		for _ = 1, 5 do
			local e = w:spawnEnemy("mouse", 200, 200, true)
			w:_killEnemy(e, p)
			for _, ev in w:drainEvents() do
				if ev.type == "bundle" and ev.id == 1 then
					T.truthy(Bundles.get(ev.bundle) ~= nil)
					got += 1
				end
			end
		end
		Bundles.ELITE_CHANCE = saved
		T.eq(got, Bundles.MAX_HELD)
		T.truthy(Bundles.ELITE_CHANCE <= 0.05 and Bundles.CHAMPION_CHANCE <= 0.25, "rare")
	end)
end)

T.describe("Rank titles, Best Solo, V-menu rows", function()
	T.it("titles change at level thresholds", function()
		T.eq((RankTitles.forLevel(1)), "Calf")
		T.eq((RankTitles.forLevel(12)), "Tusker")
		T.eq((RankTitles.forLevel(99)), "Herd Legend")
		T.eq(RankTitles.nextAt(12), 15)
		T.eq(HeroTagMath.label("Ann", 12, "Tusker"), "Ann · Lv 12 Tusker")
		T.eq(HeroTagMath.label("Ann", nil, "Tusker"), "Ann")
	end)

	T.it("Best Solo for the current tier comes from the saved ladder record", function()
		T.eq(LadderModel.bestSoloLine(nil, {}, 3), "🏅 Best Solo: none yet")
		local prof = { ladder = { bestSolo = 4, bestSoloTime = 754 } }
		T.truthy(string.find(LadderModel.bestSoloLine(nil, prof, 4), "12:34", 1, true) ~= nil)
		T.truthy(string.find(LadderModel.bestSoloLine(nil, prof, 2), "cleared", 1, true) ~= nil)
		T.truthy(string.find(LadderModel.bestSoloLine(nil, prof, 6), "not yet", 1, true) ~= nil)
	end)

	T.it("each equipped ability gets two rows with pips and the next cost", function()
		local wallet = { rinds = 50, abilityRanks = { elephante_stampede = { a = 2, b = 0 } } }
		local rows = RunShopModel.abilityRanks(
			AbilityRanks,
			wallet,
			{ "elephante_stampede", "elephante_trunk_quake" },
			{ "Stampede", "Trunk Quake" }
		)
		T.eq(#rows, 4)
		T.eq(rows[1].id, "ar1a")
		T.eq(rows[1].pips, "●●○○○○")
		T.eq(rows[1].cost, 125)
		T.eq(rows[1].canBuy, false)
		T.eq(rows[2].cost, 10)
		T.eq(rows[2].canBuy, true)
		T.eq(rows[4].id, "ar2b")
		T.truthy(string.find(rows[3].title, "Trunk Quake", 1, true) ~= nil)
	end)
end)

T.describe("Iteration 11 QC regressions", function()
	T.it("a ranked shield's delayed burst keeps the PvP power cap (hitStatus = the def)", function()
		local w, p = caster("elephante_iron_hide", 0, 6) -- area, power
		T.truthy(w:useAbility(1, 0, 0, w.now))
		T.truthy(p.shield ~= nil and p.shield.src ~= nil)
		T.near(p.shield.src.rkPvp, 1.15 / 1.55, 1e-9)
		local saved = Weapons.explode
		local seen = nil
		Weapons.explode = function(_w: any, q: any)
			seen = q.hitStatus
		end
		Weapons.shieldBurst(w, p)
		Weapons.explode = saved
		T.truthy(seen ~= nil and seen.rkPvp < 1, "the burst carries rkPvp")
		T.eq(p.hitStatus, nil, "restored after the burst")
	end)

	T.it("aftershocks never reveal cloaks nor target heroes", function()
		local reveals, foeCalls = 0, 0
		local fake: any = {
			now = 0,
			forEnemiesInCircle = function() end,
			forFoesInCircle = function()
				foeCalls += 1
			end,
			emit = function() end,
			schedule = function() end,
		}
		local saved = Weapons.revealCircle
		Weapons.revealCircle = function()
			reveals += 1
		end
		local p: any = { x = 0, z = 0, stats = {}, hitStatus = { rkPvp = 0 } }
		local mark = ClassAbilities.defCopy("ele_fonte_tide_mark") :: any
		Weapons.ABILITY.mark(fake, p, mark, 10, 0, 0, true)
		local arc = ClassAbilities.defCopy("ele_fonte_arc_spray") :: any
		Weapons.ABILITY.chain(fake, p, arc, 10, 0, 0, true)
		T.eq(reveals, 0)
		T.eq(foeCalls, 0)
		p.hitStatus = nil
		Weapons.ABILITY.mark(fake, p, mark, 10, 0, 0)
		Weapons.revealCircle = saved
		T.eq(reveals, 1, "the real cast still reveals")
		T.truthy(foeCalls > 0, "and targets heroes")
	end)

	T.it("a refused cast keeps the active Rebound window", function()
		local w, p = caster("elephante_trunk_quake", 0, 6)
		local window = { slot = 1, untilT = w.now + 2, per = 1, pending = 0, live = true, left = 3 }
		p.rankRefund = window
		local saved = Weapons.useAbility
		Weapons.useAbility = function()
			return false
		end
		local ok = w:useAbility(1, 0, 0, w.now)
		Weapons.useAbility = saved
		T.eq(ok, false)
		T.eq(p.rankRefund, window)
	end)

	T.it("bundles: economy-only downsides, no roll when the run's 3 are held, seeded per stage", function()
		local econ = { rindMult = true, wheyMult = true, xpMult = true, pickupRadius = true }
		for _, id in Bundles.ORDER do
			local d = (Bundles.get(id) :: any).delta
			for _, part in { d.add or {}, d.mul or {} } do
				for k, v in part do
					T.truthy(econ[k] == true, id .. ": economy key " .. k)
					T.truthy(k ~= "rindMult" or v ~= 0, id)
				end
			end
		end
		local w, p = caster("elephante_stampede", 0, 0)
		local wallet = RunWallet.new()
		for _, id in { "rind_satchel", "whey_flask", "lucky_rind" } do
			RunWallet.addBundle(wallet, id)
		end
		w:setRunMods(1, RunWallet.deltas(wallet, nil)) -- a new stage's World: bundlesHeld = 3
		local saved = Bundles.ELITE_CHANCE
		Bundles.ELITE_CHANCE = 1
		local e = w:spawnEnemy("mouse", 200, 200, true)
		w:_killEnemy(e, p)
		Bundles.ELITE_CHANCE = saved
		for _, ev in w:drainEvents() do
			T.truthy(ev.type ~= "bundle", "no phantom pickup when full")
		end
		local a = newWorld(1).bundleRng:nextU32()
		local b = newWorld(2).bundleRng:nextU32()
		T.truthy(a ~= b, "bundle rolls follow the stage seed")
	end)
end)

T.finish()
