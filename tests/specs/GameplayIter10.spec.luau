--!strict
-- Iteration 10 (team Gameplay, docs/iter/10/PLAN.md §B): bosses vs status effects (half
-- stacks, the telegraphed Cleanse), a squad's bots join the heist their human started,
-- the heist QC caps, and the Embertusk skin accessories (Visuals/ClassGear).
local T = require("../lib/Test")
local Rng = require("../../src/shared/Util/Rng")
local World = require("../../src/shared/Combat/World")
local Defaults = require("../../src/shared/Combat/Defaults")
local Bosses = require("../../src/shared/Config/Bosses")
local Pois = require("../../src/shared/Combat/Pois")
local PoiConfig = require("../../src/shared/Config/Pois")
local ClassSkins = require("../../src/shared/Config/ClassSkins")
local BotBrain = require("../../src/shared/Bots/BotBrain")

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

local function run(w: any, seconds: number, each: ((t: number) -> ())?): { any }
	local fx = {}
	local t = w.now
	for _ = 1, math.floor(seconds / DT + 0.5) do
		t += DT
		if each then
			each(t)
		end
		for _, f in w:step(DT, t) do
			table.insert(fx, f)
		end
		w:drainEvents()
	end
	return fx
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

local function bossWorld(): (any, any)
	local w = newWorld(31)
	local stats = Defaults.stats()
	stats.maxHp = 1e6
	local wpn = Defaults.weapon("bolt")
	wpn.damage = 0
	w:addPlayer(1, stats, wpn, Defaults.ability("burst"), 300, 0, 1)
	local boss = w:spawnBoss(Bosses.ORDER[1], 0, 0, { scale = false })
	return w, boss
end

T.describe("Bosses vs status effects (iteration 10)", function()
	T.it("bosses and their minions take half stacks", function()
		local w, boss = bossWorld()
		T.eq(boss.statusResist, World.BOSS_STATUS_RESIST)
		T.eq(World.BOSS_STATUS_RESIST, 0.5)
		T.eq(w:applyStatus(boss, "burn", 2, nil), 1)
		T.eq(w:applyStatus(boss, "chill", 2, nil), 1)
		local m = w:spawnMinion(boss, 0.2, { "slam" }, 10, 0)
		T.truthy(m ~= nil)
		T.eq(m.statusResist, World.BOSS_STATUS_RESIST)
	end)

	T.it("a stacked boss telegraphs a Cleanse, sheds its stacks and is warded for a while", function()
		local w, boss = bossWorld()
		-- keep it burning and chilled (x0.5 stacks) from the start
		local fx = run(w, World.BOSS_INTRO + World.BOSS_CLEANSE_FIRST + 6, function()
			if not boss.cleanseWardUntil then
				w:applyStatus(boss, "burn", 4, nil)
				w:applyStatus(boss, "chill", 2, nil)
			end
		end)
		local tele = of(fx, "style", "bossCleanse")
		T.eq(#tele, 1, "one telegraphed Cleanse")
		T.truthy(tele[1].delay >= World.BOSS_CLEANSE_TELE - 1e-6, "telegraphed")
		T.truthy(tele[1].delay >= 0.6, "at least the MIN_TELEGRAPH")
		local done = of(fx, "t", "bossCleanse")
		T.eq(#done, 1, "it resolves")
		T.truthy(#of(fx, "t", "status_end") >= 2, "both statuses ended")
		T.truthy(boss.alive, "the burns did not finish the boss")
		-- warded right after: no stacks land
		local w2, boss2 = bossWorld()
		local t2 = {}
		for _ = 1, 40 do -- until the Cleanse is telegraphed (its pattern slot comes up)
			local fx2 = run(w2, 0.5, function()
				w2:applyStatus(boss2, "burn", 4, nil)
				w2:applyStatus(boss2, "chill", 2, nil)
			end)
			t2 = of(fx2, "style", "bossCleanse")
			if #t2 > 0 then
				break
			end
		end
		T.eq(#t2, 1)
		run(w2, World.BOSS_CLEANSE_TELE + 0.2)
		T.truthy(boss2.cleanseWardUntil ~= nil, "warded")
		local b, c = w2:statusOf(boss2)
		T.eq(b + c, 0, "the Cleanse shed every stack")
		T.eq(w2:applyStatus(boss2, "burn", 4, nil), 0, "no stacks while warded")
		run(w2, World.BOSS_CLEANSE_WARD + 0.2)
		T.truthy(boss2.cleanseWardUntil == nil, "the ward ends")
		T.eq(boss2.statusResist, World.BOSS_STATUS_RESIST)
		T.eq(w2:applyStatus(boss2, "burn", 4, nil), 2, "half stacks again")
	end)

	T.it("no Cleanse without enough stacks, and at most one per BOSS_CLEANSE_CD", function()
		local w, boss = bossWorld()
		local fx = run(w, World.BOSS_INTRO + World.BOSS_CLEANSE_FIRST + 4, function()
			w:applyStatus(boss, "burn", 2, nil) -- 1 stack per hit after the resist, capped at BURN_MAX
			if boss.st then
				boss.st.burn = math.min(boss.st.burn, World.BOSS_CLEANSE_STACKS - 1.5)
			end
		end)
		T.eq(#of(fx, "style", "bossCleanse"), 0, "below BOSS_CLEANSE_STACKS")
		local w2, boss2 = bossWorld()
		local fx2 = run(
			w2,
			World.BOSS_INTRO + World.BOSS_CLEANSE_FIRST + World.BOSS_CLEANSE_CD - 1,
			function()
				w2:applyStatus(boss2, "burn", 4, nil)
				w2:applyStatus(boss2, "chill", 2, nil)
			end
		)
		T.eq(#of(fx2, "style", "bossCleanse"), 1, "one per cooldown")
	end)
end)

T.describe("Vault heist: the human's squad joins (iteration 10)", function()
	local function view(heistSquad: number?, state: string, withHuman: boolean): any
		local allies =
			{ { id = -1001, x = 0, z = 0, hp = 100, maxHp = 100, downed = false, isBot = true, squad = 1 } }
		if withHuman then
			table.insert(
				allies,
				{ id = 1001, x = -5, z = 0, hp = 100, maxHp = 100, downed = false, squad = 1 }
			)
		end
		return {
			self = { x = 0, z = 0, hp = 100, maxHp = 100, downed = false, abilityReady = false, squad = 1 },
			allies = allies,
			-- a Mouse Champion to the west: a leader would rather hunt it
			enemies = { { id = 50, kind = 101, x = -60, z = 0, hp = 500, maxHp = 500 } },
			arenaRadius = 400,
			now = 10,
			pois = {
				{
					id = 1,
					kind = "cheese_vault",
					x = 110, -- beyond POI_SEEK / the human leash: only the join reaches it
					z = 0,
					r = 9,
					state = state,
					progress = 0.2,
					active = true,
					mode = "heist",
					squad = heistSquad,
				},
			},
		}
	end
	T.it("a bot heads to the heist its squad's human started, from HEIST_JOIN away", function()
		local b = BotBrain.new(-1001, "elephante", Rng.new(3))
		local i = b:think(view(1, "active", true), 0.1)
		T.truthy(i.moveX * i.speedFrac > 0.5, "joins the squad's heist")
		local b2 = BotBrain.new(-1001, "elephante", Rng.new(3))
		local i2 = b2:think(view(nil, "idle", true), 0.1)
		T.truthy(i2.moveX * i2.speedFrac <= 0.5, "an idle vault that far away is not a heist to join")
		local b3 = BotBrain.new(-1001, "elephante", Rng.new(3))
		local i3 = b3:think(view(2, "active", true), 0.1)
		T.truthy(i3.moveX * i3.speedFrac <= 0.5, "a rival's heist that far away is not ours to hold")
	end)

	T.it("surge mice inside the ring hold the heist until the squad clears them", function()
		local w = World.new({
			rng = Rng.new(8),
			mods = Defaults.mods({ enemyDamageMult = 0 }),
			arenaRadius = 400,
			obstacles = {},
			enemyPool = { "mouse" },
			cycle = 1,
			stage = 2,
			enemyCap = 0,
		} :: any)
		local wpn = Defaults.weapon("bolt")
		wpn.damage = 0 -- a robber that never clears the surge
		w:addPlayer(1, Defaults.stats(), wpn, Defaults.ability("burst"), 0, 0, 1)
		local id = w:addPoi({ kind = "cheese_vault", x = 0, z = 0 })
		w:startWaves(300)
		run(w, PoiConfig.HEIST_ARM + 0.2)
		local e
		for _, o in w.poiList do
			if o.id == id then
				e = o
			end
		end
		T.truthy(e ~= nil and e.state == "active", "started")
		T.truthy(#(e.surgeMice or {}) > 0, "the surge is tracked")
		run(w, 6) -- the mice walk into the ring
		T.truthy(Pois._heistMiceInside(e) >= PoiConfig.HEIST_SURGE_HOLD, "mice in the ring")
		T.eq(e.contested, true, "held (Fx contested)")
		local p0 = e.progress
		run(w, 2)
		T.near(e.progress, p0, 1e-6, "no progress while the mice hold it")
		-- the squad clears them: progress resumes
		for _, m in e.surgeMice do
			w:_killEnemy(m, nil, true, true)
		end
		run(w, 1)
		T.truthy(e.progress > p0, "progress resumes")
	end)

	T.it("the heist QC caps hold with the iteration 10 tuning", function()
		local def = PoiConfig.get("cheese_vault")
		T.truthy(def ~= nil)
		local ch = (def :: any).channel
		T.truthy(Pois.heistSurgeMax({ channel = ch }) <= 5, "at most 5 surges per attempt")
		T.truthy(PoiConfig.HEIST_SURGE_LIVE_CAP <= 300, "the live cap stays")
		T.truthy(
			string.find((def :: any).description, tostring(ch) .. " s", 1, true) ~= nil,
			"the description names the hold time"
		)
	end)
end)

T.describe("Embertusk skin accessories (iteration 10)", function()
	T.it("Visuals/ClassGear builds every Embertusk accessory", function()
		local Runtime = require("../runtime/Runtime")
		local Inst = require("../runtime/Instance")
		local roblox = (require :: any)("@lune/roblox")
		local rt = Runtime.new({ root = ".", dt = 1 / 30 })
		local ClassGear = rt:serverModule("ServerScriptService.Server.Visuals.ClassGear")
		local CF = roblox.CFrame.new
		local anchors = { top = CF(0, 3, 0), face = CF(0, 2, -1), back = CF(0, 2, 1), neck = CF(0, 1.5, 0) }
		local skins = ClassSkins.forClass("embertusk")
		T.eq(#skins, 4)
		for _, s in skins do
			local acc = s.accessory :: string
			T.truthy(ClassGear.ACCESSORY_BUILDERS[acc] ~= nil, acc .. " has a builder")
			local parts = rt:asServer(function()
				local m = Inst.new("Model")
				return ClassGear.accessory(m, anchors, 1, acc, ClassGear.colors("embertusk", s.id))
			end)
			T.truthy(#parts >= 3, acc .. " builds parts")
		end
	end)
end)

return T.finish()
