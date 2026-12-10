--!strict
-- Run/RunWallet: the v5 in-run economy of one hero (docs/V5-PLAN.md §A, with the
-- iteration-1 corrections in docs/iter/1/PLAN.md §D). Pure: no Roblox, no clocks.
--
-- Two run currencies, both reset every run and never paid out as cheese:
--   * rinds: from kills (RunWallet.rindsFor; the World's `rinds` events when team
--     M1 sends them). Every RINDS_PER_WHEY (25) rinds earned also give 1 whey.
--   * whey: POIs, champion kills, stages survived (RunWallet.WHEY).
-- Spending (RunDirector validates the place and the phase; this module the money):
--   * Stat Ranks (8 stats, the V menu; iteration 4: no real cap, soft past 50 / 100):
--     base + step * rank rinds. Kept on death.
--   * Stall buffs (BUFF_COST whey), once per life; the Class Stall's class buff.
--   * Big Cheese Altar ultimates (stage 3+): ULTIMATE_COST, at most 2.
--   * Swap Stand: rinds -> whey at SWAP_RATE; iter 5 #2: whey -> rinds at
--     SWAP_RATE x SWAP_BACK_RATE (0.8) rinds per whey.
--   * (iteration 4) the hero level's fixed gains (Run/Leveling) join deltas().
-- Knockout (dead, not just downed): every whey buff and ultimate is lost.
--
-- Prices, rates and deltas come from Config/RunShop (team M1). RunWallet.deltas(w) is the combined
-- Types.StatDelta (add / mul) that World applies as a stat layer
-- (world:setRunMods) or RunDirector folds into the hero's stats.

local Types = require("../Types")
local RunShop = require("../Config/RunShop")
local Leveling = require("./Leveling")
local AbilityRanks = require("../Config/AbilityRanks")
local Bundles = require("../Config/Bundles")

type StatDelta = Types.StatDelta

local RunWallet = {}

RunWallet.Shop = RunShop

export type Wallet = {
	rinds: number,
	whey: number,
	rindsEarned: number, -- lifetime this run (the 1-whey-per-25 counter and the sim guard)
	wheyEarned: number,
	wheyCarry: number, -- rinds towards the next bonus whey
	ranks: { [string]: number },
	buffs: { string }, -- whey buffs bought this life (ids; "class" = the class buff)
	ultimates: { string },
	spent: { rinds: number, whey: number },
	level: number?, -- iteration 4: the hero level (Leveling.levelDelta joins the layer)
	vouchers: number?, -- iteration 9: stall vouchers (Cheese Vault heist): the next stall buff is free
	-- iteration 11 (team Gameplay): ability upgrade ranks (Config/AbilityRanks) and bundles
	-- (Config/Bundles); both kept on death, reset with the wallet each run
	abilityRanks: { [string]: { a: number, b: number } }?,
	bundles: { string }?,
}

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function RunWallet.new(): Wallet
	return {
		rinds = 0,
		whey = 0,
		rindsEarned = 0,
		wheyEarned = 0,
		wheyCarry = 0,
		ranks = {},
		buffs = {},
		ultimates = {},
		spent = { rinds = 0, whey = 0 },
		level = 1,
	}
end

-- Iteration 4: the hero's level, for the fixed per-level gains. True when it changed.
function RunWallet.setLevel(w: Wallet, level: number): boolean
	local l = if finite(level) then math.max(1, math.floor(level)) else 1
	if (w.level or 1) == l then
		return false
	end
	w.level = l
	return true
end

-- Earning ---------------------------------------------------------------------------------

-- Rinds for a kill of `kind` ("mouse" | "elite" | "champion" | "boss") at `stage`
-- (Config/RunShop; champion / boss amounts are split by damage share by the caller).
function RunWallet.rindsFor(kind: string, stage: number?): number
	return RunShop.rindsFor(kind, stage)
end

function RunWallet.hasBuff(w: Wallet, id: string): boolean
	return table.find(w.buffs, id) ~= nil
end

-- The hero's own rind multiplier (Greed). The World already applies it to its
-- `rinds` events; RunDirector's kill fallback passes it to earnRinds.
function RunWallet.rindMult(w: Wallet): number
	local add = 0
	for _, id in w.buffs do
		local def = RunShop.BUFFS[id]
		local a = def and def.delta.add and (def.delta.add :: any).rindMult
		if finite(a) then
			add += a
		end
	end
	return 1 + add
end

-- Adds rinds (x `mult`, default 1). Every WHEY_PER_RINDS earned also gives 1 whey,
-- unless `noTrickle` (the World already sends that whey as `whey` events).
-- Returns (rinds added, whey added).
function RunWallet.earnRinds(w: Wallet, amount: number, mult: number?, noTrickle: boolean?): (number, number)
	if not finite(amount) or amount <= 0 then
		return 0, 0
	end
	local n = amount * (if finite(mult) and (mult :: number) > 0 then mult :: number else 1)
	w.rinds += n
	w.rindsEarned += n
	if noTrickle then
		return n, 0
	end
	w.wheyCarry += n
	local whey = 0
	while w.wheyCarry >= RunShop.WHEY_PER_RINDS do
		w.wheyCarry -= RunShop.WHEY_PER_RINDS
		whey += 1
	end
	if whey > 0 then
		w.whey += whey
		w.wheyEarned += whey
	end
	return n, whey
end

function RunWallet.earnWhey(w: Wallet, amount: number): number
	if not finite(amount) or amount <= 0 then
		return 0
	end
	w.whey += amount
	w.wheyEarned += amount
	return amount
end

-- Spending --------------------------------------------------------------------------------

function RunWallet.rankCost(stat: string, rank: number): number?
	return RunShop.rankCost(stat, rank)
end

local function pay(w: Wallet, rinds: number, whey: number): boolean
	if w.rinds + 1e-9 < rinds or w.whey + 1e-9 < whey then
		return false
	end
	w.rinds -= rinds
	w.whey -= whey
	w.spent.rinds += rinds
	w.spent.whey += whey
	return true
end

-- Returns (ok, why?, cost?). why: "unknown" | "max" | "funds"
function RunWallet.buyRank(w: Wallet, stat: string): (boolean, string?, number?)
	if not RunShop.RANKS[stat] then
		return false, "unknown", nil
	end
	local rank = w.ranks[stat] or 0
	local cost = RunShop.rankCost(stat, rank)
	if cost == nil then
		return false, "max", nil
	end
	if not pay(w, cost, 0) then
		return false, "funds", cost
	end
	w.ranks[stat] = rank + 1
	return true, nil, cost
end

-- Iteration 11 (team Gameplay): the next level of track "a" | "b" of ability `abilityId`
-- (Config/AbilityRanks). The caller checks the hero has it equipped.
-- Returns (ok, why?, cost?). why: "unknown" | "max" | "funds"
function RunWallet.buyAbilityRank(w: Wallet, abilityId: string, track: string): (boolean, string?, number?)
	if not AbilityRanks.effect(abilityId, track) then
		return false, "unknown", nil
	end
	local all = w.abilityRanks or {}
	w.abilityRanks = all
	local cur = all[abilityId] or { a = 0, b = 0 }
	local lvl = if track == "a" then cur.a else cur.b
	local cost = AbilityRanks.cost(lvl)
	if cost == nil then
		return false, "max", nil
	end
	if not pay(w, cost, 0) then
		return false, "funds", cost
	end
	local nxt = { a = cur.a, b = cur.b }
	if track == "a" then
		nxt.a = lvl + 1
	else
		nxt.b = lvl + 1
	end
	all[abilityId] = nxt
	return true, nil, cost
end

-- Levels {a, b} of an ability (0, 0 when none bought).
function RunWallet.abilityLevels(w: Wallet, abilityId: string): (number, number)
	local r = w.abilityRanks and w.abilityRanks[abilityId]
	return if r then r.a else 0, if r then r.b else 0
end

-- Iteration 11 (team Gameplay): bots (RunDirector) and the balance sim spend every rind on
-- the cheapest next purchase: a stat rank (RANK_ORDER) or an ability rank of an equipped
-- ability (`abilityIds`, slot order), the latter priced x AUTO_ABILITY_WEIGHT so stat ranks
-- stay the staple. Returns true when anything was bought.
RunWallet.AUTO_ABILITY_WEIGHT = 1.5
function RunWallet.autoSpend(w: Wallet, abilityIds: { string }?): boolean
	local bought = false
	for _ = 1, 60 do -- iteration 4: cheap linear ranks
		local best, bestCost, bestAb, bestTr = nil, math.huge, nil, nil
		for _, stat in RunShop.RANK_ORDER do
			local cost = RunShop.rankCost(stat, w.ranks[stat] or 0)
			if cost and cost < bestCost then
				best, bestCost = stat, cost
			end
		end
		for _, abId in abilityIds or {} do
			if AbilityRanks.tracks(abId) then
				local la, lb = RunWallet.abilityLevels(w, abId)
				for _, tr in AbilityRanks.TRACKS do
					local cost = AbilityRanks.cost(if tr == "a" then la else lb)
					local weighted = if cost then cost * RunWallet.AUTO_ABILITY_WEIGHT else math.huge
					if cost and weighted < bestCost and cost <= w.rinds then
						best, bestCost, bestAb, bestTr = nil, weighted, abId, tr
					end
				end
			end
		end
		if bestAb and bestTr then
			if not RunWallet.buyAbilityRank(w, bestAb, bestTr) then
				break
			end
		elseif best and bestCost <= w.rinds then
			RunWallet.buyRank(w, best)
		else
			break
		end
		bought = true
	end
	return bought
end

-- Iteration 11 (team Gameplay): a bundle pickup (Config/Bundles). false when the id is
-- unknown or the hero already holds Bundles.MAX_HELD.
function RunWallet.addBundle(w: Wallet, id: string): boolean
	if not Bundles.get(id) then
		return false
	end
	local list = w.bundles or {}
	w.bundles = list
	if #list >= Bundles.MAX_HELD then
		return false
	end
	table.insert(list, id)
	return true
end

-- A stall buff ("class" = the class buff at the Class Stall). Once per life.
-- `offered` = the stall's offer list (nil: anything).
-- why: "unknown" | "offer" | "owned" | "funds"
function RunWallet.buyBuff(w: Wallet, buffId: string, offered: { string }?): (boolean, string?, number?)
	local isClass = buffId == "class"
	if not isClass and not RunShop.BUFFS[buffId] then
		return false, "unknown", nil
	end
	if offered and not table.find(offered, buffId) then
		return false, "offer", nil
	end
	if RunWallet.hasBuff(w, buffId) then
		return false, "owned", nil
	end
	local price = if isClass then RunShop.CLASS_BUFF_COST else RunShop.BUFF_COST
	-- iteration 9 (team Gameplay): a stall voucher pays for any stall buff
	if (w.vouchers or 0) >= 1 then
		w.vouchers = (w.vouchers or 0) - 1
		table.insert(w.buffs, buffId)
		return true, nil, 0
	end
	if not pay(w, 0, price) then
		return false, "funds", price
	end
	table.insert(w.buffs, buffId)
	return true, nil, price
end

-- iteration 9 (team Gameplay): `n` (default 1) stall vouchers (Cheese Vault heist).
-- Kept on death; reset with the wallet each run. Returns the new count.
function RunWallet.addVoucher(w: Wallet, n: number?): number
	local k = if finite(n) and (n :: number) >= 1 then math.floor(n :: number) else 1
	w.vouchers = math.min(9, (w.vouchers or 0) + k)
	return w.vouchers :: number
end

-- why: "unknown" | "stage" | "owned" | "max" | "funds"
function RunWallet.buyUltimate(w: Wallet, id: string, stage: number): (boolean, string?)
	if not RunShop.ULTIMATES[id] then
		return false, "unknown"
	end
	if not finite(stage) or stage < RunShop.ALTAR_FROM_STAGE then
		return false, "stage"
	end
	if table.find(w.ultimates, id) then
		return false, "owned"
	end
	if #w.ultimates >= RunShop.ULTIMATE_MAX then
		return false, "max"
	end
	local cost = RunShop.ULTIMATE_COST
	if not pay(w, cost.rinds, cost.whey) then
		return false, "funds"
	end
	table.insert(w.ultimates, id)
	return true, nil
end

-- Swap Stand (rinds -> whey only): spends up to `rinds` rinds. Returns (whey
-- gained, rinds spent); (0, 0) when it cannot buy a single whey.
function RunWallet.swapToWhey(w: Wallet, rinds: number): (number, number)
	if not finite(rinds) or rinds <= 0 then
		return 0, 0
	end
	local whey, spent = RunShop.swap(math.min(rinds, w.rinds))
	if whey < 1 or not pay(w, spent, 0) then
		return 0, 0
	end
	w.whey += whey
	return whey, spent
end

-- Iter 5 #2: Swap Stand whey -> rinds: spends up to `whey` whole whey. Returns
-- (rinds gained, whey spent); (0, 0) when it cannot spend a single whey. The
-- rinds are not "earned" (no whey trickle, no rindsEarned).
function RunWallet.swapToRinds(w: Wallet, whey: number): (number, number)
	if not finite(whey) or whey < 1 then
		return 0, 0
	end
	local rinds, spent = RunShop.swapBack(math.min(whey, w.whey))
	if spent < 1 or not pay(w, 0, spent) then
		return 0, 0
	end
	w.rinds += rinds
	return rinds, spent
end

-- Knocked out (dead, not just downed): every whey buff and ultimate is lost.
-- Rinds, whey and ranks stay. Returns the lost ids.
function RunWallet.knockout(w: Wallet): { string }
	local lost = {}
	for _, id in w.buffs do
		table.insert(lost, id)
	end
	for _, id in w.ultimates do
		table.insert(lost, id)
	end
	w.buffs = {}
	w.ultimates = {}
	return lost
end

-- Stat layer ------------------------------------------------------------------------------

-- The combined StatDelta of ranks, buffs (class buff for `classId`) and ultimates
-- (RunShop.combine): what World.setRunMods(id, delta) layers on the hero.
function RunWallet.deltas(w: Wallet, classId: string?): StatDelta
	local buffs = {}
	for _, id in w.buffs do
		if id ~= "class" then
			table.insert(buffs, id)
		end
	end
	local d = RunShop.combine(w.ranks, buffs, w.ultimates, classId, RunWallet.hasBuff(w, "class"))
	-- iteration 4: the fixed per-level gains ride on the same layer
	local lvl = Leveling.levelDelta(w.level or 1)
	local add, mul = d.add or {}, d.mul or {}
	for k, v in lvl.add do
		add[k] = (add[k] or 0) + v
	end
	for k, v in lvl.mul do
		mul[k] = (mul[k] or 1) * v
	end
	-- iteration 11 (team Gameplay): bundles ride on the same layer
	for _, id in w.bundles or {} do
		local b = Bundles.get(id)
		if b then
			for k, v in b.delta.add or {} do
				add[k] = (add[k] or 0) + v
			end
			for k, v in b.delta.mul or {} do
				mul[k] = (mul[k] or 1) * v
			end
		end
	end
	-- iteration 5 #9: squad buff ids World shares with squadmates (Squad Stall);
	-- iteration 11: ability rank levels (World.useAbility reads runMods.abilityRanks)
	return (
		{
			add = add,
			mul = mul,
			share = (d :: any).share,
			abilityRanks = if w.abilityRanks then table.clone(w.abilityRanks) else nil,
			bundlesHeld = if w.bundles and #w.bundles > 0 then #w.bundles else nil, -- (iteration 11 QC) World skips rolls when full
		} :: any
	) :: StatDelta
end

-- The S2C Wallet payload.
function RunWallet.view(w: Wallet): { [string]: any }
	return {
		rinds = math.floor(w.rinds),
		whey = math.floor(w.whey),
		ranks = table.clone(w.ranks),
		buffs = table.clone(w.buffs),
		ultimates = table.clone(w.ultimates),
		rindsEarned = math.floor(w.rindsEarned),
		level = w.level or 1,
		vouchers = w.vouchers or 0, -- iteration 9
		abilityRanks = if w.abilityRanks then table.clone(w.abilityRanks) else {}, -- iteration 11
		bundles = if w.bundles then table.clone(w.bundles) else {}, -- iteration 11
	}
end

-- Stall layout ----------------------------------------------------------------------------

export type Stall = { id: string, x: number, z: number, offers: { string }, class: boolean }

RunWallet.STALL_COUNT = 5
RunWallet.STALL_RING = 0.55 -- x R from the centre
RunWallet.CLASS_STALL_OFFSET = 0.12 -- x R
RunWallet.SWAP_OFFSET = 10 -- studs from the Altar
RunWallet.STALL_RADIUS = 10 -- interaction range (studs)
RunWallet.ALTAR_RADIUS = 14

-- Deterministic per stage: `rng` (Util/Rng) picks each stall's 2 offers and the
-- ring's rotation. Returns stalls (class stall last), altar {x, z}, swap {x, z}.
function RunWallet.layout(
	rng: any,
	R: number,
	cx: number?,
	cz: number?
): ({ Stall }, { x: number, z: number }, { x: number, z: number })
	local ox, oz = cx or 0, cz or 0
	local stalls: { Stall } = {}
	local rot = rng:range(0, math.pi * 2)
	local n = RunWallet.STALL_COUNT
	for i = 1, n do
		local a = rot + (i - 1) * math.pi * 2 / n
		local pool = table.clone(RunShop.BUFF_ORDER)
		rng:shuffle(pool)
		table.insert(stalls, {
			id = "s" .. i,
			x = ox + math.cos(a) * R * RunWallet.STALL_RING,
			z = oz + math.sin(a) * R * RunWallet.STALL_RING,
			offers = { pool[1], pool[2] },
			class = false,
		})
	end
	local ca = rot + math.pi / n
	table.insert(stalls, {
		id = "class",
		x = ox + math.cos(ca) * R * RunWallet.CLASS_STALL_OFFSET,
		z = oz + math.sin(ca) * R * RunWallet.CLASS_STALL_OFFSET,
		offers = { "class" },
		class = true,
	})
	return stalls, { x = ox, z = oz }, { x = ox + RunWallet.SWAP_OFFSET, z = oz }
end

function RunWallet.near(x: number, z: number, px: number, pz: number, r: number): boolean
	return (x - px) ^ 2 + (z - pz) ^ 2 <= r * r
end

return RunWallet
