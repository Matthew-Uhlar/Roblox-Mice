--!strict
-- Iteration 10 (docs/iter/10/PLAN.md §A, team Classes): the shared status effects
-- (Combat/World burn / chill: stacks, refresh, ticks, PvP caps, Fx, snapshot bits, rookie
-- safety), the 13th class Embertusk (short-range flame tank, ability kind `heatshield`,
-- passive Kindled Hide) wired through every per-class table, and Ele Fonte's frost variant.
local T = require("../lib/Test")
local Rng = require("../../src/shared/Util/Rng")
local World = require("../../src/shared/Combat/World")
local Weapons = require("../../src/shared/Combat/Weapons")
local SnapshotCodec = require("../../src/shared/Combat/SnapshotCodec")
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
local Formation = require("../../src/shared/Config/Formation")
local Gems = require("../../src/shared/Config/Gems")
local GemEffects = require("../../src/shared/Config/GemEffects")
local BotRoster = require("../../src/shared/Bots/BotRoster")
local BotBrain = require("../../src/shared/Bots/BotBrain")
local ProfileSchema = require("../../src/shared/Data/ProfileSchema")
local Passes = require("../../src/shared/Data/Passes")
local Ids = require("../../src/shared/Util/Ids")

local DT = 1 / 30
local CID = "embertusk"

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
	harmless: boolean?
): any
	local s, wpn, a = Stats.compute(classId, {}, {})
	wpn = table.clone(wpn)
	if harmless then
		wpn.damage = 0
		wpn.burn = nil
	end
	w:addPlayer(id, s, wpn, a, x, z, squad or 1)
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

local function count(list: { any }, pred: (any) -> boolean): number
	local n = 0
	for _, f in list do
		if pred(f) then
			n += 1
		end
	end
	return n
end

-- A tough, still mouse (no walking, no contact) at (x, z).
local function dummy(w: any, x: number, z: number, hp: number?): any
	local e = w:spawnEnemy("mouse", x, z)
	assert(e, "spawn")
	e.hp, e.maxHp = hp or 1e6, hp or 1e6
	e.speed = 0
	e.damage = 0
	return e
end

T.describe("Status effects: burn", function()
	T.it("stacks to BURN_MAX, refreshes on hit, ticks damage and ends with Fx", function()
		local w = newWorld()
		local p = addHero(w, "elephante", 1, 0, 0, 1, true)
		local e = dummy(w, 40, 0)
		w:step(DT, w.now + DT)
		for _ = 1, 8 do
			w:applyStatus(e, "burn", 1, p)
		end
		local b, c = w:statusOf(e)
		T.eq(b, World.BURN_MAX)
		T.eq(c, 0)
		local hp0 = e.hp
		local fx = run(w, 1.0)
		local per = World.BURN_DPS * p.stats.damageMult
		T.near(hp0 - e.hp, per * World.BURN_MAX * 1.0, per * World.BURN_MAX * World.STATUS_TICK + 1e-6)
		-- a refresh keeps it going past BURN_TIME from the first hit
		w:applyStatus(e, "burn", 1, p)
		run(w, World.BURN_TIME - 0.2)
		T.eq((w:statusOf(e)), World.BURN_MAX, "refreshed")
		fx = run(w, 0.5)
		T.eq((w:statusOf(e)), 0, "ran out")
		T.eq(
			count(fx, function(f)
				return f.t == "status_end" and f.kind == "burn" and f.eid == e.id
			end),
			1
		)
	end)
	T.it(
		"emits status Fx when the stack count rises (capped per step for mice) and sets snapshot bit 6",
		function()
			local w = newWorld()
			local p = addHero(w, "elephante", 1, 0, 0, 1, true)
			local mice = {}
			for i = 1, World.STATUS_FX_CAP + 10 do
				table.insert(mice, dummy(w, 40 + i, 30))
			end
			w:step(DT, w.now + DT)
			for _, e in mice do
				w:applyStatus(e, "burn", 2, p)
			end
			local fx = w:step(DT, w.now + DT)
			local n = count(fx, function(f)
				return f.t == "status"
			end)
			T.eq(n, World.STATUS_FX_CAP)
			local f1 = nil
			for _, f in fx do
				if f.t == "status" then
					f1 = f
					break
				end
			end
			assert(f1, "status fx")
			T.eq(f1.kind, "burn")
			T.eq(f1.n, 2)
			T.eq(f1.by, 1)
			T.truthy(f1.eid ~= nil and f1.id == nil, "enemies are eid")
			T.truthy(type(f1.x) == "number" and f1.dur == World.BURN_TIME)
			local snap = w:snapshot()
			T.truthy(bit32.btest(snap[1].flags, SnapshotCodec.BURN_BIT))
			T.falsy(bit32.btest(snap[1].flags, SnapshotCodec.CHILL_BIT))
		end
	)
	T.it("statusResist scales the stacks (Gameplay: bosses half)", function()
		local w = newWorld()
		local p = addHero(w, "elephante", 1, 0, 0, 1, true)
		local e = dummy(w, 40, 0)
		e.statusResist = 0.5
		T.near(w:applyStatus(e, "burn", 2, p), 1, 1e-9)
		T.near(w:applyStatus(e, "chill", 10, p), World.CHILL_MAX, 1e-9)
	end)
end)

T.describe("Status effects: chill", function()
	T.it("slows mice CHILL_SLOW per stack (max CHILL_MAX) and sets snapshot bit 7", function()
		local w = newWorld()
		local p = addHero(w, "elephante", 1, 0, 0, 1, true)
		local e = dummy(w, 40, 0)
		w:applyStatus(e, "chill", 1, p)
		T.near(w:chillFactor(e), 1 - World.CHILL_SLOW, 1e-9)
		w:applyStatus(e, "chill", 5, p)
		T.near(w:chillFactor(e), 1 - World.CHILL_SLOW * World.CHILL_MAX, 1e-9)
		T.truthy(bit32.btest(w:snapshot()[1].flags, SnapshotCodec.CHILL_BIT))
		run(w, World.CHILL_TIME + 0.1)
		T.eq(w:chillFactor(e), 1)
	end)
	T.it("chilled mice walk slower", function()
		local function travel(chill: boolean): number
			local w = newWorld(3)
			local p = addHero(w, "elephante", 1, 0, 0, 1, true)
			p.invulnUntil = math.huge
			local e = w:spawnEnemy("mouse", 50, 0)
			w:step(DT, w.now + DT)
			local x0 = e.x
			for _ = 1, 20 do
				if chill then
					w:applyStatus(e, "chill", 3, p)
				end
				run(w, 0.05)
			end
			return x0 - e.x
		end
		local free, slow = travel(false), travel(true)
		T.truthy(slow < free * (1 - World.CHILL_SLOW * 2), string.format("%.2f vs %.2f", slow, free))
	end)
	T.it("heroes: at most CHILL_PVP_MAX slower (chillMult); cleared on going down", function()
		local w = newWorld()
		local a = addHero(w, "elephante", 1, 0, 0, 1, true)
		local h = addHero(w, "elephante", 2, 5, 0, 2, true)
		local base = w:getPlayer(2).walkSpeed
		w:applyStatus(h, "chill", 3, a)
		local info = w:getPlayer(2)
		T.eq(info.chillStacks, 3)
		T.near(info.chillSlow, World.CHILL_PVP_MAX, 1e-9)
		-- (iteration 10 QC) chill is its own factor; with the shared slow the stronger wins
		T.near(info.walkSpeed, base, 1e-6)
		T.near(info.walkSpeed * World.slowMult(info), base * (1 - World.CHILL_PVP_MAX), 1e-6)
		T.near(World.slowMult({ chillMult = info.chillMult, slowed = true }), World.PLAYER_SLOW, 1e-9)
		w:applyStatus(h, "burn", 2, a)
		w:damagePlayer(h, 1e6, "contact")
		local fx = w:step(DT, w.now + DT)
		local again = w:getPlayer(2)
		T.eq(again.chillStacks, 0)
		T.eq(again.burnStacks, 0)
		T.eq(
			count(fx, function(f)
				return f.t == "status_end" and f.id == 2
			end),
			2,
			"burn and chill end"
		)
	end)
end)

T.describe("Status effects in PvP", function()
	T.it("a hero's burn ticks at BURN_PVP through the PvP channel, never the lockout, Fx carry id", function()
		local w = newWorld()
		local a = addHero(w, "elephante", 1, 0, 0, 1, true)
		local h = addHero(w, "elephante", 2, 5, 0, 2, true)
		h.stats.armor = 0
		a.stats.burnPower = 3 -- long-term burn power never reaches heroes
		w:step(DT, w.now + DT)
		h.pvpLock = { [1] = { untilT = math.huge, amount = math.huge } } -- the weapon's lockout
		w:applyStatus(h, "burn", World.BURN_MAX, a)
		local hp0 = h.hp
		local fx = run(w, 1.0)
		local tick = World.BURN_DPS * a.stats.damageMult * World.BURN_MAX * World.STATUS_TICK * World.BURN_PVP
		local per = tick * World.PVP_MULT * World.PVP_DAMAGE * (a.weapon.pvpMult or 1)
		T.near(hp0 - h.hp, per * 2, per * 0.6)
		T.eq(h.pvpLock[1].amount, math.huge, "the lockout entry is kept")
		T.eq(
			count(fx, function(f)
				return f.t == "status" and f.id == 2 and f.kind == "burn"
			end),
			1,
			"heroes: one Fx with the hero id"
		)
	end)
	T.it("enemy bots never burn or chill rookie-protected heroes", function()
		local w = newWorld()
		local bot = addHero(w, CID, Ids.botId(1), 0, 0, 1)
		local h = addHero(w, "elephante", 2, 4, 0, 2, true)
		w:setRookie(2, true)
		w:step(DT, w.now + DT)
		bot.hitStatus = { burn = 2, chill = 2 }
		Weapons.hit(w, bot, h, 20, nil)
		bot.hitStatus = nil
		local b, c = w:statusOf(h)
		T.eq(b, 0)
		T.eq(c, 0)
	end)
	T.it("weapon hits on a rival hero stack burn; no friendly status", function()
		local w = newWorld()
		local p = addHero(w, CID, 1, 0, 0, 1)
		local mate = addHero(w, "elephante", 3, 3, 1, 1, true)
		local rival = addHero(w, "elephante", 2, 4, 0, 2, true)
		run(w, 1.2)
		T.truthy((w:statusOf(rival)) >= 1, "rival burns")
		T.eq((w:statusOf(mate)), 0, "squadmate untouched")
		T.truthy(p.weapon.burn == 1)
	end)
end)

T.describe("Embertusk", function()
	T.it("is the 13th class: cheese or stomps only, earned skins, every per-class table", function()
		T.eq(Classes.ORDER[13], CID)
		local def = Classes.get(CID) :: any
		T.eq(def.unlockCost, 6000)
		T.truthy(def.noPassUnlock)
		T.eq(def.weapon.kind, "cone")
		T.truthy(def.weapon.range <= 14, "short range")
		T.eq(def.weapon.burn, 1)
		T.eq(def.ability.kind, "heatshield")
		local last = Evolutions.FREE_UNLOCKS[#Evolutions.FREE_UNLOCKS]
		T.eq(last.classId, CID)
		T.eq(Formation.ROLES[CID], "tank")
		T.eq(BotRoster.roleOf(CID), "tank")
		T.truthy(RunShop.CLASS_BUFFS[CID] ~= nil)
		T.truthy(GemEffects.UNIQUES.u_embertusk ~= nil and Gems.unique("u_embertusk") ~= nil)
		T.truthy(string.find(AscensionNodes.describe(CID, 3), "wider", 1, true) ~= nil)
		T.truthy(ClassSkins.NO_PAID[CID])
		local skins = ClassSkins.forClass(CID)
		T.eq(#skins, 4)
		for _, s in skins do
			T.eq(s.source, "level")
			T.truthy(ClassSkins.ACCESSORIES[s.accessory] ~= nil, s.accessory)
		end
		local found = false
		for _, c in Challenges.LIST do
			if c.id == "lone_tusk_embertusk" then
				found = true
			end
		end
		T.truthy(found, "Lone Tusk challenge")
		T.eq(#ClassPerks.branches(CID), 3)
		T.eq(#ClassPerks.keystones(CID), 3)
		-- never granted by a Robux pass
		local p = ProfileSchema.default()
		Passes.apply(p, "founders")
		T.falsy(p.unlockedClasses[CID])
	end)
	T.it("7 abilities with the gates, every hit kind carries burn, the signature is ascended", function()
		local list = ClassAbilities.forClass(CID)
		T.eq(#list, 7)
		T.eq(list[1].id, "embertusk_heat_shield")
		T.eq(list[7].def.kind, "heatshield")
		T.truthy((list[7].def :: any).ascended)
		for _, e in list do
			T.truthy(Weapons.ABILITY[e.def.kind] ~= nil, e.id)
			T.truthy(((e.def :: any).burn or 0) > 0, e.id .. " burns")
		end
	end)
	T.it("Heat Shield: guard on mice hits, PvP-capped guard, pulses stack burn, ends with Fx", function()
		local w = newWorld()
		local p = addHero(w, CID, 1, 0, 0, 1)
		p.weapon = table.clone(p.weapon)
		p.weapon.damage = 0
		p.weapon.burn = nil
		local e = dummy(w, 5, 0)
		w:step(DT, w.now + DT)
		T.truthy(w:useAbility(1, 0, 0, w.now))
		local fx = run(w, 1.1)
		T.eq(
			count(fx, function(f)
				return f.t == "ability" and f.kind == "heatshield" and f.id == 1 and f.guard == 0.35
			end),
			1
		)
		T.truthy(w:getPlayer(1).heatShield)
		T.truthy((w:statusOf(e)) >= 2, "pulses add burn")
		local now = w.now
		T.near(Weapons.heatGuard(p, now, false), 0.35, 1e-9)
		T.near(Weapons.heatGuard(p, now, true), Weapons.HEAT_PVP_MAX, 1e-9)
		-- mice hit less hard
		p.crowdN = 0
		p.iframeUntil = 0
		local hp0 = p.hp
		w:damagePlayer(p, 20, "contact")
		local guarded = hp0 - p.hp
		T.truthy(guarded < 20 - p.stats.armor - 4, string.format("took %.1f", guarded))
		fx = run(w, 4)
		T.falsy(w:getPlayer(1).heatShield)
		T.eq(
			count(fx, function(f)
				return f.t == "ability" and f.kind == "heat_end" and f.reason == "expired"
			end),
			1
		)
	end)
	T.it("Kindled Hide: less mouse damage per mouse around, capped, never against heroes", function()
		local w = newWorld()
		local p = addHero(w, CID, 1, 0, 0, 1, true)
		for i = 1, 12 do
			dummy(w, math.cos(i) * 5, math.sin(i) * 5)
		end
		run(w, 0.1)
		T.eq(w:getPlayer(1).crowd, World.CROWD_MAX)
		p.iframeUntil = 0
		p.invulnUntil = 0
		local hp0 = p.hp
		w:damagePlayer(p, 40, "contact")
		local taken = hp0 - p.hp
		local want = 40 * (1 - math.min(World.CROWD_GUARD_MAX, 0.03 * World.CROWD_MAX)) - p.stats.armor
		T.near(taken, want, 0.5)
		T.truthy(World.CROWD_GUARD_MAX <= 0.4)
	end)
	T.it("bots raise the Heat Shield in a crowd", function()
		local brain = BotBrain.new(Ids.botId(1), CID, Rng.new(1))
		local enemies = {}
		for i = 1, 8 do
			table.insert(
				enemies,
				{ id = i, kind = 1, x = 3 + (i % 3), z = (i % 4) - 2, hpFrac = 1, flags = 0 }
			)
		end
		local intent = brain:think(
			{
				self = {
					x = 0,
					z = 0,
					hp = 100,
					maxHp = 100,
					downed = false,
					abilityReady = true,
					abilityReadySlots = { true },
				},
				enemies = enemies,
				allies = {},
				pickups = {},
				arenaRadius = 100,
				obstacles = {},
				now = 10,
			} :: any,
			1 / 10
		)
		T.truthy(intent.ability ~= nil, "casts")
	end)
end)

T.describe("Ele Fonte frost variant", function()
	T.it("Frost Tide (same id) chills what it hits; heroes capped", function()
		local def = ClassAbilities.defCopy("ele_fonte_tidal_pool") :: any
		T.eq(def.chill, 1)
		T.eq(def.kind, "puddle")
		local w = newWorld()
		local p = addHero(w, "ele_fonte", 1, 0, 0, 1, true)
		local rival = addHero(w, "elephante", 2, 20, 2, 2, true)
		w:setPlayerAbilities(1, { def })
		local e = dummy(w, 20, 0)
		w:step(DT, w.now + DT)
		T.truthy(w:useAbility(1, 20, 0, w.now))
		run(w, 1.5)
		local _, c = w:statusOf(e)
		T.truthy(c >= 2, "mouse chilled " .. c)
		T.truthy(w:chillFactor(e) < 1)
		T.truthy(w:getPlayer(2).chillSlow <= World.CHILL_PVP_MAX + 1e-9)
		T.truthy(w:getPlayer(2).chillStacks >= 1, "rival chilled")
		T.truthy(p ~= nil and rival ~= nil)
	end)
end)

-- (iteration 10 QC) review fixes
T.describe("Iteration 10 QC", function()
	T.it("PvP Heat Shield guard is on the lockout's scale: a raw repeat hit tops up nothing", function()
		local w = newWorld()
		local a = addHero(w, "elephante", 1, 0, 0, 1, true)
		local p = addHero(w, "elephante", 2, 3, 0, 2, true)
		w:step(DT, w.now + DT)
		p.stats.dodge = 0
		p.heat = { untilT = w.now + 5, guard = 0.35 }
		local hp0 = p.hp
		T.truthy(w:damagePlayer(p, 20, "melee", a) > 0)
		local hp1 = p.hp
		T.truthy(hp0 - hp1 < 20, "guarded")
		w:damagePlayer(p, 20, "melee", a)
		T.near(p.hp, hp1, 1e-9, "same raw hit inside the lockout: no top-up past the shield")
	end)
	T.it("chill and the shared slow: the stronger factor, never the product", function()
		T.near(World.slowMult({ chillMult = 0.8, slowed = true }), World.PLAYER_SLOW, 1e-9)
		T.near(World.slowMult({ chillMult = 0.8, slowed = false }), 0.8, 1e-9)
		T.near(World.slowMult({ slowed = true }, 0.5), 0.5, 1e-9)
		T.eq(World.slowMult({}), 1)
	end)
	T.it("bosses: chill slows by at most BOSS_CHILL_MAX stacks (stacks still count)", function()
		local w = newWorld()
		local p = addHero(w, "elephante", 1, 0, 0, 1, true)
		local e = dummy(w, 40, 0)
		e.isBoss = true
		w:applyStatus(e, "chill", 3, p)
		local _, c = w:statusOf(e)
		T.eq(c, 3)
		T.near(w:chillFactor(e), 1 - World.CHILL_SLOW * World.BOSS_CHILL_MAX, 1e-9)
	end)
	T.it("enemy status_end carries x / z and is capped per step", function()
		local w = newWorld()
		local p = addHero(w, "elephante", 1, 0, 0, 1, true)
		local mice = {}
		for i = 1, World.STATUS_FX_CAP + 10 do
			table.insert(mice, dummy(w, 40 + i, 30))
		end
		w:step(DT, w.now + DT)
		for _, e in mice do
			w:applyStatus(e, "chill", 1, p)
		end
		local most, seen = 0, 0
		for _ = 1, math.floor((World.CHILL_TIME + 0.5) / DT) do
			local fx = w:step(DT, w.now + DT)
			local n = 0
			for _, f in fx do
				if f.t == "status_end" and f.eid ~= nil then
					n += 1
					T.truthy(type(f.x) == "number" and type(f.z) == "number", "x / z")
				end
			end
			most = math.max(most, n)
			seen += n
		end
		T.eq(most, World.STATUS_FX_CAP)
		T.eq(seen, World.STATUS_FX_CAP)
	end)
	T.it("a timer-only refresh at max stacks re-sends status, at most once per second", function()
		local w = newWorld()
		local p = addHero(w, "elephante", 1, 0, 0, 1, true)
		local e = dummy(w, 40, 0)
		w:step(DT, w.now + DT)
		w:applyStatus(e, "burn", World.BURN_MAX, p)
		local function statusFx(): number
			local fx = w:step(DT, w.now + DT)
			return count(fx, function(f)
				return f.t == "status" and f.eid == e.id and f.n == World.BURN_MAX
			end)
		end
		T.eq(statusFx(), 1)
		w:applyStatus(e, "burn", 1, p)
		T.eq(statusFx(), 0, "throttled")
		run(w, World.STATUS_FX_REFRESH)
		w:applyStatus(e, "burn", 1, p)
		T.eq(statusFx(), 1, "refreshed")
	end)
	T.it("burnBy stays with the burner whose dps is kept", function()
		local w = newWorld()
		local strong = addHero(w, "elephante", 1, 0, 0, 1, true)
		local weak = addHero(w, "elephante", 2, 0, 5, 1, true)
		strong.stats.damageMult = 2
		weak.stats.damageMult = 1
		local e = dummy(w, 40, 0)
		w:applyStatus(e, "burn", 1, strong)
		w:applyStatus(e, "burn", 1, weak)
		T.eq(e.st.burnBy, strong)
		T.near(e.st.burnDps, World.BURN_DPS * 2 * (strong.stats.pveDamageMult or 1), 1e-9)
	end)
end)

return T.finish()
