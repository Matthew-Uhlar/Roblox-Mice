--!strict
-- Iteration 11 (team Gameplay, docs/iter/11/PLAN.md §A): ability upgrade ranks.
-- Pure data + pure helpers (runs under Lune).
--
-- Every class ability (Config/ClassAbilities: 13 classes x 7) has two upgrade TRACKS,
-- "a" and "b", each with LEVELS (6) levels bought with rinds in the V menu (Net.C2S.BuyRank
-- with the id "ar<slot><track>", e.g. "ar2b" = the 2nd equipped ability's track b).
-- Levels live in the hero's Run/RunWallet (`abilityRanks[abilityId] = {a, b}`): reset
-- each run, kept on death, like stat ranks. RunWallet.deltas carries them to the World
-- (runMods.abilityRanks), and World.useAbility casts AbilityRanks.apply(def, a, b).
--
-- A track changes how the ability plays (EFFECTS below), never a flat "+1%":
--   area     bigger radius / width
--   power    more damage (to heroes at most +PVP_POWER_MAX: the PvP cap)
--   linger   lasts longer (zones, fields, auras, builds, cloaks): more ticks
--   echo     an aftershock: the cast replays ECHO_DELAY s later at a share of its
--            damage, mice / champions / bosses only (never heroes)
--   barrier  a barrier on cast that soaks damage (share of max HP, BARRIER_TIME s)
--   refund   each kill within REFUND_WINDOW s of the cast cuts this ability's
--            cooldown (at most REFUND_CAP of it per cast)
--   burn / chill  extra status stacks per hit (World caps: BURN_MAX, CHILL_MAX, the
--            PvP status caps)
--   jumps    extra chain targets
--   haste    shorter cooldown
--   mend     stronger heals (tether / repair)
-- Fx contract (team Mesh): the cast's `t = "ability"` Fx carries rk = {a, b} (levels
-- 0..6; omitted when both are 0).

local AbilityRanks = {}

AbilityRanks.LEVELS = 6
-- rind cost of buying level n (index n): steep, like the source game (10 -> 7,500), for
-- our 8-15k rinds per run: a full track costs 9,575, so a run maxes one or two tracks.
AbilityRanks.COSTS = table.freeze({ 10, 40, 125, 400, 1500, 7500 })
AbilityRanks.TRACKS = table.freeze({ "a", "b" })

AbilityRanks.ECHO_DELAY = 0.5 -- s after the cast
AbilityRanks.BARRIER_TIME = 4 -- s
AbilityRanks.REFUND_WINDOW = 2.5 -- s after the cast
AbilityRanks.REFUND_CAP = 0.4 -- of the cooldown, per cast
AbilityRanks.PVP_POWER_MAX = 0.15 -- `power` beyond +15% never reaches heroes

export type Effect = {
	id: string,
	name: string,
	values: { number }, -- per level 1..6
	describe: (v: number) -> string,
}

local function pct(v: number): string
	return tostring(math.floor(v * 100 + 0.5)) .. "%"
end

AbilityRanks.EFFECTS = table.freeze({
	area = {
		id = "area",
		name = "Wider",
		values = { 0.06, 0.12, 0.18, 0.24, 0.3, 0.4 },
		describe = function(v: number): string
			return "+" .. pct(v) .. " area"
		end,
	},
	power = {
		id = "power",
		name = "Heavier",
		values = { 0.08, 0.16, 0.24, 0.32, 0.4, 0.55 },
		describe = function(v: number): string
			return "+" .. pct(v) .. " damage (heroes: max +15%)"
		end,
	},
	linger = {
		id = "linger",
		name = "Lingering",
		values = { 0.1, 0.2, 0.3, 0.4, 0.5, 0.7 },
		describe = function(v: number): string
			return "lasts " .. pct(v) .. " longer"
		end,
	},
	echo = {
		id = "echo",
		name = "Aftershock",
		values = { 0.1, 0.15, 0.2, 0.25, 0.3, 0.45 },
		describe = function(v: number): string
			return "hits again for " .. pct(v) .. " (mice and bosses)"
		end,
	},
	barrier = {
		id = "barrier",
		name = "Bark Barrier",
		values = { 0.02, 0.04, 0.06, 0.08, 0.1, 0.14 },
		describe = function(v: number): string
			return "a " .. pct(v) .. " max-HP barrier on cast (4 s)"
		end,
	},
	refund = {
		id = "refund",
		name = "Rebound",
		values = { 0.15, 0.3, 0.45, 0.6, 0.75, 1 },
		describe = function(v: number): string
			return string.format("-%.2g s cooldown per kill right after (max 40%%)", v)
		end,
	},
	burn = {
		id = "burn",
		name = "Kindling",
		values = { 1, 1, 2, 2, 3, 3 },
		describe = function(v: number): string
			return "+" .. tostring(v) .. " Burn per hit"
		end,
	},
	chill = {
		id = "chill",
		name = "Frostbite",
		values = { 1, 1, 1, 2, 2, 3 },
		describe = function(v: number): string
			return "+" .. tostring(v) .. " Chill per hit"
		end,
	},
	jumps = {
		id = "jumps",
		name = "Ricochet",
		values = { 1, 1, 2, 2, 3, 4 },
		describe = function(v: number): string
			return "+" .. tostring(v) .. " chain targets"
		end,
	},
	haste = {
		id = "haste",
		name = "Quickened",
		values = { 0.04, 0.08, 0.12, 0.16, 0.2, 0.26 },
		describe = function(v: number): string
			return "-" .. pct(v) .. " cooldown"
		end,
	},
	mend = {
		id = "mend",
		name = "Soothing",
		values = { 0.08, 0.16, 0.24, 0.32, 0.4, 0.55 },
		describe = function(v: number): string
			return "+" .. pct(v) .. " healing"
		end,
	},
} :: { [string]: Effect })

-- ability id -> { track a effect, track b effect } (every ClassAbilities entry; spec-checked)
AbilityRanks.BY_ABILITY = table.freeze({
	-- Elephante
	elephante_stampede = { "echo", "barrier" },
	elephante_trunk_quake = { "area", "refund" },
	elephante_iron_hide = { "area", "power" },
	elephante_tusk_leap = { "area", "barrier" },
	elephante_dust_devil = { "linger", "area" },
	elephante_war_trumpet = { "area", "haste" },
	elephante_titan_stomp = { "power", "refund" },
	-- Ele Fonte
	ele_fonte_geyser = { "area", "chill" },
	ele_fonte_tidal_pool = { "linger", "chill" },
	ele_fonte_riptide = { "echo", "chill" },
	ele_fonte_arc_spray = { "jumps", "chill" },
	ele_fonte_whirlpool = { "linger", "chill" },
	ele_fonte_tide_mark = { "area", "refund" },
	ele_fonte_maelstrom = { "area", "power" },
	-- Ellie Fawn
	ellie_fawn_thorn_ring = { "linger", "power" },
	ellie_fawn_bramble_burst = { "area", "refund" },
	ellie_fawn_canopy_leap = { "area", "barrier" },
	ellie_fawn_vine_lash = { "jumps", "power" },
	ellie_fawn_seed_pods = { "area", "echo" },
	ellie_fawn_tangle_snare = { "linger", "chill" },
	ellie_fawn_heartwood_bloom = { "linger", "barrier" },
	-- Le F'ante
	le_fante_riposte = { "power", "refund" },
	le_fante_fleche = { "echo", "refund" },
	le_fante_blade_flurry = { "linger", "area" },
	le_fante_balestra = { "power", "barrier" },
	le_fante_touche = { "power", "refund" },
	le_fante_flicker_blades = { "jumps", "echo" },
	le_fante_grand_finale = { "area", "power" },
	-- Filet
	filet_sizzle = { "linger", "burn" },
	filet_flambe = { "burn", "area" },
	filet_pepper_cloud = { "linger", "area" },
	filet_chili_chain = { "jumps", "burn" },
	filet_stew_whirl = { "linger", "burn" },
	filet_skillet_slam = { "area", "burn" },
	filet_inferno_banquet = { "area", "burn" },
	-- Jumbo
	jumbo_updraft = { "area", "barrier" },
	jumbo_dive_bomb = { "echo", "area" },
	jumbo_ear_cyclone = { "linger", "area" },
	jumbo_twister = { "linger", "power" },
	jumbo_sky_drop = { "area", "refund" },
	jumbo_static_ears = { "jumps", "chill" },
	jumbo_hurricane = { "area", "linger" },
	-- Fizzante
	fizzante_soda_geyser = { "linger", "area" },
	fizzante_shaken_can = { "area", "echo" },
	fizzante_bubble_wrap = { "barrier", "area" },
	fizzante_mint_mark = { "area", "chill" },
	fizzante_cola_arc = { "jumps", "power" },
	fizzante_float_hop = { "area", "barrier" },
	fizzante_mega_eruption = { "power", "refund" },
	-- Tinkerphant (builds: lifetime and cooldown, never turret damage)
	tinkerphant_deploy_turret = { "linger", "haste" },
	tinkerphant_barricade = { "linger", "barrier" },
	tinkerphant_repair_pulse = { "mend", "haste" },
	tinkerphant_tesla_arc = { "jumps", "chill" },
	tinkerphant_magnet_field = { "area", "linger" },
	tinkerphant_rocket_boots = { "area", "refund" },
	tinkerphant_demolition_charge = { "area", "power" },
	-- Ele Vation
	ele_vation_long_shot = { "power", "refund" },
	ele_vation_spotter_flare = { "area", "refund" },
	ele_vation_scoot = { "haste", "barrier" },
	ele_vation_crows_nest = { "linger", "barrier" },
	ele_vation_ricochet_round = { "jumps", "power" },
	ele_vation_tripwire_net = { "linger", "chill" },
	ele_vation_sky_splitter = { "linger", "burn" },
	-- Elephaid
	elephaid_lifeline = { "mend", "linger" },
	elephaid_triage_pulse = { "mend", "barrier" },
	elephaid_sleepy_mist = { "linger", "chill" },
	elephaid_halo_hum = { "linger", "barrier" },
	elephaid_rescue_hop = { "barrier", "haste" },
	elephaid_antidote_arc = { "jumps", "haste" },
	elephaid_herd_heartbeat = { "mend", "haste" },
	-- Trunkillery
	trunkillery_dig_in = { "linger", "barrier" },
	trunkillery_sandbag_wall = { "linger", "haste" },
	trunkillery_spotting_round = { "area", "power" },
	trunkillery_recoil_hop = { "area", "haste" },
	trunkillery_shrapnel_ring = { "area", "burn" },
	trunkillery_flak_burst = { "area", "echo" },
	trunkillery_grand_bombardment = { "linger", "power" },
	-- Ele-Phantom
	ele_phantom_fade = { "linger", "haste" },
	ele_phantom_shadow_dash = { "echo", "refund" },
	ele_phantom_smoke_bomb = { "area", "linger" },
	ele_phantom_night_veil = { "linger", "barrier" },
	ele_phantom_shadow_strike = { "power", "refund" },
	ele_phantom_hex_mark = { "area", "power" },
	ele_phantom_phantom_herd = { "linger", "haste" },
	-- Embertusk
	embertusk_heat_shield = { "linger", "burn" },
	embertusk_cinder_charge = { "echo", "burn" },
	embertusk_magma_pool = { "linger", "burn" },
	embertusk_flare_ring = { "area", "burn" },
	embertusk_molten_leap = { "area", "barrier" },
	embertusk_kindle_mark = { "area", "burn" },
	embertusk_inferno_bastion = { "area", "barrier" },
} :: { [string]: { string } })

-- Builds (World.BUILD_KINDS) never echo; kept here so the pure helper needs no World.
local BUILD_KINDS = { turret = true, barricade = true }

local function lvl(v: any): number
	if type(v) ~= "number" or v ~= v then
		return 0
	end
	return math.clamp(math.floor(v), 0, AbilityRanks.LEVELS)
end
AbilityRanks.level = lvl

-- The two effect ids of an ability (nil for an unknown one).
function AbilityRanks.tracks(abilityId: any): { string }?
	if type(abilityId) ~= "string" then
		return nil
	end
	return AbilityRanks.BY_ABILITY[abilityId]
end

-- The effect of one track ("a" | "b") of an ability.
function AbilityRanks.effect(abilityId: any, track: string): Effect?
	local t = AbilityRanks.tracks(abilityId)
	if not t then
		return nil
	end
	local id = if track == "a" then t[1] elseif track == "b" then t[2] else nil
	return if id then AbilityRanks.EFFECTS[id] else nil
end

-- Rind cost of buying the level after `level` (nil when maxed).
function AbilityRanks.cost(level: number): number?
	local l = lvl(level)
	if l >= AbilityRanks.LEVELS then
		return nil
	end
	return AbilityRanks.COSTS[l + 1]
end

-- The effect value at `level` (0 at level 0).
function AbilityRanks.value(effect: Effect?, level: number): number
	local l = lvl(level)
	if not effect or l <= 0 then
		return 0
	end
	return effect.values[l] or 0
end

-- "Wider 3/6: +18% area" style text for a track (the V menu).
function AbilityRanks.describe(abilityId: string, track: string, level: number): string
	local e = AbilityRanks.effect(abilityId, track)
	if not e then
		return ""
	end
	local l = lvl(level)
	local now = if l > 0 then e.describe(AbilityRanks.value(e, l)) else "not bought"
	if l < AbilityRanks.LEVELS then
		return now .. " → " .. e.describe(AbilityRanks.value(e, l + 1))
	end
	return now
end

export type Extras = {
	echo: number?, -- replay at this share of the damage (PvE only)
	barrier: number?, -- max-HP share
	refund: number?, -- s per kill
}

-- The ranked copy of an AbilityDef for levels (la, lb), plus the on-cast extras.
-- Returns the def itself (and nil) when both levels are 0. The copy may carry
-- `rkPvp` (x damage to heroes: the PvP cap on `power`), read by Combat/Weapons.hitHero.
function AbilityRanks.apply(def: any, la: number, lb: number): (any, Extras?)
	local ids = AbilityRanks.tracks(def and def.id)
	local a, b = lvl(la), lvl(lb)
	if type(def) ~= "table" or not ids or (a == 0 and b == 0) then
		return def, nil
	end
	local d = table.clone(def)
	local ex: Extras = {}
	for i, effId in ids do
		local e = AbilityRanks.EFFECTS[effId]
		local v = AbilityRanks.value(e, if i == 1 then a else b)
		if v > 0 then
			if effId == "area" then
				if type(d.area) == "number" and d.area > 0 then
					d.area *= 1 + v
				end
			elseif effId == "power" then
				if type(d.damage) == "number" and d.damage > 0 then
					d.damage *= 1 + v
					d.rkPvp = math.min(1 + v, 1 + AbilityRanks.PVP_POWER_MAX) / (1 + v)
				end
			elseif effId == "linger" then
				if type(d.duration) == "number" and d.duration > 0 then
					d.duration *= 1 + v
				end
			elseif effId == "echo" then
				if not BUILD_KINDS[d.kind] then
					ex.echo = v
				end
			elseif effId == "barrier" then
				ex.barrier = v
			elseif effId == "refund" then
				ex.refund = v
			elseif effId == "burn" then
				d.burn = (if type(d.burn) == "number" then d.burn else 0) + v
			elseif effId == "chill" then
				d.chill = (if type(d.chill) == "number" then d.chill else 0) + v
			elseif effId == "jumps" then
				if type(d.jumps) == "number" then
					d.jumps += v
				end
			elseif effId == "haste" then
				if type(d.cooldown) == "number" then
					d.cooldown *= 1 - v
				end
			elseif effId == "mend" then
				if type(d.heal) == "number" and d.heal > 0 then
					d.heal *= 1 + v
				end
			end
		end
	end
	return d, ex
end

return AbilityRanks
