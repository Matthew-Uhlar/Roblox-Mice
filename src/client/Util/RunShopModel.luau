--!strict
-- Pure model of the v5 in-run shop UI (docs/V5-PLAN.md §A, iteration 1 §D).
-- No Roblox APIs: `cfg` is Config/RunShop (passed in), so specs run in Lune.
--
--   ranks(cfg, wallet)                upgrade menu rows (8 stats, 25 ranks)
--   stall(cfg, stall, wallet, class)  a stall's 2 offers (or the class buff)
--   altar(cfg, altar, wallet, stage)  the 4 ultimates
--   swapPreview(cfg, rinds)           whey you get for N rinds (rinds -> whey only)
--   whatsLeft(cfg, shops, wallet, x, z, stage, class)  "What's left to buy" list (B)
--   levels(level)                     the in-run level buffs (Levels list)
--   short(n)                          12345 -> "12.3k"

local RunShopModel = {}

local function num(v: any, d: number): number
	local n = tonumber(v)
	if n == nil or n ~= n or n == math.huge or n == -math.huge then
		return d
	end
	return n
end

function RunShopModel.short(n: number?): string
	local v = num(n, 0)
	if math.abs(v) >= 1e6 then
		return string.format("%.1fM", v / 1e6)
	elseif math.abs(v) >= 1e4 then
		return string.format("%.1fk", v / 1e3)
	end
	return tostring(math.floor(v))
end

local function has(list: any, id: string): boolean
	return type(list) == "table" and table.find(list, id) ~= nil
end

local function rankCost(cfg: any, stat: string, rank: number): number?
	-- the server's own price (Config/RunShop.rankCost, the linear curve)
	if type(cfg) ~= "table" or type(cfg.rankCost) ~= "function" then
		return nil
	end
	local ok, c = pcall(cfg.rankCost, stat, rank)
	return if ok then tonumber(c) else nil
end
RunShopModel.rankCost = rankCost

export type RankRow = {
	id: string,
	name: string,
	text: string,
	rank: number,
	max: number,
	cost: number?, -- nil = maxed
	canBuy: boolean,
}

function RunShopModel.ranks(cfg: any, wallet: any): { RankRow }
	local out: { RankRow } = {}
	if type(cfg) ~= "table" or type(cfg.RANKS) ~= "table" then
		return out
	end
	local w = if type(wallet) == "table" then wallet else {}
	local ranks = if type(w.ranks) == "table" then w.ranks else {}
	local rinds = num(w.rinds, 0)
	local max = math.floor(num(cfg.MAX_RANK, 100)) -- iteration 4: uncapped (soft cap 100)
	-- iteration 5 Phase B #5: ranks missing from RANK_ORDER (Quick Study, if
	-- the config adds it to RANKS only) are listed after it, sorted by id
	local order: { string } = table.clone(if type(cfg.RANK_ORDER) == "table" then cfg.RANK_ORDER else {})
	local extra: { string } = {}
	for id in cfg.RANKS do
		if type(id) == "string" and not table.find(order, id) then
			table.insert(extra, id)
		end
	end
	table.sort(extra)
	for _, id in extra do
		table.insert(order, id)
	end
	for _, id in order do
		local def = cfg.RANKS[id]
		if def then
			local r = math.floor(num(ranks[id], 0))
			local cost = if r < max then rankCost(cfg, id, r) else nil
			table.insert(out, {
				id = id,
				name = tostring(def.name or id),
				text = tostring(def.description or ""),
				rank = r,
				max = max,
				cost = cost,
				canBuy = cost ~= nil and rinds >= cost,
			})
		end
	end
	return out
end

-- Buy up to `n` ranks of `stat` from `rank` with `rinds`: (count, total cost).
-- The V menu's ×5 (and Shift-click) uses it to show what 5 would cost.
function RunShopModel.multiCost(
	cfg: any,
	stat: string,
	rank: number,
	n: number,
	rinds: number
): (number, number)
	local count, total = 0, 0
	local r = math.floor(num(rank, 0))
	for _ = 1, math.max(0, math.floor(n)) do
		local c = rankCost(cfg, stat, r)
		if c == nil or total + c > num(rinds, 0) then
			break
		end
		total += c
		count += 1
		r += 1
	end
	return count, total
end

-- Any stat rank affordable now? (drives the V-menu pulse)
function RunShopModel.anyAffordable(cfg: any, wallet: any): boolean
	for _, r in RunShopModel.ranks(cfg, wallet) do
		if r.canBuy then
			return true
		end
	end
	return false
end

export type Offer = {
	id: string, -- buff id ("class" for the class buff)
	name: string,
	text: string,
	cost: number, -- whey
	owned: boolean,
	canBuy: boolean,
}

local function buffOffer(cfg: any, id: string, wallet: any, classId: string?): Offer?
	local w = if type(wallet) == "table" then wallet else {}
	local whey = num(w.whey, 0)
	local def, cost
	if id == "class" then
		def = type(cfg.CLASS_BUFFS) == "table" and classId and cfg.CLASS_BUFFS[classId] or nil
		cost = num(cfg.CLASS_BUFF_COST, 500)
	else
		def = type(cfg.BUFFS) == "table" and cfg.BUFFS[id] or nil
		cost = num(cfg.BUFF_COST, 250)
	end
	if not def then
		if id ~= "class" then
			return nil
		end
		def = { name = "Class buff", description = "Your class's signature, amplified" }
	end
	local owned = has(w.buffs, id)
	return {
		id = id,
		name = tostring(def.name or id),
		text = tostring(def.description or ""),
		cost = cost,
		owned = owned,
		canBuy = not owned and whey >= cost,
	}
end

function RunShopModel.stall(cfg: any, stall: any, wallet: any, classId: string?): { Offer }
	local out: { Offer } = {}
	if type(cfg) ~= "table" or type(stall) ~= "table" or type(stall.offers) ~= "table" then
		return out
	end
	for _, id in stall.offers do
		local o = buffOffer(cfg, tostring(id), wallet, classId)
		if o then
			table.insert(out, o)
		end
	end
	return out
end

export type Ult = {
	id: string,
	name: string,
	text: string,
	rinds: number,
	whey: number,
	owned: boolean,
	canBuy: boolean,
	why: string?, -- "stage" | "max" | "owned" | "funds" | nil
}

function RunShopModel.altar(cfg: any, altar: any, wallet: any, stage: number?): { Ult }
	local out: { Ult } = {}
	if type(cfg) ~= "table" or type(cfg.ULTIMATES) ~= "table" then
		return out
	end
	local w = if type(wallet) == "table" then wallet else {}
	local cost = if type(cfg.ULTIMATE_COST) == "table" then cfg.ULTIMATE_COST else {}
	local cr, cw = num(cost.rinds, 6000), num(cost.whey, 600)
	local owned = if type(w.ultimates) == "table" then #w.ultimates else 0
	local open = (type(altar) == "table" and altar.open == true)
		or num(stage, 0) >= num(cfg.ALTAR_FROM_STAGE, 3)
	for _, id in (cfg.ULTIMATE_ORDER or {}) do
		local def = cfg.ULTIMATES[id]
		if def then
			local mine = has(w.ultimates, id)
			local why: string? = nil
			if mine then
				why = "owned"
			elseif not open then
				why = "stage"
			elseif owned >= num(cfg.ULTIMATE_MAX, 2) then
				why = "max"
			elseif num(w.rinds, 0) < cr or num(w.whey, 0) < cw then
				why = "funds"
			end
			table.insert(out, {
				id = id,
				name = tostring(def.name or id),
				text = tostring(def.description or ""),
				rinds = cr,
				whey = cw,
				owned = mine,
				canBuy = why == nil,
				why = why,
			})
		end
	end
	return out
end

-- Whey you get for `rinds` at the Swap Stand (rinds -> whey only, with the fee).
function RunShopModel.swapPreview(cfg: any, rinds: number): number
	local rate = num(type(cfg) == "table" and cfg.SWAP_RATE, 10)
	local fee = num(type(cfg) == "table" and cfg.SWAP_FEE, 0.2)
	if rate <= 0 then
		return 0
	end
	return math.max(0, math.floor(num(rinds, 0) / rate * (1 - fee)))
end

-- Iteration 5 Phase B #2: rinds for `whey` back at the Swap Stand (whole
-- whey only; SWAP_RATE x SWAP_BACK_RATE rinds each). nil when the config has
-- no way back yet (an older server).
function RunShopModel.swapBackPreview(cfg: any, whey: number): number?
	if type(cfg) ~= "table" then
		return nil
	end
	local n = math.floor(num(whey, 0))
	if type(cfg.swapBack) == "function" then
		local ok, r = pcall(cfg.swapBack, n)
		if ok and tonumber(r) then
			return math.max(0, math.floor(tonumber(r) :: number))
		end
	end
	if cfg.SWAP_BACK_RATE == nil then
		return nil
	end
	return math.max(0, math.floor(n * num(cfg.SWAP_RATE, 10) * num(cfg.SWAP_BACK_RATE, 0.8)))
end

-- The whey -> rinds fee as a whole percent (20 for SWAP_BACK_RATE 0.8).
function RunShopModel.swapBackFeePct(cfg: any): number
	local back = num(type(cfg) == "table" and cfg.SWAP_BACK_RATE, 0.8)
	return math.max(0, math.floor((1 - back) * 100 + 0.5))
end

export type LeftRow = { kind: string, id: string, text: string, dist: number, cost: string, canBuy: boolean }

-- "What's left to buy" (Zombie World `-status`): unbought stall offers with
-- distance and cost, then the Altar. Nearest first; affordable first on ties.
function RunShopModel.whatsLeft(
	cfg: any,
	shops: any,
	wallet: any,
	x: number,
	z: number,
	stage: number?,
	classId: string?
): { LeftRow }
	local out: { LeftRow } = {}
	if type(shops) ~= "table" then
		return out
	end
	local function dist(px: any, pz: any): number
		return math.sqrt((num(px, 0) - x) ^ 2 + (num(pz, 0) - z) ^ 2)
	end
	for _, st in (if type(shops.stalls) == "table" then shops.stalls else {}) do
		for _, o in RunShopModel.stall(cfg, st, wallet, classId) do
			if not o.owned then
				table.insert(out, {
					kind = if st.class then "class" else "stall",
					id = tostring(st.id) .. ":" .. o.id,
					text = o.name,
					dist = dist(st.x, st.z),
					cost = tostring(o.cost) .. " whey",
					canBuy = o.canBuy,
				})
			end
		end
	end
	local altar = shops.altar
	if type(altar) == "table" then
		local ults = RunShopModel.altar(cfg, altar, wallet, stage)
		local left, can = 0, false
		for _, u in ults do
			if not u.owned and u.why ~= "max" then
				left += 1
				can = can or u.canBuy
			end
		end
		if left > 0 then
			local cost = if type(cfg) == "table" and type(cfg.ULTIMATE_COST) == "table"
				then cfg.ULTIMATE_COST
				else {}
			table.insert(out, {
				kind = "altar",
				id = "altar",
				text = if altar.open == true
						or num(stage, 0) >= num(type(cfg) == "table" and cfg.ALTAR_FROM_STAGE, 3)
					then string.format("Big Cheese Altar (%d left)", left)
					else "Big Cheese Altar (opens at stage 3)",
				dist = dist(altar.x, altar.z),
				cost = RunShopModel.short(num(cost.rinds, 6000)) .. " rinds + " .. tostring(
					num(cost.whey, 600)
				) .. " whey",
				canBuy = can,
			})
		end
	end
	table.sort(out, function(a, b)
		if math.abs(a.dist - b.dist) > 1 then
			return a.dist < b.dist
		end
		if a.canBuy ~= b.canBuy then
			return a.canBuy
		end
		return a.id < b.id
	end)
	return out
end

-- In-run level buffs (V5 A7): every level +2 max HP, every 5 levels +3% damage,
-- In-run level gains (iteration 4, Liberty-style): every level gives fixed
-- stats, from Config/RunShop.LEVEL_GAINS when M2 adds it:
--   {hpPct = 0.03, dmgPct = 0.02, armor = 1, armorEvery = 5, pickEvery = 5}
-- Upgrade cards become milestone picks every `pickEvery` levels.
local DEFAULT_GAINS = { hpPct = 0.03, dmgPct = 0.02, armor = 1, armorEvery = 5, pickEvery = 5 }

local function gainsOf(cfg: any): any
	local g = if type(cfg) == "table" and type(cfg.LEVEL_GAINS) == "table" then cfg.LEVEL_GAINS else {}
	return {
		hpPct = num(g.hpPct, DEFAULT_GAINS.hpPct),
		dmgPct = num(g.dmgPct, DEFAULT_GAINS.dmgPct),
		armor = num(g.armor, DEFAULT_GAINS.armor),
		armorEvery = math.max(1, math.floor(num(g.armorEvery, DEFAULT_GAINS.armorEvery))),
		pickEvery = math.max(1, math.floor(num(g.pickEvery, DEFAULT_GAINS.pickEvery))),
	}
end

local function pct(f: number): string
	local v = f * 100
	if math.abs(v - math.floor(v + 0.5)) < 1e-6 then
		return tostring(math.floor(v + 0.5)) .. "%"
	end
	return string.format("%.1f%%", v)
end

-- Totals so far and what the next level brings.
function RunShopModel.levels(level: number?, cfg: any): ({ string }, { string })
	local g = gainsOf(cfg)
	local lv = math.max(1, math.floor(num(level, 1)))
	local gained = lv - 1
	local armorSteps = lv // g.armorEvery
	local have = {
		string.format("+%s max HP (+%s per level)", pct(gained * g.hpPct), pct(g.hpPct)),
		string.format("+%s damage (+%s per level)", pct(gained * g.dmgPct), pct(g.dmgPct)),
		string.format("+%d armor (+%d every %d levels)", armorSteps * g.armor, g.armor, g.armorEvery),
	}
	local nextArmor = (armorSteps + 1) * g.armorEvery
	local nextPick = (lv // g.pickEvery + 1) * g.pickEvery
	local nextUp = {
		string.format("Level %d: +%s max HP, +%s damage", lv + 1, pct(g.hpPct), pct(g.dmgPct)),
		string.format("Level %d: +%d armor", nextArmor, g.armor),
		string.format("Level %d: an upgrade pick", nextPick),
	}
	return have, nextUp
end

export type LevelRow = { level: number, text: string, reached: boolean }

-- The Levels list: one row per level with its gains, `ahead` levels past now.
function RunShopModel.levelRows(level: number?, cfg: any, ahead: number?, gainsList: { any }?): { LevelRow }
	local lv = math.max(1, math.floor(num(level, 1)))
	local upTo = lv + math.max(0, math.floor(num(ahead, 5)))
	local out: { LevelRow } = {}
	if type(gainsList) == "table" and #gainsList > 0 then
		-- Run/Leveling.gainsList(): {{level, hp, damage, armor, pick}}
		for _, e in gainsList do
			local l = math.floor(num(e.level, 0))
			if l >= 2 and l <= upTo then
				local parts = { "+" .. pct(num(e.hp, 0)) .. " HP", "+" .. pct(num(e.damage, 0)) .. " dmg" }
				if num(e.armor, 0) > 0 then
					table.insert(parts, string.format("+%d armor", math.floor(num(e.armor, 0))))
				end
				if e.pick == true then
					table.insert(parts, "🃏 upgrade pick")
				end
				table.insert(out, { level = l, text = table.concat(parts, " · "), reached = l <= lv })
			end
		end
		return out
	end
	local g = gainsOf(cfg)
	for l = 2, upTo do
		local parts = { "+" .. pct(g.hpPct) .. " HP", "+" .. pct(g.dmgPct) .. " dmg" }
		if l % g.armorEvery == 0 then
			table.insert(parts, string.format("+%d armor", g.armor))
		end
		if l % g.pickEvery == 0 then
			table.insert(parts, "🃏 upgrade pick")
		end
		table.insert(out, { level = l, text = table.concat(parts, " · "), reached = l <= lv })
	end
	return out
end

-- Iteration 11 (team Gameplay): ability upgrade rank rows (Config/AbilityRanks as `ar`).
-- One row per track of each equipped ability (`ids[slot]` = ability id, `names[slot]` its
-- name): pips (level / 6), the next cost and the buy id "ar<slot><track>" for BuyRank.
export type AbilityRankRow = {
	id: string, -- BuyRank stat id
	slot: number,
	track: string,
	ability: string,
	title: string, -- "Trunk Quake · Wider"
	pips: string, -- "●●○○○○"
	text: string,
	level: number,
	max: number,
	cost: number?, -- nil = maxed
	canBuy: boolean,
}

function RunShopModel.pips(level: number, max: number): string
	local l = math.clamp(math.floor(num(level, 0)), 0, max)
	return string.rep("●", l) .. string.rep("○", max - l)
end

function RunShopModel.abilityRanks(ar: any, wallet: any, ids: any, names: any): { AbilityRankRow }
	local out: { AbilityRankRow } = {}
	if type(ar) ~= "table" or type(ar.tracks) ~= "function" or type(ids) ~= "table" then
		return out
	end
	local w = if type(wallet) == "table" then wallet else {}
	local all = if type(w.abilityRanks) == "table" then w.abilityRanks else {}
	local rinds = num(w.rinds, 0)
	local max = math.floor(num(ar.LEVELS, 6))
	for slot = 1, 4 do
		local abId = ids[slot]
		local tracks = if type(abId) == "string" then ar.tracks(abId) else nil
		if tracks then
			local lv = all[abId]
			local nm = if type(names) == "table" and type(names[slot]) == "string" then names[slot] else abId
			for i, tr in { "a", "b" } do
				local level = math.floor(num(if type(lv) == "table" then lv[tr] else 0, 0))
				local eff = ar.EFFECTS and ar.EFFECTS[tracks[i]]
				local cost = ar.cost(level)
				table.insert(out, {
					id = "ar" .. slot .. tr,
					slot = slot,
					track = tr,
					ability = abId,
					title = nm .. " · " .. tostring(if eff then eff.name else tracks[i]),
					pips = RunShopModel.pips(level, max),
					text = if type(ar.describe) == "function" then ar.describe(abId, tr, level) else "",
					level = level,
					max = max,
					cost = cost,
					canBuy = cost ~= nil and rinds >= cost,
				})
			end
		end
	end
	return out
end

return RunShopModel
