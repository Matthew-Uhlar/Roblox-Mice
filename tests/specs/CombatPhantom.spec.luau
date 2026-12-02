--!strict
-- Iteration 9 (docs/iter/9/PLAN.md §A, team Classes): the 12th class, Ele-Phantom (stealth,
-- new ability kind `cloak`). Kit wired through every per-class table; the cloak rules and
-- every counter (shimmer, reveals, storm, objectives, Double or Nothing, rivals near, mice,
-- breaks); the ambush (PvE full, PvP capped at fire time); the Fx filter; bots.
local T = require("../lib/Test")
local Rng = require("../../src/shared/Util/Rng")
local World = require("../../src/shared/Combat/World")
local Weapons = require("../../src/shared/Combat/Weapons")
local FxFilter = require("../../src/shared/Combat/FxFilter")
local Defaults = require("../../src/shared/Combat/Defaults")
local Stats = require("../../src/shared/Run/Stats")
local Classes = require("../../src/shared/Config/Classes")
local ClassAbilities = require("../../src/shared/Config/ClassAbilities")
local ClassPerks = require("../../src/shared/Config/ClassPerks")
local ClassSkins = require("../../src/shared/Config/ClassSkins")
local AscensionNodes = require("../../src/shared/Config/AscensionNodes")
local RunShop = require("../../src/shared/Config/RunShop")
local Evolutions = require("../../src/shared/Config/Evolutions")
local Challenges = require("../../src/shared/Config/Challenges")
local Gems = require("../../src/shared/Config/Gems")
local GemEffects = require("../../src/shared/Config/GemEffects")
local BotRoster = require("../../src/shared/Bots/BotRoster")
local BotBrain = require("../../src/shared/Bots/BotBrain")
local ProfileSchema = require("../../src/shared/Data/ProfileSchema")
local Passes = require("../../src/shared/Data/Passes")
local Ids = require("../../src/shared/Util/Ids")

local DT = 1 / 30
local CID = "ele_phantom"

local function newWorld(seed: number?): any
	return World.new({
		rng = Rng.new(seed or 7),
		mods = Defaults.mods(),
		arenaRadius = 300,
		obstacles = {},
		enemyPool = { "mouse" },
		cycle = 1,
		stage = 1,
		enemyCap = 200,
		champions = false,
		carriers = false,
	})
end

local function addHero(
	w: any,
	classId: string,
	id: number,
	x: number,
	z: number,
	squad: number?,
	abilityIds: { string }?,
	harmless: boolean?
): any
	local s, wpn, a = Stats.compute(classId, {}, {})
	wpn = table.clone(wpn)
	if harmless then
		wpn.damage = 0
	end
	w:addPlayer(id, s, wpn, a, x, z, squad or 1)
	if abilityIds then
		local list = {}
		for _, aid in abilityIds do
			table.insert(list, ClassAbilities.defCopy(aid) :: any)
		end
		w:setPlayerAbilities(id, list)
	end
	w:protect(id, 0)
	local p = w.players[id]
	p.stats = table.clone(p.stats)
	p.stats.critChance = 0
	p.stats.regen = 0
	return p
end

local function run(w: any, seconds: number): { any }
	local all = {}
	for _ = 1, math.floor(seconds / DT + 0.5) do
		for _, f in w:step(DT, w.now + DT) do
			table.insert(all, f)
		end
	end
	return all
end

local function fxOf(list: { any }, kind: string, id: number?): { any }
	local out = {}
	for _, f in list do
		if f.t == "ability" and f.kind == kind and (id == nil or f.id == id) then
			table.insert(out, f)
		end
	end
	return out
end

local function endReason(list: { any }, id: number): string?
	local e = fxOf(list, "cloak_end", id)[1]
	return if e then e.reason else nil
end

-- A phantom (id 1, squad 1) cloaked at the origin; `rivalX` puts a harmless rival hero
-- (id 2, squad 2) that far away on +x first.
local function cloakedWorld(rivalX: number?, seed: number?): (any, any, any?)
	local w = newWorld(seed)
	local p = addHero(w, CID, 1, 0, 0, 1, {
		"ele_phantom_fade",
		"ele_phantom_shadow_dash",
	})
	local foe = nil
	if rivalX then
		foe = addHero(w, "elephante", 2, rivalX, 0, 2, nil, true)
	end
	run(w, 0.1)
	T.truthy(w:useAbility(1, 0, 0, w.now), "cloak cast")
	return w, p, foe
end

T.describe("Ele-Phantom kit (iteration 9)", function()
	T.it("is class 12: cheese 6000 or 200k stomps, never a Robux pass", function()
		T.eq(Classes.ORDER[12], CID)
		local def = Classes.get(CID) :: any
		T.eq(def.unlockCost, 6000)
		T.truthy(def.noPassUnlock)
		T.eq(def.ability.kind, "cloak")
		local free = nil
		for _, u in Evolutions.FREE_UNLOCKS do
			if u.classId == CID then
				free = u
			end
		end
		T.eq(free and free.stomps, 200000)
		local p = ProfileSchema.default()
		Passes.apply(p, "founders")
		T.falsy(p.unlockedClasses[CID], "never granted by Founders")
	end)
	T.it("has 7 abilities (base, L5, L15, L25, P3, P10, ascended), every kind implemented", function()
		local list = ClassAbilities.forClass(CID)
		T.eq(#list, 7)
		T.eq(list[1].def.kind, "cloak")
		T.eq(list[1].id, "ele_phantom_fade")
		T.truthy((list[7].def :: any).ascended)
		T.eq(list[7].def.kind, "cloak")
		T.truthy((list[7].def.area or 0) > 0, "the ascended cloak covers the squad")
		local gates = { { 1 }, { 5 }, { 15 }, { 25 }, { 1, 3 }, { 1, 10 }, { 1, nil, 6 } }
		for i, e in list do
			T.eq(e.classId, CID)
			T.truthy(Weapons.ABILITY[e.def.kind] ~= nil, e.id)
			T.eq(e.unlockLevel, gates[i][1], e.id)
			T.eq(e.unlockPrestige, gates[i][2], e.id)
			T.eq(e.unlockNode, gates[i][3], e.id)
		end
		-- no other class has a cloak
		for _, cid in Classes.ORDER do
			if cid ~= CID then
				for _, e in ClassAbilities.forClass(cid) do
					T.truthy(e.def.kind ~= "cloak", e.id)
				end
			end
		end
	end)
	T.it("has a passive, a 3 x 9 tree with 3 keystones, ascension flavours, gem, skins, challenge", function()
		local def = Classes.get(CID) :: any
		T.truthy(#def.passiveText > 10)
		T.near(Stats.compute(CID, {}, {}).ambushBonus :: number, 0.6)
		local branches = ClassPerks.branches(CID)
		T.eq(#branches, 3)
		for _, b in branches do
			T.eq(#b.nodes, 9, b.id)
			T.eq(b.keystone.kind, "keystone")
			T.truthy(#b.keystone.description > 0)
		end
		for n = 1, 8 do
			T.truthy(AscensionNodes.node(CID, n), "node " .. n)
			T.truthy(#AscensionNodes.describe(CID, n) > 0)
		end
		T.truthy(RunShop.CLASS_BUFFS[CID])
		T.truthy(BotRoster.CLASS_ROLES[CID])
		local u = Gems.unique("u_" .. CID) :: any
		T.eq(u and u.classId, CID)
		T.truthy(GemEffects.UNIQUES["u_" .. CID])
		local skins = ClassSkins.forClass(CID)
		T.eq(#skins, 4)
		for _, sk in skins do
			T.eq(sk.source, "level")
			T.truthy(ClassSkins.ACCESSORIES[sk.accessory], sk.id)
		end
		T.truthy(ClassSkins.NO_PAID[CID])
		local found = false
		for _, c in Challenges.LIST do
			found = found or c.id == "lone_tusk_" .. CID
		end
		T.truthy(found, "Lone Tusk challenge")
	end)
end)

T.describe("cloak: state, shimmer and Fx", function()
	T.it("cloaks for its duration, faster, with position-free Fx; expires", function()
		local w = newWorld(1)
		local p = addHero(w, CID, 1, 0, 0, 1)
		run(w, 0.1)
		local base = w:getPlayer(1).walkSpeed
		T.truthy(w:useAbility(1, 0, 0, w.now))
		local info = w:getPlayer(1)
		T.truthy(info.cloaked)
		T.near(info.walkSpeed, base * 1.15, 0.01)
		local fx2 = run(w, 6.2)
		T.falsy(w:getPlayer(1).cloaked)
		T.eq(endReason(fx2, 1), "expired")
		T.falsy(p.cloak)
	end)
	T.it("the cloak Fx carries no position", function()
		local w = newWorld(2)
		addHero(w, CID, 1, 10, 5, 1)
		run(w, 0.1)
		w:useAbility(1, 0, 0, w.now)
		local fx = run(w, DT)
		-- the Fx was emitted during useAbility; it is flushed with the next step
		local c = fxOf(fx, "cloak", 1)[1]
		assert(c, "cloak fx")
		T.eq(c.x, nil)
		T.eq(c.z, nil)
		T.eq(c.r, Weapons.CLOAK_SHIMMER)
	end)
	T.it("rivals auto-target it only within the 18-stud shimmer; squadmates always", function()
		local w, p = cloakedWorld(nil, 3)
		addHero(w, "ele_vation", 2, 25, 0, 2, nil, true)
		addHero(w, "ele_vation", 3, -25, 0, 1, nil, true)
		w.players[2].protectUntil, w.players[3].protectUntil = 0, 0
		run(w, DT)
		local function targets(id: number): any
			return w:targetsFor(w.players[id], 60, 1)[1]
		end
		T.truthy(p.cloak, "still cloaked")
		T.truthy(targets(2) ~= p, "a rival 25 studs away does not see it")
		T.truthy(Weapons.hiddenFrom(p, w.players[2], w.now))
		T.falsy(Weapons.hiddenFrom(p, w.players[3], w.now), "own squad sees it")
		w:setPlayerPosition(2, 15, 0)
		T.eq(targets(2), p, "inside the shimmer: targetable")
		local view = w:getPlayers()
		T.truthy(view[1].cloaked)
	end)
	T.it("mice still hunt it (and the hit breaks the cloak)", function()
		local w = cloakedWorld(nil, 4)
		local m = w:spawnEnemy("mouse", 20, 0)
		assert(m, "mouse")
		local fx = run(w, 4)
		T.eq(endReason(fx, 1), "damage", "a mouse found and hit the cloaked hero")
	end)
	T.it(
		"FxFilter: rivals beyond the shimmer get none of its Fx; cloak Fx, squad and near rivals do",
		function()
			local hide = { [1] = { x = 0, z = 0, squad = 1 } }
			local batch = {
				{ t = "heal", id = 1, x = 0, z = 0 },
				{ t = "ability", id = 9, kind = "tether", target = 1, x = 0, z = 0 },
				{ t = "ability", id = 1, kind = "cloak", dur = 6 },
				{ t = "hit", id = 5, x = 30, z = 0, amount = 3 },
			}
			local far = FxFilter.forViewer(batch, 40, 0, nil, 2, hide, 2)
			T.eq(#far, 2, "cloak Fx + the unrelated hit")
			T.eq(far[1].kind, "cloak")
			T.eq(#FxFilter.forViewer(batch, 40, 0, nil, 3, hide, 1), 4, "own squad")
			T.eq(#FxFilter.forViewer(batch, 10, 0, nil, 2, hide, 2), 4, "rival inside the shimmer")
			T.eq(#FxFilter.forViewer(batch, 40, 0, nil, 2, nil, 2), 4, "no cloak: unchanged")
			local w = cloakedWorld(nil, 5)
			local cv = w:cloakView()
			assert(cv, "cloak view")
			T.truthy(cv[1] and cv[1].squad == 1)
		end
	)
end)

T.describe("cloak: what breaks it", function()
	T.it("attacking: the weapon holds fire on plain mice, then ambushes a rival hero", function()
		local w, p = cloakedWorld(30, 6)
		p.invulnUntil = math.huge
		local m = w:spawnEnemy("mouse", 5, 0)
		assert(m, "mouse")
		m.speed = 0
		local hp0 = m.hp
		local fx = run(w, 1)
		T.eq(m.hp, hp0, "no swing at a mouse while cloaked")
		T.truthy(p.cloak)
		T.eq(endReason(fx, 1), nil)
		m.alive = false
		w:setPlayerPosition(2, 6, 0)
		fx = run(w, 0.5)
		T.eq(endReason(fx, 1), "attack")
	end)
	T.it("casting any other ability; a recast of the cloak uncloaks", function()
		local w = cloakedWorld(nil, 7)
		T.truthy(w:useAbility(1, 10, 0, w.now, 2), "Shadow Dash from cloak")
		T.eq(endReason(run(w, DT), 1), "cast")
		local w2 = cloakedWorld(nil, 8)
		run(w2, 0.2)
		T.falsy(w2:useAbility(1, 0, 0, w2.now), "a recast is not a cast")
		T.eq(endReason(run(w2, DT), 1), "recast")
	end)
	T.it("taking damage; going down", function()
		local w, p = cloakedWorld(nil, 9)
		w:damagePlayer(p, 5, "contact")
		T.eq(endReason(run(w, DT), 1), "damage")
	end)
	T.it("revealed by a rival mark (Spotter Flare) or field (Tripwire Net), not a squadmate's", function()
		for _, aid in { "ele_vation_spotter_flare", "ele_vation_tripwire_net" } do
			local w, p = cloakedWorld(nil, 10)
			p.invulnUntil = math.huge
			addHero(w, "ele_vation", 3, -30, 0, 1, { aid })
			T.truthy(w:useAbility(3, 0, 0, w.now, 1), aid .. " (squadmate)")
			T.eq(endReason(run(w, DT), 1), nil, aid .. ": a squadmate's never reveals")
			addHero(w, "ele_vation", 2, 30, 0, 2, { aid })
			T.truthy(w:useAbility(2, 0, 0, w.now, 1), aid)
			local e = fxOf(run(w, DT), "cloak_end", 1)[1]
			T.eq(e and e.reason, "revealed", aid)
			T.eq(e and e.by, 2)
		end
	end)
	T.it("the storm: leaving the circle breaks it, and no cloak outside", function()
		local w, p = cloakedWorld(nil, 11)
		w:setZone({ cx = 0, cz = 0, r = 30, dps = 0 })
		w:setPlayerPosition(1, 40, 0)
		T.eq(endReason(run(w, 0.2), 1), "storm")
		p.abilityReadyAt = 0
		T.falsy(w:useAbility(1, 0, 0, w.now), "outside the circle")
		T.eq(fxOf(run(w, DT), "cloak_refused", 1)[1].reason, "storm")
	end)
	T.it("picking up an objective or going Double or Nothing mid-cloak breaks it", function()
		local w = cloakedWorld(nil, 12)
		w:setCarrying(1, "vault")
		T.eq(endReason(run(w, DT), 1), "objective")
		T.eq(w:getPlayer(1).carrying, "vault")
		local w2 = cloakedWorld(nil, 13)
		w2:setDoubleOrNothing(1, true)
		T.eq(endReason(run(w2, DT), 1), "objective")
	end)
end)

T.describe("cloak: when it can't start (no cooldown spent)", function()
	local function refused(setup: (any) -> (), reason: string)
		local w = newWorld(20)
		addHero(w, CID, 1, 0, 0, 1)
		addHero(w, "elephante", 2, 100, 0, 2, nil, true)
		run(w, 0.1)
		setup(w)
		T.falsy(w:useAbility(1, 0, 0, w.now), reason)
		T.eq(w:getPlayer(1).abilityReadyAt, 0, reason .. ": cooldown untouched")
		T.falsy(w:getPlayer(1).cloaked)
		T.eq(fxOf(run(w, DT), "cloak_refused", 1)[1].reason, reason)
	end
	T.it("carrying an objective", function()
		refused(function(w)
			w:setCarrying(1, "vault")
		end, "objective")
	end)
	T.it("on Double or Nothing", function()
		refused(function(w)
			w:setDoubleOrNothing(1, true)
		end, "don")
	end)
	T.it("a rival hero within 12 studs (a downed one or a squadmate does not count)", function()
		refused(function(w)
			w:setPlayerPosition(2, 11, 0)
		end, "rival")
		local w = newWorld(21)
		addHero(w, CID, 1, 0, 0, 1)
		addHero(w, "elephante", 2, 13, 0, 2, nil, true)
		addHero(w, "elephante", 3, 3, 0, 1, nil, true)
		run(w, 0.1)
		T.truthy(w:useAbility(1, 0, 0, w.now), "13 studs is fine")
	end)
	T.it("the ascended Phantom Herd cloaks squadmates in range who may cloak", function()
		local w = newWorld(22)
		addHero(w, CID, 1, 0, 0, 1, { "ele_phantom_phantom_herd" })
		addHero(w, "elephante", 3, 10, 0, 1, nil, true)
		addHero(w, "elephante", 4, -10, 0, 1, nil, true)
		addHero(w, "elephante", 5, 0, 60, 1, nil, true)
		run(w, 0.1)
		w:setCarrying(4, "vault")
		T.truthy(w:useAbility(1, 0, 0, w.now, 1))
		T.truthy(w:getPlayer(1).cloaked)
		T.truthy(w:getPlayer(3).cloaked, "squadmate in range")
		T.falsy(w:getPlayer(4).cloaked, "a carrier stays visible")
		T.falsy(w:getPlayer(5).cloaked, "out of range")
		local fx = run(w, DT)
		T.truthy(fxOf(fx, "cloak", 3)[1].ascended)
		T.eq(fxOf(fx, "cloak", 3)[1].by, 1)
	end)
end)

T.describe("Ambush: PvE full, PvP capped at fire time", function()
	-- damage dealt to the rival (id 2) by the phantom's first weapon hit, cloaked or not
	local function heroHit(cloak: boolean, ambush: number, weaponFrom: string?): number
		local w = newWorld(30)
		local p = addHero(w, CID, 1, 0, 0, 1)
		p.stats.ambushBonus = ambush
		if weaponFrom then
			-- a projectile weapon: the hit lands after the cloak broke (the cap is fixed at fire)
			local _, wpn = Stats.compute(weaponFrom, {}, {})
			w:addPlayer(1, p.stats, table.clone(wpn), p.ability, 0, 0, 1)
			w:protect(1, 0)
			p = w.players[1]
		end
		p.weaponReadyAt = math.huge
		local foe = addHero(w, "elephante", 2, 16, 0, 2, nil, true)
		foe.stats.armor = 0
		foe.stats.maxHp, foe.maxHp, foe.hp = 1e5, 1e5, 1e5
		run(w, 0.1)
		if cloak then
			T.truthy(w:useAbility(1, 0, 0, w.now), "cloak")
		end
		if not weaponFrom then
			w:setPlayerPosition(2, 6, 0)
		end
		p.weaponReadyAt = 0
		local fx = run(w, if weaponFrom then 0.6 else DT * 2)
		if cloak then
			T.eq(endReason(fx, 1), "attack")
		end
		return foe.maxHp - foe.hp
	end
	T.it("melee: x1.25 at most on a hero, whatever the bonus", function()
		local plain = heroHit(false, 0.6)
		T.truthy(plain > 0, "the plain hit landed")
		T.near(heroHit(true, 0.6) / plain, 1.25, 0.03)
		T.near(heroHit(true, 2.0) / plain, 1.25, 0.03)
		T.near(heroHit(true, 0.1) / plain, 1.1, 0.03, "under the cap: in full")
	end)
	T.it("a projectile fired from cloak keeps the cap after the cloak is gone", function()
		local plain = heroHit(false, 1.0, "ele_vation")
		T.truthy(plain > 0, "the bolt landed")
		T.near(heroHit(true, 1.0, "ele_vation") / plain, 1.25, 0.03)
	end)
	T.it("mice, champions and bosses take the full bonus (weapon on a champion, ability on mice)", function()
		-- the weapon numbers while cloaked (what a swing at a champion / boss / hero fires with)
		local w = newWorld(31)
		local p = addHero(w, CID, 1, 0, 0, 1)
		run(w, 0.1)
		local d0 = p.derived
		w:useAbility(1, 0, 0, w.now)
		local d = Weapons.stanceDerived(w, p, d0, w.now) :: any
		T.near(d.damage / d0.damage, 1.6, 0.001, "full bonus (mice, champions, bosses)")
		T.near(d.pvpScale, 1.25 / 1.6, 0.001, "heroes: capped to +25%")
		local function dashHit(cloak: boolean): number
			local w = newWorld(32)
			local p = addHero(w, CID, 1, 0, 0, 1, { "ele_phantom_fade", "ele_phantom_shadow_dash" })
			p.weaponReadyAt = math.huge
			p.invulnUntil = math.huge
			run(w, 0.1)
			if cloak then
				w:useAbility(1, 0, 0, w.now)
			end
			local e = w:spawnEnemy("mouse", 10, 0)
			assert(e, "mouse")
			e.speed = 0
			e.hp, e.maxHp = 1e5, 1e5
			run(w, DT) -- the spatial hash sees it
			w:useAbility(1, 20, 0, w.now, 2)
			run(w, 0.5)
			return 1e5 - e.hp
		end
		local plainDash = dashHit(false)
		T.truthy(plainDash > 0)
		T.near(dashHit(true) / plainDash, 1.6, 0.03)
	end)
end)

T.describe("BotBrain plays the Ele-Phantom", function()
	local function view(extra: { [string]: any }?): any
		local v: any = {
			self = {
				x = 0,
				z = 0,
				hp = 100,
				maxHp = 100,
				downed = false,
				abilityReady = true,
				abilityReadySlots = { true },
				squad = 1,
			},
			allies = {},
			enemies = {},
			arenaRadius = 300,
			now = 10,
			stage = 5,
		}
		for k, x in extra or {} do
			v[k] = x
		end
		return v
	end
	local function brain(): any
		local b = BotBrain.new(Ids.botId(1), CID, Rng.new(1))
		b:setAbilities({ (Classes.get(CID) :: any).ability })
		return b
	end
	local function rival(x: number, extra: { [string]: any }?): any
		local r: any = { id = 9, x = x, z = 0, downed = false, isBot = false, squad = 2 }
		for k, v in extra or {} do
			r[k] = v
		end
		return r
	end
	T.it("cloaks to ambush a rival 14-45 studs away, never within 12", function()
		local b = brain()
		T.truthy(b:_ability(view({ allies = { rival(30) } }), rival(30)), "stalk")
		T.falsy(b:_ability(view({ allies = { rival(10) } }), rival(10)), "too close: the World refuses")
		T.falsy(b:_ability(view({ allies = { rival(80) } }), rival(80)), "too far")
		local cl = view({ allies = { rival(30) } })
		cl.self.cloaked = true
		T.falsy(b:_ability(cl, rival(30)), "already cloaked: no recast")
	end)
	T.it("never against a rookie-protected hero (or with one nearby)", function()
		local b = brain()
		local rook = rival(30, { noAmbush = true })
		T.falsy(b:_ability(view({ allies = { rook } }), rook))
		local other = rival(30)
		other.id = 8
		T.falsy(b:_ability(view({ allies = { rook, other } }), other), "a rookie within 60")
		local young = rival(30, { rookie = true })
		T.falsy(b:_ability(view({ allies = { young }, stage = 2 }), young), "rookie flag (stage <= 3)")
	end)
	T.it("ambushes a boss; slips away when low; holds other casts while cloaked", function()
		local b = brain()
		local boss = { id = 1, kind = 200, x = 25, z = 0, hpFrac = 1, flags = 0 }
		T.truthy(b:_ability(view({ enemies = { boss } }), nil), "boss ambush")
		local low = view({ allies = { rival(30) } })
		low.self.hp = 30
		T.truthy(b:_ability(low, nil), "escape")
		local b2 = BotBrain.new(Ids.botId(2), CID, Rng.new(2))
		local dash = ClassAbilities.defCopy("ele_phantom_shadow_dash") :: any
		b2:setAbilities({ dash })
		local mice = {}
		for i = 1, 8 do
			table.insert(mice, { id = i, kind = 1, x = 8 + i, z = 0, hpFrac = 1, flags = 0 })
		end
		local v = view({ enemies = mice })
		T.truthy(b2:_ability(v, nil), "visible: dash the pack")
		v.self.cloaked = true
		T.falsy(b2:_ability(v, nil), "cloaked: keep it for the ambush")
	end)
	T.it("does not see a cloaked rival beyond the shimmer", function()
		T.truthy(BotBrain.hiddenFoe(rival(30, { cloaked = true }), 0, 0))
		T.falsy(BotBrain.hiddenFoe(rival(15, { cloaked = true }), 0, 0))
		T.falsy(BotBrain.hiddenFoe(rival(30), 0, 0))
	end)
	-- A world match: the phantom bot vs a human rival 30 studs away.
	local function match(rookie: boolean): (boolean, string?, number)
		local w = newWorld(40)
		local bid = Ids.botId(1)
		addHero(w, CID, bid, 0, 0, 1)
		local foe = addHero(w, "elephante", 2, 30, 0, 2, nil, true)
		foe.stats.maxHp, foe.maxHp, foe.hp = 1e4, 1e4, 1e4
		w:setStage(1, 4)
		if rookie then
			w:setRookie(2, true)
		end
		local b = brain()
		local cast, reason = false, nil
		for _ = 1, 30 * 8 do
			local info = w:getPlayer(bid)
			local allies = {}
			for id, q in w:getPlayers() do
				table.insert(allies, {
					id = id,
					x = q.x,
					z = q.z,
					downed = q.downed,
					isBot = q.isBot,
					squad = q.squad,
					protected = q.protected,
					cloaked = q.cloaked or nil,
					noAmbush = q.noAmbush or nil,
				})
			end
			local v = view({ allies = allies, enemies = w:snapshot(), now = w.now, stage = 4 })
			v.self.x, v.self.z = info.x, info.z
			v.self.hp, v.self.maxHp = info.hp, info.maxHp
			v.self.cloaked = info.cloaked
			v.self.abilityReady = w.now >= info.abilityReadyAt
			v.self.abilityReadySlots = { v.self.abilityReady }
			local intent = b:think(v, DT)
			if intent.ability then
				w:useAbility(bid, intent.ability.x, intent.ability.z, w.now, intent.ability.slot)
			end
			-- walk the intent (BotService steering, simplified)
			local sp = info.walkSpeed * (intent.speedFrac or 0) * DT
			w:setPlayerPosition(bid, info.x + (intent.moveX or 0) * sp, info.z + (intent.moveZ or 0) * sp)
			for _, f in w:step(DT, w.now + DT) do
				if f.t == "ability" and f.id == bid and f.kind == "cloak" then
					cast = true
				elseif f.t == "ability" and f.id == bid and f.kind == "cloak_end" and not reason then
					reason = f.reason
				end
			end
		end
		return cast, reason, foe.maxHp - foe.hp
	end
	T.it("a world match: cloaks, closes in and ambushes the rival", function()
		local cast, reason, dmg = match(false)
		T.truthy(cast, "cloaked")
		T.truthy(reason == "attack" or reason == "cast", "ambush, got " .. tostring(reason))
		T.truthy(dmg > 0, "the rival was hit")
	end)
	T.it("a world match against a rookie: never cloaks", function()
		local cast = match(true)
		T.falsy(cast)
	end)
end)

return T.finish()
