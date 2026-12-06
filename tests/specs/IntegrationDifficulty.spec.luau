--!strict
-- Iteration 2: the difficulty ladder's clear rates (docs/iter/2/ALIGNMENT.md §2c A1).
-- A fresh (level 1, no gems) solo human + 11 bots per tier. "Clear" = the human's
-- squad is in the run when the final boss falls, or wins Last Herd.
-- Targets: Medium >= 70%, Sharp about 50%, a fresh squad on Doomwheel < 2%. The
-- gem / prestige stand-in rows (Smoked, Doomwheel 30-40%) wait for team M1/P's
-- gem and Ascension stats. While the combat balance is being retuned the targets
-- print as [BALANCE] warnings; the ordering is a hard guard.
local T = require("../lib/Test")
local H = require("../sim/Headless")
local Classes = require("../../src/shared/Config/Classes")
local Difficulty = require("../../src/shared/Run/Difficulty")

local SEEDS = 12
-- (iteration 10, team Gameplay) the Medium row (the >= 70% hard guard) runs 36 seeds: the
-- first 12 are the old ones, so the guard only grew. At 12 seeds one match is 8 points and
-- a new class (it reseats the bots: BotRoster picks from Classes.ORDER) swung Medium by 2-3
-- matches; 36 seeds cut that noise by sqrt(3). The threshold is unchanged.
local MEDIUM_SEEDS = 36
-- ordering noise band: 2 matches out of 12 (as before), whatever a row's seed count
local BAND = 2 / 12
local DOOM = Difficulty.DOOMWHEEL -- iteration 8: Doomwheel is tier 11; MAX (12) is Cosmic Curd
local ROWS = { Difficulty.MEDIUM, Difficulty.SHARP, DOOM, Difficulty.MAX }

T.describe("Integration › difficulty ladder (iteration 2)", function()
	T.it("clear rate falls as the tier rises", function()
		local rate: { [number]: number } = {}
		for _, tier in ROWS do
			local clears = 0
			local n = if tier == Difficulty.MEDIUM then MEDIUM_SEEDS else SEEDS
			for i = 1, n do
				local class = Classes.ORDER[(i - 1) % #Classes.ORDER + 1]
				local sim =
					H.new({ seed = 7100 + i * 31, humans = { { classId = class } }, difficulty = tier })
				local r = sim:playRun()
				local po = r.payout
				if po and (po.fullClear or po.lastHerd) then
					clears += 1
				end
			end
			rate[tier] = clears / n
			local def = Difficulty.get(tier)
			print(
				string.format(
					"  [ladder] %-10s clears %d/%d (%.0f%%)",
					def and def.name or "?",
					clears,
					n,
					100 * rate[tier]
				)
			)
		end
		local function target(ok: boolean, what: string)
			if not ok then
				print("  [BALANCE] target missed: " .. what)
			end
		end
		-- M1 ladder tuning (bots x0.5 vs human squads, Moldy / Doomwheel bases): hard guards
		T.truthy(rate[Difficulty.MEDIUM] >= 0.7, "Medium clears >= 70%")
		target(math.abs(rate[Difficulty.SHARP] - 0.5) <= 0.2, "Sharp clears about 50%")
		T.truthy(rate[DOOM] < 0.02 + 1e-9, "a fresh squad clears Doomwheel < 2%")
		T.truthy(rate[Difficulty.MAX] < 0.02 + 1e-9, "a fresh squad clears Cosmic Curd < 2%")
		-- ordering, with a noise band of 2 matches out of 12
		local band = BAND + 1e-9
		T.truthy(rate[Difficulty.MEDIUM] + band >= rate[Difficulty.SHARP], "Medium >= Sharp (noise band)")
		T.truthy(rate[Difficulty.SHARP] + band >= rate[DOOM], "Sharp >= Doomwheel (noise band)")
	end)
end)

-- Iteration 4 (T-2 stand-in): a maxed veteran (Prestige 40+, all 8 Ascension nodes, two
-- max-level top-tier gems) solo with two bot squadmates, which get Run/BotBonus (60%
-- of the human's long-term bonus). Target (lead): Doomwheel >= 25%; reported as a
-- [BALANCE] line until M1/P tune it.
local RunBonus = require("../../src/shared/Data/RunBonus")
local ClassProgress = require("../../src/shared/Data/ClassProgress")
local Ascension = require("../../src/shared/Data/Ascension")
local Gems = require("../../src/shared/Data/Gems")
local GemConfig = require("../../src/shared/Config/Gems")

local function maxedBonus(classId: string): any
	local profile: any = { classes = { [classId] = { prestige = 99, stomps = 1e7 } } }
	local b = RunBonus.new()
	RunBonus.merge(b, Ascension.bonus(profile, classId))
	local gems = {}
	for k = 1, 2 do
		local r = Gems.roll(900 + k, GemConfig.MAX_TIER, { high = true })
		table.insert(gems, { id = k, t = r.t, s = r.s, lv = GemConfig.MAX_LEVEL })
	end
	RunBonus.merge(b, Gems.aura({ gems }).bonus)
	return RunBonus.resolve(b, {})
end

local function veteranClears(tier: number): number
	local clears = 0
	for i = 1, SEEDS do
		local class = Classes.ORDER[(i - 1) % #Classes.ORDER + 1]
		local sim = H.new({
			seed = 7100 + i * 31,
			humans = { { classId = class } },
			difficulty = tier,
			humanBonus = maxedBonus(class),
			-- iteration 5 (A3) / 6: the maxed veteran has 4 slots and every ability
			-- (Prestige 99, all nodes); its bots get class level 30 like RunDirector's
			-- autoSpec (3 slots, the level-25 ability)
			-- (iteration 6, team Talents) talents: bots get RunDirector's autoSpec preset,
			-- the veteran a full 45-point tree (three branches, three keystones)
			classState = function(m: any)
				if m.isBot then
					return { perks = ClassProgress.autoSpec(m.classId, 30, 1).perks, level = 30 }
				end
				local perks = {}
				for bi = 1, 3 do
					for k in ClassProgress.autoSpec(m.classId, 16, bi).perks do
						perks[k] = true
					end
				end
				return { perks = perks, level = 30, prestige = 99, stomps = 1e7 }
			end,
		})
		local po = sim:playRun().payout
		if po and (po.fullClear or po.lastHerd) then
			clears += 1
		end
	end
	local def = Difficulty.get(tier)
	print(
		string.format(
			"  [ladder] %s, maxed veteran: clears %d/%d (%.0f%%)",
			def and def.name or "?",
			clears,
			SEEDS,
			100 * clears / SEEDS
		)
	)
	return clears / SEEDS
end

T.describe("Integration › maxed veteran (iteration 4 stand-in)", function()
	T.it("a maxed veteran + scaled bots on Doomwheel", function()
		-- M1 iteration 4 retune (Doomwheel 1.3 / 1.15 / 1.05): a hard guard
		T.truthy(veteranClears(DOOM) >= 0.25, "a maxed veteran clears Doomwheel >= 25%")
	end)
	-- iteration 8 (team Gameplay): Cosmic Curd, the endgame above Doomwheel
	T.it("a maxed veteran on Cosmic Curd clears 20-45%", function()
		local r = veteranClears(Difficulty.MAX)
		T.truthy(r >= 0.2 - 1e-9 and r <= 0.45 + 1e-9, "a maxed veteran clears Cosmic Curd 20-45%")
	end)
end)

return T.finish()
